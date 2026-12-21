import '../../core/errors.dart';
import '../chat.dart';
import 'agent_loop.dart';
import 'approval.dart';
import '../tools/edit_guards.dart';
import 'leader.dart';
import 'skeptic.dart';

/// What the reviewers concluded at the end of a turn (null = did not run).
class TurnOutcome {
  const TurnOutcome({
    this.leaderApproved,
    this.debugApproved,
    this.debugExpected = false,
  });
  final bool? leaderApproved;
  final bool? debugApproved;
  final bool debugExpected;

  /// Safe to merge without asking: the leader approved, and so did the
  /// debug reviewer when one is configured.
  bool get allApproved =>
      leaderApproved == true && (!debugExpected || debugApproved == true);
}

/// Runs one user turn: [optional leader plan] -> worker loop -> [optional
/// leader review, with capped fix rounds]. Without a leader it is just the
/// worker loop.
/// Keeps review prompts under small providers' request limits.
String _capDiff(String d, {int max = 24000}) => d.length <= max
    ? d
    : '${d.substring(0, max)}\n[diff truncated: ${d.length - max} more characters]';

class TurnOrchestrator {
  TurnOrchestrator({
    required this.worker,
    this.leader,
    this.maxReviewRounds = 2,
    this.debugger,
    this.maxDebugRounds = 1,
    this.comparer,
    this.onLesson,
    required this.languageName,
    required this.repoName,
    required this.tree,
    required this.notes,
    this.repoMap = '',
    this.projectContext = '',
    required this.commitsThisTurn,
    required this.fetchDiff,
    this.allowLargeChange,
    this.usageCheck,
    this.ciFacts,
    this.preload,
    this.skeptic,
    this.maxSkepticRounds = 1,
  });

  /// Optional self-doubt step after the reviewers approve: another model tries
  /// to break the change with real tests; only reproduced defects go back to
  /// the worker (see [Skeptic]).
  final Future<SkepticReport?> Function(String request, String summary, String diff)? skeptic;
  final int maxSkepticRounds;

  /// Reads the files the plan names so the worker does not spend requests
  /// exploring (returns text appended to the worker's system prompt).
  final Future<String> Function(String plan)? preload;

  /// CI evidence for the reviewers (build result, failing step).
  final Future<List<String>> Function()? ciFacts;

  /// New app / big feature / explicit rewrite: large diffs are expected.
  final bool Function()? allowLargeChange;

  /// Given removed declarations (file -> names) returns lines describing
  /// names that other files still use (searches the repo).
  final Future<List<String>> Function(Map<String, List<String>> removed)?
  usageCheck;

  final AgentLoop worker;
  final Leader? leader;
  final int maxReviewRounds;

  /// Optional third role: a bug-hunting reviewer that runs after the leader.
  final Leader? debugger;
  final int maxDebugRounds;

  /// Optional second planner: its plan competes with the leader's.
  final Leader? comparer;

  /// Called with a short lesson learned (review findings) for repo memory.
  final void Function(String lesson)? onLesson;
  final String languageName;
  final String repoName;
  final String tree;
  final String notes;
  final String repoMap;
  final String projectContext;

  /// How many commits the worker made this turn (review only if > 0).
  final int Function() commitsThisTurn;

  /// Unified diff of the working branch against the default branch.
  final Future<String> Function() fetchDiff;

  Future<List<String>> _ci() async {
    try {
      return await ciFacts?.call() ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<TurnOutcome> run({
    required List<ChatMessage> history,
    required String Function(String plan) systemPrompt,
    required ApprovalHandler approve,
    required void Function(AgentEvent) onEvent,
    bool Function()? isCancelled,
    bool Function()? overBudget,
  }) async {
    void note(String text) {
      final m = ChatMessage.note(text);
      history.add(m);
      onEvent(AgentMessageAdded(m));
    }

    final request = history.lastWhere((m) => m.role == ChatRole.user).text;
    var plan = '';
    var reviewEnabled = true;
    final lead = leader;

    if (lead != null) {
      try {
        final r = await lead.plan(
          languageName: languageName,
          repo: repoName,
          tree: tree,
          notes: notes,
          request: request,
          repoMap: repoMap,
          projectContext: projectContext,
        );
        plan = r.text;
        final cmp = comparer;
        if (cmp != null) {
          try {
            final alt = await cmp.plan(
              languageName: languageName,
              repo: repoName,
              tree: tree,
              notes: notes,
              request: request,
              repoMap: repoMap,
              projectContext: projectContext,
            );
            final pick = await lead.choosePlan(
              languageName: languageName,
              request: request,
              planA: r.text,
              planB: alt.text,
            );
            plan = pick.text;
            note('⚖️ ${r.label} vs ${alt.label}\n\n$plan');
          } on LeaderUnavailable {
            note('🧭 ${r.label}\n\n$plan');
          }
        } else {
          note('🧭 ${r.label}\n\n$plan');
        }
      } on LeaderUnavailable catch (e) {
        // Leader quota is gone: do not spend more requests on it this turn.
        reviewEnabled = false;
        note('⚠️ ${e.message}');
      }
    }
    if (isCancelled?.call() ?? false) return const TurnOutcome();
    var preloaded = '';
    if (plan.isNotEmpty && preload != null) {
      try {
        preloaded = await preload!(plan);
      } catch (_) {}
    }

    bool? leaderOk;
    bool? debugOk;
    TurnOutcome outcome() => TurnOutcome(
      leaderApproved: leaderOk,
      debugApproved: debugOk,
      debugExpected: debugger != null && maxDebugRounds > 0,
    );
    var round = 0;
    var debugRound = 0;
    var debugEnabled = debugger != null && maxDebugRounds > 0;
    var skepticRounds = 0;

    /// True when the skeptic reproduced a defect and the worker must go again.
    Future<bool> skepticSaysRedo(String summary, String diff) async {
      final sk = skeptic;
      if (sk == null || skepticRounds >= maxSkepticRounds || leaderOk == false) return false;
      skepticRounds++;
      try {
        final rep = await sk(request, summary, diff);
        if (rep == null) return false;
        if (rep.clean) {
          note('🕵️✅ ${rep.summary()}');
          return false;
        }
        onLesson?.call('Skeptic reproduced: ${rep.confirmed.map((c) => c.attack.title).join('; ')}');
        note('🕵️🔁 ${rep.summary()}\n${rep.confirmed.map((c) => '• ${c.attack.title}').join('\n')}');
        final fb = ChatMessage.user(rep.feedbackForWorker());
        history.add(fb);
        onEvent(AgentMessageAdded(fb));
        return true;
      } on AppException catch (e) {
        note('⚠️ ${e.message}');
        return false;
      }
    }
    while (true) {
      await worker.run(
        history: history,
        systemPrompt: () => systemPrompt(plan) + preloaded,
        approve: approve,
        onEvent: onEvent,
        isCancelled: isCancelled,
        overBudget: overBudget,
      );
      if (isCancelled?.call() ?? false) return outcome();
      if (lead == null && !debugEnabled && skeptic == null) return outcome();
      if (commitsThisTurn() == 0) return outcome(); // nothing to review

      final String diff;
      try {
        diff = _capDiff(await fetchDiff());
      } on AppException catch (e) {
        note('⚠️ ${e.message}');
        return outcome();
      }
      final summary = history
          .lastWhere(
            (m) => m.role == ChatRole.assistant && m.text.isNotEmpty,
            orElse: () => ChatMessage(role: ChatRole.assistant),
          )
          .text;

      // Deterministic checks first: the app itself found real problems, so
      // the worker is sent back without trusting a model's opinion.
      final facts = DiffFacts.analyze(
        diff,
        allowLarge: allowLargeChange?.call() ?? false,
      );
      final blockers = [...facts.blockers];
      if (facts.removedDecls.isNotEmpty && usageCheck != null) {
        try {
          blockers.addAll(await usageCheck!(facts.removedDecls));
        } catch (_) {}
      }
      if (blockers.isNotEmpty) {
        leaderOk = false;
        final list = blockers.map((b) => '• $b').join('\n');
        if (round >= maxReviewRounds) {
          note('⛔ Review blocked (checked by the app):\n$list');
          return outcome();
        }
        round++;
        onLesson?.call('Guard blocked the diff: $list');
        note('⛔ ($round/$maxReviewRounds) Review blocked (checked by the app):\n$list');
        final fb = ChatMessage.user(
          'REVIEW BLOCKED by the app\'s checks. Fix these on the same branch, then summarise briefly:\n$list',
        );
        history.add(fb);
        onEvent(AgentMessageAdded(fb));
        continue;
      }

      var feedback = false;
      if (lead != null && reviewEnabled) {
        try {
          final (verdict, reply) = await lead.review(
            languageName: languageName,
            request: request,
            plan: plan,
            workerSummary: summary,
            diff: diff,
            extraFacts: await _ci(),
          );
          leaderOk = verdict.approved;
          if (verdict.approved) {
            note('✅ ${reply.label}: ${verdict.summary}');
          } else {
            final issues = verdict.issues
                .map((i) => '• ${i.file}: ${i.problem}')
                .join('\n');
            if (round >= maxReviewRounds) {
              note('⚠️ ${reply.label}: ${verdict.summary}\n$issues');
            } else {
              round++;
              onLesson?.call(
                'Review (${reply.label}): ${verdict.summary} $issues',
              );
              note(
                '🔁 ${reply.label} ($round/$maxReviewRounds): ${verdict.summary}\n$issues',
              );
              final fb = ChatMessage.user(verdict.feedbackForWorker());
              history.add(fb);
              onEvent(AgentMessageAdded(fb));
              feedback = true;
            }
          }
        } on LeaderUnavailable catch (e) {
          note('⚠️ ${e.message}');
          leaderOk = false;
          reviewEnabled = false;
        }
      }
      if (feedback) continue;

      final dbg = debugger;
      if (dbg == null || !debugEnabled) {
        if (await skepticSaysRedo(summary, diff)) continue;
        return outcome();
      }
      try {
        final (verdict, reply) = await dbg.debugReview(
          languageName: languageName,
          request: request,
          workerSummary: summary,
          diff: diff,
          extraFacts: await _ci(),
        );
        debugOk = verdict.approved;
        if (verdict.approved) {
          note('🐞✅ ${reply.label}: ${verdict.summary}');
          if (await skepticSaysRedo(summary, diff)) continue;
          return outcome();
        }
        final issues = verdict.issues
            .map((i) => '• ${i.file}: ${i.problem}')
            .join('\n');
        if (debugRound >= maxDebugRounds) {
          note('🐞⚠️ ${reply.label}: ${verdict.summary}\n$issues');
          return outcome();
        }
        debugRound++;
        onLesson?.call('Debug review: ${verdict.summary} $issues');
        note(
          '🐞🔁 ${reply.label} ($debugRound/$maxDebugRounds): ${verdict.summary}\n$issues',
        );
        final fb = ChatMessage.user(
          verdict.feedbackForWorker().replaceFirst(
            'LEADER REVIEW',
            'DEBUG REVIEW',
          ),
        );
        history.add(fb);
        onEvent(AgentMessageAdded(fb));
      } on LeaderUnavailable catch (e) {
        note('⚠️ ${e.message}');
        debugOk = false;
        debugEnabled = false;
        return outcome();
      }
    }
  }
}
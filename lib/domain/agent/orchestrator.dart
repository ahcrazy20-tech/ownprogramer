import '../../core/errors.dart';
import '../chat.dart';
import 'agent_loop.dart';
import 'approval.dart';
import 'leader.dart';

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
    required this.commitsThisTurn,
    required this.fetchDiff,
  });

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

  /// How many commits the worker made this turn (review only if > 0).
  final int Function() commitsThisTurn;

  /// Unified diff of the working branch against the default branch.
  final Future<String> Function() fetchDiff;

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
    while (true) {
      await worker.run(
        history: history,
        systemPrompt: () => systemPrompt(plan),
        approve: approve,
        onEvent: onEvent,
        isCancelled: isCancelled,
        overBudget: overBudget,
      );
      if (isCancelled?.call() ?? false) return outcome();
      if (lead == null && !debugEnabled) return outcome();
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

      var feedback = false;
      if (lead != null && reviewEnabled) {
        try {
          final (verdict, reply) = await lead.review(
            languageName: languageName,
            request: request,
            plan: plan,
            workerSummary: summary,
            diff: diff,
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
      if (dbg == null || !debugEnabled) return outcome();
      try {
        final (verdict, reply) = await dbg.debugReview(
          languageName: languageName,
          request: request,
          workerSummary: summary,
          diff: diff,
        );
        debugOk = verdict.approved;
        if (verdict.approved) {
          note('🐞✅ ${reply.label}: ${verdict.summary}');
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

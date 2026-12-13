import '../../core/errors.dart';
import '../chat.dart';
import 'agent_loop.dart';
import 'approval.dart';
import 'leader.dart';

/// Runs one user turn: [optional leader plan] -> worker loop -> [optional
/// leader review, with capped fix rounds]. Without a leader it is just the
/// worker loop.
class TurnOrchestrator {
  TurnOrchestrator({
    required this.worker,
    this.leader,
    this.maxReviewRounds = 2,
    this.debugger,
    this.maxDebugRounds = 1,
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
  final String languageName;
  final String repoName;
  final String tree;
  final String notes;

  /// How many commits the worker made this turn (review only if > 0).
  final int Function() commitsThisTurn;

  /// Unified diff of the working branch against the default branch.
  final Future<String> Function() fetchDiff;

  Future<void> run({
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
            request: request);
        plan = r.text;
        note('🧭 ${r.label}\n\n$plan');
      } on LeaderUnavailable catch (e) {
        // Leader quota is gone: do not spend more requests on it this turn.
        reviewEnabled = false;
        note('⚠️ ${e.message}');
      }
    }
    if (isCancelled?.call() ?? false) return;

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
      if (isCancelled?.call() ?? false) return;
      if (lead == null && !debugEnabled) return;
      if (commitsThisTurn() == 0) return; // nothing to review

      final String diff;
      try {
        diff = await fetchDiff();
      } on AppException catch (e) {
        note('⚠️ ${e.message}');
        return;
      }
      final summary = history.lastWhere(
          (m) => m.role == ChatRole.assistant && m.text.isNotEmpty,
          orElse: () => ChatMessage(role: ChatRole.assistant)).text;

      var feedback = false;
      if (lead != null && reviewEnabled) {
        try {
          final (verdict, reply) = await lead.review(
              languageName: languageName,
              request: request,
              plan: plan,
              workerSummary: summary,
              diff: diff);
          if (verdict.approved) {
            note('✅ ${reply.label}: ${verdict.summary}');
          } else {
            final issues = verdict.issues.map((i) => '• ${i.file}: ${i.problem}').join('\n');
            if (round >= maxReviewRounds) {
              note('⚠️ ${reply.label}: ${verdict.summary}\n$issues');
            } else {
              round++;
              note('🔁 ${reply.label} ($round/$maxReviewRounds): ${verdict.summary}\n$issues');
              final fb = ChatMessage.user(verdict.feedbackForWorker());
              history.add(fb);
              onEvent(AgentMessageAdded(fb));
              feedback = true;
            }
          }
        } on LeaderUnavailable catch (e) {
          note('⚠️ ${e.message}');
          reviewEnabled = false;
        }
      }
      if (feedback) continue;

      final dbg = debugger;
      if (dbg == null || !debugEnabled) return;
      try {
        final (verdict, reply) = await dbg.debugReview(
            languageName: languageName,
            request: request,
            workerSummary: summary,
            diff: diff);
        if (verdict.approved) {
          note('🐞✅ ${reply.label}: ${verdict.summary}');
          return;
        }
        final issues = verdict.issues.map((i) => '• ${i.file}: ${i.problem}').join('\n');
        if (debugRound >= maxDebugRounds) {
          note('🐞⚠️ ${reply.label}: ${verdict.summary}\n$issues');
          return;
        }
        debugRound++;
        note('🐞🔁 ${reply.label} ($debugRound/$maxDebugRounds): ${verdict.summary}\n$issues');
        final fb = ChatMessage.user(verdict.feedbackForWorker().replaceFirst('LEADER REVIEW', 'DEBUG REVIEW'));
        history.add(fb);
        onEvent(AgentMessageAdded(fb));
      } on LeaderUnavailable catch (e) {
        note('⚠️ ${e.message}');
        debugEnabled = false;
        return;
      }
    }
  }
}

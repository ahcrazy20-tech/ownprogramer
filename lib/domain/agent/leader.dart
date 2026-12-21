import 'dart:convert';

import '../../core/errors.dart';
import '../chat.dart';
import '../llm/llm_provider.dart';
import '../tools/edit_guards.dart';

class LeaderUnavailable extends AppException {
  LeaderUnavailable(super.message);
}

class LeaderReply {
  const LeaderReply(this.text, this.providerId, this.label);
  final String text;
  final String providerId;
  final String label;
}

class ReviewIssue {
  const ReviewIssue(this.file, this.problem, this.fix);
  final String file;
  final String problem;
  final String fix;
}

class ReviewVerdict {
  const ReviewVerdict({
    required this.approved,
    required this.summary,
    this.issues = const [],
  });
  final bool approved;
  final String summary;
  final List<ReviewIssue> issues;

  /// Text sent back to the worker when changes are requested.
  String feedbackForWorker() {
    final b = StringBuffer('LEADER REVIEW: changes requested.\n$summary\n');
    for (final i in issues) {
      b.writeln(
        '- ${i.file}: ${i.problem}${i.fix.isEmpty ? '' : ' -> ${i.fix}'}',
      );
    }
    b.write(
      'Fix these issues on the same branch (same PR), then summarise briefly.',
    );
    return b.toString();
  }
}

/// The strong "leader" model: one request to plan, one to review. It never
/// calls tools. Tries its providers in order when one fails (429/400/5xx).
class Leader {
  Leader(
    this.providers, {
    this.onRequest,
    this.onFailure,
    this.onUsage,
    this.onBadConfig,
  });

  final List<LlmProvider> providers;
  final void Function(String providerId)? onRequest;
  final void Function(String providerId, Object error)? onFailure;
  final void Function(String providerId, LlmUsage usage)? onUsage;

  /// Called when a leader provider returns HTTP 400/404 (bad model/payload) so
  /// the app can auto-quarantine it instead of repeatedly wasting turns.
  final void Function(String providerId, int statusCode)? onBadConfig;

  /// True for HTTP errors indicating a broken/unsupported model configuration.
  static bool isBadProviderConfig(LlmException e) =>
      e.statusCode == 400 || e.statusCode == 404 || e.statusCode == 422;

  Future<LeaderReply> ask(String system, String user) async {
    Object? last;
    final errors = <String>[];
    for (final p in providers) {
      onRequest?.call(p.id);
      try {
        final buf = StringBuffer();
        await for (final c in p.stream(
          systemPrompt: system,
          messages: [ChatMessage.user(user)],
          tools: const [],
        )) {
          if (c is TextChunk) buf.write(c.text);
          if (c is UsageChunk) onUsage?.call(p.id, c.usage);
        }
        final text = buf.toString().trim();
        if (text.isEmpty) throw LlmException('${p.label}: empty answer');
        return LeaderReply(text, p.id, p.label);
      } on LlmException catch (e) {
        last = e;
        errors.add('${p.label} (${e.statusCode ?? "err"})');
        if (isBadProviderConfig(e)) {
          onBadConfig?.call(p.id, e.statusCode!);
        }
        onFailure?.call(p.id, e);
      }
    }
    throw LeaderUnavailable(
      last == null
          ? 'No leader model is configured.'
          : 'All leader models failed [${errors.join(", ")}]: $last',
    );
  }

  static String _cap(String text, int max) {
    final t = text.trim();
    return t.length <= max ? t : '${t.substring(0, max)}\n[truncated]';
  }

  Future<LeaderReply> plan({
    required String languageName,
    required String repo,
    required String tree,
    required String notes,
    required String request,
    String repoMap = '',
    String projectContext = '',
  }) {
    final system =
        '''
You are the LEAD engineer supervising a faster worker model that edits the GitHub repo $repo through tools.
Write a SHORT implementation plan (max 220 words, no code):
1. Goal in one line, and the user's explicit limits (platform such as "Android only", files not to touch, no merge). Limits are binding: never plan work outside them.
2. Numbered steps (max 8). Think about the root cause first, not only the symptom.
3. Files likely to read or change — ground every file path and symbol name in the provided Project context and Code map instead of guessing.
4. Pitfalls, and the BUILD that will prove it works (which workflow/CI; if the repo has none for the requested platform, step 1 is to add it).
5. Acceptance checks the reviewer will use.
Start with "SIZE: small" (a fix or tweak: patch only the few lines needed, never rewrite files) or "SIZE: big" (a new app or large feature). For big tasks split the work into build steps; each step is its own commit that compiles, and CI must pass after each step before the next one.
Reply in $languageName.''';
    final ctxBlock = projectContext.trim().isEmpty
        ? ''
        : 'Project context:\n${_cap(projectContext, 3000)}\n\n';
    final mapBlock = repoMap.trim().isEmpty
        ? ''
        : 'Code map (file: symbols <- callers):\n${_cap(repoMap, 6000)}\n\n';
    final user =
        'Repo notes:\n${notes.trim().isEmpty ? '(none)' : notes.trim()}\n\n'
        '$ctxBlock${mapBlock}File tree:\n$tree\n\nUser request:\n$request';
    return ask(system, user);
  }

  Future<(ReviewVerdict, LeaderReply)> review({
    required String languageName,
    required String request,
    required String plan,
    required String workerSummary,
    required String diff,
    List<String> extraFacts = const [],
  }) async {
    final system =
        '''
You are the LEAD reviewer. A worker model implemented a task; review its diff.
Answer ONLY with JSON, no prose, no code fences:
{"verdict":"approve"|"changes","summary":"one or two sentences in $languageName","issues":[{"file":"path","problem":"...","fix":"..."}]}
Approve when the change is correct, complete and safe. Ask for changes only for real bugs, missing requirements, broken builds, leaked secrets or clear convention violations. At most 5 issues.
Always check: (1) existing files were patched, not rewritten wholesale, unless the task is a new app or a rewrite; (2) no public function/class/property was deleted or renamed while other files still use it (compile break); (3) no unrelated files were touched; (4) if the FACTS say the diff is incomplete, do NOT approve blindly: only approve when the visible parts and the file list make the change clearly safe; (5) the PR/worker summary must not claim features, files or UI that are not in the diff; (6) every new name the code uses is defined or imported; (7) the user's explicit limits (e.g. Android only) were respected and CI of an out-of-scope platform is not used as an argument for or against the change; (8) the worker does not claim "it works/compiles" without CI evidence, and a CI run that stopped before compile/test proves nothing; (9) IMPORTANT: do NOT repeatedly reject a sound code patch solely because a manually triggered `workflow_dispatch` run is not shown in `check_branch_ci()` — flag the missing CI check as a note inside summary and ask for changes ONLY for concrete code bugs or missing requirements. For Android apps targeting SDK 34+, also check that layout XML attributes include `android:` before `id=`, `specialUse` foreground services declare `PROPERTY_SPECIAL_USE_FGS_SUBTYPE`, and `startForeground` passes the service type flag. The FACTS block is computed by the app: treat it as true.''';
    final user =
        'User request:\n$request\n\nPlan:\n${plan.isEmpty ? '(none)' : plan}\n\n'
        'Worker summary:\n$workerSummary\n\n${_factsBlock(diff, extraFacts)}Diff:\n$diff';
    final reply = await ask(system, user);
    return (parseVerdict(reply.text), reply);
  }

  static String _factsBlock(String diff, [List<String> extra = const []]) {
    final f = DiffFacts.analyze(diff);
    final all = [...f.lines, ...extra];
    if (all.isEmpty) return '';
    return 'FACTS computed by the app:\n${all.map((l) => '- $l').join('\n')}\n\n';
  }

  /// Picks (or merges) the better of two plans written by different models.
  Future<LeaderReply> choosePlan({
    required String languageName,
    required String request,
    required String planA,
    required String planB,
  }) {
    final system =
        '''
You are the LEAD engineer. Two engineers proposed plans for the same task.
Pick the better one (you may merge good ideas). Reply in $languageName with the FINAL plan only:
max 220 words, no code, numbered steps, files to change, pitfalls. Do not mention the comparison.''';
    final user = 'Task:\n$request\n\nPlan A:\n$planA\n\nPlan B:\n$planB';
    return ask(system, user);
  }

  /// Bug-hunting pass used by the optional "debug reviewer" role.
  Future<(ReviewVerdict, LeaderReply)> debugReview({
    required String languageName,
    required String request,
    required String workerSummary,
    required String diff,
    List<String> extraFacts = const [],
  }) async {
    final system =
        '''
You are a DEBUGGING specialist doing a second review after the lead reviewer approved a change.
Hunt for real bugs only: null-safety errors, async/await misuse, off-by-one, wrong imports or names, broken logic, crashes, Android 14 foreground-service / XML `android:id` bugs, security problems, leaked secrets.
Answer ONLY with JSON, no prose, no code fences:
{"verdict":"approve"|"changes","summary":"one or two sentences in $languageName","issues":[{"file":"path","problem":"...","fix":"..."}]}
Ignore style. At most 5 issues.''';
    final user =
        'User request:\n$request\n\nWorker summary:\n$workerSummary\n\n${_factsBlock(diff, extraFacts)}Diff:\n$diff';
    final reply = await ask(system, user);
    return (parseVerdict(reply.text), reply);
  }

  /// Lenient parser: finds the first JSON object; if the model rambled
  /// without valid JSON the change is approved rather than looping forever.
  static ReviewVerdict parseVerdict(String raw) {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final j = jsonDecode(raw.substring(start, end + 1));
        if (j is Map) {
          final v = (j['verdict'] as String?)?.toLowerCase() ?? 'approve';
          final issues = <ReviewIssue>[
            for (final i in (j['issues'] as List? ?? []).take(5))
              if (i is Map)
                ReviewIssue(
                  '${i['file'] ?? ''}',
                  '${i['problem'] ?? ''}',
                  '${i['fix'] ?? ''}',
                ),
          ];
          final approved = v != 'changes' || issues.isEmpty;
          return ReviewVerdict(
            approved: approved,
            summary: (j['summary'] as String?) ?? '',
            issues: issues,
          );
        }
      } catch (_) {}
    }
    return ReviewVerdict(approved: true, summary: raw.trim().split('\n').first);
  }
}

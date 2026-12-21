import 'dart:convert';

import '../test_first.dart';
import '../verify/sandbox.dart';
import '../verify/test_report.dart';
import 'leader.dart';

/// One attempt by the skeptic to break the change: a test that should pass
/// if the change is right.
class Attack {
  const Attack({required this.title, required this.testPath, required this.testCode});
  final String title;
  final String testPath;
  final String testCode;
}

enum AttackOutcome {
  /// The test FAILS on the changed code: a reproducible defect.
  confirmed,

  /// The test passes: the change survived this attack.
  refuted,

  /// The test did not compile or did not run: no evidence either way.
  invalid,
}

class AttackResult {
  const AttackResult(this.attack, this.outcome, this.report);
  final Attack attack;
  final AttackOutcome outcome;
  final TestReport report;
}

class SkepticReport {
  const SkepticReport(this.results);
  final List<AttackResult> results;

  List<AttackResult> get confirmed =>
      [for (final r in results) if (r.outcome == AttackOutcome.confirmed) r];
  int get refuted => results.where((r) => r.outcome == AttackOutcome.refuted).length;
  int get invalid => results.where((r) => r.outcome == AttackOutcome.invalid).length;

  /// The change held up (or the skeptic found nothing runnable).
  bool get clean => confirmed.isEmpty;

  String summary() => results.isEmpty
      ? 'The skeptic found nothing to try.'
      : '${confirmed.length} defect(s) reproduced, $refuted attack(s) failed to break the change'
          '${invalid > 0 ? ', $invalid dropped (test did not run)' : ''}.';

  /// Message for the worker: only attacks backed by a failing test.
  String feedbackForWorker() {
    final b = StringBuffer('SKEPTIC: these edge cases FAIL on your change (each has a failing test that was actually run).\n');
    for (final c in confirmed) {
      b.writeln('\n### ${c.attack.title}');
      b.writeln('Failing: ${c.report.failedNames.isEmpty ? c.report.summary() : c.report.failedNames.take(3).join('; ')}');
      b.writeln('Test `${c.attack.testPath}`:\n```\n${c.attack.testCode.trim()}\n```');
    }
    b.write('\nFix the code (do not weaken the tests), commit the tests as regression tests, then summarise briefly.');
    return b.toString();
  }
}

/// Parses the skeptic model's JSON. Only well-formed attacks with a safe
/// test path inside a test directory survive.
List<Attack> parseAttacks(String raw, {int max = 3}) {
  final start = raw.indexOf('{');
  final end = raw.lastIndexOf('}');
  if (start < 0 || end <= start) return const [];
  try {
    final j = jsonDecode(raw.substring(start, end + 1));
    if (j is! Map) return const [];
    final out = <Attack>[];
    for (final a in (j['attacks'] as List? ?? const [])) {
      if (a is! Map) continue;
      final path = '${a['test_path'] ?? ''}'.trim().replaceAll('\\', '/');
      final code = '${a['test_code'] ?? ''}';
      if (code.trim().isEmpty || code.length > 8000) continue;
      if (path.contains('..') || path.startsWith('/') || !isSafeSelector(path) || !isTestPath(path)) continue;
      out.add(Attack(
        title: '${a['title'] ?? 'edge case'}'.trim(),
        testPath: path,
        testCode: code,
      ));
      if (out.length >= max) break;
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// The self-doubt step: another model tries to break the finished change
/// with concrete tests, the sandbox runs them, and only attacks that fail
/// on the real code count. Opinions without a failing test are dropped, so
/// the lead decides on evidence.
class Skeptic {
  Skeptic(this.model, this.runner);
  final Leader model;
  final WorkflowRunner runner;

  Future<SkepticReport> challenge({
    required String languageName,
    required String request,
    required String workerSummary,
    required String diff,
    required String branch,
    required String testFramework,
    required String testDir,
  }) async {
    final system = '''
You are a hostile QA engineer. A worker finished a change; your job is to BREAK it.
Find edge cases the worker forgot (empty/null input, boundaries, error paths, concurrency, wrong state transitions, back-compat) and write real $testFramework tests for the 1 to 3 most likely failures.
Each test must be self-contained, compile against the existing code only (use names visible in the diff), and PASS if the change is correct and FAIL if your suspicion is right.
Answer ONLY with JSON, no prose, no code fences:
{"attacks":[{"title":"short in $languageName","test_path":"$testDir/skeptic_<n>_test.<ext>","test_code":"full file content"}]}
If the change looks solid, return {"attacks":[]}.''';
    final user = 'User request:\n$request\n\nWorker summary:\n$workerSummary\n\nDiff:\n$diff';
    final reply = await model.ask(system, user);
    final attacks = parseAttacks(reply.text);
    final results = await Future.wait([
      for (final a in attacks) _run(a, branch),
    ]);
    return SkepticReport(results);
  }

  Future<AttackResult> _run(Attack a, String branch) async {
    try {
      final o = await runner.run(
        SandboxWorkflow.fileName,
        branch,
        SandboxWorkflow.inputs(
          mode: SandboxMode.attack,
          selector: a.testPath,
          payload: jsonEncode({'path': a.testPath, 'content': a.testCode}),
        ),
        nameContains: SandboxWorkflow.runName,
      );
      if (o.conclusion == 'timed_out' || o.log.isEmpty) {
        return AttackResult(a, AttackOutcome.invalid, const TestReport(ran: false, passed: 0, failed: 0));
      }
      final r = parseTestOutput(o.log, exitCode: exitCodeOf(o.log));
      final outcome = r.loadError || !r.ran
          ? AttackOutcome.invalid
          : r.failed > 0
              ? AttackOutcome.confirmed
              : AttackOutcome.refuted;
      return AttackResult(a, outcome, r);
    } catch (_) {
      return AttackResult(a, AttackOutcome.invalid, const TestReport(ran: false, passed: 0, failed: 0));
    }
  }
}

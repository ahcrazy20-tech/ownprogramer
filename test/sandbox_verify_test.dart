import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/screenshots.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';
import 'package:repopilot/domain/verify/repro_evidence.dart';
import 'package:repopilot/domain/verify/sandbox.dart';
import 'package:repopilot/domain/verify/test_report.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show MemNotes, call, repo, yes;

class FakeRunner implements WorkflowRunner {
  FakeRunner(this.logs);
  final List<String> logs;
  final List<Map<String, dynamic>> inputsSeen = [];
  final List<String> refs = [];
  int i = 0;
  @override
  Future<WorkflowOutcome> run(
    String workflowFile,
    String ref,
    Map<String, dynamic> inputs, {
    required String nameContains,
    Duration timeout = const Duration(minutes: 12),
  }) async {
    inputsSeen.add(inputs);
    refs.add(ref);
    final log = logs[i < logs.length ? i++ : logs.length - 1];
    return WorkflowOutcome(conclusion: 'success', url: 'u', log: log);
  }
}

ToolExecutor exec(FakeRunner? runner, {bool workflowPresent = true, String? screenshotYaml}) {
  final a = FakeAdapter((o) {
    final p = o.path;
    String? content;
    if (p.contains('repopilot-sandbox.yml') && workflowPresent) content = 'name: x';
    if (p.contains('repopilot-screenshots.yml')) content = screenshotYaml;
    if (p.contains('test/bug_test.dart')) content = 'void main(){}';
    if (o.method == 'GET' && p.contains('/contents/') && content != null) {
      return jsonBody({'content': base64.encode(utf8.encode(content)), 'sha': 's', 'size': content.length});
    }
    if (o.method == 'GET' && p.contains('/contents/')) {
      return jsonBody({'message': 'Not Found'}, status: 404);
    }
    return jsonBody({'message': 'unexpected ${o.method} $p'}, status: 500);
  });
  return ToolExecutor(
    github: GitHubService(dioWith(a)),
    repo: repo,
    state: SessionState()..workingBranch = 'ai/task',
    notes: MemNotes(),
    pollInterval: Duration.zero,
    sandbox: runner,
  );
}

void main() {
  group('parseTestOutput', () {
    test('flutter failures and counts', () {
      final r = parseTestOutput('''
2026-12-21T10:00:00.1Z 00:01 +3: loading test/a_test.dart
00:02 +3 -1: Counter increments [E]
00:03 +5 -1: Some tests failed.
''');
      expect(r.ran, isTrue);
      expect(r.passed, 5);
      expect(r.failed, 1);
      expect(r.failedNames, ['Counter increments']);
      expect(r.red, isTrue);
    });

    test('flutter all passed', () {
      final r = parseTestOutput('00:02 +7: All tests passed!');
      expect(r.allPassed, isTrue);
      expect(r.summary(), '7 passed, 0 failed');
    });

    test('pytest, jest and go', () {
      final py = parseTestOutput('FAILED tests/test_a.py::test_x - assert\n=== 1 failed, 4 passed in 0.5s ===');
      expect((py.failed, py.passed), (1, 4));
      expect(py.failedNames, ['tests/test_a.py::test_x']);
      final js = parseTestOutput('Tests:       2 failed, 3 passed, 5 total');
      expect((js.failed, js.passed), (2, 3));
      final go = parseTestOutput('--- FAIL: TestFoo (0.00s)\nFAIL\tpkg');
      expect(go.failed, 1);
      expect(go.failedNames, ['TestFoo']);
    });

    test('gradle with counters, or a clean exit code', () {
      final bad = parseTestOutput('com.x.FooTest > bar FAILED\n3 tests completed, 1 failed');
      expect((bad.passed, bad.failed), (2, 1));
      expect(bad.failedNames, ['com.x.FooTest > bar']);
      final ok = parseTestOutput('BUILD SUCCESSFUL in 20s', exitCode: 0);
      expect(ok.allPassed, isTrue);
    });

    test('a compile error is a load error, not a pass', () {
      final r = parseTestOutput('Failed to load "test/a_test.dart": Compilation failed');
      expect(r.loadError, isTrue);
      expect(r.red, isTrue);
      expect(r.allPassed, isFalse);
    });
  });

  group('ReproEvidence', () {
    const red = TestReport(ran: true, passed: 0, failed: 1, failedNames: ['x']);
    const green = TestReport(ran: true, passed: 3, failed: 0);
    const broken = TestReport(ran: false, passed: 0, failed: 0, loadError: true);

    test('verdicts', () {
      expect(const ReproEvidence(testPath: 't', before: red, after: green).verdict, ReproVerdict.proven);
      expect(const ReproEvidence(testPath: 't', before: green, after: green).verdict, ReproVerdict.notReproduced);
      expect(const ReproEvidence(testPath: 't', before: red, after: red).verdict, ReproVerdict.stillFailing);
      expect(const ReproEvidence(testPath: 't', before: broken, after: green).verdict, ReproVerdict.inconclusive);
    });

    test('advice and PR line say what happened', () {
      const e = ReproEvidence(testPath: 'test/a_test.dart', before: green, after: green);
      expect(e.advice(), contains('NOT REPRODUCED'));
      expect(e.prLine(), contains('does not prove'));
    });
  });

  group('sandbox helpers', () {
    test('log sections, exit code, timestamps', () {
      const log = '2026-12-21T10:00:00.1Z REPOPILOT_BEGIN:after\n'
          '2026-12-21T10:00:01.1Z error • x • lib/a.dart:1:1 • e\n'
          '2026-12-21T10:00:02.1Z REPOPILOT_END:after\nREPOPILOT_EXIT=2';
      expect(logSection(log, 'after'), 'error • x • lib/a.dart:1:1 • e');
      expect(logSection(log, 'missing'), isNull);
      expect(exitCodeOf(log), 2);
    });

    test('new diagnostics ignore line shifts and pre-existing ones', () {
      const before = 'info • Unused import • lib/a.dart:3:8 • unused_import\n'
          'error • Undefined name • lib/b.dart:10:1 • undefined_identifier';
      const after = 'info • Unused import • lib/a.dart:5:8 • unused_import\n'
          'error • Undefined name • lib/b.dart:10:1 • undefined_identifier\n'
          'error • The method foo isn\'t defined • lib/c.dart:7:3 • undefined_method';
      expect(newDiagnostics(before, after), hasLength(1));
      expect(newDiagnostics(before, after).single, contains('lib/c.dart'));
    });

    test('selectors reject shell characters', () {
      expect(isSafeSelector('test/a_test.dart'), isTrue);
      expect(isSafeSelector('a; rm -rf /'), isFalse);
      expect(isSafeSelector(r'$(x)'), isFalse);
    });

    test('every stack template is a complete workflow', () {
      for (final k in ['flutter', 'gradle', 'node', 'python']) {
        final y = SandboxWorkflow.yamlFor(k);
        expect(y, contains('workflow_dispatch'));
        expect(y, contains('contents: read'));
        expect(y, isNot(contains(r'${{ secrets')));
        expect(y, isNot(contains('@@')));
        expect(y, contains('REPOPILOT_BEGIN:after'));
      }
      expect(SandboxWorkflow.kindFor(['pubspec.yaml']), 'flutter');
      expect(SandboxWorkflow.kindFor(['build.gradle.kts']), 'gradle');
      expect(SandboxWorkflow.kindFor(['README.md']), isNull);
    });

    test('inputs base64 the payload', () {
      final i = SandboxWorkflow.inputs(mode: SandboxMode.script, payload: 'echo hi');
      expect(utf8.decode(base64.decode(i['payload'] as String)), 'echo hi');
      expect(i['mode'], 'script');
    });
  });

  group('tools', () {
    test('run_sandbox needs the workflow on the branch', () async {
      final ex = exec(FakeRunner(['x']), workflowPresent: false);
      final r = await ex.execute(call(ToolNames.runSandbox, {'mode': 'analyze'}), yes);
      expect(r.isError, isTrue);
      expect(r.content, contains('add_sandbox_workflow'));
    });

    test('run_sandbox test reports parsed counts and rejects unsafe selectors', () async {
      final runner = FakeRunner(['00:01 +2: All tests passed!\nREPOPILOT_EXIT=0']);
      final ex = exec(runner);
      final ok = await ex.execute(
        call(ToolNames.runSandbox, {'mode': 'test', 'selector': 'test/a_test.dart'}),
        yes,
      );
      expect(ok.isError, isFalse);
      expect(ok.content, contains('2 passed, 0 failed'));
      final bad = await ex.execute(
        call(ToolNames.runSandbox, {'mode': 'test', 'selector': 'a; curl x'}),
        yes,
      );
      expect(bad.isError, isTrue);
      expect(runner.inputsSeen, hasLength(1));
    });

    test('simulate_edit returns only the new errors', () async {
      final runner = FakeRunner([
        'REPOPILOT_BEGIN:baseline\ninfo • old • lib/a.dart:1:1 • x\nREPOPILOT_END:baseline\n'
            'REPOPILOT_EDITS_APPLIED\nREPOPILOT_BEGIN:after\ninfo • old • lib/a.dart:1:1 • x\n'
            'error • The method bar isn\'t defined • lib/b.dart:9:3 • undefined_method\nREPOPILOT_END:after',
      ]);
      final ex = exec(runner);
      final r = await ex.execute(
        call(ToolNames.simulateEdit, {
          'edits': [
            {'path': 'lib/a.dart', 'old_text': 'foo', 'new_text': 'bar'},
          ],
        }),
        yes,
      );
      expect(r.content, contains('1 NEW diagnostics'));
      expect(r.content, contains('lib/b.dart'));
      expect(r.content, isNot(contains('old')));
      final payload = utf8.decode(base64.decode(runner.inputsSeen.single['payload'] as String));
      expect(jsonDecode(payload), isA<List>());
    });

    test('simulate_edit says so when nothing breaks and when the edit does not apply', () async {
      final clean = exec(FakeRunner([
        'REPOPILOT_BEGIN:baseline\nREPOPILOT_END:baseline\nREPOPILOT_BEGIN:after\nREPOPILOT_END:after',
      ]));
      final edit = {
        'edits': [
          {'path': 'lib/a.dart', 'old_text': 'a', 'new_text': 'b'},
        ],
      };
      expect((await clean.execute(call(ToolNames.simulateEdit, edit), yes)).content, contains('NO new errors'));
      final fail = exec(FakeRunner(['REPOPILOT_EDIT_FAILED lib/a.dart: old_text occurs 0 times']));
      final r = await fail.execute(call(ToolNames.simulateEdit, edit), yes);
      expect(r.isError, isTrue);
      expect(r.content, contains('could not be applied'));
    });

    test('verify_fix proves a test that fails on the old code and passes on the fix', () async {
      final runner = FakeRunner([
        '00:01 +0 -1: bug [E]\n00:02 +0 -1: Some tests failed.\nREPOPILOT_EXIT=1',
        '00:01 +1: All tests passed!\nREPOPILOT_EXIT=0',
      ]);
      final ex = exec(runner);
      final r = await ex.execute(call(ToolNames.verifyFix, {'test_path': 'test/bug_test.dart'}), yes);
      expect(r.isError, isFalse, reason: r.content);
      expect(r.content, contains('VERIFIED'));
      expect(ex.state.repro?.proven, isTrue);
      // The "before" run checks out main and overlays the test from the branch.
      final before = runner.inputsSeen.firstWhere((m) => m['code_ref'] == 'main');
      expect(before['overlay_ref'], 'ai/task');
      expect(before['overlay_paths'], 'test/bug_test.dart');
    });

    test('verify_fix flags a test that already passes before the fix', () async {
      final runner = FakeRunner(['00:01 +1: All tests passed!\nREPOPILOT_EXIT=0']);
      final ex = exec(runner);
      final r = await ex.execute(call(ToolNames.verifyFix, {'test_path': 'test/bug_test.dart'}), yes);
      expect(r.isError, isTrue);
      expect(r.content, contains('NOT REPRODUCED'));
    });

    test('verify_fix refuses a test that is not on the branch', () async {
      final ex = exec(FakeRunner(['x']));
      final r = await ex.execute(call(ToolNames.verifyFix, {'test_path': 'test/missing_test.dart'}), yes);
      expect(r.isError, isTrue);
      expect(r.content, contains('not on branch'));
    });

    test('probe_app_crash digests the crash from the emulator log', () async {
      final runner = FakeRunner([
        'REPOPILOT_BEGIN:crash\nFATAL EXCEPTION: main\njava.lang.NullPointerException: x\n'
            '  at com.app.Foo.bar(Foo.kt:12)\nREPOPILOT_END:crash',
      ]);
      final ex = exec(runner, screenshotYaml: '# ${ScreenshotWorkflow.crawlMarker}');
      final r = await ex.execute(call(ToolNames.probeAppCrash, {}), yes);
      expect(r.content, contains('CRASHED'));
      expect(r.content, contains('NullPointerException'));
    });

    test('probe_app_crash reports a clean run and asks for the new workflow when old', () async {
      final clean = exec(
        FakeRunner(['REPOPILOT_BEGIN:crash\nREPOPILOT_NO_CRASH\nREPOPILOT_END:crash']),
        screenshotYaml: '# ${ScreenshotWorkflow.crawlMarker}',
      );
      expect((await clean.execute(call(ToolNames.probeAppCrash, {}), yes)).content, contains('No crash'));
      final old = exec(FakeRunner(['x']), screenshotYaml: 'name: old');
      final r = await old.execute(call(ToolNames.probeAppCrash, {}), yes);
      expect(r.isError, isTrue);
      expect(r.content, contains('add_screenshot_workflow'));
    });

    test('the emulator template crawls and prints the crash section', () {
      final y = ScreenshotWorkflow.yamlFor('flutter');
      expect(y, contains(ScreenshotWorkflow.crawlMarker));
      expect(y, contains('REPOPILOT_BEGIN:crash'));
      expect(y, contains('monkey'));
    });
  });
}

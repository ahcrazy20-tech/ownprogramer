import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/agent/context_builder.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/test_first.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show MemNotes, Scenario, call, yes;

void main() {
  test('detects bug-fix requests in English and Arabic', () {
    expect(isBugFixRequest('Fix the crash when I open settings'), isTrue);
    expect(isBugFixRequest('الزرار ده مش شغال اصلحه'), isTrue);
    expect(isBugFixRequest('add a dark mode switch'), isFalse);
    expect(isBugFixRequest('ضيف شاشة جديدة'), isFalse);
  });

  test('recognises test files across stacks', () {
    for (final p in [
      'test/foo_test.dart',
      'src/__tests__/a.ts',
      'src/a.spec.ts',
      'app/src/test/java/A.kt',
      'tests/test_x.py',
      'FooTests.swift',
    ]) {
      expect(isTestPath(p), isTrue, reason: p);
    }
    for (final p in ['lib/main.dart', 'src/latest.ts', 'docs/contest.md']) {
      expect(isTestPath(p), isFalse, reason: p);
    }
    expect(treeHasTests('lib/a.dart\ntest/a_test.dart'), isTrue);
    expect(treeHasTests('lib/a.dart'), isFalse);
  });

  test(
    'open_pull_request is refused once for a bug fix without a test',
    () async {
      final s = Scenario(runConclusion: 'success');
      final st = SessionState()
        ..workingBranch = 'ai/task'
        ..requireTest = true
        ..committedPaths.add('lib/a.dart');
      final ex = ToolExecutor(
        github: GitHubService(
          dioWith(
            FakeAdapter(
              (o) => o.path.contains('/compare/')
                  ? jsonBody({'ahead_by': 1})
                  : s.handle(o),
            ),
          ),
        ),
        repo: const RepoRef('me', 'app', 'main'),
        state: st,
        notes: MemNotes(),
        pollInterval: Duration.zero,
      );
      final first = await ex.execute(
        call(ToolNames.openPullRequest, {'title': 't', 'body': 'b'}),
        yes,
      );
      expect(first.isError, isTrue);
      expect(first.content, contains('reproduces the bug'));
      // The second call passes the test gate (and reaches later checks).
      final second = await ex.execute(
        call(ToolNames.openPullRequest, {'title': 't', 'body': 'b'}),
        yes,
      );
      expect(second.content, isNot(contains('reproduces the bug')));
    },
  );

  test('system prompt carries the bug-fix rule only when asked', () {
    String prompt(bool b) => ContextBuilder.systemPrompt(
      repo: const RepoRef('me', 'app', 'main'),
      tree: 't',
      notes: '',
      languageName: 'English',
      bugFixTest: b,
    );
    expect(prompt(true), contains('BUG FIX = TEST FIRST'));
    expect(prompt(false), isNot(contains('BUG FIX = TEST FIRST')));
    expect(prompt(false), contains('find_references'));
  });
}

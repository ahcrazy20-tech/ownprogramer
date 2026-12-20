import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/core/line_diff.dart';
import 'package:repopilot/core/log_errors.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/report.dart';
import 'package:repopilot/domain/tools/edit_guards.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show MemNotes, Scenario, call, makeExecutor, repo, yes;

/// Scenario with files on the working branch and a canned code search.
class FileScenario extends Scenario {
  FileScenario(this.files, {this.searchItems = const []});
  final Map<String, String> files;
  final List<Map<String, String>> searchItems;

  @override
  ResponseBody handle(dynamic o) {
    final p = o.path as String;
    if ((o.method as String) == 'GET' && p.contains('/contents/')) {
      final path = p.split('/contents/').last;
      final text = files[Uri.decodeComponent(path)];
      if (text == null) return jsonBody({'message': 'Not Found'}, status: 404);
      return jsonBody({
        'sha': 's',
        'size': text.length,
        'content': base64.encode(utf8.encode(text)),
      });
    }
    if (p.endsWith('/search/code')) {
      return jsonBody({
        'items': [
          for (final i in searchItems)
            {
              'path': i['path'],
              'text_matches': [
                {'fragment': i['snippet']},
              ],
            },
        ],
      });
    }
    return super.handle(o);
  }
}

String lines(int n, [String prefix = 'line']) =>
    List.generate(n, (i) => '$prefix $i').join('\n');

Future<(ToolExecutor, SessionState)> ready(FileScenario s) async {
  final st = SessionState()..workingBranch = 'ai/task';
  return (makeExecutor(s, st), st);
}

void main() {
  phase1Tests();
  phase1bTests();
  phase1cTests();
  phase3Tests();
  group('applyEdits', () {
    test('applies in order and keeps the rest', () {
      final out = applyEdits('a\nb\nc', [
        {'old_text': 'b', 'new_text': 'B'},
        {'old_text': 'c', 'new_text': 'C'},
      ]);
      expect(out, 'a\nB\nC');
    });
    test('missing and ambiguous matches fail', () {
      expect(
        () => applyEdits('a a', [
          {'old_text': 'a', 'new_text': 'b'},
        ]),
        throwsA(isA<EditFailure>()),
      );
      expect(
        () => applyEdits('a', [
          {'old_text': 'zzz', 'new_text': 'b'},
        ]),
        throwsA(isA<EditFailure>()),
      );
    });
  });

  test('intentAllowsLargeChange', () {
    expect(intentAllowsLargeChange('اعمل تطبيق كامل للمصاريف'), isTrue);
    expect(intentAllowsLargeChange('Rewrite the parser'), isTrue);
    expect(intentAllowsLargeChange('make font size slider'), isFalse);
  });

  test('declared symbols and removed symbols', () {
    const oldCode = '''
class Foo {
    fun loadVerses(a: Int) {
        val localThing = 1
    }
    private fun hidden() {}
    val currentPage = MutableStateFlow(0)
}
''';
    const newCode = '''
class Foo {
    private fun hidden() {}
}
''';
    final removed = removedSymbols(oldCode, newCode);
    expect(removed, containsAll(['loadVerses', 'currentPage']));
    expect(removed, isNot(contains('hidden')));
    expect(removed, isNot(contains('localThing')));
  });

  test('DiffFacts flags truncation, big deletions and removed decls', () {
    const diff = '''
FILES CHANGED (2):
FILE: A.kt (modified +10 -300)
FILE: B.kt (modified +1 -1)

### A.kt (modified +10 -300)
-    fun loadVerses() {}
+    fun other() {}
[patch truncated]
[diff truncated]
''';
    final f = DiffFacts.analyze(diff);
    expect(f.isTruncated, isTrue);
    expect(f.blockers, isNotEmpty);
    expect(f.removedDecls['A.kt'], contains('loadVerses'));
    expect(f.render(), contains('B.kt'));
    final big = DiffFacts.analyze(diff, allowLarge: true);
    expect(big.blockers, isEmpty);
  });

  test('analyzeJobs says compile never ran', () {
    final text = analyzeJobs([
      const JobInfo(1, 'build', 'failure', [
        JobStep('Set up', 'success'),
        JobStep('Restore signing key', 'failure'),
        JobStep('Build release APK', 'skipped'),
        JobStep('Run tests', 'skipped'),
      ]),
    ]);
    expect(text, contains('NEVER RAN'));
    expect(text, contains('Restore signing key'));
  });

  group('executor', () {
    test('edit_file patches one snippet', () async {
      final s = FileScenario({'a.kt': lines(100)});
      final (ex, _) = await ready(s);
      final r = await ex.execute(
        call(ToolNames.editFile, {
          'path': 'a.kt',
          'edits': [
            {'old_text': 'line 5\n', 'new_text': 'line five\n'},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(r.isError, isFalse, reason: r.content);
      expect(s.commits, hasLength(1));
    });

    test('edit_file with unknown text is an error', () async {
      final s = FileScenario({'a.kt': lines(10)});
      final (ex, _) = await ready(s);
      final r = await ex.execute(
        call(ToolNames.editFile, {
          'path': 'a.kt',
          'edits': [
            {'old_text': 'nope', 'new_text': 'x'},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(r.isError, isTrue);
      expect(s.commits, isEmpty);
    });

    test('full rewrite of a big existing file is rejected, new files ok', () async {
      final s = FileScenario({'a.kt': lines(100)});
      final (ex, _) = await ready(s);
      final bad = await ex.execute(
        call(ToolNames.createOrUpdateFiles, {
          'files': [
            {'path': 'a.kt', 'content': 'tiny'},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(bad.isError, isTrue);
      expect(bad.content, contains('edit_file'));
      final ok = await ex.execute(
        call(ToolNames.createOrUpdateFiles, {
          'files': [
            {'path': 'new.kt', 'content': lines(500)},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(ok.isError, isFalse, reason: ok.content);
    });

    test('rewrite is allowed when the task is big', () async {
      final s = FileScenario({'a.kt': lines(100)});
      final st = SessionState()
        ..workingBranch = 'ai/task'
        ..allowLargeChange = true;
      final ex = makeExecutor(s, st);
      final r = await ex.execute(
        call(ToolNames.createOrUpdateFiles, {
          'files': [
            {'path': 'a.kt', 'content': lines(100, 'new')},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(r.isError, isFalse, reason: r.content);
    });

    test('big deletion is rejected for small tasks', () async {
      final s = FileScenario({'a.kt': lines(100)});
      final (ex, _) = await ready(s);
      final start = lines(100).split('\n').take(50).join('\n');
      final r = await ex.execute(
        call(ToolNames.editFile, {
          'path': 'a.kt',
          'edits': [
            {
              'old_text': lines(100).split('\n').skip(10).take(60).join('\n'),
              'new_text': 'x',
            },
          ],
          'commit_message': start.isEmpty ? '' : 'm',
        }),
        yes,
      );
      expect(r.isError, isTrue);
      expect(r.content, contains('Rejected'));
    });

    test('removed declaration still used elsewhere is blocked', () async {
      const code = '''
class Foo {
    fun loadVerses() {
        println(1)
    }
    fun keep() {}
}
''';
      final s = FileScenario(
        {'Foo.kt': code},
        searchItems: [
          {'path': 'Screen.kt', 'snippet': 'foo.loadVerses()'},
        ],
      );
      final (ex, _) = await ready(s);
      final r = await ex.execute(
        call(ToolNames.editFile, {
          'path': 'Foo.kt',
          'edits': [
            {
              'old_text': '    fun loadVerses() {\n        println(1)\n    }\n',
              'new_text': '',
            },
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(r.isError, isTrue);
      expect(r.content, contains('loadVerses'));
      expect(r.content, contains('Screen.kt'));
      expect(s.commits, isEmpty);
    });

    test('removed declaration with no users is allowed', () async {
      const code = 'class Foo {\n    fun loadVerses() {\n    }\n    fun keep() {}\n}\n';
      final s = FileScenario({'Foo.kt': code});
      final (ex, _) = await ready(s);
      final r = await ex.execute(
        call(ToolNames.editFile, {
          'path': 'Foo.kt',
          'edits': [
            {'old_text': '    fun loadVerses() {\n    }\n', 'new_text': ''},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(r.isError, isFalse, reason: r.content);
    });
  });

  group('verification gaps', () {
    test('undeclared new identifier is found, declared ones are not', () {
      const old = 'Text(text, fontSize = 12)\n';
      final bad = undeclaredNewIdentifiers(
        old,
        'Text(text, fontSize = mushafFontSize)\n',
      );
      expect(bad, ['mushafFontSize']);
      final ok = undeclaredNewIdentifiers(
        old,
        'val mushafFontSize = 20\nText(text, fontSize = mushafFontSize)\n',
      );
      expect(ok, isEmpty);
      final other = undeclaredNewIdentifiers(
        old,
        'Text(text, fontSize = mushafFontSize)\n',
        elsewhere: ['val mushafFontSize = MutableStateFlow(20)'],
      );
      expect(other, isEmpty);
      // names inside strings and member accesses are ignored
      expect(
        undeclaredNewIdentifiers(old, 'x = "someFontSize" + a.otherSize\n'),
        isEmpty,
      );
    });

    test('edit that uses an undefined name is rejected', () async {
      final s = FileScenario({'Screen.kt': 'Text(t, fontSize = 12)\n'});
      final (ex, _) = await ready(s);
      final r = await ex.execute(
        call(ToolNames.editFile, {
          'path': 'Screen.kt',
          'edits': [
            {'old_text': 'fontSize = 12', 'new_text': 'fontSize = mushafFontSize'},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(r.isError, isTrue);
      expect(r.content, contains('mushafFontSize'));
      expect(s.commits, isEmpty);
    });

    test('open_pull_request is refused while an edit failed', () async {
      final s = FileScenario({'a.kt': lines(10)});
      final (ex, st) = await ready(s);
      await ex.execute(
        call(ToolNames.editFile, {
          'path': 'a.kt',
          'edits': [
            {'old_text': 'missing text', 'new_text': 'x'},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(st.failedEdits, contains('a.kt'));
      final r = await ex.execute(
        call(ToolNames.openPullRequest, {'title': 't', 'body': 'b'}),
        yes,
      );
      expect(r.isError, isTrue);
      expect(r.content, contains('FAILED'));
    });

    test('jobsNeverBuilt', () {
      expect(
        jobsNeverBuilt([
          const JobInfo(1, 'build', 'failure', [
            JobStep('Restore key', 'failure'),
            JobStep('Build APK', 'skipped'),
          ]),
        ]),
        isTrue,
      );
      expect(
        jobsNeverBuilt([
          const JobInfo(1, 'build', 'failure', [
            JobStep('Set up', 'success'),
            JobStep('Build APK', 'failure'),
          ]),
        ]),
        isFalse,
      );
    });
  });
}

void phase1Tests() {
  group('phase 1 hardening', () {
    test('indentation-tolerant edit applies and re-indents', () {
      const file = 'class A {\n    fun go() {\n        run(1)\n    }\n}\n';
      final out = applyEdits(file, [
        {'old_text': 'fun go() {\n  run(1)\n}', 'new_text': 'fun go() {\n  run(2)\n}'},
      ]);
      expect(out, contains('      run(2)'));
      expect(out, contains('    fun go() {'));
    });

    test('missing text error shows the closest lines', () {
      const file = 'a\nval fontSize = 12\nb\n';
      try {
        applyEdits(file, [
          {'old_text': 'val fontSize = 99', 'new_text': 'x'},
        ]);
        fail('should throw');
      } on EditFailure catch (e) {
        expect(e.message, contains('val fontSize = 12'));
      }
    });

    test('syntaxProblem finds unbalanced brackets and bad JSON', () {
      expect(syntaxProblem('a.kt', 'fun a() {\n}\n', 'fun a() {\n'), isNotNull);
      expect(syntaxProblem('a.kt', 'fun a() {\n}\n', 'fun b() {\n}\n'), isNull);
      expect(syntaxProblem('a.json', '{}', '{'), isNotNull);
      expect(syntaxProblem('a.json', '{}', '{"a":1}'), isNull);
    });

    test('unbalanced edit is rejected before commit', () async {
      final s = FileScenario({'A.kt': 'class A {\n    fun go() {\n    }\n}\n'});
      final (ex, _) = await ready(s);
      final r = await ex.execute(
        call(ToolNames.editFile, {
          'path': 'A.kt',
          'edits': [
            {'old_text': '    fun go() {\n    }\n', 'new_text': '    fun go() {\n'},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(r.isError, isTrue);
      expect(r.content, contains('brackets'));
    });

    test('TurnReport lists facts and flags unverified builds', () {
      final text = TurnReport.build(
        arabic: false,
        prNumber: 3,
        diffText: 'FILES CHANGED (1):\nFILE: a.kt (modified +4 -2)\n',
        verification: '',
        failedEdits: const {'b.kt': 'x'},
        leaderApproved: true,
        debugApproved: null,
        baselineBroken: 'fails at "build / Restore key"',
      );
      expect(text, contains('PR #3'));
      expect(text, contains('+4 / -2'));
      expect(text, contains('NOT verified'));
      expect(text, contains('b.kt'));
      expect(text, contains('already fails CI'));
    });
  });
}

void phase1bTests() {
  group('ci errors and dependency guards', () {
    test('extractFirstErrors finds the real compile error', () {
      const log = '''
2026-12-13T10:00:00.0000000Z > Task :app:compileDebugKotlin FAILED
2026-12-13T10:00:01.0000000Z e: file:///a/Screen.kt:12:5 Unresolved reference 'mushafFontSize'
2026-12-13T10:00:01.0000000Z e: file:///a/Screen.kt:12:5 Unresolved reference 'mushafFontSize'
2026-12-13T10:00:02.0000000Z * What went wrong:
2026-12-13T10:00:02.0000000Z Execution failed for task ':app:compileDebugKotlin'.
2026-12-13T10:00:03.0000000Z ##[error]Process completed with exit code 1.
''';
      final e = extractFirstErrors(log);
      expect(e.first, contains('Unresolved reference'));
      expect(e.length, lessThanOrEqualTo(3));
      expect(e.any((x) => x.contains('exit code')), isFalse);
    });

    test('buildStage orders setup before compile', () {
      expect(buildStage(["Plugin [id: 'x'] was not found"]), 1);
      expect(buildStage(["e: Unresolved reference 'a'"]), 2);
      expect(buildStage(['Test failed']), 3);
    });

    test('extractDeps reads maven, plugin and pub versions', () {
      final d = extractDeps(
        'app/build.gradle.kts',
        'implementation("com.x:lib:1.2.3")\nid("com.google.devtools.ksp") version "2.2.10-1.0.31"',
      );
      expect(d.map((e) => e.toString()), contains('com.x:lib:1.2.3'));
      expect(d.map((e) => e.toString()), contains('com.google.devtools.ksp:2.2.10-1.0.31'));
      expect(
        extractDeps('pubspec.yaml', '  dio: ^5.4.0\n').single.toString(),
        'dio:5.4.0',
      );
    });

    test('unjustified version change is rejected, justified one is not', () {
      final diff = lineDiff(
        'plugins {\n    id("com.google.devtools.ksp") version "2.2.10-1.0.18"\n}\n',
        'plugins {\n    id("com.google.devtools.ksp") version "2.2.10-1.0.31"\n}\n',
      );
      expect(
        dependencyChangeProblem(
          path: 'settings.gradle.kts',
          diff: diff,
          ciErrors: "Unresolved reference 'mushafFontSize'",
          plan: '',
          userAsked: false,
        ),
        isNotNull,
      );
      expect(
        dependencyChangeProblem(
          path: 'settings.gradle.kts',
          diff: diff,
          ciErrors: 'Plugin com.google.devtools.ksp failed',
          plan: '',
          userAsked: false,
        ),
        isNull,
      );
      expect(
        dependencyChangeProblem(
          path: 'lib/a.kt',
          diff: diff,
          ciErrors: '',
          plan: '',
          userAsked: false,
        ),
        isNull,
      );
    });

    test('edit with a version that does not exist is blocked', () async {
      final s = FileScenario({
        'settings.gradle.kts': 'plugins {\n    id("com.google.devtools.ksp") version "2.2.10-1.0.18"\n}\n',
      });
      final st = SessionState()
        ..workingBranch = 'ai/task'
        ..allowDependencyChange = true;
      final ex = ToolExecutor(
        github: makeExecutor(s, st).github,
        repo: repo,
        state: st,
        notes: MemNotes(),
        pollInterval: Duration.zero,
        versionExists: (d) async => false,
      );
      final r = await ex.execute(
        call(ToolNames.editFile, {
          'path': 'settings.gradle.kts',
          'edits': [
            {'old_text': '1.0.18', 'new_text': '1.0.31'},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(r.isError, isTrue);
      expect(r.content, contains('does not exist'));
    });

    test('report lists edits that ended up undone', () {
      final text = TurnReport.build(
        arabic: false,
        prNumber: 1,
        diffText: 'FILE: a.kt (modified +1 -1)\n',
        verification: 'ok',
        failedEdits: const {},
        leaderApproved: true,
        debugApproved: null,
        committedPaths: {'a.kt', 'settings.gradle.kts'},
      );
      expect(text, contains('settings.gradle.kts'));
      expect(text, contains('undone'));
    });
  });
}

void phase1cTests() {
  group('fewer requests', () {
    test('planFiles keeps only paths that exist in the tree', () {
      const tree = 'app/src/MushafScreen.kt\napp/src/Vm.kt\nREADME.md';
      final f = planFiles(
        'Edit app/src/MushafScreen.kt and Vm.kt, ignore Missing.kt and logo.png.',
        tree,
      );
      expect(f, ['app/src/MushafScreen.kt', 'Vm.kt']);
    });

    test('edit_file patches several files in one commit', () async {
      final s = FileScenario({'a.kt': 'one\ntwo\n', 'b.kt': 'three\nfour\n'});
      final (ex, _) = await ready(s);
      final r = await ex.execute(
        call(ToolNames.editFile, {
          'files': [
            {
              'path': 'a.kt',
              'edits': [
                {'old_text': 'one', 'new_text': 'uno'},
              ],
            },
            {
              'path': 'b.kt',
              'edits': [
                {'old_text': 'four', 'new_text': 'quatro'},
              ],
            },
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(r.isError, isFalse, reason: r.content);
      expect(s.commits, hasLength(1));
    });

    test('multi-file edit is all-or-nothing', () async {
      final s = FileScenario({'a.kt': 'one\n', 'b.kt': 'three\n'});
      final (ex, st) = await ready(s);
      final r = await ex.execute(
        call(ToolNames.editFile, {
          'files': [
            {
              'path': 'a.kt',
              'edits': [
                {'old_text': 'one', 'new_text': 'uno'},
              ],
            },
            {
              'path': 'b.kt',
              'edits': [
                {'old_text': 'zzzzzz', 'new_text': 'x'},
              ],
            },
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(r.isError, isTrue);
      expect(r.content, contains('Nothing was committed'));
      expect(s.commits, isEmpty);
      expect(st.failedEdits, contains('b.kt'));
    });
  });
}

void phase3Tests() {
  group('risk badge', () {
    String report({
      String verification = '✅ CI built and tested this branch and passed.',
      Map<String, String> failed = const {},
      bool? leader = true,
      String? baseline,
    }) => TurnReport.build(
      arabic: false,
      prNumber: 1,
      diffText:
          'FILE: a.kt (modified +1 -1)\n\n### a.kt (modified +1 -1)\n-a\n+b\n',
      verification: verification,
      failedEdits: failed,
      leaderApproved: leader,
      debugApproved: null,
      baselineBroken: baseline,
    );

    test('green only when built and clean', () {
      expect(report(), startsWith('🟢'));
    });
    test('yellow when unverified or baseline broken', () {
      expect(report(verification: ''), startsWith('🟡'));
      expect(report(baseline: 'x'), startsWith('🟡'));
    });
    test('red for failed edits or a rejecting leader', () {
      expect(report(failed: {'a': 'x'}), startsWith('🔴'));
      expect(report(leader: false), startsWith('🔴'));
    });
  });
}

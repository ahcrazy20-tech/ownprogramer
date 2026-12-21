import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/audit/repo_audit.dart';
import 'package:repopilot/domain/checks_workflow.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/crash_digest.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';

const repo = RepoRef('me', 'app', 'main');

class _Notes implements NotesStore {
  @override
  Future<void> append(String r, String n) async {}
  @override
  Future<String> read(String r) async => '';
}

const _manifest = '''
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
  <application android:allowBackup="true" android:label="x">
    <service android:name=".LockService" android:exported="true"/>
  </application>
</manifest>''';

void main() {
  group('auditRepo', () {
    final findings = auditRepo(AuditInput(
      paths: [
        'gradlew',
        'gradle/wrapper/gradle-wrapper.jar',
        'app/src/main/AndroidManifest.xml',
        '.github/workflows/build.yml',
        'app/src/main/java/LockService.kt',
      ],
      sizes: {'gradle/wrapper/gradle-wrapper.jar': 120},
      files: {
        'app/src/main/AndroidManifest.xml': _manifest,
        '.github/workflows/build.yml': 'jobs:\n  b:\n    steps:\n      - run: ./gradlew assembleDebug',
        'app/src/main/java/LockService.kt':
            'class LockService { var lastPackage = ""; fun f(){ startForeground(1, n); usm.queryEvents(a,b); handler.postDelayed(r, 500) }\n BiometricPrompt(x) }',
      },
    ));
    final ids = findings.map((f) => f.id).toSet();

    test('finds the issue classes seen in a RepoPilot-built app', () {
      expect(ids, containsAll([
        'no-tests',
        'ci-no-tests',
        'ci-no-lint',
        'gradle-wrapper-stub',
        'allow-backup',
        'fgs-type-missing',
        'polling-foreground-app',
        'no-pin-fallback',
        'shared-state-race',
      ]));
      expect(ids.any((i) => i.startsWith('exported-')), isTrue);
    });

    test('high severity comes first and a clean repo has no findings', () {
      expect(findings.first.severity, AuditSeverity.high);
      final clean = auditRepo(const AuditInput(
        paths: ['test/a_test.dart', '.github/workflows/ci.yml'],
        files: {'.github/workflows/ci.yml': 'run: flutter analyze\nrun: flutter test'},
      ));
      expect(clean, isEmpty);
      expect(renderAudit(clean, scannedFiles: 1), contains('no known issue'));
    });

    test('foreground service type needs its permission', () {
      final f = auditRepo(const AuditInput(
        paths: ['test/a_test.dart', 'app/AndroidManifest.xml'],
        files: {
          'app/AndroidManifest.xml':
              '<manifest><uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>'
                  '<application android:allowBackup="false"><service android:name=".S" android:foregroundServiceType="specialUse"/></application></manifest>',
        },
      ));
      expect(f.map((x) => x.id), contains('fgs-permission-specialUse'));
      expect(f.firstWhere((x) => x.id.startsWith('fgs-permission-')).fix, contains('FOREGROUND_SERVICE_SPECIAL_USE'));
    });
  });

  group('digestCrash', () {
    const log = '''
12-21 10:00:00.000  123  123 E AndroidRuntime: FATAL EXCEPTION: main
12-21 10:00:00.000  123  123 E AndroidRuntime: Process: com.me.app, PID: 123
12-21 10:00:00.000  123  123 E AndroidRuntime: java.lang.RuntimeException: Unable to start service com.me.app.LockService
12-21 10:00:00.000  123  123 E AndroidRuntime:     at android.app.ActivityThread.handleServiceArgs(ActivityThread.java:1)
12-21 10:00:00.000  123  123 E AndroidRuntime: Caused by: android.app.MissingForegroundServiceTypeException: Starting FGS without a type
12-21 10:00:00.000  123  123 E AndroidRuntime:     at android.app.Service.startForeground(Service.java:9)
12-21 10:00:00.000  123  123 E AndroidRuntime:     at com.me.app.LockService.onCreate(LockService.kt:42)
''';

    test('extracts root cause, app frame and the Android 14 hint', () {
      final d = digestCrash(log)!;
      expect(d.process, 'com.me.app');
      expect(d.rootCause, contains('MissingForegroundServiceTypeException'));
      expect(d.appFrames.single, contains('LockService.onCreate'));
      expect(d.hints.single, contains('foregroundServiceType'));
      expect(d.render(), contains('Root cause'));
    });

    test('returns null for a log without failures', () {
      expect(digestCrash('all good\nBUILD SUCCESSFUL'), isNull);
    });
  });

  group('root cause and PR helpers', () {
    test('hasRootCause accepts English and Arabic headings', () {
      expect(hasRootCause('## Root cause\nx'), isTrue);
      expect(hasRootCause('السبب الجذري: كذا'), isTrue);
      expect(hasRootCause('Fixed the crash'), isFalse);
    });

    test('superseded PRs are found by similar titles', () {
      final prs = [
        const PrBrief(5, 'Fix foreground service crash on Android 14', 'ai/a', true, false),
        const PrBrief(9, 'Fix Android 14 foreground service crash again', 'ai/b', true, false),
        const PrBrief(7, 'Add dark theme', 'ai/c', true, false),
      ];
      expect(supersededPrs(prs), {5: 9});
      expect(similarTitles('Add dark theme', 'Fix login'), isFalse);
    });
  });

  test('checks workflow runs tests and lint for both stacks', () {
    expect(ChecksWorkflow.kindFor(['pubspec.yaml']), 'flutter');
    expect(ChecksWorkflow.yamlFor('flutter'), allOf(contains('flutter analyze'), contains('flutter test')));
    final g = ChecksWorkflow.yamlFor('gradle');
    expect(g, allOf(contains('testDebugUnitTest'), contains('lintDebug'), contains(r'$(find')));
    expect(auditRepo(AuditInput(paths: const ['test/a_test.dart'], files: {
      '.github/workflows/x.yml': g,
    })).map((f) => f.id), isNot(contains('ci-no-tests')));
  });

  group('executor', () {
    ToolExecutor exec(FakeAdapter a, {SessionState? state}) => ToolExecutor(
      github: GitHubService(dioWith(a)),
      repo: repo,
      state: state ?? SessionState(),
      notes: _Notes(),
    );
    Future<ToolResult> call(ToolExecutor e, String n, Map<String, dynamic> args, {bool ok = true}) =>
        e.execute(ToolCall(id: 'c', name: n, args: args), (_) async => ok);

    Map<String, dynamic> pr(int n, String title, String ref, {String state = 'open'}) => {
      'number': n,
      'title': title,
      'body': '',
      'state': state,
      'head': {'ref': ref, 'sha': 's$n'},
      'base': {'ref': 'main'},
      'html_url': 'https://x/$n',
    };

    test('list_open_prs flags superseded PRs; close_pull_request closes and deletes the branch', () async {
      final a = FakeAdapter((o) {
        if (o.method == 'GET' && o.path.endsWith('/pulls')) {
          return jsonBody([
            pr(9, 'Fix Android 14 foreground service crash again', 'ai/b'),
            pr(5, 'Fix foreground service crash on Android 14', 'ai/a'),
          ]);
        }
        if (o.method == 'GET' && o.path.endsWith('/pulls/5')) {
          return jsonBody(pr(5, 'Fix foreground service crash on Android 14', 'ai/a'));
        }
        return jsonBody({});
      });
      final e = exec(a);
      final list = await call(e, ToolNames.listOpenPrs, {});
      expect(list.content, contains('#5'));
      expect(list.content, contains('superseded by #9'));
      final r = await call(e, ToolNames.closePullRequest, {'number': 5, 'reason': 'superseded by #9'});
      expect(r.isError, isFalse);
      expect(a.calls, containsAll(['PATCH /repos/me/app/pulls/5', 'DELETE /repos/me/app/git/refs/heads/ai/a']));
    });

    test('close_pull_request refuses non-ai branches and respects rejection', () async {
      final a = FakeAdapter((o) => jsonBody(pr(3, 'x', 'feature/mine')));
      final bad = await call(exec(a), ToolNames.closePullRequest, {'number': 3, 'reason': 'r'});
      expect(bad.isError, isTrue);
      expect(a.calls.any((c) => c.startsWith('PATCH')), isFalse);

      final b = FakeAdapter((o) => jsonBody(pr(4, 'x', 'ai/x')));
      final no = await call(exec(b), ToolNames.closePullRequest, {'number': 4, 'reason': 'r'}, ok: false);
      expect(no.isError, isTrue);
      expect(b.calls.any((c) => c.startsWith('PATCH')), isFalse);
    });

    test('analyze_crash digests pasted logs and needs an input', () async {
      final e = exec(FakeAdapter((o) => jsonBody({})));
      final ok = await call(e, ToolNames.analyzeCrash, {
        'log': 'java.lang.IllegalStateException: boom\n  at com.me.Foo.bar(Foo.kt:3)',
      });
      expect(ok.content, contains('IllegalStateException'));
      expect((await call(e, ToolNames.analyzeCrash, {})).isError, isTrue);
    });

    test('new read-only tools stay available to the explorer', () {
      expect(ToolNames.readOnly, containsAll([ToolNames.auditRepo, ToolNames.analyzeCrash, ToolNames.listOpenPrs]));
      expect(ToolNames.readOnly, isNot(contains(ToolNames.closePullRequest)));
      expect(workerTools.map((t) => t.name), containsAll([ToolNames.closePullRequest, ToolNames.addChecksWorkflow]));
    });
  });
}

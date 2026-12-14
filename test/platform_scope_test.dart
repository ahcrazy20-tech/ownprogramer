import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/platform_scope.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show MemNotes, Scenario, call, repo, yes;

Map<String, dynamic> _run(
  int id,
  String name,
  String path,
  String conclusion, {
  String sha = 'h',
}) => {
  'id': id,
  'name': name,
  'path': path,
  'status': 'completed',
  'conclusion': conclusion,
  'head_branch': 'ai/task',
  'head_sha': sha,
  'event': 'push',
  'html_url': 'u',
  'created_at': '2026-01-01T00:00:00Z',
};

void main() {
  group('detectPlatformScope', () {
    test('the sentence that went wrong means Android only', () {
      expect(
        detectPlatformScope(
          'انا مش عايز تدخلك شغلنا علي الندرويد مش عايز حاجة في ios',
        ),
        PlatformScope.android,
      );
      expect(
        detectPlatformScope('لا انا عايز التعديلات علي الاندرويد بس'),
        PlatformScope.android,
      );
      expect(detectPlatformScope('only Android please'), PlatformScope.android);
    });

    test('iOS only, both, none', () {
      expect(detectPlatformScope('fix the iPhone layout'), PlatformScope.ios);
      expect(
        detectPlatformScope('add it to android and ios'),
        PlatformScope.any,
      );
      expect(detectPlatformScope('add a settings page'), PlatformScope.any);
      expect(detectPlatformScope('no ios changes, thanks'), PlatformScope.any);
    });
  });

  test('workflows are classified by name and path', () {
    expect(
      classifyWorkflow('Build IPA', '.github/workflows/build-ipa.yml'),
      PlatformScope.ios,
    );
    expect(
      classifyWorkflow('Build APK', '.github/workflows/build-apk.yml'),
      PlatformScope.android,
    );
    expect(
      classifyWorkflow('CI', '.github/workflows/ci.yml'),
      PlatformScope.any,
    );
    expect(
      classifyWorkflow('Principal checks', '.github/workflows/p.yml'),
      PlatformScope.any,
    );
    expect(
      workflowMatchesScope(PlatformScope.android, PlatformScope.ios),
      isFalse,
    );
    expect(
      workflowMatchesScope(PlatformScope.android, PlatformScope.any),
      isTrue,
    );
  });

  group('build gate with an Android-only task', () {
    ToolExecutor make(List<Map<String, dynamic>> runs, SessionState st) {
      final s = Scenario();
      return ToolExecutor(
        github: GitHubService(
          dioWith(
            FakeAdapter((o) {
              final String p = o.path;
              if (p.contains('/compare/')) return jsonBody({'ahead_by': 1});
              if (p.endsWith('/actions/runs')) {
                return jsonBody({'workflow_runs': runs});
              }
              if (p.contains('/check-runs')) {
                // Would be red because of the iOS job: must be ignored.
                return jsonBody({
                  'check_runs': [
                    {'status': 'completed', 'conclusion': 'failure'},
                  ],
                });
              }
              if (o.method == 'POST' && p.endsWith('/pulls')) {
                return jsonBody({
                  'number': 9,
                  'title': 't',
                  'body': '',
                  'state': 'open',
                  'merged': false,
                  'draft': false,
                  'head': {'ref': 'ai/task', 'sha': 'h'},
                  'base': {'ref': 'main'},
                  'html_url': 'u',
                });
              }
              return s.handle(o);
            }),
          ),
        ),
        repo: repo,
        state: st,
        notes: MemNotes(),
        pollInterval: Duration.zero,
      );
    }

    final open = call(ToolNames.openPullRequest, {'title': 't', 'body': 'b'});
    final ios = _run(1, 'Build IPA', '.github/workflows/build-ipa.yml', 'failure');

    test('only an iOS workflow exists: PR refused, Android workflow offered', () async {
      final st = SessionState()
        ..workingBranch = 'ai/task'
        ..platformScope = PlatformScope.android;
      final r = await make([ios], st).execute(open, yes);
      expect(r.isError, isTrue);
      expect(r.content, contains('Android'));
      expect(r.content, contains(androidWorkflowPath));
      expect(r.content, contains('assembleDebug'));
      expect(st.openPrNumber, isNull);
    });

    test('an Android run that passed opens the PR; iOS failure is ignored', () async {
      final st = SessionState()
        ..workingBranch = 'ai/task'
        ..platformScope = PlatformScope.android;
      final apk = _run(2, 'Build Android', androidWorkflowPath, 'success');
      final r = await make([ios, apk], st).execute(open, yes);
      expect(r.isError, isFalse);
      expect(st.verification, contains('Android CI'));
      expect(st.openPrNumber, 9);
    });

    test('a failing Android run still blocks the PR', () async {
      final st = SessionState()
        ..workingBranch = 'ai/task'
        ..platformScope = PlatformScope.android;
      final apk = _run(2, 'Build Android', androidWorkflowPath, 'failure');
      final r = await make([apk], st).execute(open, yes);
      expect(r.isError, isTrue);
      expect(r.content, contains('failing'));
    });

    test('without a scope the old behaviour stays (red check blocks)', () async {
      final st = SessionState()..workingBranch = 'ai/task';
      final r = await make([ios], st).execute(open, yes);
      expect(r.isError, isTrue);
      expect(r.content, contains('failing'));
    });

    test('ciStateScoped ignores other platforms for a commit', () async {
      final gh = GitHubService(
        dioWith(
          FakeAdapter(
            (o) => jsonBody({
              'workflow_runs': [ios],
            }),
          ),
        ),
      );
      expect(
        await gh.ciStateScoped(repo, 'h', PlatformScope.android),
        CiState.none,
      );
    });
  });
}

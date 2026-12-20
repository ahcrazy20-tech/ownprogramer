import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/data/github/supervisor_installer.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/supervisor/supervisor.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show MemNotes, Scenario, call, repo, yes;

void main() {
  group('supervisor texts', () {
    test('review request carries reason, trace and the feedback heading', () {
      final t = Supervisor.reviewRequest(
        repo: 'me/app',
        pr: 7,
        reason: 'guard flagged',
        trace: 'read_file(a.kt) -> ok',
        appVersion: '1.0.1+5',
        isAppRepo: false,
      );
      expect(t, startsWith('@claude'));
      expect(t, contains('guard flagged'));
      expect(t, contains('read_file(a.kt) -> ok'));
      expect(t, contains(Supervisor.feedbackHeading));
      expect(t, contains('publicly'));
    });

    test('feedback extraction: section only, ignores "none"', () {
      const body = 'Review text\n\n## RepoPilot feedback\n- wasted calls: read twice\n- plan ignored\n\n## Other\nx';
      expect(Supervisor.extractFeedback(body), '- wasted calls: read twice\n- plan ignored');
      expect(Supervisor.extractFeedback('## RepoPilot feedback\nnone'), isNull);
      expect(Supervisor.extractFeedback('no section'), isNull);
    });

    test('issue body redacts the private repo name and asks for a test', () {
      final b = Supervisor.feedbackIssueBody(
        feedback: 'in me/secret-app the worker looped',
        sourceRepo: 'me/secret-app',
        sourceIsPublicApp: false,
      );
      expect(b, isNot(contains('me/secret-app')));
      expect(b, contains('<repo>'));
      expect(b, contains('test/'));
      expect(b, startsWith('@claude'));
    });

    test('trace keeps the newest events when too long', () {
      final events = [for (var i = 0; i < 500; i++) 'event number $i'];
      final t = Supervisor.renderTrace(events, maxChars: 400);
      expect(t, contains('event number 499'));
      expect(t, isNot(contains('event number 0\n')));
      expect(t, contains('older events omitted'));
    });

    test('workflow is economical and uses the subscription token', () {
      expect(Supervisor.workflowYaml, contains('CLAUDE_CODE_OAUTH_TOKEN'));
      expect(Supervisor.workflowYaml, contains('--max-turns'));
      expect(Supervisor.workflowYaml, contains('timeout-minutes'));
      expect(Supervisor.workflowYaml, contains("contains(github.event.comment.body, '@claude')"));
    });
  });

  group('trace collection', () {
    test('tool calls and guard warnings are logged; PR body gets the trace', () async {
      final st = SessionState()..workingBranch = 'ai/task';
      String? prBody;
      final s = Scenario();
      final ex = ToolExecutor(
        github: GitHubService(dioWith(FakeAdapter((o) {
          final String p = o.path;
          if (p.contains('/compare/')) return jsonBody({'ahead_by': 1});
          if (o.method == 'POST' && p.endsWith('/pulls')) {
            prBody = (o.data as Map)['body'] as String;
            return jsonBody({
              'number': 9, 'title': 't', 'body': '', 'state': 'open', 'merged': false,
              'draft': false, 'head': {'ref': 'ai/task', 'sha': 'h'},
              'base': {'ref': 'main'}, 'html_url': 'u',
            });
          }
          return s.handle(o);
        }))),
        repo: repo,
        state: st,
        notes: MemNotes(),
        pollInterval: Duration.zero,
      );
      await ex.execute(call(ToolNames.readFile, {'path': 'lib/a.dart'}), yes);
      await ex.execute(
        call(ToolNames.createOrUpdateFiles, {
          'files': [
            {'path': 'lib/new.dart', 'content': 'x'},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      await ex.execute(call(ToolNames.openPullRequest, {'title': 't', 'body': 'Body'}), yes);
      final all = st.trace.join('\n');
      expect(all, contains('read_file(lib/a.dart)'));
      expect(all, contains('approval GRANTED'));
      expect(prBody, contains('Body'));
      expect(prBody, contains('RepoPilot run trace'));
      expect(prBody, contains('read_file(lib/a.dart)'));
    });

    test('the trace can be switched off', () async {
      final st = SessionState()
        ..workingBranch = 'ai/task'
        ..attachTrace = false;
      String? prBody;
      final s = Scenario();
      final ex = ToolExecutor(
        github: GitHubService(dioWith(FakeAdapter((o) {
          final String p = o.path;
          if (p.contains('/compare/')) return jsonBody({'ahead_by': 1});
          if (o.method == 'POST' && p.endsWith('/pulls')) {
            prBody = (o.data as Map)['body'] as String;
            return jsonBody({
              'number': 9, 'title': 't', 'body': '', 'state': 'open', 'merged': false,
              'draft': false, 'head': {'ref': 'ai/task', 'sha': 'h'},
              'base': {'ref': 'main'}, 'html_url': 'u',
            });
          }
          return s.handle(o);
        }))),
        repo: repo,
        state: st,
        notes: MemNotes(),
      );
      await ex.execute(call(ToolNames.listWorkflows, {}), yes);
      await ex.execute(call(ToolNames.openPullRequest, {'title': 't', 'body': 'Body'}), yes);
      expect(prBody, startsWith('Body'));
      expect(prBody, isNot(contains('run trace')));
    });
  });

  group('github helpers', () {
    test('comments and issue creation parse GitHub payloads', () async {
      final gh = GitHubService(dioWith(FakeAdapter((o) {
        if (o.method == 'GET') {
          return jsonBody([
            {'user': {'login': 'claude[bot]'}, 'body': 'hi'},
          ]);
        }
        return jsonBody({'html_url': 'https://github.com/x/y/issues/1'});
      })));
      final c = await gh.listIssueComments(const RepoRef('x', 'y', 'main'), 3);
      expect(c.single.$1, 'claude[bot]');
      expect(await gh.createIssue(kAppRepo, 't', 'b'), 'https://github.com/x/y/issues/1');
    });

    test('installer opens a PR, and skips when the workflow exists', () async {
      final writes = <String>[];
      var exists = false;
      var branchMade = false;
      final gh = GitHubService(dioWith(FakeAdapter((o) {
        final String p = o.path;
        final m = o.method;
        if (m == 'GET' && p.contains('/contents/.github/workflows/claude.yml')) {
          return exists
              ? jsonBody({'content': 'eA==', 'sha': 's', 'size': 1})
              : jsonBody({'message': 'Not Found'}, status: 404);
        }
        if (m == 'GET' && p.contains('/git/ref/heads/ai/')) {
          return branchMade
              ? jsonBody({'object': {'sha': 'mainsha'}})
              : jsonBody({'message': 'Not Found'}, status: 404);
        }
        if (m == 'GET' && p.contains('/git/ref/heads/main')) {
          return jsonBody({'object': {'sha': 'mainsha'}});
        }
        if (m == 'POST' && p.endsWith('/git/refs')) {
          branchMade = true;
          return jsonBody({});
        }
        if (p.contains('/git/commits/')) return jsonBody({'tree': {'sha': 't'}});
        if (p.endsWith('/git/blobs')) {
          writes.add('blob');
          return jsonBody({'sha': 'b'});
        }
        if (p.endsWith('/git/trees')) return jsonBody({'sha': 't2'});
        if (m == 'POST' && p.endsWith('/git/commits')) return jsonBody({'sha': 'c1'});
        if (m == 'PATCH') return jsonBody({});
        if (m == 'POST' && p.endsWith('/pulls')) {
          return jsonBody({
            'number': 2, 'title': 't', 'body': '', 'state': 'open', 'merged': false,
            'draft': false, 'head': {'ref': 'ai/x', 'sha': 'h'},
            'base': {'ref': 'main'}, 'html_url': 'https://github.com/me/app/pull/2',
          });
        }
        return jsonBody({'message': 'unexpected $m $p'}, status: 500);
      })));
      final url = await SupervisorInstaller(gh).install(repo);
      expect(url, 'https://github.com/me/app/pull/2');
      expect(writes, isNotEmpty);
      exists = true;
      expect(await SupervisorInstaller(gh).install(repo), isNull);
    });
  });

  test('ChatMessage import stays used', () {
    expect(ChatMessage.user('x').text, 'x');
  });
}

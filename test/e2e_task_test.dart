import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/agent/agent_loop.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show MemNotes, Scenario, repo;

/// End to end: scripted model -> AgentLoop -> ToolExecutor -> fake GitHub.
/// Covers the whole task shape (branch, commit, CI gate, PR) in one place.

Map<String, dynamic> _run(String conclusion) => {
  'id': 7,
  'name': 'Build APK',
  'path': '.github/workflows/build-apk.yml',
  'status': 'completed',
  'conclusion': conclusion,
  'head_branch': 'ai/task-2',
  'head_sha': 'h',
  'event': 'push',
  'html_url': 'u',
  'created_at': '2026-01-01T00:00:00Z',
};

class _World {
  String ci = 'success';
  int prsOpened = 0;
  final branches = <String>{};
  final scenario = Scenario();

  ToolExecutor executor(SessionState st) => ToolExecutor(
    github: GitHubService(
      dioWith(
        FakeAdapter((o) {
          final String p = o.path;
          if (p.contains('/compare/')) return jsonBody({'ahead_by': 1});
          if (p.endsWith('/actions/runs')) {
            return jsonBody({
              'workflow_runs': [_run(ci)],
            });
          }
          if (p.contains('/check-runs')) {
            return jsonBody({
              'check_runs': [
                {'status': 'completed', 'conclusion': ci},
              ],
            });
          }
          if (o.method == 'POST' && p.endsWith('/pulls')) {
            prsOpened++;
            return jsonBody({
              'number': 5,
              'title': 't',
              'body': '',
              'state': 'open',
              'merged': false,
              'draft': false,
              'head': {'ref': 'ai/task-2', 'sha': 'h'},
              'base': {'ref': 'main'},
              'html_url': 'u',
            });
          }
          if (o.method == 'POST' && p.endsWith('/git/refs')) {
            branches.add((o.data as Map)['ref'] as String);
          }
          if (o.method == 'GET' && p.contains('/git/ref/heads/ai/')) {
            final name = p.split('/git/ref/heads/').last;
            return branches.contains('refs/heads/$name')
                ? jsonBody({
                    'object': {'sha': 'h'},
                  })
                : jsonBody({'message': 'Not Found'}, status: 404);
          }
          return scenario.handle(o);
        }),
      ),
    ),
    repo: repo,
    state: st,
    notes: MemNotes(),
    pollInterval: Duration.zero,
  );
}

ToolCallChunk _tc(String id, String name, Map<String, dynamic> args) =>
    ToolCallChunk(ToolCall(id: id, name: name, args: args));

Future<List<ChatMessage>> _run_(
  _World w,
  SessionState st,
  List<Object> script, {
  bool approve = true,
}) async {
  final h = [ChatMessage.user('add a hello file')];
  await AgentLoop(
    providers: [FakeLlm(script)],
    executor: w.executor(st),
    tools: workerTools,
  ).run(
    history: h,
    systemPrompt: () => 'sys',
    approve: (_) async => approve,
    onEvent: (_) {},
  );
  return h;
}

void main() {
  final branch = _tc('1', ToolNames.createBranch, {'name': 'task-2'});
  final write = _tc('2', ToolNames.createOrUpdateFiles, {
    'files': [
      {'path': 'docs/hello.md', 'content': 'hello'},
    ],
    'commit_message': 'add hello',
  });
  final pr = _tc('3', ToolNames.openPullRequest, {
    'title': 'Add hello',
    'body': 'Adds docs/hello.md',
  });

  test('happy path: branch, approved commit, green CI, PR opened', () async {
    final w = _World();
    final st = SessionState();
    final h = await _run_(w, st, [
      [branch],
      [write],
      [pr],
      [const TextChunk('Done: PR #5 is open.')],
    ]);
    expect(st.workingBranch, 'ai/task-2');
    expect(st.committedPaths, contains('docs/hello.md'));
    expect(st.openPrNumber, 5);
    expect(w.prsOpened, 1);
    expect(h.last.text, contains('PR #5'));
  });

  test('a rejected approval never commits and never opens a PR', () async {
    final w = _World();
    final st = SessionState();
    await _run_(w, st, [
      [branch],
      [write],
      [const TextChunk('The user declined the change.')],
    ], approve: false);
    expect(st.committedPaths, isEmpty);
    expect(w.scenario.commits, isEmpty);
    expect(w.prsOpened, 0);
  });

  test(
    'red CI blocks the PR; once the build is green the retry opens it',
    () async {
      final w = _World()..ci = 'failure';
      final st = SessionState();
      final loop = [
        [branch],
        [write],
        [pr],
      ];
      final h = await _run_(w, st, [
        ...loop,
        [const TextChunk('Stopped: CI is red.')],
      ]);
      expect(st.openPrNumber, isNull);
      expect(w.prsOpened, 0);
      final refused = h.where((m) => m.role == ChatRole.tool).last;
      expect(
        refused.text.toLowerCase(),
        anyOf(contains('ci'), contains('build')),
      );

      w.ci = 'success';
      await _run_(w, st, [
        [pr],
        [const TextChunk('Done.')],
      ]);
      expect(st.openPrNumber, 5);
      expect(w.prsOpened, 1);
    },
  );

  test(
    'writing before create_branch is refused and nothing is committed',
    () async {
      final w = _World();
      final st = SessionState();
      await _run_(w, st, [
        [write],
        [const TextChunk('I need a branch first.')],
      ]);
      expect(st.committedPaths, isEmpty);
      expect(w.scenario.commits, isEmpty);
    },
  );
}

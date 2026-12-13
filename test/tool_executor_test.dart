import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/agent/approval.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';

const repo = RepoRef('me', 'app', 'main');

class MemNotes implements NotesStore {
  final Map<String, String> data = {};
  @override
  Future<void> append(String r, String n) async =>
      data[r] = '${data[r] ?? ''}$n\n';
  @override
  Future<String> read(String r) async => data[r] ?? '';
}

/// Minimal GitHub fake with a mutable run conclusion.
class Scenario {
  Scenario({this.runConclusion = 'failure'});
  String runConclusion;
  final commits = <Map>[];

  ResponseBody handle(dynamic o) {
    final p = o.path as String;
    final m = o.method as String;
    if (m == 'GET' && p.contains('/git/ref/heads/')) {
      if (p.endsWith('/main')) {
        return jsonBody({
          'object': {'sha': 'mainsha'},
        });
      }
      if (commits.isNotEmpty || p.endsWith('/ai/task')) {
        return jsonBody({
          'object': {'sha': 'h'},
        });
      }
      return jsonBody({'message': 'Not Found'}, status: 404);
    }
    if (m == 'POST' && p.endsWith('/git/refs')) return jsonBody({});
    if (m == 'GET' && p.contains('/contents/')) {
      return jsonBody({'message': 'Not Found'}, status: 404);
    }
    if (p.contains('/git/commits/h')) {
      return jsonBody({
        'tree': {'sha': 't'},
      });
    }
    if (p.endsWith('/git/blobs')) return jsonBody({'sha': 'b'});
    if (p.endsWith('/git/trees')) return jsonBody({'sha': 't2'});
    if (m == 'POST' && p.endsWith('/git/commits')) {
      commits.add({});
      return jsonBody({'sha': 'abcdef1234'});
    }
    if (m == 'PATCH') return jsonBody({});
    if (p.contains('/actions/runs/1') && !p.contains('jobs')) {
      return jsonBody({
        'id': 1,
        'name': 'CI',
        'status': 'completed',
        'conclusion': runConclusion,
        'head_branch': 'ai/task',
        'event': 'push',
        'html_url': 'u',
      });
    }
    return jsonBody({'message': 'unexpected $m $p'}, status: 500);
  }
}

ToolExecutor makeExecutor(Scenario s, SessionState st, {FakeAdapter? adapter}) {
  final a = adapter ?? FakeAdapter(s.handle);
  return ToolExecutor(
    github: GitHubService(dioWith(a)),
    repo: repo,
    state: st,
    notes: MemNotes(),
    pollInterval: Duration.zero,
  );
}

ToolCall call(String name, Map<String, dynamic> args) =>
    ToolCall(id: 'c', name: name, args: args);

Future<bool> yes(ApprovalRequest r) async => true;
Future<bool> no(ApprovalRequest r) async => false;

void main() {
  test('write before create_branch is refused', () async {
    final ex = makeExecutor(Scenario(), SessionState());
    final r = await ex.execute(
      call(ToolNames.createOrUpdateFiles, {
        'files': [
          {'path': 'a.txt', 'content': 'x'},
        ],
        'commit_message': 'm',
      }),
      yes,
    );
    expect(r.isError, isTrue);
    expect(r.content, contains('create_branch'));
  });

  test('create_branch normalises the name under ai/', () async {
    final st = SessionState();
    final ex = makeExecutor(Scenario(), st);
    final r = await ex.execute(
      call(ToolNames.createBranch, {'name': 'Fix Login Bug!!'}),
      yes,
    );
    expect(r.isError, isFalse);
    expect(st.workingBranch, 'ai/fix-login-bug');
  });

  test('approved write commits; rejected write does not', () async {
    final s = Scenario();
    final st = SessionState()..workingBranch = 'ai/task';
    final ex = makeExecutor(s, st);
    final args = {
      'files': [
        {'path': 'lib/a.dart', 'content': 'void main() {}'},
      ],
      'commit_message': 'add a',
    };
    ApprovalRequest? seen;
    final rejected = await ex.execute(
      call(ToolNames.createOrUpdateFiles, args),
      (r) async {
        seen = r;
        return false;
      },
    );
    expect(rejected.isError, isTrue);
    expect(s.commits, isEmpty);
    expect(seen!.branch, 'ai/task');
    expect(seen!.changes.single.isCreate, isTrue);

    final ok = await ex.execute(call(ToolNames.createOrUpdateFiles, args), yes);
    expect(ok.isError, isFalse);
    expect(s.commits.length, 1);
  });

  test('commits containing secrets are blocked before approval', () async {
    final s = Scenario();
    final st = SessionState()..workingBranch = 'ai/task';
    final ex = makeExecutor(s, st);
    var asked = false;
    final r = await ex.execute(
      call(ToolNames.createOrUpdateFiles, {
        'files': [
          {
            'path': 'config.dart',
            'content': "const k = 'ghp_abcdefghijklmnopqrstuvwxyz0123456789';",
          },
        ],
        'commit_message': 'm',
      }),
      (req) async {
        asked = true;
        return true;
      },
    );
    expect(r.isError, isTrue);
    expect(r.content, contains('secrets'));
    expect(asked, isFalse);
    expect(s.commits, isEmpty);
  });

  test(
    'never writes to the default branch even if state is corrupted',
    () async {
      final st = SessionState()..workingBranch = 'main';
      final ex = makeExecutor(Scenario(), st);
      final r = await ex.execute(
        call(ToolNames.createOrUpdateFiles, {
          'files': [
            {'path': 'a', 'content': 'b'},
          ],
          'commit_message': 'm',
        }),
        yes,
      );
      expect(r.isError, isTrue);
      expect(r.content, contains('protected'));
    },
  );

  test('invalid arguments produce a model-readable error', () async {
    final ex = makeExecutor(Scenario(), SessionState());
    final r = await ex.execute(call(ToolNames.readFile, {}), yes);
    expect(r.isError, isTrue);
    expect(r.content, contains('path'));
    final r2 = await ex.execute(
      call(ToolNames.readFile, {'_parse_error': 'x'}),
      yes,
    );
    expect(r2.content, contains('valid JSON'));
    final r3 = await ex.execute(call('nope', {}), yes);
    expect(r3.content, contains('Unknown tool'));
  });

  test('auto-fix limit stops after 3 failing observations', () async {
    final st = SessionState();
    final ex = makeExecutor(Scenario(), st);
    final msgs = <String>[];
    for (var i = 0; i < 4; i++) {
      msgs.add(
        (await ex.execute(
          call(ToolNames.getRunStatus, {'run_id': 1}),
          yes,
        )).content,
      );
    }
    expect(msgs[0], contains('attempt 1/3'));
    expect(msgs[2], contains('attempt 3/3'));
    expect(msgs[3], contains('LIMIT REACHED'));
  });

  test('remember saves a note', () async {
    final notes = MemNotes();
    final ex = ToolExecutor(
      github: GitHubService(dioWith(FakeAdapter((o) => jsonBody({})))),
      repo: repo,
      state: SessionState(),
      notes: notes,
    );
    await ex.execute(call(ToolNames.remember, {'note': 'uses flutter'}), yes);
    expect(notes.data['me/app'], contains('uses flutter'));
  });
}

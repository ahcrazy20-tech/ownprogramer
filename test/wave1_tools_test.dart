import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/agent/approval.dart';
import 'package:repopilot/domain/agent/context_builder.dart';
import 'package:repopilot/domain/agent/task_plan.dart';
import 'package:repopilot/domain/chat.dart';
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

ToolExecutor _exec(
  FakeAdapter adapter, {
  SessionState? state,
  Future<String?> Function(String, List<String>)? askUser,
  Future<String> Function(String, List<String>)? explore,
  bool readOnly = false,
}) => ToolExecutor(
  github: GitHubService(dioWith(adapter)),
  repo: repo,
  state: state ?? SessionState(),
  notes: _Notes(),
  askUser: askUser,
  explore: explore,
  readOnly: readOnly,
);

Future<ToolResult> _call(
  ToolExecutor e,
  String name,
  Map<String, dynamic> args, {
  ApprovalHandler? approve,
}) => e.execute(
  ToolCall(id: 'c', name: name, args: args),
  approve ?? (_) async => true,
);

void main() {
  group('TaskPlan', () {
    test('parses items, statuses and renders them', () {
      final p = TaskPlan()
        ..update([
          {'text': 'Read code', 'status': 'done'},
          {'text': 'Edit', 'status': 'in_progress'},
          'Test',
        ]);
      expect(p.render(), '1. [x] Read code\n2. [~] Edit\n3. [ ] Test');
      expect(p.allDone, isFalse);
    });

    test('rejects empty input and caps the length', () {
      expect(() => TaskPlan().update([]), throwsFormatException);
      expect(() => TaskPlan().update([' ', {'text': ''}]), throwsFormatException);
      final p = TaskPlan()..update([for (var i = 0; i < 30; i++) 'step $i']);
      expect(p.items.length, TaskPlan.maxItems);
    });

    test('allDone and clear', () {
      final p = TaskPlan()
        ..update([
          {'text': 'a', 'status': 'done'},
        ]);
      expect(p.allDone, isTrue);
      p.clear();
      expect(p.isEmpty, isTrue);
    });
  });

  test('update_plan saves the plan and the prompt repeats it', () async {
    final state = SessionState();
    final e = _exec(FakeAdapter((_) => jsonBody({})), state: state);
    final r = await _call(e, ToolNames.updatePlan, {
      'items': [
        {'text': 'Find bug', 'status': 'doing'},
      ],
    });
    expect(r.isError, isFalse);
    expect(r.content, contains('[~] Find bug'));
    final prompt = ContextBuilder.systemPrompt(
      repo: repo,
      tree: '',
      notes: '',
      languageName: 'English',
      taskPlan: state.taskPlan.render(),
    );
    expect(prompt, contains('YOUR CHECKLIST'));
    expect(prompt, contains('[~] Find bug'));
  });

  test('update_plan with no items is a bad-arguments error', () async {
    final e = _exec(FakeAdapter((_) => jsonBody({})));
    final r = await _call(e, ToolNames.updatePlan, {'items': []});
    expect(r.isError, isTrue);
  });

  group('ask_user', () {
    test('returns the answer the user picked', () async {
      String? asked;
      final e = _exec(
        FakeAdapter((_) => jsonBody({})),
        askUser: (q, o) async {
          asked = '$q|${o.join(',')}';
          return 'B';
        },
      );
      final r = await _call(e, ToolNames.askUser, {
        'question': 'Which?',
        'options': ['A', 'B', ''],
      });
      expect(asked, 'Which?|A,B');
      expect(r.content, contains('User answered: B'));
    });

    test('needs 2 options and a handler', () async {
      final e = _exec(FakeAdapter((_) => jsonBody({})));
      final bad = await _call(e, ToolNames.askUser, {
        'question': 'Which?',
        'options': ['A'],
      });
      expect(bad.isError, isTrue);
      final noUi = await _call(e, ToolNames.askUser, {
        'question': 'Which?',
        'options': ['A', 'B'],
      });
      expect(noUi.isError, isTrue);
    });

    test('a dismissed question is not an error', () async {
      final e = _exec(
        FakeAdapter((_) => jsonBody({})),
        askUser: (q, o) async => null,
      );
      final r = await _call(e, ToolNames.askUser, {
        'question': 'Which?',
        'options': ['A', 'B'],
      });
      expect(r.isError, isFalse);
      expect(r.content, contains('did not answer'));
    });
  });

  group('revert_last_commit', () {
    FakeAdapter adapter({int ahead = 1}) => FakeAdapter((o) {
      final p = o.path;
      if (p.endsWith('/git/ref/heads/ai/fix') ||
          p.endsWith('/git/refs/heads/ai/fix')) {
        return jsonBody({
          'object': {'sha': 'head1234567'},
        });
      }
      if (p.contains('/compare/')) return jsonBody({'ahead_by': ahead});
      if (p.endsWith('/git/commits/head1234567')) {
        return jsonBody({
          'parents': [
            {'sha': 'parent1'},
          ],
        });
      }
      if (p.endsWith('/commits/head1234567')) {
        return jsonBody({
          'commit': {'message': 'Fix greeter\n\nbody'},
          'files': [
            {'filename': 'lib/a.dart'},
          ],
        });
      }
      if (p.endsWith('/git/commits/parent1')) {
        return jsonBody({
          'tree': {'sha': 'tree1'},
        });
      }
      if (p.endsWith('/git/commits') && o.method == 'POST') {
        return jsonBody({'sha': 'newcommit99'});
      }
      return jsonBody({});
    });

    test('adds a revert commit that restores the parent tree', () async {
      final a = adapter();
      final state = SessionState()..workingBranch = 'ai/fix';
      ApprovalRequest? seen;
      final r = await _call(
        _exec(a, state: state),
        ToolNames.revertLastCommit,
        {'reason': 'wrong fix'},
        approve: (req) async {
          seen = req;
          return true;
        },
      );
      expect(r.isError, isFalse, reason: r.content);
      expect(seen!.changes.single.path, 'lib/a.dart');
      expect(seen!.commitMessage, contains('Revert "Fix greeter"'));
      final post = a.requests.firstWhere(
        (q) => q.method == 'POST' && q.path.endsWith('/git/commits'),
      );
      final data = post.data as Map;
      expect(data['tree'], 'tree1');
      expect(data['parents'], ['head1234567']);
      expect(a.calls, contains(endsWith('/git/refs/heads/ai/fix')));
      expect(state.commitsThisTurn, 1);
    });

    test('refuses without an ai/ branch and when the user rejects', () async {
      final none = await _call(
        _exec(adapter()),
        ToolNames.revertLastCommit,
        {'reason': 'x'},
      );
      expect(none.isError, isTrue);

      final a = adapter();
      final state = SessionState()..workingBranch = 'ai/fix';
      final no = await _call(
        _exec(a, state: state),
        ToolNames.revertLastCommit,
        {'reason': 'x'},
        approve: (_) async => false,
      );
      expect(no.isError, isTrue);
      expect(a.requests.where((q) => q.method == 'PATCH'), isEmpty);
    });

    test('nothing to revert when the branch has no commit of its own', () async {
      final state = SessionState()..workingBranch = 'ai/fix';
      final r = await _call(
        _exec(adapter(ahead: 0), state: state),
        ToolNames.revertLastCommit,
        {'reason': 'x'},
      );
      expect(r.isError, isTrue);
    });
  });

  group('explore', () {
    test('passes the question and returns the helper answer', () async {
      String? seen;
      final e = _exec(
        FakeAdapter((_) => jsonBody({})),
        explore: (q, p) async {
          seen = '$q|${p.join(',')}';
          return 'lib/a.dart:3 handles it';
        },
      );
      final r = await _call(e, ToolNames.explore, {
        'question': 'Where is greet?',
        'paths': ['lib'],
      });
      expect(seen, 'Where is greet?|lib');
      expect(r.content, contains('lib/a.dart:3'));
    });

    test('is an error without a handler and an empty answer is explained', () async {
      final none = await _call(
        _exec(FakeAdapter((_) => jsonBody({}))),
        ToolNames.explore,
        {'question': 'x'},
      );
      expect(none.isError, isTrue);
      final empty = await _call(
        _exec(FakeAdapter((_) => jsonBody({})), explore: (q, p) async => ' '),
        ToolNames.explore,
        {'question': 'x'},
      );
      expect(empty.content, contains('nothing conclusive'));
    });

    test('read-only executor refuses writes, reverts and delegation', () async {
      final e = _exec(
        FakeAdapter((_) => jsonBody({})),
        readOnly: true,
        explore: (q, p) async => 'x',
      );
      for (final name in [
        ToolNames.editFile,
        ToolNames.createOrUpdateFiles,
        ToolNames.openPullRequest,
        ToolNames.revertLastCommit,
        ToolNames.explore,
      ]) {
        final r = await _call(e, name, {'question': 'x'});
        expect(r.isError, isTrue, reason: name);
        expect(r.content, contains('read-only'), reason: name);
      }
    });

    test('exploreTools holds only read tools', () {
      final names = exploreTools.map((t) => t.name).toSet();
      expect(names, contains(ToolNames.readFile));
      expect(names, isNot(contains(ToolNames.editFile)));
      expect(names, isNot(contains(ToolNames.explore)));
      expect(names.every(ToolNames.readOnly.contains), isTrue);
    });
  });
}

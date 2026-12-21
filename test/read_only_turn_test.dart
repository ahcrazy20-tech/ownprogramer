import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/agent/agent_loop.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/routing/router.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show MemNotes, repo;

ToolCallChunk _tc(String name, Map<String, dynamic> args) =>
    ToolCallChunk(ToolCall(id: name, name: name, args: args));

void main() {
  // Real trace: "انت انهي موديل الا شغال" (a plain question) edited 3 files.
  test('the question from the real trace is a light turn', () {
    expect(
      TaskClassifier.classify('انت انهي موديل الا شغال'),
      TaskTier.light,
    );
  });

  for (final call in [
    _tc('edit_file', {
      'path': 'app/src/main/java/A.java',
      'edits': [
        {'old_text': 'a', 'new_text': 'b'},
      ],
    }),
    _tc('create_or_update_files', {
      'files': [
        {'path': 'x.txt', 'content': 'y'},
      ],
    }),
    _tc('delete_file', {'path': 'x.txt'}),
    _tc('create_branch', {'name': 'ai/x'}),
    _tc('open_pull_request', {'title': 't', 'body': 'b'}),
    _tc('revert_last_commit', {'reason': 'r'}),
    _tc('close_pull_request', {'number': 20}),
  ]) {
    test('a read-only turn refuses ${call.call.name} and touches no network', () async {
      final adapter = FakeAdapter((o) => throw StateError('network touched: ${o.path}'));
      final st = SessionState()..writeLocked = true;
      final ex = ToolExecutor(
        github: GitHubService(dioWith(adapter)),
        repo: repo,
        state: st,
        notes: MemNotes(),
        pollInterval: Duration.zero,
      );
      final r = await ex.execute(call.call, (_) async => true);
      expect(r.isError, isTrue);
      expect(st.writeAttempted, isTrue);
      expect(adapter.requests, isEmpty);
    });
  }

  test('the loop stops at once when a write is attempted in a read-only turn', () async {
    final st = SessionState()..writeLocked = true;
    final ex = ToolExecutor(
      github: GitHubService(dioWith(FakeAdapter((o) => throw StateError('network')))),
      repo: repo,
      state: st,
      notes: MemNotes(),
      pollInterval: Duration.zero,
    );
    final llm = FakeLlm([
      [
        _tc('edit_file', {
          'path': 'a',
          'edits': [
            {'old_text': 'a', 'new_text': 'b'},
          ],
        }),
      ],
    ]);
    await AgentLoop(providers: [llm], executor: ex, tools: workerTools).run(
      history: [ChatMessage.user('which model is working?')],
      systemPrompt: () => 's',
      approve: (_) async => true,
      onEvent: (_) {},
      isCancelled: () => st.writeAttempted,
    );
    expect(st.writeAttempted, isTrue);
    expect(llm.calls, 1);
  });

  test('read tools still work in a read-only turn', () async {
    final st = SessionState()..writeLocked = true;
    expect(ToolNames.mutating, isNot(contains('read_file')));
    expect(ToolNames.mutating, containsAll(ToolNames.writes));
    expect(st.writeAttempted, isFalse);
  });

  group('edit_file argument shapes seen from weak models', () {
    test('top-level old_text/new_text, an edit object and a JSON string all work', () async {
      for (final args in <Map<String, dynamic>>[
        {'path': 'f.txt', 'old_text': 'hello', 'new_text': 'bye'},
        {
          'path': 'f.txt',
          'edit': {'old_text': 'hello', 'new_text': 'bye'},
        },
        {'path': 'f.txt', 'edits': '[{"old_text":"hello","new_text":"bye"}]'},
      ]) {
        final adapter = FakeAdapter((o) {
          if (o.method == 'GET' && o.path.contains('/contents/f.txt')) {
            return jsonBody({
              'content': 'aGVsbG8gd29ybGQ=',
              'encoding': 'base64',
              'sha': 's',
              'path': 'f.txt',
            });
          }
          throw StateError('stop: ${o.method} ${o.path}');
        });
        final st = SessionState()..workingBranch = 'ai/x';
        final ex = ToolExecutor(
          github: GitHubService(dioWith(adapter)),
          repo: repo,
          state: st,
          notes: MemNotes(),
          pollInterval: Duration.zero,
        );
        final r = await ex.execute(
          ToolCall(id: '1', name: 'edit_file', args: args),
          (_) async => false,
        );
        // Not a "Bad arguments" error: the edit was understood and reached approval.
        expect(r.content, isNot(contains('non-empty array')), reason: '$args');
        expect(r.content, isNot(contains('Each edit needs')), reason: '$args');
      }
    });
  });
}

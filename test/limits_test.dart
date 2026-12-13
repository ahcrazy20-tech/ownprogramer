import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/core/errors.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/data/llm/openai_compatible_provider.dart';
import 'package:repopilot/domain/agent/agent_loop.dart';
import 'package:repopilot/domain/agent/history_compactor.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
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

ToolExecutor executor() => ToolExecutor(
  github: GitHubService(dioWith(FakeAdapter((o) => jsonBody({'sha': 's', 'content': 'aGk='})))),
  repo: repo,
  state: SessionState(),
  notes: _Notes(),
);

int chars(List<ChatMessage> l) => l.fold(0, (a, m) => a + m.text.length);

/// user, assistant(read_file) + 3 big results, current turn.
List<ChatMessage> bigHistory() {
  final h = <ChatMessage>[ChatMessage.user('old task'), ChatMessage(role: ChatRole.assistant, text: 'ok')];
  h.add(ChatMessage.user('read the files'));
  for (var i = 0; i < 3; i++) {
    final c = ToolCall(id: 'c$i', name: 'read_file', args: {'path': 'f$i.kt'});
    h.add(ChatMessage(role: ChatRole.assistant, toolCalls: [c]));
    h.add(ChatMessage.toolResult(c, 'x' * 15000));
  }
  return h;
}

void main() {
  test('Groq-style 413 becomes ContextTooLargeException with the limits', () async {
    final adapter = FakeAdapter(
      (o) => jsonBody({
        'error': {
          'message':
              'Request too large for model `openai/gpt-oss-120b` on tokens per minute (TPM): Limit 8000, Requested 11424, please reduce your message size',
        },
      }, status: 413),
    );
    final p = OpenAICompatibleProvider(
      baseUrl: 'https://x/v1', apiKey: 'k', model: 'm', label: 'Groq', id: 'groq',
      dio: dioWith(adapter),
    );
    try {
      await p.stream(systemPrompt: 's', messages: [ChatMessage.user('x')], tools: []).toList();
      fail('should throw');
    } on ContextTooLargeException catch (e) {
      expect(e.limitTokens, 8000);
      expect(e.requestedTokens, 11424);
    }
  });

  test('a normal per-minute rate limit stays a quota error', () async {
    final adapter = FakeAdapter(
      (o) => jsonBody({
        'error': {'message': 'Rate limit reached on tokens per minute (TPM): Limit 8000, Used 6000, Requested 1500.'},
      }, status: 429),
    );
    final p = OpenAICompatibleProvider(
      baseUrl: 'https://x/v1', apiKey: 'k', model: 'm', label: 'Groq', id: 'groq',
      dio: dioWith(adapter),
    );
    await expectLater(
      p.stream(systemPrompt: 's', messages: [ChatMessage.user('x')], tools: []).toList(),
      throwsA(isA<QuotaException>()),
    );
  });

  group('HistoryCompactor.fit', () {
    test('shrinks oldest results first and keeps the latest request', () {
      final h = bigHistory();
      final out = HistoryCompactor().fit(h, 20000);
      expect(chars(out), lessThanOrEqualTo(20000));
      // newest tool result is kept longer than the oldest
      final tools = out.where((m) => m.role == ChatRole.tool).toList();
      expect(tools.last.text.length, greaterThan(tools.first.text.length));
      expect(out.last.role, ChatRole.tool);
      expect(out.any((m) => m.text == 'read the files'), isTrue);
    });

    test('tiny budgets still keep the newest user message', () {
      final out = HistoryCompactor().fit(bigHistory(), 500);
      expect(out.any((m) => m.role == ChatRole.user && m.text == 'read the files'), isTrue);
      expect(chars(out), lessThan(2000));
    });

    test('small histories are untouched', () {
      final h = [ChatMessage.user('hi')];
      expect(HistoryCompactor().fit(h, 5000), hasLength(1));
    });
  });

  group('agent loop vs request limits', () {
    test('413: trims the context, retries the same model and learns the limit', () async {
      final llm = FakeLlm([
        ContextTooLargeException('too big', limitTokens: 8000, requestedTokens: 11424),
        [const TextChunk('done')],
      ]);
      int? learned;
      final loop = AgentLoop(
        providers: [llm],
        executor: executor(),
        tools: workerTools,
        onLimitLearned: (id, t) => learned = t,
      );
      final h = bigHistory();
      await loop.run(history: h, systemPrompt: () => 's', approve: (_) async => true, onEvent: (_) {});
      expect(llm.calls, 2);
      expect(learned, 8000);
      expect(chars(llm.seen[1]), lessThan(chars(llm.seen[0])));
      expect(h.last.text, 'done');
    });

    test('keeps failing: falls back to the next model with a full-size request', () async {
      final big = ContextTooLargeException('too big');
      final a = FakeLlm([big, big, big], id: 'a', label: 'A');
      final b = FakeLlm([
        [const TextChunk('from b')],
      ], id: 'b', label: 'B');
      final events = <AgentEvent>[];
      final loop = AgentLoop(providers: [a, b], executor: executor(), tools: workerTools);
      final h = bigHistory();
      await loop.run(history: h, systemPrompt: () => 's', approve: (_) async => true, onEvent: events.add);
      expect(a.calls, 3);
      expect(b.calls, 1);
      expect(events.whereType<AgentProviderSwitched>(), hasLength(1));
      expect(h.last.text, 'from b');
    });

    test('with no fallback the error still surfaces', () async {
      final big = ContextTooLargeException('too big');
      final loop = AgentLoop(
        providers: [FakeLlm([big, big, big])],
        executor: executor(),
        tools: workerTools,
      );
      await expectLater(
        loop.run(history: bigHistory(), systemPrompt: () => 's', approve: (_) async => true, onEvent: (_) {}),
        throwsA(isA<ContextTooLargeException>()),
      );
    });

    test('a known limit trims the very first request (no 413 needed)', () async {
      final llm = FakeLlm([
        [const TextChunk('ok')],
      ]);
      final loop = AgentLoop(
        providers: [llm],
        executor: executor(),
        tools: workerTools,
        requestTokenLimit: (_) => 8000,
      );
      await loop.run(history: bigHistory(), systemPrompt: () => 'sys' * 500, approve: (_) async => true, onEvent: (_) {});
      expect(llm.calls, 1);
      expect(chars(llm.seen.single), lessThan(8000 * 3));
    });
  });
}

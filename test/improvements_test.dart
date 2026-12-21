import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/core/errors.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/data/llm/limits_registry.dart';
import 'package:repopilot/data/llm/model_catalog.dart';
import 'package:repopilot/data/llm/openai_compatible_provider.dart';
import 'package:repopilot/domain/agent/agent_loop.dart';
import 'package:repopilot/domain/agent/history_compactor.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/model_config.dart';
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

ToolExecutor executorWithFile(String text, SessionState st) {
  final b64 = base64.encode(utf8.encode(text));
  return ToolExecutor(
    github: GitHubService(
      dioWith(FakeAdapter((o) => jsonBody({'sha': 's', 'content': b64}))),
    ),
    repo: repo,
    state: st,
    notes: _Notes(),
  );
}

ToolCall read(String path, {int? start, int? end}) => ToolCall(
  id: 'r',
  name: ToolNames.readFile,
  args: {'path': path, 'start_line': ?start, 'end_line': ?end},
);

void main() {
  group('token savings', () {
    test(
      'reading the same file twice in one turn returns a short note',
      () async {
        final st = SessionState()..turn = 1;
        final ex = executorWithFile('hello', st);
        final first = await ex.execute(read('a.txt'), (_) async => true);
        final second = await ex.execute(read('a.txt'), (_) async => true);
        expect(first.content, 'hello');
        expect(second.content, contains('already read'));
        expect(second.content.length, lessThan(200));
      },
    );

    test('a new turn may read the file again', () async {
      final st = SessionState()..turn = 1;
      final ex = executorWithFile('hello', st);
      await ex.execute(read('a.txt'), (_) async => true);
      st.turn = 2;
      final again = await ex.execute(read('a.txt'), (_) async => true);
      expect(again.content, 'hello');
    });

    test('start_line / end_line return only that range', () async {
      final st = SessionState()..turn = 1;
      final ex = executorWithFile('l1\nl2\nl3\nl4\nl5', st);
      final r = await ex.execute(
        read('a.txt', start: 2, end: 3),
        (_) async => true,
      );
      expect(r.content, contains('[lines 2-3 of 5]'));
      expect(r.content, contains('l2\nl3'));
      expect(r.content, isNot(contains('l4')));
    });

    test(
      'history compactor shortens old results but keeps the current turn',
      () {
        final big = 'x' * 5000;
        final c1 = ToolCall(
          id: 'a',
          name: 'read_file',
          args: {'path': 'p', 'content': big},
        );
        final c2 = ToolCall(id: 'b', name: 'read_file', args: {'path': 'q'});
        final history = [
          ChatMessage.user('old'),
          ChatMessage(role: ChatRole.assistant, toolCalls: [c1]),
          ChatMessage.toolResult(c1, big),
          ChatMessage(role: ChatRole.assistant, text: 'done'),
          ChatMessage.user('new'),
          ChatMessage(role: ChatRole.assistant, toolCalls: [c2]),
          ChatMessage.toolResult(c2, big),
        ];
        final out = HistoryCompactor().compact(history);
        expect(out.length, history.length);
        expect(out[2].text.length, lessThan(700));
        expect(
          (out[1].toolCalls.single.args['content'] as String).length,
          lessThan(500),
        );
        expect(out[6].text.length, 5000); // current turn untouched
        expect(history[2].text.length, 5000); // stored transcript untouched
      },
    );

    test('history compactor drops the oldest messages on a user boundary', () {
      final history = <ChatMessage>[
        for (var i = 0; i < 100; i++) ...[
          ChatMessage.user('u$i'),
          ChatMessage(role: ChatRole.assistant, text: 'a$i'),
        ],
        ChatMessage.user('now'),
      ];
      final out = HistoryCompactor(maxOldMessages: 10).compact(history);
      expect(out.first.role, ChatRole.user);
      expect(out.length, lessThanOrEqualTo(11));
      expect(out.last.text, 'now');
    });
  });

  group('connection drops', () {
    test('a network error is retried and then succeeds', () async {
      final llm = FakeLlm([
        LlmNetworkException('lost'),
        [const TextChunk('recovered')],
      ]);
      final history = [ChatMessage.user('hi')];
      final events = <AgentEvent>[];
      await AgentLoop(
        providers: [llm],
        executor: ToolExecutor(
          github: GitHubService(dioWith(FakeAdapter((o) => jsonBody({})))),
          repo: repo,
          state: SessionState(),
          notes: _Notes(),
        ),
        tools: workerTools,
        retryDelay: Duration.zero,
      ).run(
        history: history,
        systemPrompt: () => 's',
        approve: (_) async => true,
        onEvent: events.add,
      );
      expect(history.last.text, 'recovered');
      expect(events.whereType<AgentStreamReset>(), isNotEmpty);
    });

    test('gives up after the retry limit', () async {
      final llm = FakeLlm([
        LlmNetworkException('1'),
        LlmNetworkException('2'),
        LlmNetworkException('3'),
      ]);
      await expectLater(
        AgentLoop(
          providers: [llm],
          executor: ToolExecutor(
            github: GitHubService(dioWith(FakeAdapter((o) => jsonBody({})))),
            repo: repo,
            state: SessionState(),
            notes: _Notes(),
          ),
          tools: workerTools,
          retryDelay: Duration.zero,
        ).run(
          history: [ChatMessage.user('hi')],
          systemPrompt: () => 's',
          approve: (_) async => true,
          onEvent: (_) {},
        ),
        throwsA(isA<LlmNetworkException>()),
      );
      expect(llm.calls, 3);
    });
  });

  group('Mistral', () {
    OpenAICompatibleProvider mistral() => OpenAICompatibleProvider(
      baseUrl: 'https://api.mistral.ai/v1',
      apiKey: 'k',
      model: 'm',
      label: 'Mistral',
      id: 'mistral',
    );

    test('clean defaults include Gemini Helium and OpenRouter auto-free', () {
      expect(ModelConfig.defaults.map((m) => m.id), contains('gemini-helium'));
      expect(
        ModelConfig.defaults.firstWhere((m) => m.id == 'openrouter').model,
        'openrouter/free',
      );
    });

    test(
      'OpenRouter default is the stable free auto router, not a pinned model',
      () {
        expect(
          ModelConfig.defaults.firstWhere((m) => m.id == 'openrouter').model,
          'openrouter/free',
        );
      },
    );

    test('tool ids are 9 alphanumeric chars and consistent', () {
      final id = mistralToolId('call_0_1797158433674123');
      expect(RegExp(r'^[a-z0-9]{9}$').hasMatch(id), isTrue);
      expect(mistralToolId('call_0_1797158433674123'), id);
      expect(mistralToolId('abcDEF123'), 'abcDEF123');
    });

    test('body has no stream_options and no user-after-tool', () {
      final c = ToolCall(
        id: 'call_0_99999999',
        name: 'read_file',
        args: {'path': 'x'},
      );
      final body = mistral().buildBody('sys', [
        ChatMessage.user('a'),
        ChatMessage(role: ChatRole.assistant, toolCalls: [c]),
        ChatMessage.toolResult(c, 'r'),
        ChatMessage.user('b'),
      ], workerTools);
      expect(body.containsKey('stream_options'), isFalse);
      final msgs = (body['messages'] as List).cast<Map>();
      final roles = msgs.map((m) => m['role']).toList();
      expect(roles, [
        'system',
        'user',
        'assistant',
        'tool',
        'assistant',
        'user',
      ]);
      expect(msgs[3]['tool_call_id'], msgs[2]['tool_calls'][0]['id']);
    });
  });

  group('model catalog', () {
    test('Gemini: keeps generateContent models with limits', () async {
      final adapter = FakeAdapter(
        (o) => jsonBody({
          'models': [
            {
              'name': 'models/gemini-x',
              'displayName': 'Gemini X',
              'inputTokenLimit': 1000000,
              'outputTokenLimit': 8192,
              'supportedGenerationMethods': ['generateContent'],
            },
            {
              'name': 'models/embed',
              'supportedGenerationMethods': ['embedContent'],
            },
          ],
        }),
      );
      final list = await ModelCatalog(dio: dioWith(adapter))
          .list(ModelConfig.defaults.first, 'key');
      expect(list.map((m) => m.id), ['gemini-x']);
      expect(list.single.inputLimit, 1000000);
      expect(adapter.requests.single.headers['x-goog-api-key'], 'key');
    });

    test('Mistral list: context and function calling flags', () async {
      final adapter = FakeAdapter(
        (o) => jsonBody({
          'data': [
            {
              'id': 'mistral-large-latest',
              'max_context_length': 128000,
              'capabilities': {
                'completion_chat': true,
                'function_calling': true,
              },
            },
            {
              'id': 'mistral-embed',
              'capabilities': {'completion_chat': false},
            },
          ],
        }),
      );
      const cfg = ModelConfig(
        id: 'mistral',
        label: 'Mistral',
        kind: ProviderKind.openai,
        model: 'mistral-large-latest',
        keyRef: 'mistral',
        baseUrl: 'https://api.mistral.ai/v1',
      );
      final list = await ModelCatalog(dio: dioWith(adapter)).list(cfg, 'k');
      expect(list.single.id, 'mistral-large-latest');
      expect(list.single.inputLimit, 128000);
      expect(list.single.supportsTools, isTrue);
      expect(adapter.requests.single.path, 'https://api.mistral.ai/v1/models');
    });

    test('OpenRouter key info shows usage and limit', () async {
      final adapter = FakeAdapter(
        (o) => jsonBody({
          'data': {
            'usage': 1.5,
            'limit': 10,
            'limit_remaining': 8.5,
            'is_free_tier': false,
          },
        }),
      );
      final cfg = ModelConfig.defaults.firstWhere((m) => m.id == 'openrouter');
      final info = await ModelCatalog(dio: dioWith(adapter)).keyInfo(cfg, 'k');
      expect(info, contains('limit: \$10'));
      expect(info, contains('remaining: \$8.5'));
    });

    test('rejected key becomes LlmAuthException', () async {
      final adapter = FakeAdapter(
        (o) => jsonBody({'error': 'no'}, status: 401),
      );
      await expectLater(
        ModelCatalog(dio: dioWith(adapter))
            .list(ModelConfig.defaults.first, 'bad'),
        throwsA(isA<LlmAuthException>()),
      );
    });

    test('rate-limit headers are summarised', () async {
      LimitsRegistry.clearForTest();
      final adapter = FakeAdapter(
        (o) => sseBody([
          {
            'choices': [
              {
                'delta': {'content': 'x'},
              },
            ],
          },
          '[DONE]',
        ]),
      );
      // Re-use the streaming path to capture headers.
      final p = OpenAICompatibleProvider(
        baseUrl: 'https://x/v1',
        apiKey: 'k',
        model: 'm',
        label: 'O',
        id: 'o-limits',
        dio: dioWith(
          FakeAdapter((o) {
            final r = sseBody([
              {
                'choices': [
                  {
                    'delta': {'content': 'x'},
                  },
                ],
              },
              '[DONE]',
            ]);
            r.headers['x-ratelimit-remaining-requests'] = ['41'];
            r.headers['x-ratelimit-remaining-tokens'] = ['9000'];
            return r;
          }),
        ),
      );
      await p
          .stream(
            systemPrompt: 's',
            messages: [ChatMessage.user('x')],
            tools: [],
          )
          .toList();
      expect(adapter.requests, isEmpty);
      expect(LimitsRegistry.summary('o-limits'), contains('requests left: 41'));
      expect(LimitsRegistry.summary('o-limits'), contains('tokens left: 9000'));
    });
  });
}

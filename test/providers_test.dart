import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/core/errors.dart';
import 'package:repopilot/data/llm/gemini_provider.dart';
import 'package:repopilot/data/llm/openai_compatible_provider.dart';
import 'package:repopilot/data/llm/sse.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';

import 'support/fakes.dart';

List<ChatMessage> convo() {
  final c1 = ToolCall(
    id: 'a',
    name: 'read_file',
    args: {'path': 'x'},
    meta: {'thoughtSignature': 'sig'},
  );
  final c2 = ToolCall(id: 'b', name: 'list_files', args: {'path': ''});
  return [
    ChatMessage.user('hi'),
    ChatMessage(role: ChatRole.assistant, text: 'plan', toolCalls: [c1, c2]),
    ChatMessage.toolResult(c1, 'file text'),
    ChatMessage.toolResult(c2, 'a\nb', isError: true),
  ];
}

void main() {
  test('parseToolArgs is lenient but never throws', () {
    expect(parseToolArgs('{"a":1}'), {'a': 1});
    expect(parseToolArgs(''), isEmpty);
    expect(parseToolArgs('{oops'), contains('_parse_error'));
  });

  test('Gemini body: function calls, merged responses, signatures', () {
    final body = GeminiProvider(
      apiKey: 'k',
      model: 'm',
      label: 'G',
      id: 'g',
    ).buildBody('sys', convo(), workerTools);
    final contents = body['contents'] as List;
    expect(contents.length, 3); // user, model, ONE user turn with 2 responses
    final modelParts = contents[1]['parts'] as List;
    expect(modelParts[1]['functionCall']['name'], 'read_file');
    expect(modelParts[1]['thoughtSignature'], 'sig');
    final responses = contents[2]['parts'] as List;
    expect(responses.length, 2);
    expect(responses[1]['functionResponse']['response'], {'error': 'a\nb'});
    final decls = body['tools'][0]['functionDeclarations'] as List;
    expect(decls.length, workerTools.length);
  });

  test('OpenAI body: tool_calls and tool messages', () {
    final body = OpenAICompatibleProvider(
      baseUrl: 'https://x/v1',
      apiKey: 'k',
      model: 'm',
      label: 'O',
      id: 'o',
    ).buildBody('sys', convo(), workerTools);
    final msgs = body['messages'] as List;
    expect(msgs.first['role'], 'system');
    expect(msgs[2]['tool_calls'][0]['function']['arguments'], '{"path":"x"}');
    expect(msgs[3], {
      'role': 'tool',
      'tool_call_id': 'a',
      'content': 'file text',
    });
    expect(body['tools'][0]['type'], 'function');
  });

  test('SSE parser joins multi-line events', () async {
    final bytes = Stream.value('data: one\n\ndata: a\ndata: b\n\n'.codeUnits);
    expect(await sseData(bytes).toList(), ['one', 'a\nb']);
  });

  test('OpenAI streaming: text, fragmented tool call, usage', () async {
    final adapter = FakeAdapter(
      (o) => sseBody([
        {
          'choices': [
            {
              'delta': {'content': 'Hel'},
            },
          ],
        },
        {
          'choices': [
            {
              'delta': {'content': 'lo'},
            },
          ],
        },
        {
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'c1',
                    'function': {'name': 'read_file', 'arguments': '{"pa'},
                  },
                ],
              },
            },
          ],
        },
        {
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {'arguments': 'th":"a.txt"}'},
                  },
                ],
              },
            },
          ],
        },
        {
          'choices': [],
          'usage': {'prompt_tokens': 7, 'completion_tokens': 3},
        },
        '[DONE]',
      ]),
    );
    final p = OpenAICompatibleProvider(
      baseUrl: 'https://x/v1',
      apiKey: 'k',
      model: 'm',
      label: 'O',
      id: 'o',
      dio: dioWith(adapter),
    );
    final chunks = await p
        .stream(
          systemPrompt: 's',
          messages: [ChatMessage.user('x')],
          tools: workerTools,
        )
        .toList();
    expect(chunks.whereType<TextChunk>().map((c) => c.text).join(), 'Hello');
    final call = chunks.whereType<ToolCallChunk>().single.call;
    expect(call.name, 'read_file');
    expect(call.args, {'path': 'a.txt'});
    expect(chunks.whereType<UsageChunk>().single.usage.total, 10);
    expect(adapter.requests.single.headers['Authorization'], 'Bearer k');
  });

  test('Gemini streaming: text, function call with signature, usage', () async {
    final adapter = FakeAdapter(
      (o) => sseBody([
        {
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'Hi'},
                ],
              },
            },
          ],
        },
        {
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'functionCall': {
                      'name': 'list_files',
                      'args': {'path': 'lib'},
                    },
                    'thoughtSignature': 'S',
                  },
                ],
              },
            },
          ],
          'usageMetadata': {'promptTokenCount': 20, 'candidatesTokenCount': 4},
        },
      ]),
    );
    final p = GeminiProvider(
      apiKey: 'key',
      model: 'm',
      label: 'G',
      id: 'g',
      dio: dioWith(adapter),
    );
    final chunks = await p
        .stream(
          systemPrompt: 's',
          messages: [ChatMessage.user('x')],
          tools: workerTools,
        )
        .toList();
    final call = chunks.whereType<ToolCallChunk>().single.call;
    expect(call.args, {'path': 'lib'});
    expect(call.meta['thoughtSignature'], 'S');
    expect(chunks.whereType<UsageChunk>().single.usage.total, 24);
    expect(adapter.requests.single.headers['x-goog-api-key'], 'key');
  });

  test('429 becomes QuotaException, 401 becomes LlmAuthException', () async {
    final a429 = FakeAdapter(
      (o) => jsonBody({
        'error': {'message': 'quota exceeded'},
      }, status: 429),
    );
    final p = GeminiProvider(
      apiKey: 'k',
      model: 'm',
      label: 'G',
      id: 'g',
      dio: dioWith(a429),
    );
    await expectLater(
      p
          .stream(
            systemPrompt: 's',
            messages: [ChatMessage.user('x')],
            tools: [],
          )
          .toList(),
      throwsA(isA<QuotaException>()),
    );
    final a401 = FakeAdapter(
      (o) => jsonBody({
        'error': {'message': 'bad key'},
      }, status: 401),
    );
    final p2 = OpenAICompatibleProvider(
      baseUrl: 'https://x',
      apiKey: 'k',
      model: 'm',
      label: 'O',
      id: 'o',
      dio: dioWith(a401),
    );
    await expectLater(
      p2
          .stream(
            systemPrompt: 's',
            messages: [ChatMessage.user('x')],
            tools: [],
          )
          .toList(),
      throwsA(isA<LlmAuthException>()),
    );
  });

  test('Gemini maps finishReason and block reasons, sets maxOutputTokens', () async {
    Future<List<LlmChunk>> run(List<Object> events) async {
      final p = GeminiProvider(
        apiKey: 'key',
        model: 'm',
        label: 'G',
        id: 'g',
        dio: dioWith(FakeAdapter((o) => sseBody(events))),
      );
      return p
          .stream(systemPrompt: 's', messages: [ChatMessage.user('x')], tools: const [])
          .toList();
    }

    Map<String, dynamic> cand(String reason) => {
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': 'a'},
            ],
          },
          'finishReason': reason,
        },
      ],
    };

    expect((await run([cand('MAX_TOKENS')])).whereType<StopChunk>().single.reason,
        StopReason.length);
    expect((await run([cand('MALFORMED_FUNCTION_CALL')])).whereType<StopChunk>().single.reason,
        StopReason.malformed);
    expect((await run([cand('SAFETY')])).whereType<StopChunk>().single.reason,
        StopReason.blocked);
    expect((await run([cand('STOP')])).whereType<StopChunk>(), isEmpty);
    final blocked = await run([
      {'promptFeedback': {'blockReason': 'SAFETY'}},
    ]);
    expect(blocked.whereType<StopChunk>().single.reason, StopReason.blocked);

    final body = GeminiProvider(apiKey: 'k', model: 'm', label: 'G', id: 'g')
        .buildBody('s', [ChatMessage.user('x')], const []);
    expect((body['generationConfig'] as Map)['maxOutputTokens'], GeminiProvider.maxOutputTokens);
  });

  test('OpenAI body caps max_tokens', () {
    final body = OpenAICompatibleProvider(
      baseUrl: 'https://x/v1', apiKey: 'k', model: 'm', label: 'O', id: 'o',
    ).buildBody('s', [ChatMessage.user('x')], const []);
    expect(body['max_tokens'], OpenAICompatibleProvider.defaultMaxTokens);
  });

  test('OpenRouter "can only afford N" is retried once with a smaller cap', () async {
    var n = 0;
    final adapter = FakeAdapter((o) {
      n++;
      if (n == 1) {
        return jsonBody({
          'error': {
            'message': 'This request requires more credits, or fewer max_tokens. '
                'You requested up to 16384 tokens, but can only afford 9090.'
          }
        }, status: 402);
      }
      return sseBody([
        {
          'choices': [
            {'delta': {'content': 'ok'}},
          ],
        },
        '[DONE]',
      ]);
    });
    final p = OpenAICompatibleProvider(
      baseUrl: 'https://openrouter.ai/api/v1', apiKey: 'k', model: 'm',
      label: 'O', id: 'o', dio: dioWith(adapter),
    );
    final chunks = await p
        .stream(systemPrompt: 's', messages: [ChatMessage.user('x')], tools: const [])
        .toList();
    expect(chunks.whereType<TextChunk>().single.text, 'ok');
    expect(adapter.requests.length, 2);
    expect(OpenAICompatibleProvider.affordableTokens('can only afford 9090.'), 9090);
    expect((adapter.requests.last.data as String).contains('"max_tokens":9058'), isTrue);
  });
}

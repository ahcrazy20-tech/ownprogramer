import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:repopilot/core/errors.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';

typedef Handler = ResponseBody Function(RequestOptions o);

/// Records requests and answers them with [handler]; no network involved.
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.handler);
  final Handler handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}

  Iterable<String> get calls => requests.map((r) => '${r.method} ${r.path}');
}

ResponseBody jsonBody(
  Object body, {
  int status = 200,
  Map<String, List<String>>? headers,
}) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
    ...?headers,
  },
);

ResponseBody sseBody(List<Object> events, {int status = 200}) {
  final b = StringBuffer();
  for (final e in events) {
    b.write('data: ${e is String ? e : jsonEncode(e)}\n\n');
  }
  return ResponseBody.fromString(
    b.toString(),
    status,
    headers: {
      Headers.contentTypeHeader: ['text/event-stream'],
    },
  );
}

Dio dioWith(FakeAdapter a) =>
    Dio(BaseOptions(baseUrl: 'https://api.github.com'))..httpClientAdapter = a;

/// Scripted LLM: each call to [stream] pops the next list of chunks.
class FakeLlm implements LlmProvider {
  FakeLlm(this.script, {this.id = 'fake', this.label = 'Fake'});
  final List<Object> script; // List<LlmChunk> or an Exception to throw
  int calls = 0;
  final List<List<ChatMessage>> seen = [];
  @override
  final String id;
  @override
  final String label;

  @override
  Stream<LlmChunk> stream({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required List<ToolSpec> tools,
  }) async* {
    seen.add(List.of(messages));
    final step = script[calls++];
    if (step is Exception) throw step;
    for (final c in step as List<LlmChunk>) {
      yield c;
    }
  }
}

QuotaException quota() => QuotaException('429');

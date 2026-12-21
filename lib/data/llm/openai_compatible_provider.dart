import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/errors.dart';
import '../../domain/chat.dart';
import '../../domain/llm/llm_provider.dart';
import 'http_errors.dart';
import 'limits_registry.dart';
import 'sse.dart';

/// Any OpenAI-compatible chat-completions endpoint (xAI Grok, OpenRouter, ...).
class OpenAICompatibleProvider implements LlmProvider {
  OpenAICompatibleProvider({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    required this.label,
    required this.id,
    Dio? dio,
    this.maxOutputTokens,
  }) : _dio = dio ?? Dio();

  /// Overrides the output cap (the key test sends a tiny request).
  final int? maxOutputTokens;

  final String baseUrl;

  /// Mistral is stricter than OpenAI: no `stream_options`, 9-char alphanumeric
  /// tool-call ids, and no `user` message directly after a `tool` message.
  bool get _mistral => baseUrl.contains('mistral.ai');

  /// OpenRouter identifies calling apps via optional headers.
  bool get _openRouter => baseUrl.contains('openrouter.ai');

  /// SambaNova answers HTTP 400 to parameters it does not know (stream_options).
  bool get _strictParams => _mistral || baseUrl.contains('sambanova.ai');
  /// Output cap sent with every request.
  static const defaultMaxTokens = 16384;

  /// Parses "...can only afford 9090" (OpenRouter) from an error message.
  @visibleForTesting
  static int? affordableTokens(String message) {
    final m = RegExp(r'can only afford (\d+)').firstMatch(message);
    return m == null ? null : int.parse(m.group(1)!);
  }

  final String apiKey;
  final String model;
  final Dio _dio;
  @override
  final String label;
  @override
  final String id;

  @visibleForTesting
  Map<String, dynamic> buildBody(
    String systemPrompt,
    List<ChatMessage> messages,
    List<ToolSpec> tools, {
    int? maxTokens,
  }) {
    final msgs = <Map<String, dynamic>>[
      {'role': 'system', 'content': systemPrompt},
    ];
    String tid(String raw) => _mistral ? mistralToolId(raw) : raw;
    for (final m in messages) {
      switch (m.role) {
        case ChatRole.user:
          if (_mistral && msgs.last['role'] == 'tool') {
            msgs.add({'role': 'assistant', 'content': 'Done.'});
          }
          msgs.add({
            'role': 'user',
            'content': m.images.isEmpty
                ? m.text
                : [
                    {
                      'type': 'text',
                      'text': m.text.isEmpty ? '(see image)' : m.text,
                    },
                    for (final img in m.images)
                      {
                        'type': 'image_url',
                        'image_url': {'url': 'data:image/jpeg;base64,$img'},
                      },
                  ],
          });
        case ChatRole.assistant:
          msgs.add({
            'role': 'assistant',
            'content': m.text.isEmpty ? null : m.text,
            if (m.toolCalls.isNotEmpty)
              'tool_calls': m.toolCalls
                  .map(
                    (c) => {
                      'id': tid(c.id),
                      'type': 'function',
                      'function': {
                        'name': c.name,
                        'arguments': jsonEncode(c.args),
                      },
                    },
                  )
                  .toList(),
          });
        case ChatRole.note:
          break;
        case ChatRole.tool:
          msgs.add({
            'role': 'tool',
            'tool_call_id': tid(m.toolCallId ?? ''),
            'content': m.text,
          });
      }
    }
    return {
      'model': model,
      'messages': msgs,
      'stream': true,
      // Without a cap OpenRouter assumes the model maximum (e.g. 131072) and
      // refuses when the account cannot afford that many output tokens.
      'max_tokens': maxTokens ?? defaultMaxTokens,
      if (!_strictParams) 'stream_options': {'include_usage': true},
      'temperature': 0.2,
      if (tools.isNotEmpty)
        'tools': tools
            .map(
              (t) => {
                'type': 'function',
                'function': {
                  'name': t.name,
                  'description': t.description,
                  'parameters': t.parameters,
                },
              },
            )
            .toList(),
    };
  }

  @override
  Stream<LlmChunk> stream({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required List<ToolSpec> tools,
  }) async* {
    var cap = maxOutputTokens ?? defaultMaxTokens;
    Response<ResponseBody>? ok;
    for (var attempt = 0;; attempt++) {
      final Response<ResponseBody> r;
      try {
        r = await _dio.post<ResponseBody>(
          '${baseUrl.replaceFirst(RegExp(r'/+$'), '')}/chat/completions',
          data: jsonEncode(buildBody(systemPrompt, messages, tools, maxTokens: cap)),
          options: Options(
            responseType: ResponseType.stream,
            validateStatus: (_) => true,
            headers: {
              'Authorization': 'Bearer $apiKey',
              'Content-Type': 'application/json',
              if (_openRouter) 'HTTP-Referer': 'https://github.com/ahcrazy20-tech/ownprogramer',
              if (_openRouter) 'X-Title': 'RepoPilot',
            },
          ),
        );
      } on DioException catch (e) {
        throw LlmNetworkException('$label network error: ${e.message}');
      }
      if (r.statusCode == 200) {
        ok = r;
        break;
      }
      try {
        await throwLlmError(r, label);
      } on LlmException catch (e) {
        // "can only afford N": retry once with a smaller output cap.
        final afford = affordableTokens(e.message);
        if (attempt == 0 && afford != null && afford >= 512 && afford < cap) {
          cap = afford - 32;
          continue;
        }
        rethrow;
      }
    }
    final res = ok;
    LimitsRegistry.record(id, res.headers);

    final pending = <int, _PartialCall>{};
    LlmUsage? usage;
    StopReason? stop;
    await for (final data in sseData(res.data!.stream)) {
      if (data.trim() == '[DONE]') break;
      final j = jsonDecode(data);
      if (j is! Map) continue;
      final u = j['usage'];
      if (u is Map) {
        usage = LlmUsage(
          (u['prompt_tokens'] as int?) ?? 0,
          (u['completion_tokens'] as int?) ?? 0,
        );
      }
      final choices = j['choices'];
      if (choices is! List || choices.isEmpty) continue;
      final fr = (choices.first as Map)['finish_reason'];
      if (fr == 'length') stop = StopReason.length;
      if (fr == 'content_filter') stop = StopReason.blocked;
      final delta = (choices.first as Map)['delta'];
      if (delta is! Map) continue;
      final content = delta['content'];
      if (content is String && content.isNotEmpty) yield TextChunk(content);
      final tcs = delta['tool_calls'];
      if (tcs is List) {
        for (final tc in tcs) {
          final m = tc as Map;
          final idx = (m['index'] as int?) ?? 0;
          final p = pending.putIfAbsent(idx, _PartialCall.new);
          if (m['id'] != null) p.id = m['id'] as String;
          final fn = m['function'];
          if (fn is Map) {
            if (fn['name'] != null) p.name += fn['name'] as String;
            if (fn['arguments'] != null) p.args.write(fn['arguments']);
          }
        }
      }
    }
    final keys = pending.keys.toList()..sort();
    for (final k in keys) {
      final p = pending[k]!;
      if (p.name.isEmpty) continue;
      yield ToolCallChunk(
        ToolCall(
          id: p.id ?? 'call_$k',
          name: p.name,
          args: parseToolArgs(p.args.toString()),
        ),
      );
    }
    if (usage != null) yield UsageChunk(usage);
    if (stop != null) yield StopChunk(stop);
  }
}

class _PartialCall {
  String? id;
  String name = '';
  final StringBuffer args = StringBuffer();
}

/// Deterministic 9-character alphanumeric id (Mistral's required format).
String mistralToolId(String raw) {
  if (RegExp(r'^[A-Za-z0-9]{9}$').hasMatch(raw)) return raw;
  var h = 0x811c9dc5;
  for (final c in raw.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
  }
  const alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';
  var state = h;
  final out = StringBuffer();
  for (var i = 0; i < 9; i++) {
    state = (state * 1103515245 + 12345) & 0x7fffffff;
    out.write(alphabet[(state >> 8) % alphabet.length]);
  }
  return out.toString();
}

/// Leniently parses a JSON arguments string produced by a model.
Map<String, dynamic> parseToolArgs(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return {};
  try {
    final j = jsonDecode(s);
    if (j is Map) return Map<String, dynamic>.from(j);
  } catch (_) {}
  return {'_parse_error': 'Arguments were not valid JSON'};
}

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../domain/chat.dart';
import '../../domain/llm/llm_provider.dart';
import '../../core/errors.dart';
import 'http_errors.dart';
import 'sse.dart';

/// Google AI Studio (Gemini) with function calling and SSE streaming.
class GeminiProvider implements LlmProvider {
  GeminiProvider({
    required this.apiKey,
    required this.model,
    required this.label,
    required this.id,
    Dio? dio,
  }) : _dio = dio ?? Dio();

  final String apiKey;
  final String model;
  final Dio _dio;
  @override
  final String label;
  @override
  final String id;

  static const _base = 'https://generativelanguage.googleapis.com/v1beta';

  @visibleForTesting
  Map<String, dynamic> buildBody(
    String systemPrompt,
    List<ChatMessage> messages,
    List<ToolSpec> tools,
  ) {
    final contents = <Map<String, dynamic>>[];
    for (final m in messages) {
      switch (m.role) {
        case ChatRole.user:
          contents.add({
            'role': 'user',
            'parts': [
              {'text': m.text.isEmpty ? '(see image)' : m.text},
              for (final img in m.images)
                {
                  'inlineData': {'mimeType': 'image/jpeg', 'data': img},
                },
            ],
          });
        case ChatRole.assistant:
          final parts = <Map<String, dynamic>>[];
          if (m.text.isNotEmpty) parts.add({'text': m.text});
          for (final c in m.toolCalls) {
            parts.add({
              'functionCall': {'name': c.name, 'args': c.args},
              if (c.meta['thoughtSignature'] != null)
                'thoughtSignature': c.meta['thoughtSignature'],
            });
          }
          if (parts.isNotEmpty) contents.add({'role': 'model', 'parts': parts});
        case ChatRole.note:
          break;
        case ChatRole.tool:
          final part = {
            'functionResponse': {
              'name': m.toolName ?? 'tool',
              'response': m.isError ? {'error': m.text} : {'result': m.text},
            },
          };
          if (contents.isNotEmpty &&
              contents.last['role'] == 'user' &&
              (contents.last['parts'] as List).first is Map &&
              ((contents.last['parts'] as List).first as Map).containsKey(
                'functionResponse',
              )) {
            (contents.last['parts'] as List).add(part);
          } else {
            contents.add({
              'role': 'user',
              'parts': [part],
            });
          }
      }
    }
    return {
      'systemInstruction': {
        'parts': [
          {'text': systemPrompt},
        ],
      },
      'contents': contents,
      if (tools.isNotEmpty)
        'tools': [
          {
            'functionDeclarations': tools
                .map(
                  (t) => {
                    'name': t.name,
                    'description': t.description,
                    'parameters': t.parameters,
                  },
                )
                .toList(),
          },
        ],
      'generationConfig': {'temperature': 0.2},
    };
  }

  @override
  Stream<LlmChunk> stream({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required List<ToolSpec> tools,
  }) async* {
    final Response<ResponseBody> res;
    try {
      res = await _dio.post<ResponseBody>(
        '$_base/models/$model:streamGenerateContent',
        queryParameters: {'alt': 'sse'},
        data: jsonEncode(buildBody(systemPrompt, messages, tools)),
        options: Options(
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
          headers: {
            'x-goog-api-key': apiKey,
            'Content-Type': 'application/json',
          },
        ),
      );
    } on DioException catch (e) {
      throw LlmNetworkException('Gemini network error: ${e.message}');
    }
    if (res.statusCode != 200) await throwLlmError(res, 'Gemini');

    var n = 0;
    LlmUsage? usage;
    await for (final data in sseData(res.data!.stream)) {
      final j = jsonDecode(data);
      if (j is! Map) continue;
      final u = j['usageMetadata'];
      if (u is Map) {
        usage = LlmUsage(
          (u['promptTokenCount'] as int?) ?? 0,
          ((u['candidatesTokenCount'] as int?) ?? 0) +
              ((u['thoughtsTokenCount'] as int?) ?? 0),
        );
      }
      final cands = j['candidates'];
      if (cands is! List || cands.isEmpty) continue;
      final parts = ((cands.first as Map)['content'] as Map?)?['parts'];
      if (parts is! List) continue;
      for (final p in parts) {
        final pm = p as Map;
        if (pm['thought'] == true) continue;
        if (pm['text'] is String && (pm['text'] as String).isNotEmpty) {
          yield TextChunk(pm['text'] as String);
        }
        final fc = pm['functionCall'];
        if (fc is Map) {
          yield ToolCallChunk(
            ToolCall(
              id: 'call_${n++}_${DateTime.now().microsecondsSinceEpoch}',
              name: fc['name'] as String,
              args: Map<String, dynamic>.from(fc['args'] as Map? ?? {}),
              meta: {
                if (pm['thoughtSignature'] != null)
                  'thoughtSignature': pm['thoughtSignature'],
              },
            ),
          );
        }
      }
    }
    if (usage != null) yield UsageChunk(usage);
  }
}

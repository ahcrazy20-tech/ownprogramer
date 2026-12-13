import 'package:dio/dio.dart';

import '../../core/errors.dart';
import '../../domain/model_config.dart';

/// A model an API key can use, as reported by the provider.
class RemoteModel {
  const RemoteModel({
    required this.id,
    required this.name,
    this.inputLimit,
    this.outputLimit,
    this.supportsTools,
  });
  final String id;
  final String name;
  final int? inputLimit;
  final int? outputLimit;

  /// null = provider does not say.
  final bool? supportsTools;
}

/// Lists the models available to a key and, where the provider exposes it,
/// the key's usage limits.
class ModelCatalog {
  ModelCatalog({Dio? dio}) : _dio = dio ?? Dio();
  final Dio _dio;

  static String _trimSlash(String s) {
    var out = s;
    while (out.endsWith('/')) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  Future<List<RemoteModel>> list(ModelConfig cfg, String key) async {
    try {
      return cfg.kind == ProviderKind.gemini
          ? await _gemini(key)
          : await _openAi(cfg, key);
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        throw LlmAuthException('The API key was rejected ($code).');
      }
      throw LlmException(
        'Could not fetch models: ${e.message ?? 'HTTP $code'}',
      );
    }
  }

  Future<List<RemoteModel>> _gemini(String key) async {
    final out = <RemoteModel>[];
    String? token;
    do {
      final res = await _dio.get<dynamic>(
        'https://generativelanguage.googleapis.com/v1beta/models',
        queryParameters: {'pageSize': 200, 'pageToken': ?token},
        options: Options(headers: {'x-goog-api-key': key}),
      );
      final j = res.data as Map;
      for (final m in (j['models'] as List? ?? [])) {
        final mm = m as Map;
        final methods = (mm['supportedGenerationMethods'] as List?) ?? [];
        if (!methods.contains('generateContent')) continue;
        final id = (mm['name'] as String).replaceFirst('models/', '');
        out.add(
          RemoteModel(
            id: id,
            name: (mm['displayName'] as String?) ?? id,
            inputLimit: mm['inputTokenLimit'] as int?,
            outputLimit: mm['outputTokenLimit'] as int?,
            supportsTools: true,
          ),
        );
      }
      token = j['nextPageToken'] as String?;
    } while (token != null && token.isNotEmpty && out.length < 400);
    out.sort((a, b) => a.id.compareTo(b.id));
    return out;
  }

  Future<List<RemoteModel>> _openAi(ModelConfig cfg, String key) async {
    final base = _trimSlash(cfg.baseUrl);
    final res = await _dio.get<dynamic>(
      '$base/models',
      options: Options(headers: {'Authorization': 'Bearer $key'}),
    );
    final data = (res.data as Map)['data'] as List? ?? [];
    final out = <RemoteModel>[];
    for (final m in data) {
      final mm = m as Map;
      final id = mm['id'] as String;
      bool? tools;
      final caps = mm['capabilities'];
      if (caps is Map && caps['function_calling'] is bool) {
        tools = caps['function_calling'] as bool; // Mistral
      }
      final sp = mm['supported_parameters'];
      if (sp is List) tools = sp.contains('tools'); // OpenRouter
      if (caps is Map && caps['completion_chat'] == false) continue;
      final ctx =
          mm['context_length'] ??
          mm['max_context_length'] ??
          mm['context_window'];
      final top = mm['top_provider'];
      out.add(
        RemoteModel(
          id: id,
          name: (mm['name'] as String?) ?? id,
          inputLimit: ctx is num ? ctx.toInt() : null,
          outputLimit: top is Map && top['max_completion_tokens'] is num
              ? (top['max_completion_tokens'] as num).toInt()
              : null,
          supportsTools: tools,
        ),
      );
    }
    out.sort((a, b) => a.id.compareTo(b.id));
    return out;
  }

  /// Usage/limit line for keys whose provider exposes it (OpenRouter), else null.
  Future<String?> keyInfo(ModelConfig cfg, String key) async {
    if (!cfg.baseUrl.contains('openrouter.ai')) return null;
    try {
      final base = _trimSlash(cfg.baseUrl);
      final res = await _dio.get<dynamic>(
        '$base/key',
        options: Options(headers: {'Authorization': 'Bearer $key'}),
      );
      final d = (res.data as Map)['data'] as Map;
      final usage = d['usage'];
      final limit = d['limit'];
      final left = d['limit_remaining'];
      return [
        'used: \$${usage ?? 0}',
        if (limit != null) 'limit: \$$limit',
        if (left != null) 'remaining: \$$left',
        if (d['is_free_tier'] == true) 'free tier',
      ].join(' · ');
    } on DioException {
      return null;
    }
  }
}

import 'dart:convert';

enum ProviderKind { gemini, openai }

/// One selectable AI model ("worker"). Keys live in secure storage under [keyRef].
class ModelConfig {
  const ModelConfig({
    required this.id,
    required this.label,
    required this.kind,
    required this.model,
    required this.keyRef,
    this.baseUrl = '',
  });
  final String id;
  final String label;
  final ProviderKind kind;
  final String model;
  final String keyRef;
  final String baseUrl;

  ModelConfig copyWith({String? label, String? model, String? baseUrl}) => ModelConfig(
        id: id,
        label: label ?? this.label,
        kind: kind,
        model: model ?? this.model,
        keyRef: keyRef,
        baseUrl: baseUrl ?? this.baseUrl,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'kind': kind.name,
        'model': model,
        'keyRef': keyRef,
        'baseUrl': baseUrl,
      };

  factory ModelConfig.fromJson(Map<String, dynamic> j) => ModelConfig(
        id: j['id'] as String,
        label: j['label'] as String,
        kind: ProviderKind.values.firstWhere((k) => k.name == j['kind']),
        model: j['model'] as String,
        keyRef: j['keyRef'] as String,
        baseUrl: (j['baseUrl'] as String?) ?? '',
      );

  static String encodeList(List<ModelConfig> l) =>
      jsonEncode(l.map((m) => m.toJson()).toList());
  static List<ModelConfig> decodeList(String s) => (jsonDecode(s) as List)
      .map((e) => ModelConfig.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();

  static const defaults = <ModelConfig>[
    ModelConfig(
        id: 'gemini',
        label: 'Gemini Flash',
        kind: ProviderKind.gemini,
        model: 'gemini-flash-latest',
        keyRef: 'gemini'),
    ModelConfig(
        id: 'grok',
        label: 'xAI Grok',
        kind: ProviderKind.openai,
        model: 'grok-4-fast',
        keyRef: 'xai',
        baseUrl: 'https://api.x.ai/v1'),
    ModelConfig(
        id: 'openrouter',
        label: 'OpenRouter',
        kind: ProviderKind.openai,
        model: 'google/gemini-2.0-flash-001',
        keyRef: 'openrouter',
        baseUrl: 'https://openrouter.ai/api/v1'),
    ModelConfig(
        id: 'mistral',
        label: 'Mistral',
        kind: ProviderKind.openai,
        model: 'mistral-large-latest',
        keyRef: 'mistral',
        baseUrl: 'https://api.mistral.ai/v1'),
    ModelConfig(
        id: 'custom',
        label: 'Custom (OpenAI-compatible)',
        kind: ProviderKind.openai,
        model: '',
        keyRef: 'custom',
        baseUrl: ''),
  ];
}

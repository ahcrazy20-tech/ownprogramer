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
    this.dailyLimit = 0,
  });
  final String id;
  final String label;
  final ProviderKind kind;
  final String model;
  final String keyRef;
  final String baseUrl;

  /// Requests per day this model may be used for (0 = unknown / unlimited).
  /// The router stops using it for the day once the local counter reaches it.
  final int dailyLimit;

  /// Key slot family: `openrouter#2` belongs to provider key `openrouter`.
  String get keyFamily => keyRef.split('#').first;

  /// True for models the user added (variants of a preset).
  bool get isVariant => id.contains('#');

  ModelConfig copyWith({
    String? label,
    String? model,
    String? baseUrl,
    int? dailyLimit,
    String? keyRef,
  }) => ModelConfig(
    id: id,
    label: label ?? this.label,
    kind: kind,
    model: model ?? this.model,
    keyRef: keyRef ?? this.keyRef,
    baseUrl: baseUrl ?? this.baseUrl,
    dailyLimit: dailyLimit ?? this.dailyLimit,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'kind': kind.name,
    'model': model,
    'keyRef': keyRef,
    'baseUrl': baseUrl,
    'dailyLimit': dailyLimit,
  };

  factory ModelConfig.fromJson(Map<String, dynamic> j) => ModelConfig(
    id: j['id'] as String,
    label: j['label'] as String,
    kind: ProviderKind.values.firstWhere((k) => k.name == j['kind']),
    model: j['model'] as String,
    keyRef: j['keyRef'] as String,
    baseUrl: (j['baseUrl'] as String?) ?? '',
    dailyLimit: (j['dailyLimit'] as int?) ?? 0,
  );

  static String encodeList(List<ModelConfig> l) =>
      jsonEncode(l.map((m) => m.toJson()).toList());
  static List<ModelConfig> decodeList(String s) => (jsonDecode(s) as List)
      .map((e) => ModelConfig.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();

  /// Separate OpenRouter key slot for the leader (planning/review) so its
  /// daily quota is independent from the worker's. Falls back to the main
  /// `openrouter` key until a second key is saved.
  static const leaderKeyRef = 'openrouter#leader';

  /// Strongest free OpenRouter models first (verified listed as free on
  /// openrouter.ai on 2026-12-13). They need an OpenRouter key.
  static const leaderPresets = <ModelConfig>[
    ModelConfig(
      id: 'lead-glm',
      label: 'Leader: GLM 5.3',
      kind: ProviderKind.openai,
      model: 'z-ai/glm-5.3:free',
      keyRef: leaderKeyRef,
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    ModelConfig(
      id: 'lead-intellect',
      label: 'Leader: INTELLECT-4',
      kind: ProviderKind.openai,
      model: 'prime-intellect/intellect-4:free',
      keyRef: leaderKeyRef,
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    ModelConfig(
      id: 'lead-muse',
      label: 'Leader: Meta Muse Ember 1.1',
      kind: ProviderKind.openai,
      model: 'meta/muse-ember-1.1:free',
      keyRef: leaderKeyRef,
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    ModelConfig(
      id: 'lead-nemotron-ultra',
      label: 'Leader: Nemotron 3 Ultra',
      kind: ProviderKind.openai,
      model: 'nvidia/nemotron-3-ultra-550b-a55b:free',
      keyRef: leaderKeyRef,
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    ModelConfig(
      id: 'lead-nemotron-super',
      label: 'Leader: Nemotron 3.5 Super',
      kind: ProviderKind.openai,
      model: 'nvidia/nemotron-3.5-super-vl:free',
      keyRef: leaderKeyRef,
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    ModelConfig(
      id: 'lead-flint',
      label: 'Leader: Recursive Flint 1.1',
      kind: ProviderKind.openai,
      model: 'recursive/flint-v1.1:free',
      keyRef: leaderKeyRef,
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    ModelConfig(
      id: 'lead-gemma',
      label: 'Leader: Gemma 4 31B',
      kind: ProviderKind.openai,
      model: 'google/gemma-4-31b-it:free',
      keyRef: leaderKeyRef,
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
  ];

  /// Default leader order, strongest first.
  static const defaultLeaderChain = [
    'lead-glm',
    'lead-nemotron-ultra',
    'lead-muse',
    'lead-intellect',
    'lead-nemotron-super',
    'lead-flint',
    'lead-gemma',
  ];

  /// Default worker order: reliable free models with strong tool calling first.
  static const defaultWorkerChain = [
    'deepseek',
    'gemini-helium',
    'gemini-hydrogen',
    'gemini-lite',
    'groq-kimi',
    'groq-llama',
    'openrouter',
    'mistral',
    'nvidia',
    'gemini',
  ];

  static const defaults = <ModelConfig>[
    ModelConfig(
      id: 'gemini',
      label: 'Gemini Flash',
      kind: ProviderKind.gemini,
      model: 'gemini-flash-latest',
      keyRef: 'gemini',
    ),
    ModelConfig(
      id: 'grok',
      label: 'xAI Grok',
      kind: ProviderKind.openai,
      model: 'grok-4-fast',
      keyRef: 'xai',
      baseUrl: 'https://api.x.ai/v1',
    ),
    ModelConfig(
      id: 'openrouter',
      label: 'OpenRouter Free',
      kind: ProviderKind.openai,
      model: 'openrouter/free',
      keyRef: 'openrouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    ModelConfig(
      id: 'mistral',
      label: 'Mistral',
      kind: ProviderKind.openai,
      model: 'mistral-large-latest',
      keyRef: 'mistral',
      baseUrl: 'https://api.mistral.ai/v1',
    ),
    ModelConfig(
      id: 'gemini-hydrogen',
      label: 'Gemini 4 Hydrogen',
      kind: ProviderKind.gemini,
      model: 'gemini-4-hydrogen',
      keyRef: 'gemini',
    ),
    ModelConfig(
      id: 'gemini-helium',
      label: 'Gemini 4 Helium',
      kind: ProviderKind.gemini,
      model: 'gemini-helium',
      keyRef: 'gemini',
    ),
    ModelConfig(
      id: 'gemini-lite',
      label: 'Gemini Flash-Lite',
      kind: ProviderKind.gemini,
      model: 'gemini-flash-lite-latest',
      keyRef: 'gemini',
      dailyLimit: 500,
    ),
    ModelConfig(
      id: 'groq',
      label: 'Groq (GPT-OSS 120B)',
      kind: ProviderKind.openai,
      model: 'openai/gpt-oss-120b',
      keyRef: 'groq',
      baseUrl: 'https://api.groq.com/openai/v1',
      dailyLimit: 1000,
    ),
    ModelConfig(
      id: 'groq-kimi',
      label: 'Groq (Kimi K2)',
      kind: ProviderKind.openai,
      model: 'moonshotai/kimi-k2-instruct-0905',
      keyRef: 'groq',
      baseUrl: 'https://api.groq.com/openai/v1',
      dailyLimit: 1000,
    ),
    ModelConfig(
      id: 'groq-llama',
      label: 'Groq (Llama 3.3 70B)',
      kind: ProviderKind.openai,
      model: 'llama-3.3-70b-versatile',
      keyRef: 'groq',
      baseUrl: 'https://api.groq.com/openai/v1',
      dailyLimit: 1000,
    ),
    // Cheap paid worker with no tight daily cap (1M context). The model id
    // can be changed in Settings if DeepSeek renames it. Note: requests go to
    // DeepSeek's servers, so avoid it for sensitive code.
    ModelConfig(
      id: 'deepseek',
      label: 'DeepSeek V4 Flash',
      kind: ProviderKind.openai,
      model: 'deepseek-v4-flash',
      keyRef: 'deepseek',
      baseUrl: 'https://api.deepseek.com/v1',
    ),
    ModelConfig(
      id: 'nvidia',
      label: 'NVIDIA Build',
      kind: ProviderKind.openai,
      model: '',
      keyRef: 'nvidia',
      baseUrl: 'https://integrate.api.nvidia.com/v1',
    ),
    ModelConfig(
      id: 'sambanova',
      label: 'SambaNova',
      kind: ProviderKind.openai,
      model: 'gpt-oss-120b',
      keyRef: 'sambanova',
      baseUrl: 'https://api.sambanova.ai/v1',
      dailyLimit: 20,
    ),
    ModelConfig(
      id: 'github-models',
      label: 'GitHub Models (Retired)',
      kind: ProviderKind.openai,
      model: 'openai/gpt-4.1',
      keyRef: 'github-models',
      baseUrl: 'https://models.github.ai/inference',
      dailyLimit: 50,
    ),
    ...leaderPresets,
    ModelConfig(
      id: 'custom',
      label: 'Custom (OpenAI-compatible)',
      kind: ProviderKind.openai,
      model: '',
      keyRef: 'custom',
      baseUrl: '',
    ),
  ];
}

/// Per-request token limits we know of for free tiers (null = unknown).
/// Groq's on-demand tier allows 8000 tokens per request/minute for most models.
int? knownRequestLimit(ModelConfig m) =>
    m.baseUrl.contains('api.groq.com') || m.baseUrl.contains('models.github.ai')
    ? 8000
    : null;

/// Context window (tokens) we know of for a model, or null if unknown.
/// Used to send big tasks to long-context models first.
int? knownContextWindow(ModelConfig m) {
  final id = m.model.toLowerCase();
  if (m.kind == ProviderKind.gemini) return 1000000;
  if (m.baseUrl.contains('api.deepseek.com')) return 1000000;
  if (m.baseUrl.contains('openrouter.ai')) {
    if (id.contains('glm-5') ||
        id.contains('nemotron-3') ||
        id.contains('intellect-4') ||
        id.contains('muse-ember')) {
      return 1000000;
    }
    if (id.contains('flint') || id.contains('gemma-4')) return 262000;
    if (id == 'openrouter/free') return 200000;
  }
  if (m.baseUrl.contains('api.groq.com')) return 128000;
  return null;
}

/// Models with at least this much context are preferred for hard tasks.
const bigContextTokens = 200000;

/// Stable-partitions [ids] so long-context models come first (order kept
/// within each group). Models with unknown context stay in the second group.
List<String> preferLongContext(
  List<String> ids,
  ModelConfig Function(String) byId,
) {
  bool big(String id) =>
      (knownContextWindow(byId(id)) ?? 0) >= bigContextTokens;
  return [...ids.where(big), ...ids.where((id) => !big(id))];
}

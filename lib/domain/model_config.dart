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

  /// Kept for backwards compatibility with older saved settings.
  /// Key families that get [maxKeySlots] numbered slots (`family`, `family#2`...).
  static const keyFamilies = [
    'gemini',
    'openrouter',
    'groq',
    'zai',
    'moonshot',
    'nvidia',
  ];
  static const maxKeySlots = 4;

  static const leaderKeyRef = 'openrouter#leader';

  /// Strongest verified free OpenRouter `:free` models for planning & review.
  /// Shares the `openrouter` key family so Account 1 + Account 2 rotate
  /// automatically across all OpenRouter models.
  static const leaderPresets = <ModelConfig>[
    ModelConfig(
      id: 'lead-glm',
      label: 'Leader: GLM 5.3',
      kind: ProviderKind.openai,
      model: 'z-ai/glm-5.3:free',
      keyRef: 'openrouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    ModelConfig(
      id: 'lead-nemotron-ultra',
      label: 'Leader: Nemotron 3 Ultra',
      kind: ProviderKind.openai,
      model: 'nvidia/nemotron-3-ultra-550b-a55b:free',
      keyRef: 'openrouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    ModelConfig(
      id: 'lead-nemotron-lightning',
      label: 'Leader: Nemotron 3.5 Lightning',
      kind: ProviderKind.openai,
      model: 'nvidia/nemotron-3.5-lightning:free',
      keyRef: 'openrouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    ModelConfig(
      id: 'lead-flint',
      label: 'Leader: Recursive Flint 1.1',
      kind: ProviderKind.openai,
      model: 'recursive/flint-v1.1:free',
      keyRef: 'openrouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
  ];

  /// Default leader order, strongest planners first (models without a saved
  /// key are skipped automatically).
  static const defaultLeaderChain = [
    'nvidia-kimi',
    'nvidia-nemotron-ultra',
    'nvidia-glm',
    'lead-glm',
    'or-intellect',
    'lead-nemotron-ultra',
    'gemini-helium',
    'lead-nemotron-lightning',
    'lead-flint',
    'zai-glm',
    'moonshot-kimi',
    'openrouter',
  ];

  /// Default worker order. Strong models first (code-changing tasks use this
  /// order); quick/cheap ones last. Flash-Lite and Llama 3.3 are only used for
  /// light tasks (see ProviderSelector). z.ai / Moonshot direct need a paid
  /// balance, so they come after the free options.
  static const defaultWorkerChain = [
    'nvidia-kimi',
    'nvidia-nemotron-ultra',
    'nvidia-glm',
    'or-intellect',
    'lead-glm',
    'lead-nemotron-ultra',
    'gemini-helium',
    'gemini-hydrogen',
    'gemini',
    'groq',
    'openrouter',
    'zai-glm',
    'moonshot-kimi',
    'groq-llama',
    'gemini-lite',
  ];

  /// Weak models: never in the normal order, only after every strong model
  /// failed and the user approved. `openrouter` (openrouter/free) is a random
  /// router, so it counts as weak too.
  static const lightOnly = {'gemini-lite', 'groq-llama', 'openrouter'};

  /// Clean late-2026 free-tier lineup (12 models across 3 free providers + Custom).
  /// `defaults.first` MUST remain a Gemini preset (used by catalog tests).
  static const defaults = <ModelConfig>[
    // --- Google Gemini (Free, 1M context) ---
    ModelConfig(
      id: 'gemini-helium',
      label: 'Gemini Helium',
      kind: ProviderKind.gemini,
      model: 'gemini-helium',
      keyRef: 'gemini',
    ),
    ModelConfig(
      id: 'gemini-hydrogen',
      label: 'Gemini 4 Hydrogen',
      kind: ProviderKind.gemini,
      model: 'gemini-4-hydrogen',
      keyRef: 'gemini',
    ),
    ModelConfig(
      id: 'gemini',
      label: 'Gemini Flash',
      kind: ProviderKind.gemini,
      model: 'gemini-flash-latest',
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
    // --- OpenRouter (Free :free tier) ---
    ...leaderPresets,
    ModelConfig(
      id: 'openrouter',
      label: 'OpenRouter Free (Auto)',
      kind: ProviderKind.openai,
      model: 'openrouter/free',
      keyRef: 'openrouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    ModelConfig(
      id: 'or-intellect',
      label: 'OpenRouter INTELLECT-4',
      kind: ProviderKind.openai,
      model: 'prime-intellect/intellect-4:free',
      keyRef: 'openrouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      dailyLimit: 50,
    ),
    // --- Groq (Free, ultra-fast fallback) ---
    ModelConfig(
      id: 'groq',
      label: 'Groq (GPT-OSS 120B)',
      kind: ProviderKind.openai,
      model: 'openai/gpt-oss-120b',
      keyRef: 'groq',
      baseUrl: 'https://api.groq.com/openai/v1',
      dailyLimit: 100,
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
    // --- z.ai (GLM, OpenAI-compatible; model name editable in Settings) ---
    ModelConfig(
      id: 'zai-glm',
      label: 'z.ai GLM 5.1',
      kind: ProviderKind.openai,
      model: 'glm-5.1',
      keyRef: 'zai',
      baseUrl: 'https://api.z.ai/api/paas/v4',
    ),
    // --- Moonshot (Kimi) ---
    ModelConfig(
      id: 'moonshot-kimi',
      label: 'Moonshot Kimi K2.6',
      kind: ProviderKind.openai,
      model: 'kimi-k2.6',
      keyRef: 'moonshot',
      baseUrl: 'https://api.moonshot.ai/v1',
    ),
    // --- NVIDIA Build (trial API, ~40 RPM; do not send secrets) ---
    ModelConfig(
      id: 'nvidia-kimi',
      label: 'NVIDIA Kimi K3.1 Pro',
      kind: ProviderKind.openai,
      model: 'moonshotai/kimi-k3.1-pro',
      keyRef: 'nvidia',
      baseUrl: 'https://integrate.api.nvidia.com/v1',
    ),
    ModelConfig(
      id: 'nvidia-nemotron-ultra',
      label: 'NVIDIA Nemotron 3 Ultra',
      kind: ProviderKind.openai,
      model: 'nvidia/nemotron-3-ultra-550b-a55b',
      keyRef: 'nvidia',
      baseUrl: 'https://integrate.api.nvidia.com/v1',
    ),
    ModelConfig(
      id: 'nvidia-glm',
      label: 'NVIDIA GLM 5.3 Flash',
      kind: ProviderKind.openai,
      model: 'z-ai/glm-5.3-flash',
      keyRef: 'nvidia',
      baseUrl: 'https://integrate.api.nvidia.com/v1',
    ),
    // --- Custom OpenAI-compatible ---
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
/// Groq's free tier allows 8000 tokens per request/minute for most models.
int? knownRequestLimit(ModelConfig m) =>
    m.baseUrl.contains('api.groq.com') ? 8000 : null;

/// Context window (tokens) we know of for a model, or null if unknown.
/// Used to send big tasks to long-context models first.
int? knownContextWindow(ModelConfig m) {
  final id = m.model.toLowerCase();
  if (m.kind == ProviderKind.gemini) return 1000000;
  if (m.baseUrl.contains('openrouter.ai')) {
    if (id.contains('glm-5') ||
        id.contains('nemotron-3') ||
        id.contains('intellect-4')) {
      return 1000000;
    }
    if (id.contains('flint')) return 262000;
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

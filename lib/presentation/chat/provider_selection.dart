import '../../app/settings.dart';
import '../../core/errors.dart';
import '../../data/storage/router_store.dart';
import '../../data/storage/secure_store.dart';
import '../../domain/llm/gated_provider.dart';
import '../../domain/llm/llm_provider.dart';
import '../../domain/model_config.dart';
import '../../domain/routing/router.dart';
import '../../app/providers.dart';

/// Picks the worker / leader providers for a task (smart routing, fallback).
class ProviderSelector {
  const ProviderSelector(this.modelId);

  /// The model chosen in the chat header, or `auto` for smart routing.
  final String modelId;

  /// Config ids that can actually be used (key saved, model chosen).
  Future<Set<String>> usable(AppSettings s, SecureStore store) async {
    final out = <String>{};
    for (final m in s.models) {
      final key = await store.aiKey(m.keyRef);
      if (key == null || key.isEmpty) continue;
      if (m.model.isEmpty) continue;
      if (m.kind == ProviderKind.openai && m.baseUrl.isEmpty) continue;
      out.add(m.id);
    }
    return out;
  }

  Map<String, int> limits(AppSettings s) => {
    for (final m in s.models) m.id: m.dailyLimit,
  };

  /// Ordered STRONG worker model ids the app will try for [tier] (pure: also
  /// used by the settings screen to show the real routing order). Weak,
  /// light-only models are never in this list; see [weakOrder].
  static List<String> workerOrder(
    AppSettings s,
    Set<String> usable,
    TaskTier tier,
    RouterSnapshot router,
  ) {
    var ids = ModelRouter.order(
      chain: s.workerChain.where((id) => !ModelConfig.lightOnly.contains(id)).toList(),
      available: usable,
      tier: tier,
      state: router,
      dailyLimits: {for (final m in s.models) m.id: m.dailyLimit},
    );
    // Tiny per-request limits (e.g. Groq 8K) cannot hold an agent prompt:
    // keep them only for light tasks, or when nothing else is available.
    if (tier != TaskTier.light) {
      final roomy = ids.where((id) {
        final lim = knownRequestLimit(s.modelById(id));
        return lim == null || lim >= 12000;
      }).toList();
      if (roomy.isNotEmpty) ids = roomy;
      // Strong models (the leader chain) go first.
      final strong = s.leaderChain.where(ids.contains).toList();
      ids = [...strong, ...ids.where((id) => !strong.contains(id))];
    }
    // Big tasks read lots of code: try 1M-context models before the rest.
    if (tier == TaskTier.hard) ids = preferLongContext(ids, s.modelById);
    return ids;
  }

  /// Weak (light-only) models with a key: they run only after ALL strong
  /// models failed, and only with the user's approval.
  static List<String> weakOrder(AppSettings s, Set<String> usable) => [
    for (final id in s.workerChain)
      if (ModelConfig.lightOnly.contains(id) && usable.contains(id)) id,
  ];

  /// Ordered leader ids for [tier].
  static List<String> leaderOrder(
    AppSettings s,
    Set<String> usable,
    TaskTier tier,
    RouterSnapshot router,
  ) => ModelRouter.order(
    chain: s.leaderChain.where((id) => !ModelConfig.lightOnly.contains(id)).toList(),
    available: usable,
    tier: tier,
    state: router,
    dailyLimits: {for (final m in s.models) m.id: m.dailyLimit},
  );

  Future<List<LlmProvider>> workers(
    AppSettings s,
    SecureStore store,
    RouterStore router,
    TaskTier tier, {
    Future<bool> Function(String label)? askWeak,
  }) async {
    if (modelId == 'auto') {
      final ok = await usable(s, store);
      final ids = workerOrder(s, ok, tier, router);
      final weak = askWeak == null ? <String>[] : weakOrder(s, ok);
      if (ids.isEmpty && weak.isEmpty) {
        throw LlmAuthException(
          'No strong worker model is ready. Add a key and pick a model in Settings.',
        );
      }
      return [
        for (final id in ids) await buildLlmProvider(s.modelById(id), store, extraKeyRefs: s.extraKeyRefs),
        for (final id in weak)
          GatedProvider(
            await buildLlmProvider(s.modelById(id), store, extraKeyRefs: s.extraKeyRefs),
            askWeak!,
          ),
      ];
    }
    final primary = await buildLlmProvider(s.modelById(modelId), store, extraKeyRefs: s.extraKeyRefs);
    final providers = [primary];
    final fbId = s.fallbackModelId;
    if (fbId != null && fbId != modelId) {
      try {
        providers.add(await buildLlmProvider(s.modelById(fbId), store, extraKeyRefs: s.extraKeyRefs));
      } on AppException {
        // Fallback not configured; ignore.
      }
    }
    // After the chosen model (and fallback) keep going down the automatic
    // chain, so one failing model never ends the run while others are usable.
    try {
      final rest = await const ProviderSelector('auto').workers(s, store, router, tier, askWeak: askWeak);
      for (final p in rest) {
        if (!providers.any((x) => x.id == p.id)) providers.add(p);
      }
    } on AppException {
      // Nothing else usable; keep what we have.
    }
    return providers;
  }

  Future<List<LlmProvider>> leaders(
    AppSettings s,
    SecureStore store,
    RouterStore router,
    TaskTier tier,
  ) async {
    final ids = ModelRouter.order(
      chain: s.leaderChain.where((id) => !ModelConfig.lightOnly.contains(id)).toList(),
      available: await usable(s, store),
      tier: tier,
      state: router,
      dailyLimits: limits(s),
    );
    return [
      for (final id in ids) await buildLlmProvider(s.modelById(id), store, extraKeyRefs: s.extraKeyRefs),
    ];
  }
}

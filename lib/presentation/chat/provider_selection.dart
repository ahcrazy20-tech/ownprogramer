import '../../app/settings.dart';
import '../../core/errors.dart';
import '../../data/storage/router_store.dart';
import '../../data/storage/secure_store.dart';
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

  Future<List<LlmProvider>> workers(
    AppSettings s,
    SecureStore store,
    RouterStore router,
    TaskTier tier,
  ) async {
    if (modelId == 'auto') {
      var ids = ModelRouter.order(
        chain: s.workerChain,
        available: await usable(s, store),
        tier: tier,
        state: router,
        dailyLimits: limits(s),
      );
      // Tiny per-request limits (e.g. Groq 8K) cannot hold an agent prompt:
      // keep them only for light tasks, or when nothing else is available.
      if (tier != TaskTier.light) {
        final roomy = ids.where((id) {
          final lim = knownRequestLimit(s.modelById(id));
          return lim == null || lim >= 12000;
        }).toList();
        if (roomy.isNotEmpty) ids = roomy;
      }
      // Light-only models (Flash-Lite, Llama 3.3) never run code-changing
      // tasks unless nothing else is usable.
      if (tier != TaskTier.light) {
        final capable = ids.where((id) => !ModelConfig.lightOnly.contains(id)).toList();
        if (capable.isNotEmpty) ids = capable;
      }
      // Code-changing tasks: strong models (the leader chain) go first; weak
      // free-tier models stay only as the last fallback.
      if (tier != TaskTier.light) {
        final strong = s.leaderChain.where(ids.contains).toList();
        ids = [...strong, ...ids.where((id) => !strong.contains(id))];
      }
      // Big tasks read lots of code: try 1M-context models before the rest.
      if (tier == TaskTier.hard) ids = preferLongContext(ids, s.modelById);
      if (ids.isEmpty) {
        throw LlmAuthException(
          'No worker model is ready. Add a key and pick a model in Settings.',
        );
      }
      return [
        for (final id in ids) await buildLlmProvider(s.modelById(id), store, extraKeyRefs: s.extraKeyRefs),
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
      final rest = await const ProviderSelector('auto').workers(s, store, router, tier);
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
      chain: s.leaderChain,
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

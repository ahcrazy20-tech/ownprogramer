import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/model_config.dart';

class AppSettings {
  const AppSettings({
    required this.languageCode,
    required this.themeMode,
    required this.models,
    required this.defaultModelId,
    required this.fallbackModelId,
    required this.tokenBudget,
    required this.notificationsEnabled,
    required this.smartRouting,
    required this.autoMerge,
    required this.testFirst,
    required this.claudeAutoReview,
    required this.attachTrace,
    required this.compareModelId,
    required this.leaderMode,
    required this.leaderChain,
    required this.workerChain,
    required this.maxReviewRounds,
    required this.debugReviewerId,
    required this.maxDebugRounds,
    required this.extraKeyRefs,
  });
  final String languageCode; // ar | en
  final ThemeMode themeMode;
  final List<ModelConfig> models;
  final String defaultModelId;
  final String? fallbackModelId;

  /// Max tokens per chat; 0 = unlimited.
  final int tokenBudget;
  final bool notificationsEnabled;

  /// Pick the worker automatically (router) instead of one fixed model.
  final bool smartRouting;

  /// Merge the PR by itself once CI passes and all reviewers approve.
  final bool autoMerge;

  /// Worker must add tests and see CI pass before opening a PR.
  final bool testFirst;

  /// Ask Claude (via an @claude comment) to review PRs the guard flagged.
  final bool claudeAutoReview;

  /// Add the run trace to PR bodies.
  final bool attachTrace;

  /// Second planner for hard tasks; the leader picks the better plan (null = off).
  final String? compareModelId;

  /// Strong "leader" model plans and reviews; the worker does the tool calls.
  final bool leaderMode;
  final List<String> leaderChain;
  final List<String> workerChain;
  final int maxReviewRounds;

  /// Optional third role: a model with its own key that hunts real bugs after
  /// the leader approved. null = off.
  final String? debugReviewerId;
  final int maxDebugRounds;

  /// Additional saved key slots, e.g. `openrouter#2` (family before the `#`).
  final List<String> extraKeyRefs;

  ModelConfig modelById(String id) =>
      models.firstWhere((m) => m.id == id, orElse: () => models.first);

  AppSettings copyWith({
    String? languageCode,
    ThemeMode? themeMode,
    List<ModelConfig>? models,
    String? defaultModelId,
    Object? fallbackModelId = _keep,
    int? tokenBudget,
    bool? notificationsEnabled,
    bool? smartRouting,
    bool? autoMerge,
    bool? testFirst,
    bool? claudeAutoReview,
    bool? attachTrace,
    Object? compareModelId = _keep,
    bool? leaderMode,
    List<String>? leaderChain,
    List<String>? workerChain,
    int? maxReviewRounds,
    Object? debugReviewerId = _keep,
    int? maxDebugRounds,
    List<String>? extraKeyRefs,
  }) => AppSettings(
    languageCode: languageCode ?? this.languageCode,
    themeMode: themeMode ?? this.themeMode,
    models: models ?? this.models,
    defaultModelId: defaultModelId ?? this.defaultModelId,
    fallbackModelId: identical(fallbackModelId, _keep)
        ? this.fallbackModelId
        : fallbackModelId as String?,
    tokenBudget: tokenBudget ?? this.tokenBudget,
    notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
    smartRouting: smartRouting ?? this.smartRouting,
    autoMerge: autoMerge ?? this.autoMerge,
    testFirst: testFirst ?? this.testFirst,
    claudeAutoReview: claudeAutoReview ?? this.claudeAutoReview,
    attachTrace: attachTrace ?? this.attachTrace,
    compareModelId: identical(compareModelId, _keep)
        ? this.compareModelId
        : compareModelId as String?,
    leaderMode: leaderMode ?? this.leaderMode,
    leaderChain: leaderChain ?? this.leaderChain,
    workerChain: workerChain ?? this.workerChain,
    maxReviewRounds: maxReviewRounds ?? this.maxReviewRounds,
    debugReviewerId: identical(debugReviewerId, _keep)
        ? this.debugReviewerId
        : debugReviewerId as String?,
    maxDebugRounds: maxDebugRounds ?? this.maxDebugRounds,
    extraKeyRefs: extraKeyRefs ?? this.extraKeyRefs,
  );
}

const Object _keep = Object();

final prefsProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('prefsProvider must be overridden'),
);

class SettingsNotifier extends Notifier<AppSettings> {
  late SharedPreferences _p;

  static final _secondAccountSlots = [
    for (final f in ModelConfig.keyFamilies)
      for (var n = 2; n <= ModelConfig.maxKeySlots; n++) '$f#$n',
  ];

  @override
  AppSettings build() {
    _p = ref.read(prefsProvider);
    _migrateCleanV3();
    _migrateProvidersV1();
    _migrateLineupV4();
    var models = ModelConfig.defaults;
    final stored = _p.getString('models');
    if (stored != null) {
      try {
        models = ModelConfig.decodeList(stored);
        // Presets added in later versions appear automatically.
        for (final d in ModelConfig.defaults) {
          if (!models.any((m) => m.id == d.id)) {
            final at = models.indexWhere((m) => m.id == 'custom');
            models = [...models]..insert(at < 0 ? models.length : at, d);
          }
        }
      } catch (_) {}
    }
    var defaultId = _p.getString('default_model') ?? 'gemini-helium';
    if (!models.any((m) => m.id == defaultId)) {
      defaultId = models.any((m) => m.id == 'gemini-helium')
          ? 'gemini-helium'
          : models.first.id;
    }
    final rawFb = _p.getString('fallback_model');
    final fb = (rawFb == null || rawFb.isEmpty || !models.any((m) => m.id == rawFb))
        ? null
        : rawFb;
    final extraKeys = <String>{
      ...(_p.getStringList('extra_key_refs') ?? const []),
      ..._secondAccountSlots,
    }.toList();
    return AppSettings(
      languageCode: _p.getString('lang') ?? 'ar',
      themeMode: ThemeMode.values.firstWhere(
        (m) => m.name == (_p.getString('theme') ?? 'dark'),
        orElse: () => ThemeMode.dark,
      ),
      models: models,
      defaultModelId: defaultId,
      fallbackModelId: fb,
      tokenBudget: _p.getInt('token_budget') ?? 0,
      notificationsEnabled: _p.getBool('notifications') ?? true,
      smartRouting: _p.getBool('smart_routing') ?? false,
      autoMerge: _p.getBool('auto_merge') ?? false,
      testFirst: _p.getBool('test_first') ?? false,
      claudeAutoReview: _p.getBool('claude_auto_review') ?? false,
      attachTrace: _p.getBool('attach_trace') ?? true,
      compareModelId: _p.getString('compare_model'),
      leaderMode: _p.getBool('leader_mode') ?? false,
      leaderChain:
          _p.getStringList('leader_chain') ?? ModelConfig.defaultLeaderChain,
      workerChain:
          _p.getStringList('worker_chain') ?? ModelConfig.defaultWorkerChain,
      maxReviewRounds: _p.getInt('max_review_rounds') ?? 2,
      debugReviewerId: (_p.getString('debug_reviewer') ?? '').isEmpty
          ? null
          : _p.getString('debug_reviewer'),
      maxDebugRounds: _p.getInt('max_debug_rounds') ?? 1,
      extraKeyRefs: extraKeys,
    );
  }

  /// One-time clean reset to the late-2026 verified free lineup.
  /// Preserves user-added variants and edits to `custom`, resets chains and
  /// built-in presets, promotes Gemini Helium as default, and pre-registers
  /// 2nd-account key slots for automatic rotation.
  /// One-time: append the z.ai / Moonshot / NVIDIA presets to saved chains.
  void _migrateProvidersV1() {
    if (_p.getBool('providers_v1') ?? false) return;
    void add(String key, List<String> ids, String before) {
      final cur = _p.getStringList(key);
      if (cur == null) return;
      final next = List<String>.of(cur);
      for (final id in ids) {
        if (next.contains(id)) continue;
        final i = next.indexOf(before);
        i < 0 ? next.add(id) : next.insert(i, id);
      }
      _p.setStringList(key, next);
    }

    add('worker_chain', ['zai-glm', 'moonshot-kimi', 'nvidia-kimi'], 'groq');
    add('leader_chain', ['zai-glm', 'moonshot-kimi'], 'openrouter');
    _p.setBool('providers_v1', true);
  }

  /// One-time: refresh presets (verified model ids) and chains to the new
  /// strong-first lineup; user variants and the custom model are kept.
  void _migrateLineupV4() {
    if (_p.getBool('lineup_v5') ?? false) return;
    _p.setBool('models_clean_v3', false);
    _migrateCleanV3();
    _p.setBool('lineup_v4', true);
    _p.setBool('lineup_v5', true);
  }

  void _migrateCleanV3() {
    if (_p.getBool('models_clean_v3') ?? false) return;
    final variants = <ModelConfig>[];
    ModelConfig? custom;
    final stored = _p.getString('models');
    if (stored != null) {
      try {
        for (final m in ModelConfig.decodeList(stored)) {
          if (m.isVariant) {
            variants.add(m);
          } else if (m.id == 'custom') {
            custom = m;
          }
        }
      } catch (_) {}
    }
    final clean = <ModelConfig>[
      ...ModelConfig.defaults.where((m) => m.id != 'custom'),
      ...variants,
      custom ?? ModelConfig.defaults.firstWhere((m) => m.id == 'custom'),
    ];
    _p.setString('models', ModelConfig.encodeList(clean));
    _p.setStringList('leader_chain', ModelConfig.defaultLeaderChain);
    _p.setStringList('worker_chain', ModelConfig.defaultWorkerChain);

    final curDefault = _p.getString('default_model');
    if (curDefault == null ||
        curDefault.isEmpty ||
        curDefault == 'gemini' ||
        !clean.any((m) => m.id == curDefault)) {
      _p.setString('default_model', 'gemini-helium');
    }
    final curFb = _p.getString('fallback_model');
    if (curFb != null &&
        curFb.isNotEmpty &&
        !clean.any((m) => m.id == curFb)) {
      _p.remove('fallback_model');
    }
    final extraKeys = <String>{
      ...(_p.getStringList('extra_key_refs') ?? const []),
      ..._secondAccountSlots,
    }.toList();
    _p.setStringList('extra_key_refs', extraKeys);
    _p.setBool('models_clean_v3', true);
  }

  /// Resets all model presets, leader/worker chains, and default selection
  /// back to the clean recommended free-tier configuration.
  void resetModelsToDefaults() {
    final models = List<ModelConfig>.of(ModelConfig.defaults);
    final leaderChain = List<String>.of(ModelConfig.defaultLeaderChain);
    final workerChain = List<String>.of(ModelConfig.defaultWorkerChain);
    _p.setString('models', ModelConfig.encodeList(models));
    _p.setStringList('leader_chain', leaderChain);
    _p.setStringList('worker_chain', workerChain);
    _p.setString('default_model', 'gemini-helium');
    _p.remove('fallback_model');
    state = state.copyWith(
      models: models,
      leaderChain: leaderChain,
      workerChain: workerChain,
      defaultModelId: 'gemini-helium',
      fallbackModelId: null,
    );
  }

  void setLanguage(String code) {
    _p.setString('lang', code);
    state = state.copyWith(languageCode: code);
  }

  void setTheme(ThemeMode m) {
    _p.setString('theme', m.name);
    state = state.copyWith(themeMode: m);
  }

  void setDefaultModel(String id) {
    _p.setString('default_model', id);
    state = state.copyWith(defaultModelId: id);
  }

  void setFallbackModel(String? id) {
    _p.setString('fallback_model', id ?? '');
    state = state.copyWith(fallbackModelId: id);
  }

  void setTokenBudget(int tokens) {
    _p.setInt('token_budget', tokens);
    state = state.copyWith(tokenBudget: tokens);
  }

  void setNotifications(bool on) {
    _p.setBool('notifications', on);
    state = state.copyWith(notificationsEnabled: on);
  }

  void setClaudeAutoReview(bool on) {
    _p.setBool('claude_auto_review', on);
    state = state.copyWith(claudeAutoReview: on);
  }

  void setAttachTrace(bool on) {
    _p.setBool('attach_trace', on);
    state = state.copyWith(attachTrace: on);
  }

  void setTestFirst(bool on) {
    _p.setBool('test_first', on);
    state = state.copyWith(testFirst: on);
  }

  void setCompareModel(String? id) {
    if (id == null) {
      _p.remove('compare_model');
    } else {
      _p.setString('compare_model', id);
    }
    state = state.copyWith(compareModelId: id);
  }

  void setAutoMerge(bool on) {
    _p.setBool('auto_merge', on);
    state = state.copyWith(autoMerge: on);
  }

  void setSmartRouting(bool on) {
    _p.setBool('smart_routing', on);
    state = state.copyWith(smartRouting: on);
  }

  void setLeaderMode(bool on) {
    _p.setBool('leader_mode', on);
    state = state.copyWith(leaderMode: on);
  }

  void setLeaderChain(List<String> ids) {
    _p.setStringList('leader_chain', ids);
    state = state.copyWith(leaderChain: ids);
  }

  void setWorkerChain(List<String> ids) {
    _p.setStringList('worker_chain', ids);
    state = state.copyWith(workerChain: ids);
  }

  void setMaxReviewRounds(int n) {
    _p.setInt('max_review_rounds', n.clamp(0, 4));
    state = state.copyWith(maxReviewRounds: n.clamp(0, 4));
  }

  void setDebugReviewer(String? id) {
    _p.setString('debug_reviewer', id ?? '');
    state = state.copyWith(debugReviewerId: id);
  }

  void setMaxDebugRounds(int n) {
    _p.setInt('max_debug_rounds', n.clamp(0, 3));
    state = state.copyWith(maxDebugRounds: n.clamp(0, 3));
  }

  /// Reserves a new key slot for a provider family (e.g. a 2nd OpenRouter key).
  String newKeySlot(String family) {
    var n = 2;
    while (state.extraKeyRefs.contains('$family#$n')) {
      n++;
    }
    final ref = '$family#$n';
    final list = [...state.extraKeyRefs, ref];
    _p.setStringList('extra_key_refs', list);
    state = state.copyWith(extraKeyRefs: list);
    return ref;
  }

  /// Adds another model on the same provider/key (e.g. a second OpenRouter model).
  ModelConfig addVariant(ModelConfig base) {
    var n = 1;
    final baseId = base.id.split('#').first;
    while (state.models.any((m) => m.id == '$baseId#$n')) {
      n++;
    }
    final v = ModelConfig(
      id: '$baseId#$n',
      label: '${base.label.split(' #').first} #$n',
      kind: base.kind,
      model: '',
      keyRef: base.keyRef,
      baseUrl: base.baseUrl,
    );
    final list = [...state.models, v];
    _p.setString('models', ModelConfig.encodeList(list));
    state = state.copyWith(models: list);
    return v;
  }

  void removeModel(String id) {
    final list = state.models.where((m) => m.id != id).toList();
    _p.setString('models', ModelConfig.encodeList(list));
    state = state.copyWith(
      models: list,
      leaderChain: state.leaderChain.where((x) => x != id).toList(),
      workerChain: state.workerChain.where((x) => x != id).toList(),
    );
  }

  void updateModel(ModelConfig m) {
    final list = [for (final x in state.models) x.id == m.id ? m : x];
    _p.setString('models', ModelConfig.encodeList(list));
    state = state.copyWith(models: list);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

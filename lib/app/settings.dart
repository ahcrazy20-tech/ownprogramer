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

  @override
  AppSettings build() {
    _p = ref.read(prefsProvider);
    _migrateModels();
    var models = ModelConfig.defaults;
    final stored = _p.getString('models');
    if (stored != null) {
      try {
        models = ModelConfig.decodeList(stored);
        // Presets added in later versions (e.g. Mistral) appear automatically.
        for (final d in ModelConfig.defaults) {
          if (!models.any((m) => m.id == d.id)) {
            final at = models.indexWhere((m) => m.id == 'custom');
            models = [...models]..insert(at < 0 ? models.length : at, d);
          }
        }
      } catch (_) {}
    }
    _migrateChains();
    final fb = _p.getString('fallback_model');
    return AppSettings(
      languageCode: _p.getString('lang') ?? 'ar',
      themeMode: ThemeMode.values.firstWhere(
        (m) => m.name == (_p.getString('theme') ?? 'dark'),
        orElse: () => ThemeMode.dark,
      ),
      models: models,
      defaultModelId: _p.getString('default_model') ?? 'gemini',
      fallbackModelId: (fb == null || fb.isEmpty) ? null : fb,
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
      extraKeyRefs: _p.getStringList('extra_key_refs') ?? const [],
    );
  }

  /// One-time: saved leader presets move to the leader's own key slot.
  void _migrateModels() {
    if (_p.getBool('leader_key_v1') ?? false) return;
    final stored = _p.getString('models');
    if (stored != null) {
      try {
        final list = ModelConfig.decodeList(stored)
            .map(
              (m) => m.id.startsWith('lead-') && m.keyRef == 'openrouter'
                  ? m.copyWith(keyRef: ModelConfig.leaderKeyRef)
                  : m,
            )
            .toList();
        _p.setString('models', ModelConfig.encodeList(list));
      } catch (_) {}
    }
    _p.setBool('leader_key_v1', true);
  }

  /// One-time: put the stronger models added in this version at the front of
  /// chains the user already saved (new installs get them from the defaults).
  void _migrateChains() {
    if (_p.getBool('chains_v2') ?? false) return;
    List<String> merge(String key, List<String> add) {
      final old = _p.getStringList(key);
      if (old == null) return add;
      return [...add, ...old.where((id) => !add.contains(id))];
    }

    if (_p.getStringList('leader_chain') != null) {
      _p.setStringList(
        'leader_chain',
        merge('leader_chain', ['lead-glm', 'lead-nemotron-ultra']),
      );
    }
    if (_p.getStringList('worker_chain') != null) {
      _p.setStringList('worker_chain', merge('worker_chain', ['deepseek', 'gemini-hydrogen']));
    }
    _p.setBool('chains_v2', true);
    if (!(_p.getBool('chains_helium') ?? false)) {
      final w = _p.getStringList('worker_chain');
      if (w != null && !w.contains('gemini-helium')) {
        final at = w.indexOf('gemini-hydrogen');
        _p.setStringList(
          'worker_chain',
          [...w]..insert(at < 0 ? 0 : at, 'gemini-helium'),
        );
      }
      _p.setBool('chains_helium', true);
    }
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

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
    required this.leaderMode,
    required this.leaderChain,
    required this.workerChain,
    required this.maxReviewRounds,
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

  /// Strong "leader" model plans and reviews; the worker does the tool calls.
  final bool leaderMode;
  final List<String> leaderChain;
  final List<String> workerChain;
  final int maxReviewRounds;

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
    bool? leaderMode,
    List<String>? leaderChain,
    List<String>? workerChain,
    int? maxReviewRounds,
  }) =>
      AppSettings(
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
        leaderMode: leaderMode ?? this.leaderMode,
        leaderChain: leaderChain ?? this.leaderChain,
        workerChain: workerChain ?? this.workerChain,
        maxReviewRounds: maxReviewRounds ?? this.maxReviewRounds,
      );
}

const Object _keep = Object();

final prefsProvider = Provider<SharedPreferences>(
    (ref) => throw UnimplementedError('prefsProvider must be overridden'));

class SettingsNotifier extends Notifier<AppSettings> {
  late SharedPreferences _p;

  @override
  AppSettings build() {
    _p = ref.read(prefsProvider);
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
    final fb = _p.getString('fallback_model');
    return AppSettings(
      languageCode: _p.getString('lang') ?? 'ar',
      themeMode: ThemeMode.values.firstWhere(
          (m) => m.name == (_p.getString('theme') ?? 'dark'),
          orElse: () => ThemeMode.dark),
      models: models,
      defaultModelId: _p.getString('default_model') ?? 'gemini',
      fallbackModelId: (fb == null || fb.isEmpty) ? null : fb,
      tokenBudget: _p.getInt('token_budget') ?? 0,
      notificationsEnabled: _p.getBool('notifications') ?? true,
      smartRouting: _p.getBool('smart_routing') ?? false,
      leaderMode: _p.getBool('leader_mode') ?? false,
      leaderChain: _p.getStringList('leader_chain') ?? ModelConfig.defaultLeaderChain,
      workerChain: _p.getStringList('worker_chain') ?? ModelConfig.defaultWorkerChain,
      maxReviewRounds: _p.getInt('max_review_rounds') ?? 2,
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

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

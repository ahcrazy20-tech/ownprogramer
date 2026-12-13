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
  });
  final String languageCode; // ar | en
  final ThemeMode themeMode;
  final List<ModelConfig> models;
  final String defaultModelId;
  final String? fallbackModelId;

  /// Max tokens per chat; 0 = unlimited.
  final int tokenBudget;
  final bool notificationsEnabled;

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

  void updateModel(ModelConfig m) {
    final list = [for (final x in state.models) x.id == m.id ? m : x];
    _p.setString('models', ModelConfig.encodeList(list));
    state = state.copyWith(models: list);
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

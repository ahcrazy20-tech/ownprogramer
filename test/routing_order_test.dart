import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:repopilot/app/settings.dart';
import 'package:repopilot/domain/model_config.dart';
import 'package:repopilot/domain/routing/router.dart';
import 'package:repopilot/presentation/chat/provider_selection.dart';

class _Empty implements RouterSnapshot {
  @override
  DateTime? cooldownUntil(String modelId) => null;
  @override
  (int, int) record(String modelId, TaskTier tier) => (0, 0);
  @override
  int usedToday(String modelId) => 0;
}

AppSettings _settings() => AppSettings(
  languageCode: 'ar',
  themeMode: ThemeMode.dark,
  models: ModelConfig.defaults,
  defaultModelId: 'gemini-helium',
  fallbackModelId: null,
  tokenBudget: 0,
  notificationsEnabled: false,
  smartRouting: true,
  autoMerge: false,
  testFirst: false,
  claudeAutoReview: false,
  attachTrace: true,
  compareModelId: null,
  leaderMode: true,
  leaderChain: ModelConfig.defaultLeaderChain,
  workerChain: ModelConfig.defaultWorkerChain,
  maxReviewRounds: 2,
  debugReviewerId: null,
  maxDebugRounds: 1,
  extraKeyRefs: const [],
);

void main() {
  test('code tasks put strong models first and keep lite models out', () {
    final all = ModelConfig.defaults.map((m) => m.id).toSet();
    final order = ProviderSelector.workerOrder(_settings(), all, TaskTier.standard, _Empty());
    expect(order.first, 'nvidia-kimi');
    expect(order, isNot(contains('gemini-lite')));
    expect(order, isNot(contains('groq-llama')));
    final light = ProviderSelector.workerOrder(_settings(), all, TaskTier.light, _Empty());
    expect(light, contains('gemini-lite'));
    expect(light.first, isNot('gemini-lite'));
    expect(light.last, anyOf('gemini-lite', 'groq-llama'));
  });

  test('models without a key are not in the order', () {
    final order = ProviderSelector.workerOrder(
      _settings(),
      {'gemini-helium', 'gemini-lite'},
      TaskTier.hard,
      _Empty(),
    );
    expect(order, ['gemini-helium']);
  });
}

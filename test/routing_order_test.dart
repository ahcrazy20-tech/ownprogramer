import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:repopilot/core/errors.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/llm/gated_provider.dart';
import 'package:repopilot/domain/llm/key_test.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/app/settings.dart';
import 'package:repopilot/domain/model_config.dart';
import 'package:repopilot/domain/routing/router.dart';
import 'package:repopilot/presentation/chat/provider_selection.dart';

import 'support/fakes.dart';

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
    expect(light, isNot(contains('gemini-lite')));
    expect(light, isNot(contains('groq-llama')));
    expect(ProviderSelector.weakOrder(_settings(), all), ['groq-llama', 'gemini-lite']);
  });

  test('both real traces get a strong first model, never a weak one', () {
    final all = ModelConfig.defaults.map((m) => m.id).toSet();
    for (final text in ['تمام ابدا', 'الغي شغل pr 20 وعيد المهمه']) {
      final tier = TaskClassifier.classifyInContext(text, [
        'ضيف حماية ضد إلغاء التثبيت',
        text,
      ]);
      final order = ProviderSelector.workerOrder(_settings(), all, tier, _Empty());
      expect(order.first, 'nvidia-kimi', reason: text);
      expect(order.toSet().intersection(ModelConfig.lightOnly), isEmpty, reason: text);
    }
    // Even with no continuation context the weak models stay out.
    final alone = ProviderSelector.workerOrder(
      _settings(), all, TaskClassifier.classify('الغي شغل pr 20 وعيد المهمه'), _Empty());
    expect(alone.first, 'nvidia-kimi');
  });

  test('a gated weak model needs approval', () async {
    final inner = FakeLlm([
      [const TextChunk('weak')],
    ]);
    final denied = GatedProvider(inner, (_) async => false);
    await expectLater(
      denied.stream(systemPrompt: 's', messages: [ChatMessage.user('x')], tools: const []).toList(),
      throwsA(isA<LlmException>()),
    );
    expect(inner.calls, 0);
    final ok = GatedProvider(inner, (_) async => true);
    final out = await ok
        .stream(systemPrompt: 's', messages: [ChatMessage.user('x')], tools: const [])
        .toList();
    expect(out.whereType<TextChunk>().single.text, 'weak');
  });

  test('key test tells upstream errors from per-minute and daily limits', () async {
    Future<KeyTestStatus> run(Object e) async =>
        (await testProvider(FakeLlm([e]))).status;
    expect(await run(QuotaException('x', upstream: true)), KeyTestStatus.upstream);
    expect(await run(QuotaException('x', daily: true)), KeyTestStatus.noBalance);
    expect(await run(QuotaException('x')), KeyTestStatus.rateLimit);
    expect(await run(LlmAuthException('bad')), KeyTestStatus.badKey);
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

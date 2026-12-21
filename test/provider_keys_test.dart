import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/llm/key_rotation.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/model_config.dart';

import 'support/fakes.dart';

Future<List<LlmChunk>> run(LlmProvider p) => p
    .stream(systemPrompt: 's', messages: [ChatMessage.user('x')], tools: const [])
    .toList();

void main() {
  group('key cooldown', () {
    test('a key that hit quota is skipped until its cooldown ends', () async {
      final t = DateTime(2026, 12, 21, 12);
      final k1 = FakeLlm([quota()]);
      final k2 = FakeLlm([
        [const TextChunk('a')],
        [const TextChunk('b')],
        [const TextChunk('c')],
      ]);
      final p = KeyRotatingProvider([k1, k2], now: () => t);
      await run(p);
      await run(p);
      expect(k1.calls, 1);
      expect(p.currentIndex, 1);
    });

    test('with every key cooling down they are all tried again', () async {
      final t = DateTime(2026, 12, 21, 12);
      final k1 = FakeLlm([
        quota(),
        [const TextChunk('back')],
      ]);
      final k2 = FakeLlm([quota()]);
      final p = KeyRotatingProvider([k1, k2], now: () => t);
      await expectLater(run(p), throwsA(anything));
      final out = await run(p);
      expect(out.whereType<TextChunk>().single.text, 'back');
    });
  });

  group('provider presets', () {
    test('z.ai, Moonshot and NVIDIA presets use their own key families', () {
      for (final id in ['zai-glm', 'moonshot-kimi', 'nvidia-kimi']) {
        final m = ModelConfig.defaults.firstWhere((m) => m.id == id);
        expect(m.kind, ProviderKind.openai);
        expect(m.baseUrl, startsWith('https://'));
        expect(ModelConfig.keyFamilies, contains(m.keyFamily));
      }
      expect(ModelConfig.maxKeySlots, 4);
    });

    test('Gemini and OpenRouter stay ahead of the new providers', () {
      final w = ModelConfig.defaultWorkerChain;
      expect(w.first, 'gemini-helium');
      expect(w.indexOf('openrouter'), lessThan(w.indexOf('zai-glm')));
      for (final id in [...w, ...ModelConfig.defaultLeaderChain]) {
        expect(ModelConfig.defaults.any((m) => m.id == id), isTrue, reason: id);
      }
    });
  });
}

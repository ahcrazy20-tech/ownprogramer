import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/model_config.dart';

void main() {
  modelPlanTests();
  keyAndHydrogenTests();
  test('DeepSeek preset is an OpenAI-compatible model with its own key ref', () {
    final m = ModelConfig.defaults.firstWhere((p) => p.id == 'deepseek');
    expect(m.kind, ProviderKind.openai);
    expect(m.baseUrl, 'https://api.deepseek.com/v1');
    expect(m.keyRef, 'deepseek');
    expect(m.model, isNotEmpty);
  });
}

void modelPlanTests() {
  group('model plan', () {
    test('GLM 5.3 leads the leader chain and is a defined preset', () {
      expect(ModelConfig.defaultLeaderChain.first, 'lead-glm');
      final glm = ModelConfig.defaults.firstWhere((m) => m.id == 'lead-glm');
      expect(glm.model, 'z-ai/glm-5.3:free');
      for (final id in ModelConfig.defaultLeaderChain) {
        expect(ModelConfig.defaults.any((m) => m.id == id), isTrue, reason: id);
      }
    });

    test('DeepSeek leads the worker chain', () {
      expect(ModelConfig.defaultWorkerChain.first, 'deepseek');
    });

    test('long-context models are moved first, order kept', () {
      ModelConfig by(String id) =>
          ModelConfig.defaults.firstWhere((m) => m.id == id);
      final out = preferLongContext(
        ['groq', 'nvidia', 'deepseek', 'gemini-lite'],
        by,
      );
      expect(out, ['deepseek', 'gemini-lite', 'groq', 'nvidia']);
    });
  });
}

void keyAndHydrogenTests() {
  group('leader key + hydrogen', () {
    test('leader presets use their own OpenRouter key slot', () {
      for (final m in ModelConfig.leaderPresets) {
        expect(m.keyRef, ModelConfig.leaderKeyRef);
        expect(m.keyFamily, 'openrouter');
      }
    });
    test('Gemini 4 Hydrogen preset exists and is a worker', () {
      final m = ModelConfig.defaults.firstWhere(
        (p) => p.id == 'gemini-hydrogen',
      );
      expect(m.model, 'gemini-4-hydrogen');
      expect(ModelConfig.defaultWorkerChain, contains('gemini-hydrogen'));
    });
  });
}

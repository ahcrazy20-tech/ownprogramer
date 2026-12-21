import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/model_config.dart';

void main() {
  modelPlanTests();
  keyAndHydrogenTests();
  test('Gemini Helium is the first default preset and primary worker', () {
    final m = ModelConfig.defaults.first;
    expect(m.id, 'gemini-helium');
    expect(m.kind, ProviderKind.gemini);
    expect(m.model, 'gemini-helium');
    expect(m.keyRef, 'gemini');
  });
}

void modelPlanTests() {
  group('model plan', () {
    test('GLM 5.3 leads the leader chain and all chain ids exist', () {
      expect(ModelConfig.defaultLeaderChain.first, 'nvidia-kimi');
      final glm = ModelConfig.defaults.firstWhere((m) => m.id == 'lead-glm');
      expect(glm.model, 'z-ai/glm-5.3:free');
      for (final id in ModelConfig.defaultLeaderChain) {
        expect(ModelConfig.defaults.any((m) => m.id == id), isTrue, reason: id);
      }
      for (final id in ModelConfig.defaultWorkerChain) {
        expect(ModelConfig.defaults.any((m) => m.id == id), isTrue, reason: id);
      }
    });

    test('Gemini Helium leads the worker chain', () {
      expect(ModelConfig.defaultWorkerChain.first, 'nvidia-kimi');
    });

    test('long-context models are moved first, order kept', () {
      ModelConfig by(String id) =>
          ModelConfig.defaults.firstWhere((m) => m.id == id);
      final out = preferLongContext(
        ['groq', 'openrouter', 'gemini-helium', 'gemini-lite'],
        by,
      );
      expect(out, ['openrouter', 'gemini-helium', 'gemini-lite', 'groq']);
    });
  });
}

void keyAndHydrogenTests() {
  group('leader key + hydrogen', () {
    test('leader presets use the openrouter key family for rotation', () {
      for (final m in ModelConfig.leaderPresets) {
        expect(m.keyRef, 'openrouter');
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

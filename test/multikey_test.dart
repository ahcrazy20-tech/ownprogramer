import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/model_config.dart';

void main() {
  test('2nd-account key slots resolve to the same provider family', () {
    final gemini = ModelConfig.defaults.firstWhere(
      (p) => p.id == 'gemini-helium',
    );
    final openrouter = ModelConfig.defaults.firstWhere(
      (p) => p.id == 'openrouter',
    );
    final groq = ModelConfig.defaults.firstWhere((p) => p.id == 'groq');
    expect(gemini.copyWith(keyRef: 'gemini#2').keyFamily, 'gemini');
    expect(openrouter.copyWith(keyRef: 'openrouter#2').keyFamily, 'openrouter');
    expect(groq.copyWith(keyRef: 'groq#2').keyFamily, 'groq');
  });
}

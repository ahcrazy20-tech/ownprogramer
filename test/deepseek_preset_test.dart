import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/model_config.dart';

void main() {
  test('DeepSeek preset is an OpenAI-compatible model with its own key ref', () {
    final m = ModelConfig.defaults.firstWhere((p) => p.id == 'deepseek');
    expect(m.kind, ProviderKind.openai);
    expect(m.baseUrl, 'https://api.deepseek.com/v1');
    expect(m.keyRef, 'deepseek');
    expect(m.model, isNotEmpty);
  });
}

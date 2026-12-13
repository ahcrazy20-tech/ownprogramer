import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/model_config.dart';

void main() {
  test('sambanova preset exists and key families resolve', () {
    final m = ModelConfig.defaults.firstWhere((p) => p.id == 'sambanova');
    expect(m.baseUrl, contains('sambanova.ai'));
    expect(m.copyWith(keyRef: 'sambanova#2').keyFamily, 'sambanova');
  });
}

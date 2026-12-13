import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/model_config.dart';
import 'package:repopilot/domain/status_question.dart';

void main() {
  test('status questions are recognised, tasks are not', () {
    for (final q in [
      'مين القائد ومين العامل',
      'مين الموديل اللي شغال معايا',
      'ايه الموديل الحالي؟',
      'Who is the leader here?',
      'which model are you using',
    ]) {
      expect(isStatusQuestion(q), isTrue, reason: q);
    }
    for (final q in [
      'ضيف slider لحجم الخط في الشاشة',
      'Fix the login bug in the leader board screen and add tests for all of the model classes please',
      '',
    ]) {
      expect(isStatusQuestion(q), isFalse, reason: q);
    }
  });

  test('GitHub Models is a default OpenAI-compatible provider', () {
    final m = ModelConfig.defaults.firstWhere((m) => m.id == 'github-models');
    expect(m.baseUrl, 'https://models.github.ai/inference');
    expect(knownRequestLimit(m), 8000);
  });
}

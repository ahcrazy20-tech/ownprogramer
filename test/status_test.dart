import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/model_config.dart';
import 'package:repopilot/domain/status_question.dart';

void main() {
  mergeTests();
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

  test('Retired GitHub Models removed; Groq free preset has 8000 token limit', () {
    expect(
      ModelConfig.defaults.any((m) => m.id == 'github-models'),
      isFalse,
    );
    final groq = ModelConfig.defaults.firstWhere((m) => m.id == 'groq');
    expect(groq.baseUrl, 'https://api.groq.com/openai/v1');
    expect(knownRequestLimit(groq), 8000);
  });
}

void mergeTests() {
  test('merge requests are recognised, questions and past tense are not', () {
    for (final q in ['ادمج', 'ادمجها', 'يلا ادمج', 'merge', 'Merge it!', 'ادمج دلوقتي']) {
      expect(isMergeRequest(q), isTrue, reason: q);
    }
    for (final q in [
      'دمجت اول مينجح بناء قولي',
      'هل ادمج؟',
      'ضيف شاشة جديدة وادمج التغييرات بعد ما تخلص وكمان اعمل اختبارات للكود كله',
      'what does merge do?',
    ]) {
      expect(isMergeRequest(q), isFalse, reason: q);
    }
  });
}

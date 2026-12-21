import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/routing/router.dart';
import 'package:repopilot/domain/tools/edit_guards.dart';

void main() {
  classifierRedoTests();
  group('classifyInContext', () {
    test('a bare "go" inherits the tier of the earlier edit request', () {
      const task = 'ضيف حماية ضد إلغاء التثبيت في التطبيق وكمان migrate للاختبارات';
      expect(TaskClassifier.classifyInContext('تمام ابدا', [task, 'تمام ابدا']),
          isNot(TaskTier.light));
      expect(TaskClassifier.classifyInContext('continue', [task, 'continue']),
          isNot(TaskTier.light));
    });

    test('a real question stays light', () {
      expect(TaskClassifier.classifyInContext('what does this app do?', ['add a button', 'what does this app do?']),
          TaskTier.light);
    });

    test('continuation with no earlier task stays light', () {
      expect(TaskClassifier.classifyInContext('continue', ['continue']), TaskTier.light);
    });
  });

  group('testFileProblem', () {
    const oldT = '''
void main() {
  classifierRedoTests();
  test('a', () { expect(1, 1); });
  test('b', () { expect(2, 2); });
  test('c', () { expect(3, 3); });
  test('d', () { expect(4, 4); });
}
''';
    test('looksLikeTestFile', () {
      expect(looksLikeTestFile('app/src/test/java/x/CooldownManagerTest.java'), isTrue);
      expect(looksLikeTestFile('test/foo_test.dart'), isTrue);
      expect(looksLikeTestFile('lib/foo.dart'), isFalse);
    });

    test('blocks editing an unread test file', () {
      expect(
        testFileProblem(path: 'test/a_test.dart', oldText: oldT, newText: '$oldT// x', wasRead: false, allowRemoval: false),
        contains('not read'),
      );
    });

    test('blocks shrinking tests even when read', () {
      const newT = "void main() { test('a', () {}); }\n";
      expect(
        testFileProblem(path: 'test/a_test.dart', oldText: oldT, newText: newT, wasRead: true, allowRemoval: false),
        contains('shrinks'),
      );
    });

    test('blocks deleting a test file', () {
      expect(
        testFileProblem(path: 'test/a_test.dart', oldText: oldT, newText: null, wasRead: true, allowRemoval: false),
        isNotNull,
      );
    });

    test('allows adding tests after reading, and removal when the user asked', () {
      expect(
        testFileProblem(path: 'test/a_test.dart', oldText: oldT, newText: "$oldT\ntest('e', () {});\n", wasRead: true, allowRemoval: false),
        isNull,
      );
      expect(
        testFileProblem(path: 'test/a_test.dart', oldText: oldT, newText: null, wasRead: true, allowRemoval: true),
        isNull,
      );
      expect(intentAllowsTestRemoval('please delete the tests'), isTrue);
      expect(intentAllowsTestRemoval('add a feature'), isFalse);
    });

    test('new test files are unrestricted', () {
      expect(
        testFileProblem(path: 'test/new_test.dart', oldText: null, newText: 'x', wasRead: false, allowRemoval: false),
        isNull,
      );
    });
  });
}

void classifierRedoTests() {
  group('redo / cancel requests are code tasks', () {
    for (final t in [
      'الغي شغل pr 20 وعيد المهمه',
      'تمام صلح',
      'revert the last change',
      'redo the task',
    ]) {
      test(t, () => expect(TaskClassifier.classify(t), isNot(TaskTier.light)));
    }
  });
}

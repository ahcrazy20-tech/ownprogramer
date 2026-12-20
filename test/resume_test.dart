import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/storage/local_stores.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/presentation/chat/chat_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('historyInterrupted', () {
    test('empty chat and a finished answer are not interrupted', () {
      expect(historyInterrupted([]), isFalse);
      expect(
        historyInterrupted([
          ChatMessage.user('fix it'),
          ChatMessage(role: ChatRole.assistant, text: 'Done.'),
        ]),
        isFalse,
      );
    });

    test('a request nobody answered is interrupted', () {
      expect(historyInterrupted([ChatMessage.user('fix it')]), isTrue);
    });

    test('stopping after a tool result is interrupted, notes are ignored', () {
      final h = [
        ChatMessage.user('fix it'),
        ChatMessage(role: ChatRole.tool, text: 'ok', toolCallId: 'c'),
        ChatMessage.note('info'),
      ];
      expect(historyInterrupted(h), isTrue);
    });

    test('a final answer followed by the app report is complete', () {
      final h = [
        ChatMessage.user('fix it'),
        ChatMessage(role: ChatRole.assistant, text: 'Done.'),
        ChatMessage.note('🟢 report'),
      ];
      expect(historyInterrupted(h), isFalse);
    });
  });

  test('branch and PR of a chat survive a restart, clear forgets them', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ChatStore(await SharedPreferences.getInstance());
    expect(store.loadSession('me/app').branch, isNull);
    await store.saveSession('me/app', 'ai/task', 7);
    final s = store.loadSession('me/app');
    expect(s.branch, 'ai/task');
    expect(s.pr, 7);
    expect(store.loadSession('me/other').branch, isNull);
    await store.clear('me/app');
    expect(store.loadSession('me/app').branch, isNull);
    await store.saveSession('me/app', null, null);
    expect(store.loadSession('me/app').pr, isNull);
  });
}

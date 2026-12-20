import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/agent/history_compactor.dart';
import 'package:repopilot/domain/chat.dart';

List<ChatMessage> _turn(int results, int size) {
  final h = <ChatMessage>[ChatMessage.user('big task')];
  for (var i = 0; i < results; i++) {
    final c = ToolCall(id: 'c$i', name: 'read_file', args: {'path': 'f$i'});
    h.add(ChatMessage(role: ChatRole.assistant, toolCalls: [c]));
    h.add(ChatMessage.toolResult(c, 'x' * size));
  }
  return h;
}

void main() {
  test('a short current turn is sent complete', () {
    final h = _turn(4, 5000);
    final out = HistoryCompactor().compact(h);
    expect(out.where((m) => m.role == ChatRole.tool).every((m) => m.text.length == 5000), isTrue);
  });

  test('a long current turn keeps only the newest results whole', () {
    final h = _turn(10, 10000); // 100K chars of results
    final out = HistoryCompactor().compact(h);
    final tools = out.where((m) => m.role == ChatRole.tool).toList();
    expect(tools.length, 10);
    for (final m in tools.take(7)) {
      expect(m.text.length, lessThan(1100));
      expect(m.text, contains('shortened'));
    }
    for (final m in tools.skip(7)) {
      expect(m.text.length, 10000);
    }
    // Pairing is intact and the stored transcript is untouched.
    expect(out.length, h.length);
    expect(h[2].text.length, 10000);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/chat_export.dart';

void main() {
  test(
    'exports a readable Markdown transcript without tool output or secrets',
    () {
      final md = exportChatMarkdown(
        [
          ChatMessage.user(
            'fix login, my token is ghp_abcdefghijklmnopqrstuvwxyz0123456789AB',
          ),
          ChatMessage(
            role: ChatRole.assistant,
            text: 'Looking.',
            toolCalls: [
              ToolCall(
                id: '1',
                name: 'read_file',
                args: {'path': 'lib/a.dart'},
              ),
            ],
          ),
          ChatMessage(
            role: ChatRole.tool,
            text: 'SECRET FILE CONTENT',
            toolCallId: '1',
          ),
          ChatMessage.note('Review ok'),
          ChatMessage.hiddenUser('internal nudge'),
        ],
        repo: 'me/app',
        branch: 'ai/fix',
        prNumber: 7,
      );
      expect(md, contains('# RepoPilot session: me/app'));
      expect(md, contains('Branch: `ai/fix`'));
      expect(md, contains('PR: #7'));
      expect(md, contains('`read_file` lib/a.dart'));
      expect(md, contains('> Review ok'));
      expect(md, isNot(contains('SECRET FILE CONTENT')));
      expect(md, isNot(contains('internal nudge')));
      expect(md, isNot(contains('ghp_abcdefghijklmnopqrstuvwxyz')));
    },
  );
}

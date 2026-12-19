import '../core/redact.dart';
import 'chat.dart';

/// Renders a chat as Markdown to share or keep (tool calls are one line each,
/// tool output is left out, secrets are redacted).
String exportChatMarkdown(
  List<ChatMessage> messages, {
  required String repo,
  String? branch,
  int? prNumber,
}) {
  final b = StringBuffer('# RepoPilot session: $repo\n\n');
  if (branch != null) b.writeln('- Branch: `$branch`');
  if (prNumber != null) b.writeln('- PR: #$prNumber');
  if (branch != null || prNumber != null) b.writeln();
  for (final m in messages) {
    if (m.hidden) continue;
    switch (m.role) {
      case ChatRole.user:
        b.writeln(
          '## 🧑 You\n\n${redact(m.text)}${m.imageCount > 0 ? '\n\n📷 ×${m.imageCount}' : ''}\n',
        );
      case ChatRole.assistant:
        if (m.text.trim().isNotEmpty) {
          b.writeln('## 🤖 RepoPilot\n\n${redact(m.text)}\n');
        }
        for (final c in m.toolCalls) {
          final arg =
              c.args['path'] ??
              c.args['query'] ??
              c.args['symbol'] ??
              c.args['title'] ??
              c.args['name'] ??
              '';
          b.writeln('- 🔧 `${c.name}` ${redact('$arg')}'.trimRight());
        }
        if (m.toolCalls.isNotEmpty) b.writeln();
      case ChatRole.note:
        b.writeln('> ${redact(m.text).replaceAll('\n', '\n> ')}\n');
      case ChatRole.tool:
        break;
    }
  }
  return b.toString().trimRight();
}

import '../chat.dart';

/// Shrinks the history that is SENT to the model (the stored transcript is
/// untouched). Every model call re-sends the whole conversation, so old file
/// dumps are the biggest token sink. Results from previous user turns are cut
/// down; the current turn stays complete.
class HistoryCompactor {
  HistoryCompactor({
    this.maxOldToolChars = 500,
    this.maxOldArgChars = 400,
    this.maxOldMessages = 60,
  });

  final int maxOldToolChars;
  final int maxOldArgChars;
  final int maxOldMessages;

  List<ChatMessage> compact(List<ChatMessage> history) {
    history = [
      for (final m in history)
        if (m.role != ChatRole.note) m,
    ];
    final lastUser = history.lastIndexWhere((m) => m.role == ChatRole.user);
    if (lastUser <= 0) return List.of(history);

    var old = history.sublist(0, lastUser);
    final current = history.sublist(lastUser);

    // Drop the oldest messages, restarting at a user message so tool-call /
    // tool-result pairs are never split.
    if (old.length > maxOldMessages) {
      var start = old.length - maxOldMessages;
      while (start < old.length && old[start].role != ChatRole.user) {
        start++;
      }
      old = old.sublist(start);
    }

    return [...old.map(_shrink).map(_dropImages), ...current];
  }

  /// Screenshots are only worth their tokens in the turn that sent them.
  ChatMessage _dropImages(ChatMessage m) => m.images.isEmpty
      ? m
      : ChatMessage(
          role: m.role,
          text: m.text,
          imageCount: m.imageCount,
          at: m.at,
        );

  ChatMessage _shrink(ChatMessage m) {
    switch (m.role) {
      case ChatRole.tool:
        if (m.text.length <= maxOldToolChars) return m;
        return ChatMessage(
          role: ChatRole.tool,
          text:
              '${m.text.substring(0, maxOldToolChars)}\n'
              '[older result shortened to save tokens; call the tool again if you need the rest]',
          toolCallId: m.toolCallId,
          toolName: m.toolName,
          isError: m.isError,
          at: m.at,
        );
      case ChatRole.assistant:
        if (m.toolCalls.isEmpty) return m;
        return ChatMessage(
          role: ChatRole.assistant,
          text: m.text,
          at: m.at,
          toolCalls: [
            for (final c in m.toolCalls)
              ToolCall(
                id: c.id,
                name: c.name,
                args: _shrinkArgs(c.args) as Map<String, dynamic>,
                meta: c.meta,
              ),
          ],
        );
      case ChatRole.user:
      case ChatRole.note:
        return m;
    }
  }

  Object? _shrinkArgs(Object? v) {
    if (v is String) {
      return v.length > maxOldArgChars
          ? '${v.substring(0, maxOldArgChars)}…[shortened]'
          : v;
    }
    if (v is List) return v.map(_shrinkArgs).toList();
    if (v is Map) {
      return <String, dynamic>{
        for (final e in v.entries) e.key as String: _shrinkArgs(e.value),
      };
    }
    return v;
  }
}

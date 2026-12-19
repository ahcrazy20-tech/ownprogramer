import 'dart:convert';

import '../chat.dart';

/// Shrinks the history that is SENT to the model (the stored transcript is
/// untouched). Every model call re-sends the whole conversation, so old file
/// dumps are the biggest token sink. Results from previous user turns are cut
/// down. The current turn stays complete until its tool results grow past
/// [currentTurnLimitChars]; then only the most recent [keepRecentResults]
/// stay whole and earlier ones are cut to [maxCurrentOldToolChars].
class HistoryCompactor {
  HistoryCompactor({
    this.maxOldToolChars = 500,
    this.maxOldArgChars = 400,
    this.maxOldMessages = 60,
    this.currentTurnLimitChars = 60000,
    this.keepRecentResults = 3,
    this.maxCurrentOldToolChars = 800,
  });

  final int maxOldToolChars;
  final int maxOldArgChars;
  final int maxOldMessages;
  final int currentTurnLimitChars;
  final int keepRecentResults;
  final int maxCurrentOldToolChars;

  List<ChatMessage> compact(List<ChatMessage> history) {
    history = [
      for (final m in history)
        if (m.role != ChatRole.note) m,
    ];
    final lastUser = history.lastIndexWhere((m) => m.role == ChatRole.user);
    if (lastUser < 0) return List.of(history);
    if (lastUser == 0) return _shrinkCurrent(history);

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

    return [
      ...old.map(_shrink).map(_dropImages),
      ..._shrinkCurrent(current),
    ];
  }

  /// Inside one long turn the model re-reads everything on every request.
  /// Once tool results of this turn exceed the limit, older ones are cut
  /// (the newest [keepRecentResults] stay complete).
  List<ChatMessage> _shrinkCurrent(List<ChatMessage> current) {
    var total = 0;
    final toolIdx = <int>[];
    for (var i = 0; i < current.length; i++) {
      if (current[i].role == ChatRole.tool) {
        total += current[i].text.length;
        toolIdx.add(i);
      }
    }
    if (total <= currentTurnLimitChars || toolIdx.length <= keepRecentResults) {
      return List.of(current);
    }
    final cutUpTo = toolIdx.length - keepRecentResults;
    final cut = toolIdx.take(cutUpTo).toSet();
    return [
      for (var i = 0; i < current.length; i++)
        if (cut.contains(i) &&
            current[i].text.length > maxCurrentOldToolChars)
          ChatMessage(
            role: ChatRole.tool,
            text:
                '${current[i].text.substring(0, maxCurrentOldToolChars)}\n'
                '[earlier result shortened to save tokens; use read_file with '
                'start_line/end_line to see a specific part again]',
            toolCallId: current[i].toolCallId,
            toolName: current[i].toolName,
            isError: current[i].isError,
            at: current[i].at,
          )
        else
          current[i],
    ];
  }

  static int _chars(List<ChatMessage> l) {
    var n = 0;
    for (final m in l) {
      n += m.text.length;
      for (final c in m.toolCalls) {
        n += c.name.length + jsonEncode(c.args).length;
      }
    }
    return n;
  }

  ChatMessage _cut(ChatMessage m, int keep) {
    if (m.role != ChatRole.tool || m.text.length <= keep) return m;
    return ChatMessage(
      role: ChatRole.tool,
      text: '${m.text.substring(0, keep)}\n'
          '[shortened to fit the model\'s request size limit; use read_file with '
          'start_line/end_line to see a specific part]',
      toolCallId: m.toolCallId,
      toolName: m.toolName,
      isError: m.isError,
      at: m.at,
    );
  }

  /// Makes [msgs] fit in about [budgetChars] characters (a request-size limit
  /// of the provider). Oldest tool results are cut first, then old messages
  /// are dropped; the newest user message and what follows it is kept.
  List<ChatMessage> fit(List<ChatMessage> msgs, int budgetChars) {
    var out = List.of(msgs);
    if (_chars(out) <= budgetChars) return out;
    for (final keep in [1500, 600, 200]) {
      for (var i = 0; i < out.length && _chars(out) > budgetChars; i++) {
        out[i] = _cut(out[i], keep);
      }
      if (_chars(out) <= budgetChars) return out;
    }
    // Drop whole old turns (restart at a user message so pairs stay intact).
    final lastUser = out.lastIndexWhere((m) => m.role == ChatRole.user);
    var start = 0;
    while (_chars(out.sublist(start)) > budgetChars) {
      var next = start + 1;
      while (next < lastUser && out[next].role != ChatRole.user) {
        next++;
      }
      if (next >= lastUser) break;
      start = next;
    }
    out = out.sublist(start);
    // Last resort: squeeze everything that is still a tool result.
    for (final keep in [100, 0]) {
      if (_chars(out) <= budgetChars) break;
      for (var i = 0; i < out.length; i++) {
        out[i] = _cut(out[i], keep);
      }
    }
    return out;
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

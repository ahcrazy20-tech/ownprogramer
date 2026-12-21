import 'dart:convert';

import '../chat.dart';

enum ContextLevel { healthy, watch, critical }

class ContextStats {
  const ContextStats({
    required this.totalTokens,
    required this.budgetTokens,
    required this.userTokens,
    required this.assistantTokens,
    required this.toolTokens,
    required this.imageTokens,
    required this.messageCount,
  });

  final int totalTokens;
  final int budgetTokens;
  final int userTokens;
  final int assistantTokens;
  final int toolTokens;
  final int imageTokens;
  final int messageCount;

  double get ratio =>
      budgetTokens <= 0 ? 0 : (totalTokens / budgetTokens).clamp(0.0, 1.0);

  int get percent => (ratio * 100).round();

  ContextLevel get level {
    if (ratio >= 0.75) return ContextLevel.critical;
    if (ratio >= 0.50) return ContextLevel.watch;
    return ContextLevel.healthy;
  }

  /// Rough human-readable format like `"6.2K"` or `"420"`.
  static String formatTokens(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
    return '$n';
  }
}

class CompressResult {
  const CompressResult({
    required this.messages,
    required this.beforeTokens,
    required this.afterTokens,
  });

  final List<ChatMessage> messages;
  final int beforeTokens;
  final int afterTokens;

  int get savedTokens =>
      beforeTokens > afterTokens ? beforeTokens - afterTokens : 0;

  int get savedPercent =>
      beforeTokens <= 0 ? 0 : ((savedTokens / beforeTokens) * 100).round();
}

/// Estimates live context size and compresses old tool dumps / images to save
/// free-tier tokens while keeping tool-call/result pairs intact.
class ContextMonitor {
  /// ~3.6 chars per token is a practical average across code, JSON, and Arabic.
  static int estimateTokens(String text) =>
      text.isEmpty ? 0 : (text.length / 3.6).ceil();

  /// Rough overhead for a base64-encoded image sent to a vision model.
  static const int imageTokenEstimate = 850;

  static ContextStats measure(
    List<ChatMessage> messages, {
    int budgetTokens = 32000,
    int systemOverheadTokens = 1200,
  }) {
    var user = 0;
    var assistant = 0;
    var tool = 0;
    var images = 0;

    for (final m in messages) {
      if (m.role == ChatRole.note) continue;
      if (m.images.isNotEmpty) {
        images += m.images.length * imageTokenEstimate;
      }
      final t = estimateTokens(m.text);
      switch (m.role) {
        case ChatRole.user:
          user += t;
        case ChatRole.assistant:
          assistant += t;
          for (final c in m.toolCalls) {
            assistant += estimateTokens(c.name) + estimateTokens(jsonEncode(c.args));
          }
        case ChatRole.tool:
          tool += t;
        case ChatRole.note:
          break;
      }
    }

    final total = systemOverheadTokens + user + assistant + tool + images;
    return ContextStats(
      totalTokens: total,
      budgetTokens: budgetTokens,
      userTokens: user,
      assistantTokens: assistant,
      toolTokens: tool,
      imageTokens: images,
      messageCount: messages.length,
    );
  }

  /// Compresses older turns aggressively while leaving the most recent
  /// [keepRecentMessages] messages intact so the model retains active focus.
  static CompressResult compress(
    List<ChatMessage> messages, {
    int keepRecentMessages = 6,
    int maxOldToolChars = 320,
    int maxOldArgChars = 240,
    int budgetTokens = 32000,
  }) {
    final before = measure(messages, budgetTokens: budgetTokens).totalTokens;
    if (messages.length <= keepRecentMessages) {
      return CompressResult(
        messages: List.of(messages),
        beforeTokens: before,
        afterTokens: before,
      );
    }

    final cutoff = messages.length - keepRecentMessages;
    final out = <ChatMessage>[];

    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (i >= cutoff) {
        out.add(m);
        continue;
      }
      if (m.role == ChatRole.tool && m.text.length > maxOldToolChars) {
        out.add(
          ChatMessage(
            role: m.role,
            text:
                '${m.text.substring(0, maxOldToolChars)}\n'
                '[compressed by Context Monitor]',
            toolCallId: m.toolCallId,
            toolName: m.toolName,
            isError: m.isError,
            at: m.at,
          ),
        );
      } else if (m.role == ChatRole.assistant && m.toolCalls.isNotEmpty) {
        out.add(
          ChatMessage(
            role: m.role,
            text: m.text,
            at: m.at,
            toolCalls: [
              for (final c in m.toolCalls)
                ToolCall(
                  id: c.id,
                  name: c.name,
                  args: _shrinkArgs(c.args, maxOldArgChars) as Map<String, dynamic>,
                  meta: c.meta,
                ),
            ],
          ),
        );
      } else if (m.images.isNotEmpty) {
        out.add(
          ChatMessage(
            role: m.role,
            text: m.text,
            imageCount: m.imageCount,
            at: m.at,
          ),
        );
      } else {
        out.add(m);
      }
    }

    final after = measure(out, budgetTokens: budgetTokens).totalTokens;
    return CompressResult(
      messages: out,
      beforeTokens: before,
      afterTokens: after,
    );
  }

  static Object? _shrinkArgs(Object? v, int maxChars) {
    if (v is String) {
      return v.length > maxChars ? '${v.substring(0, maxChars)}…' : v;
    }
    if (v is List) return [for (final x in v) _shrinkArgs(x, maxChars)];
    if (v is Map) {
      return <String, dynamic>{
        for (final e in v.entries) '${e.key}': _shrinkArgs(e.value, maxChars),
      };
    }
    return v;
  }
}

import 'dart:convert';

/// `note` is UI-only (leader plan, review verdicts): never sent to a model.
enum ChatRole { user, assistant, tool, note }

class ToolCall {
  ToolCall({
    required this.id,
    required this.name,
    required this.args,
    this.meta = const {},
  });
  final String id;
  final String name;
  final Map<String, dynamic> args;

  /// Provider-specific data that must be echoed back (e.g. Gemini thoughtSignature).
  final Map<String, dynamic> meta;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'args': args,
    'meta': meta,
  };

  factory ToolCall.fromJson(Map<String, dynamic> j) => ToolCall(
    id: j['id'] as String,
    name: j['name'] as String,
    args: Map<String, dynamic>.from(j['args'] as Map? ?? {}),
    meta: Map<String, dynamic>.from(j['meta'] as Map? ?? {}),
  );
}

class ChatMessage {
  ChatMessage({
    required this.role,
    this.text = '',
    this.toolCalls = const [],
    this.toolCallId,
    this.toolName,
    this.isError = false,
    this.images = const [],
    this.imageCount = 0,
    this.hidden = false,
    DateTime? at,
  }) : at = at ?? DateTime.now();

  final ChatRole role;
  final String text;
  final List<ToolCall> toolCalls;

  /// For role == tool: which call this answers.
  final String? toolCallId;
  final String? toolName;
  final bool isError;
  final DateTime at;

  /// Base64 JPEGs attached to a user message. Memory only: never persisted
  /// (only [imageCount] is, so the UI can show a 📷 marker).
  final List<String> images;
  final int imageCount;

  /// Sent to the model but not shown in the chat (internal nudges).
  final bool hidden;

  factory ChatMessage.user(String text, {List<String> images = const []}) =>
      ChatMessage(
        role: ChatRole.user,
        text: text,
        images: images,
        imageCount: images.length,
      );

  factory ChatMessage.hiddenUser(String text) =>
      ChatMessage(role: ChatRole.user, text: text, hidden: true);

  factory ChatMessage.note(String text) =>
      ChatMessage(role: ChatRole.note, text: text);

  factory ChatMessage.toolResult(
    ToolCall call,
    String content, {
    bool isError = false,
  }) => ChatMessage(
    role: ChatRole.tool,
    text: content,
    toolCallId: call.id,
    toolName: call.name,
    isError: isError,
  );

  Map<String, dynamic> toJson() => {
    'role': role.name,
    'text': text,
    'toolCalls': toolCalls.map((c) => c.toJson()).toList(),
    'toolCallId': toolCallId,
    'toolName': toolName,
    'isError': isError,
    'imageCount': imageCount > images.length ? imageCount : images.length,
    'hidden': hidden,
    'at': at.toIso8601String(),
  };

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
    role: ChatRole.values.firstWhere((r) => r.name == j['role']),
    text: (j['text'] as String?) ?? '',
    toolCalls: ((j['toolCalls'] as List?) ?? [])
        .map((e) => ToolCall.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(),
    toolCallId: j['toolCallId'] as String?,
    toolName: j['toolName'] as String?,
    isError: (j['isError'] as bool?) ?? false,
    imageCount: (j['imageCount'] as int?) ?? 0,
    hidden: (j['hidden'] as bool?) ?? false,
    at: DateTime.tryParse((j['at'] as String?) ?? ''),
  );

  static String encodeList(List<ChatMessage> l) =>
      jsonEncode(l.map((m) => m.toJson()).toList());

  static List<ChatMessage> decodeList(String s) => (jsonDecode(s) as List)
      .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
}

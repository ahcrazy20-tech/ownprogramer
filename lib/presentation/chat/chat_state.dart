import 'dart:async';

import '../../domain/agent/approval.dart';
import '../../domain/chat.dart';

class PendingApproval {
  PendingApproval(this.request) : completer = Completer<bool>();
  final ApprovalRequest request;
  final Completer<bool> completer;
}

enum ChatErrorKind { quota, auth, budget, model, other }

class ChatError {
  const ChatError(this.kind, this.message);
  final ChatErrorKind kind;
  final String message;
}

class ChatState {
  const ChatState({
    this.messages = const [],
    this.streaming = '',
    this.running = false,
    this.currentTool,
    this.pending,
    this.error,
    this.modelId = 'gemini',
    this.chatTokens = 0,
    this.limitReached = false,
    this.notice,
    this.branch,
    this.prNumber,
    this.queue = const [],
    this.claudeAsked = const {},
  });
  final List<ChatMessage> messages;
  final String streaming;
  final bool running;
  final ToolCall? currentTool;
  final PendingApproval? pending;
  final ChatError? error;
  final String modelId;
  final int chatTokens;
  final bool limitReached;

  /// Non-error info line, e.g. "switched to fallback model".
  final String? notice;
  final String? branch;

  /// The PR opened in this chat (shown in the merge bar).
  final int? prNumber;

  /// Tasks waiting to run after the current one.
  final List<String> queue;

  /// PR numbers already sent to Claude for review in this chat.
  final Set<int> claudeAsked;

  ChatState copyWith({
    List<ChatMessage>? messages,
    String? streaming,
    bool? running,
    Object? currentTool = _keep,
    Object? pending = _keep,
    Object? error = _keep,
    String? modelId,
    int? chatTokens,
    bool? limitReached,
    Object? notice = _keep,
    String? branch,
    int? prNumber,
    List<String>? queue,
    Set<int>? claudeAsked,
  }) => ChatState(
    messages: messages ?? this.messages,
    streaming: streaming ?? this.streaming,
    running: running ?? this.running,
    currentTool: identical(currentTool, _keep)
        ? this.currentTool
        : currentTool as ToolCall?,
    pending: identical(pending, _keep)
        ? this.pending
        : pending as PendingApproval?,
    error: identical(error, _keep) ? this.error : error as ChatError?,
    modelId: modelId ?? this.modelId,
    chatTokens: chatTokens ?? this.chatTokens,
    limitReached: limitReached ?? this.limitReached,
    notice: identical(notice, _keep) ? this.notice : notice as String?,
    branch: branch ?? this.branch,
    prNumber: prNumber ?? this.prNumber,
    queue: queue ?? this.queue,
    claudeAsked: claudeAsked ?? this.claudeAsked,
  );
}

const Object _keep = Object();

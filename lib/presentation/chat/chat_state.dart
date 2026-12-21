import 'dart:async';

import '../../data/storage/local_stores.dart';
import '../../domain/agent/approval.dart';
import '../../domain/agent/task_plan.dart';
import '../../domain/chat.dart';

class PendingApproval {
  PendingApproval(this.request) : completer = Completer<bool>();
  final ApprovalRequest request;
  final Completer<bool> completer;
}

/// A question from the agent (ask_user) waiting for the user's answer.
class PendingQuestion {
  PendingQuestion(this.question, this.options)
    : completer = Completer<String?>();
  final String question;
  final List<String> options;
  final Completer<String?> completer;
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
    this.asking,
    this.error,
    this.modelId = 'gemini',
    this.chatTokens = 0,
    this.limitReached = false,
    this.notice,
    this.branch,
    this.prNumber,
    this.queue = const [],
    this.claudeAsked = const {},
    this.interrupted = false,
    this.planItems = const [],
    this.threadId = ChatThread.defaultId,
    this.threads = const [],
  });
  final List<ChatMessage> messages;
  final String streaming;
  final bool running;
  final ToolCall? currentTool;
  final PendingApproval? pending;
  final PendingQuestion? asking;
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

  /// The saved chat ended in the middle of a task (app closed, crash, lost
  /// connection): the user can resume it from where it stopped.
  final bool interrupted;

  /// Live checklist maintained by the agent's `update_plan` tool.
  final List<PlanItem> planItems;

  /// Active thread id for multi-thread chats per repository.
  final String threadId;

  /// All saved threads for this repository.
  final List<ChatThread> threads;

  ChatState copyWith({
    List<ChatMessage>? messages,
    String? streaming,
    bool? running,
    Object? currentTool = _keep,
    Object? pending = _keep,
    Object? asking = _keep,
    Object? error = _keep,
    String? modelId,
    int? chatTokens,
    bool? limitReached,
    Object? notice = _keep,
    String? branch,
    int? prNumber,
    List<String>? queue,
    Set<int>? claudeAsked,
    bool? interrupted,
    List<PlanItem>? planItems,
    String? threadId,
    List<ChatThread>? threads,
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
    asking: identical(asking, _keep)
        ? this.asking
        : asking as PendingQuestion?,
    error: identical(error, _keep) ? this.error : error as ChatError?,
    modelId: modelId ?? this.modelId,
    chatTokens: chatTokens ?? this.chatTokens,
    limitReached: limitReached ?? this.limitReached,
    notice: identical(notice, _keep) ? this.notice : notice as String?,
    branch: branch ?? this.branch,
    prNumber: prNumber ?? this.prNumber,
    queue: queue ?? this.queue,
    claudeAsked: claudeAsked ?? this.claudeAsked,
    interrupted: interrupted ?? this.interrupted,
    planItems: planItems ?? this.planItems,
    threadId: threadId ?? this.threadId,
    threads: threads ?? this.threads,
  );
}

const Object _keep = Object();

/// True when [history] stops in the middle of a task: the last real message
/// is the user's request or a tool result, so the model never gave its final
/// answer. Trailing notes (reports, info lines) are ignored.
bool historyInterrupted(List<ChatMessage> history) {
  for (var i = history.length - 1; i >= 0; i--) {
    final m = history[i];
    if (m.role == ChatRole.note) continue;
    return m.role == ChatRole.user || m.role == ChatRole.tool;
  }
  return false;
}

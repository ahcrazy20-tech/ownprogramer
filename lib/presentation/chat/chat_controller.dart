import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../core/errors.dart';
import '../../domain/agent/agent_loop.dart';
import '../../domain/agent/approval.dart';
import '../../domain/agent/context_builder.dart';
import '../../domain/chat.dart';
import '../../domain/entities.dart';
import '../../domain/tools/tool_defs.dart';
import '../../domain/tools/tool_executor.dart';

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
  }) =>
      ChatState(
        messages: messages ?? this.messages,
        streaming: streaming ?? this.streaming,
        running: running ?? this.running,
        currentTool:
            identical(currentTool, _keep) ? this.currentTool : currentTool as ToolCall?,
        pending: identical(pending, _keep) ? this.pending : pending as PendingApproval?,
        error: identical(error, _keep) ? this.error : error as ChatError?,
        modelId: modelId ?? this.modelId,
        chatTokens: chatTokens ?? this.chatTokens,
        limitReached: limitReached ?? this.limitReached,
        notice: identical(notice, _keep) ? this.notice : notice as String?,
        branch: branch ?? this.branch,
      );
}

const Object _keep = Object();

class ChatController extends Notifier<ChatState> {
  ChatController(this.repo);
  final RepoRef repo;

  final List<ChatMessage> _history = [];
  final SessionState _session = SessionState();
  String? _tree;
  bool _cancelled = false;

  @override
  ChatState build() {
    final saved = ref.read(chatStoreProvider).load(repo.fullName);
    _history
      ..clear()
      ..addAll(_sanitize(saved));
    return ChatState(
      messages: List.of(_history),
      modelId: ref.read(settingsProvider).defaultModelId,
      chatTokens: ref.read(usageStoreProvider).forChat(repo.fullName),
    );
  }

  /// Removes a trailing assistant turn whose tool calls were never answered.
  static List<ChatMessage> _sanitize(List<ChatMessage> l) {
    final out = List.of(l);
    while (out.isNotEmpty) {
      final last = out.last;
      if (last.role == ChatRole.assistant && last.toolCalls.isNotEmpty) {
        out.removeLast();
      } else if (last.role == ChatRole.tool) {
        // Keep only if the whole group of results is complete.
        var i = out.length - 1;
        while (i >= 0 && out[i].role == ChatRole.tool) {
          i--;
        }
        final asst = i >= 0 ? out[i] : null;
        final answered = out.length - 1 - i;
        if (asst != null && asst.toolCalls.length == answered) break;
        out.removeRange(i < 0 ? 0 : i, out.length);
      } else {
        break;
      }
    }
    return out;
  }

  void setModel(String id) => state = state.copyWith(modelId: id);

  Future<void> clear() async {
    _history.clear();
    _session.workingBranch = null;
    _session.openPrNumber = null;
    _session.failedRunObservations = 0;
    _session.readThisTurn.clear();
    await ref.read(chatStoreProvider).clear(repo.fullName);
    await ref.read(usageStoreProvider).resetChat(repo.fullName);
    state = ChatState(modelId: state.modelId);
  }

  void stop() {
    _cancelled = true;
    final p = state.pending;
    if (p != null && !p.completer.isCompleted) p.completer.complete(false);
  }

  void resolveApproval(bool ok) {
    final p = state.pending;
    if (p != null && !p.completer.isCompleted) p.completer.complete(ok);
  }

  Future<void> send(String text) async {
    final t = text.trim();
    if (t.isEmpty || state.running) return;
    final msg = ChatMessage.user(t);
    _history.add(msg);
    _session.turn++;
    state = state.copyWith(
        messages: List.of(_history), limitReached: false, error: null, notice: null);
    await _runTurn();
  }

  /// Re-runs the last turn after an error (e.g. after switching model).
  Future<void> retry() async {
    if (state.running) return;
    state = state.copyWith(error: null, notice: null, limitReached: false);
    await _runTurn();
  }

  Future<void> _runTurn() async {
    _cancelled = false;
    state = state.copyWith(running: true, streaming: '', error: null);
    final settings = ref.read(settingsProvider);
    final store = ref.read(secureStoreProvider);
    final keepAlive = ref.read(keepAliveProvider);
    unawaited(keepAlive.start('RepoPilot', repo.fullName));
    try {
      final gh = requireGitHub(ref);
      final primary = await buildLlmProvider(settings.modelById(state.modelId), store);
      final providers = [primary];
      final fbId = settings.fallbackModelId;
      if (fbId != null && fbId != state.modelId) {
        try {
          providers.add(await buildLlmProvider(settings.modelById(fbId), store));
        } on AppException {
          // Fallback not configured; ignore.
        }
      }
      _tree ??= await _loadTree(gh);
      final notes = await ref.read(notesStoreProvider).read(repo.fullName);
      final executor = ToolExecutor(
        github: gh,
        repo: repo,
        state: _session,
        notes: ref.read(notesStoreProvider),
      );
      final langName = settings.languageCode == 'ar' ? 'Arabic (Egyptian dialect is fine)' : 'English';
      final loop = AgentLoop(providers: providers, executor: executor, tools: workerTools);
      await loop.run(
        history: _history,
        systemPrompt: () => ContextBuilder.systemPrompt(
          repo: repo,
          tree: _tree!,
          notes: notes,
          languageName: langName,
          workingBranch: _session.workingBranch,
        ),
        approve: _requestApproval,
        onEvent: _onEvent,
        isCancelled: () => _cancelled,
        overBudget: () {
          final b = ref.read(settingsProvider).tokenBudget;
          return b > 0 && ref.read(usageStoreProvider).forChat(repo.fullName) >= b;
        },
      );
      unawaited(_notifyIfBackground());
    } on QuotaException catch (e) {
      state = state.copyWith(error: ChatError(ChatErrorKind.quota, e.message));
    } on LlmAuthException catch (e) {
      state = state.copyWith(error: ChatError(ChatErrorKind.auth, e.message));
    } on LlmException catch (e) {
      final gone = e.statusCode == 404 ||
          (e.statusCode == 400 && e.message.toLowerCase().contains('model'));
      state = state.copyWith(
          error: ChatError(gone ? ChatErrorKind.model : ChatErrorKind.other, e.message));
    } on AppException catch (e) {
      state = state.copyWith(error: ChatError(ChatErrorKind.other, e.message));
    } catch (e) {
      state = state.copyWith(error: ChatError(ChatErrorKind.other, 'Unexpected error: $e'));
    } finally {
      unawaited(keepAlive.stop());
      state = state.copyWith(
          running: false,
          streaming: '',
          currentTool: null,
          pending: null,
          messages: List.of(_history),
          branch: _session.workingBranch);
      await ref.read(chatStoreProvider).save(repo.fullName, _history);
    }
  }

  Future<String> _loadTree(dynamic gh) async {
    try {
      final entries = await gh.getTree(repo);
      return ContextBuilder.renderTree(entries as List<TreeEntry>);
    } on GitHubException {
      return '(file tree unavailable; use list_files)';
    }
  }

  Future<bool> _requestApproval(ApprovalRequest r) {
    final p = PendingApproval(r);
    state = state.copyWith(pending: p);
    return p.completer.future.whenComplete(() {
      state = state.copyWith(pending: null);
    });
  }

  void _onEvent(AgentEvent e) {
    switch (e) {
      case AgentTextDelta(:final text):
        state = state.copyWith(streaming: state.streaming + text);
      case AgentStreamReset():
        state = state.copyWith(streaming: '');
      case AgentMessageAdded():
        state = state.copyWith(
            messages: List.of(_history),
            streaming: '',
            currentTool: null,
            branch: _session.workingBranch);
      case AgentToolStarted(:final call):
        state = state.copyWith(currentTool: call);
      case AgentUsageEvent(:final usage, :final providerId):
        final u = ref.read(usageStoreProvider);
        u.add(repo.fullName, providerId, usage.total);
        state = state.copyWith(chatTokens: u.forChat(repo.fullName));
      case AgentProviderSwitched(:final from, :final to):
        state = state.copyWith(notice: '$from → $to');
      case AgentLimitReached():
        state = state.copyWith(limitReached: true);
      case AgentBudgetReached():
        state = state.copyWith(
            error: const ChatError(ChatErrorKind.budget, 'Token budget reached.'));
    }
  }

  Future<void> _notifyIfBackground() async {
    final s = WidgetsBinding.instance.lifecycleState;
    if (s == null || s == AppLifecycleState.resumed) return;
    if (!ref.read(settingsProvider).notificationsEnabled) return;
    final last = _history.lastWhere((m) => m.role == ChatRole.assistant,
        orElse: () => ChatMessage(role: ChatRole.assistant, text: ''));
    final body = last.text.isEmpty ? repo.fullName : last.text;
    await ref.read(notifierProvider).show(
        'RepoPilot', body.length > 120 ? '${body.substring(0, 120)}…' : body);
  }
}

final chatControllerProvider =
    NotifierProvider.family<ChatController, ChatState, RepoRef>(ChatController.new);

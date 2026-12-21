import 'dart:convert';

import '../../core/errors.dart';
import '../chat.dart';
import '../llm/llm_provider.dart';
import '../tools/tool_executor.dart';
import 'approval.dart';
import 'context_monitor.dart';
import 'history_compactor.dart';

sealed class AgentEvent {
  const AgentEvent();
}

/// Streaming text delta of the assistant message being produced.
class AgentTextDelta extends AgentEvent {
  const AgentTextDelta(this.text);
  final String text;
}

/// The streamed text so far must be discarded (provider switched mid-turn).
class AgentStreamReset extends AgentEvent {
  const AgentStreamReset();
}

/// A message was appended to the history (assistant or tool).
class AgentMessageAdded extends AgentEvent {
  const AgentMessageAdded(this.message);
  final ChatMessage message;
}

/// A model request is about to be sent (used for the daily request counter).
class AgentRequestStarted extends AgentEvent {
  const AgentRequestStarted(this.providerId);
  final String providerId;
}

class AgentToolStarted extends AgentEvent {
  const AgentToolStarted(this.call);
  final ToolCall call;
}

class AgentUsageEvent extends AgentEvent {
  const AgentUsageEvent(this.usage, this.providerId);
  final LlmUsage usage;
  final String providerId;
}

/// Emitted when Zero-Waste Token Engine silently compresses old context.
class AgentAutoCompressed extends AgentEvent {
  const AgentAutoCompressed({
    required this.beforeTokens,
    required this.afterTokens,
    required this.savedTokens,
  });
  final int beforeTokens;
  final int afterTokens;
  final int savedTokens;
}

class AgentProviderSwitched extends AgentEvent {
  const AgentProviderSwitched(
    this.from,
    this.to,
    this.reason, {
    this.fromId = '',
    this.toId = '',
    this.error,
  });
  final String from;
  final String to;
  final String reason;
  final String fromId;
  final String toId;
  final QuotaException? error;
}

class AgentLimitReached extends AgentEvent {
  const AgentLimitReached(this.limit);
  final int limit;
}

/// The turn ended without a usable answer and could not be recovered
/// ([reason] null = the model returned an empty reply). Never a silent stop.
class AgentStopped extends AgentEvent {
  const AgentStopped(this.reason);
  final StopReason? reason;
}

class AgentBudgetReached extends AgentEvent {
  const AgentBudgetReached();
}

/// True for HTTP statuses worth retrying on another model.
bool isTransientStatus(int? s) => s != null && (s == 408 || s >= 500);

/// Drives: model turn -> tool calls -> model turn ... until no more calls.
class AgentLoop {
  AgentLoop({
    required this.providers,
    required this.executor,
    required this.tools,
    this.maxToolCalls = 15,
    this.maxNetworkRetries = 2,
    this.retryDelay = const Duration(seconds: 2),
    this.requestTokenLimit,
    this.onLimitLearned,
    this.autoCompressThreshold = 0.75,
    this.onAutoCompressed,
    HistoryCompactor? compactor,
  }) : assert(providers.isNotEmpty),
       compactor = compactor ?? HistoryCompactor();

  /// Connection drops are retried this many times before giving up.
  final int maxNetworkRetries;
  final Duration retryDelay;
  final HistoryCompactor compactor;

  /// Max request size (tokens) a provider accepts, when known (null = unknown).
  final int? Function(String providerId)? requestTokenLimit;

  /// Called when a provider reveals its limit in a "request too large" error.
  final void Function(String providerId, int tokens)? onLimitLearned;

  /// Ratio (0..1) of budget tokens at which ContextMonitor auto-compresses.
  final double autoCompressThreshold;

  /// Optional callback fired whenever auto-compression saves tokens.
  final void Function(int savedTokens)? onAutoCompressed;

  /// Primary first, then fallbacks used automatically on quota (429) and transient (408/5xx) errors.
  final List<LlmProvider> providers;
  final ToolExecutor executor;
  final List<ToolSpec> tools;
  final int maxToolCalls;

  /// How often a plan-without-action answer is pushed back to the worker.
  static const maxNudges = 2;

  /// Cut-off, malformed or empty replies are retried this often per turn.
  static const maxRecoveries = 2;

  static final _promise = RegExp(
    r"خط[ةت]|هبدأ|هنبدأ|هبدا|هنبدا|نبدأ|سأبدأ|سأقوم|سنبدأ|هقرأ|هقرا|هشوف|حابدأ|لنبدأ|بقراءة|"
    r"i'll|i will|let me|let's|lets |plan:|first,|step 1",
    caseSensitive: false,
  );
  static final _numbered = RegExp(r'^\s*[1-9][.)]', multiLine: true);
  static const _mutatingTools = <String>{
    'write_file',
    'edit_file',
    'delete_file',
    'commit_files',
    'create_or_update_file',
    'push_files',
    'create_branch',
    'open_pull_request',
  };

  /// True when [text] reads like a plan or promise rather than a final answer.
  static bool looksLikeUnfulfilledPlan(String text) {
    final t = text.trim();
    if (t.isEmpty) return false;
    return _promise.hasMatch(t) || _numbered.allMatches(t).length >= 2;
  }

  /// Provider that produced the last completed model turn (for router stats).
  String? lastProviderId;

  /// Runs one user turn. [history] is mutated: assistant and tool messages are
  /// appended as they happen. [systemPrompt] is a callback so it can reflect
  /// the latest working branch.
  Future<void> run({
    required List<ChatMessage> history,
    required String Function() systemPrompt,
    required ApprovalHandler approve,
    required void Function(AgentEvent) onEvent,
    bool Function()? isCancelled,
    bool Function()? overBudget,
  }) async {
    var toolCalls = 0;
    var providerIdx = 0;
    var networkRetries = 0;
    var nudges = 0;
    var recoveries = 0;
    var shrink = 0; // how hard the request is squeezed after a 413
    final readCache = <String, String>{};
    final toolsChars = tools.fold<int>(
      0,
      (a, t) => a + t.name.length + t.description.length + jsonEncode(t.parameters).length,
    );

    while (true) {
      if (isCancelled?.call() ?? false) return;
      if (overBudget?.call() ?? false) {
        onEvent(const AgentBudgetReached());
        return;
      }

      // Zero-Waste Token Engine: silently compress older tool dumps once the
      // live context crosses the critical threshold.
      final activeLimit = requestTokenLimit?.call(providers[providerIdx].id) ?? 32000;
      final liveStats = ContextMonitor.measure(history, budgetTokens: activeLimit);
      if (liveStats.ratio >= autoCompressThreshold && history.length > 6) {
        final compressed = ContextMonitor.compress(
          history,
          budgetTokens: activeLimit,
        );
        if (compressed.savedTokens > 0) {
          history
            ..clear()
            ..addAll(compressed.messages);
          onAutoCompressed?.call(compressed.savedTokens);
          onEvent(
            AgentAutoCompressed(
              beforeTokens: compressed.beforeTokens,
              afterTokens: compressed.afterTokens,
              savedTokens: compressed.savedTokens,
            ),
          );
        }
      }

      final text = StringBuffer();
      final calls = <ToolCall>[];
      StopReason? stop;
      onEvent(AgentRequestStarted(providers[providerIdx].id));
      try {
        final system = systemPrompt();
        var msgs = compactor.compact(history);
        final limit = requestTokenLimit?.call(providers[providerIdx].id);
        final used = msgs.fold<int>(0, (a, m) => a + m.text.length);
        int? budget;
        if (limit != null) {
          // ~3 chars per token (code and Arabic), 20% safety margin.
          budget = (limit * 0.8 * 3).round() - system.length - toolsChars;
        } else if (shrink > 0) {
          budget = used;
        }
        if (budget != null) {
          for (var i = 0; i < shrink; i++) {
            budget = (budget! * 0.6).round();
          }
          msgs = compactor.fit(msgs, budget!.clamp(1500, 1 << 30));
        }
        final stream = providers[providerIdx].stream(
          systemPrompt: system,
          messages: msgs,
          tools: tools,
        );
        await for (final chunk in stream) {
          if (isCancelled?.call() ?? false) return;
          if (chunk is TextChunk) {
            text.write(chunk.text);
            onEvent(AgentTextDelta(chunk.text));
          } else if (chunk is ToolCallChunk) {
            calls.add(chunk.call);
          } else if (chunk is StopChunk) {
            stop = chunk.reason;
          } else if (chunk is UsageChunk) {
            onEvent(AgentUsageEvent(chunk.usage, providers[providerIdx].id));
          }
        }
      } on LlmNetworkException {
        if (networkRetries < maxNetworkRetries) {
          networkRetries++;
          onEvent(const AgentStreamReset());
          await Future<void>.delayed(retryDelay * networkRetries);
          continue;
        }
        rethrow;
      } on ContextTooLargeException catch (e) {
        final id = providers[providerIdx].id;
        if (e.limitTokens != null) onLimitLearned?.call(id, e.limitTokens!);
        if (shrink < 2) {
          shrink++;
          onEvent(const AgentStreamReset());
          continue;
        }
        if (providerIdx + 1 < providers.length) {
          final from = providers[providerIdx].label;
          providerIdx++;
          shrink = 0;
          onEvent(
            AgentProviderSwitched(
              from,
              providers[providerIdx].label,
              e.message,
              fromId: id,
              toId: providers[providerIdx].id,
            ),
          );
          onEvent(const AgentStreamReset());
          continue;
        }
        rethrow;
      } on LlmException catch (e) {
        // Quota (429) and transient server errors (408/5xx, e.g. Gemini 503
        // "high demand") both fall through to the next provider.
        final switchable = e is QuotaException || isTransientStatus(e.statusCode);
        if (switchable && providerIdx + 1 < providers.length) {
          final from = providers[providerIdx].label;
          providerIdx++;
          onEvent(
            AgentProviderSwitched(
              from,
              providers[providerIdx].label,
              e.message,
              fromId: providers[providerIdx - 1].id,
              toId: providers[providerIdx].id,
              error: e is QuotaException ? e : null,
            ),
          );
          onEvent(const AgentStreamReset());
          continue;
        }
        rethrow;
      }

      lastProviderId = providers[providerIdx].id;
      if (text.isNotEmpty || calls.isNotEmpty) {
        final msg = ChatMessage(
          role: ChatRole.assistant,
          text: text.toString(),
          toolCalls: calls,
        );
        history.add(msg);
        onEvent(AgentMessageAdded(msg));
      }
      if (calls.isEmpty) {
        // A cut-off, malformed or empty reply must never end the turn
        // silently: retry a couple of times, then tell the user why.
        if (stop == StopReason.blocked) {
          onEvent(const AgentStopped(StopReason.blocked));
          return;
        }
        if (stop != null || text.toString().trim().isEmpty) {
          if (recoveries < maxRecoveries) {
            recoveries++;
            final fix = ChatMessage.hiddenUser(switch (stop) {
              StopReason.length =>
                'Your last reply was cut off by the output limit. Continue exactly '
                    'where you stopped, in smaller steps (edit_file patches, no long text).',
              StopReason.malformed =>
                'Your last tool call was malformed and was not executed. Call the tool '
                    'again with valid JSON arguments that match its schema.',
              _ =>
                'Your last reply was empty. Continue the task: call the next tool, or '
                    'give the final answer.',
            });
            history.add(fix);
            onEvent(AgentMessageAdded(fix));
            continue;
          }
          onEvent(AgentStopped(stop));
          return;
        }
        // The model announced a plan ("I'll start by reading...") but ended
        // its turn without calling a tool: push it to actually do the work.
        if (toolCalls == 0 &&
            nudges < maxNudges &&
            looksLikeUnfulfilledPlan(text.toString())) {
          nudges++;
          final nudge = ChatMessage.hiddenUser(
            'You described what you will do but called no tool. Do it now: '
            'call the tools (list_files / read_file / search_code ...) in this response. '
            'If the task is only analysis, read the files you need first and then answer.',
          );
          history.add(nudge);
          onEvent(AgentMessageAdded(nudge));
          continue;
        }
        return;
      }

      for (final call in calls) {
        if (isCancelled?.call() ?? false) return;
        ToolResult result;
        if (toolCalls >= maxToolCalls) {
          result = const ToolResult(
            'Tool call limit reached for this message. Stop and ask the user whether to continue.',
            isError: true,
          );
        } else {
          toolCalls++;
          onEvent(AgentToolStarted(call));
          final cacheKey = call.name == 'read_file'
              ? jsonEncode(call.args)
              : null;
          if (cacheKey != null && readCache.containsKey(cacheKey)) {
            result = ToolResult(
              '[deduplicated: file already read earlier in this turn with no edits since; '
              'reuse the earlier tool output above (${readCache[cacheKey]})]',
            );
          } else {
            try {
              result = await executor.execute(call, approve);
              if (cacheKey != null && !result.isError) {
                readCache[cacheKey] = '${result.content.length} chars';
              } else if (_mutatingTools.contains(call.name) && !result.isError) {
                readCache.clear();
              }
            } on AppException catch (e) {
              result = ToolResult(e.message, isError: true);
            }
          }
        }
        final tm = ChatMessage.toolResult(
          call,
          result.content,
          isError: result.isError,
        );
        history.add(tm);
        onEvent(AgentMessageAdded(tm));
      }
      if (toolCalls >= maxToolCalls) {
        onEvent(AgentLimitReached(maxToolCalls));
        return;
      }
    }
  }
}

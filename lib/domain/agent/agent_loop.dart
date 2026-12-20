import '../../core/errors.dart';
import '../chat.dart';
import '../llm/llm_provider.dart';
import '../tools/tool_executor.dart';
import 'approval.dart';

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

class AgentToolStarted extends AgentEvent {
  const AgentToolStarted(this.call);
  final ToolCall call;
}

class AgentUsageEvent extends AgentEvent {
  const AgentUsageEvent(this.usage, this.providerId);
  final LlmUsage usage;
  final String providerId;
}

class AgentProviderSwitched extends AgentEvent {
  const AgentProviderSwitched(this.from, this.to, this.reason);
  final String from;
  final String to;
  final String reason;
}

class AgentLimitReached extends AgentEvent {
  const AgentLimitReached(this.limit);
  final int limit;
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
  }) : assert(providers.isNotEmpty);

  /// Primary first, then fallbacks used automatically on quota (429) and transient (408/5xx) errors.
  final List<LlmProvider> providers;
  final ToolExecutor executor;
  final List<ToolSpec> tools;
  final int maxToolCalls;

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

    while (true) {
      if (isCancelled?.call() ?? false) return;
      if (overBudget?.call() ?? false) {
        onEvent(const AgentBudgetReached());
        return;
      }
      final text = StringBuffer();
      final calls = <ToolCall>[];
      try {
        final stream = providers[providerIdx].stream(
          systemPrompt: systemPrompt(),
          messages: List.unmodifiable(history),
          tools: tools,
        );
        await for (final chunk in stream) {
          if (isCancelled?.call() ?? false) return;
          if (chunk is TextChunk) {
            text.write(chunk.text);
            onEvent(AgentTextDelta(chunk.text));
          } else if (chunk is ToolCallChunk) {
            calls.add(chunk.call);
          } else if (chunk is UsageChunk) {
            onEvent(AgentUsageEvent(chunk.usage, providers[providerIdx].id));
          }
        }
      } on LlmException catch (e) {
        // Quota (429) and transient server errors (408/5xx, e.g. Gemini 503
        // "high demand") both fall through to the next provider.
        final switchable = e is QuotaException || isTransientStatus(e.statusCode);
        if (switchable && providerIdx + 1 < providers.length) {
          final from = providers[providerIdx].label;
          providerIdx++;
          onEvent(AgentProviderSwitched(from, providers[providerIdx].label, e.message));
          onEvent(const AgentStreamReset());
          continue;
        }
        rethrow;
      }

      if (text.isNotEmpty || calls.isNotEmpty) {
        final msg = ChatMessage(
            role: ChatRole.assistant, text: text.toString(), toolCalls: calls);
        history.add(msg);
        onEvent(AgentMessageAdded(msg));
      }
      if (calls.isEmpty) return;

      for (final call in calls) {
        if (isCancelled?.call() ?? false) return;
        ToolResult result;
        if (toolCalls >= maxToolCalls) {
          result = const ToolResult(
              'Tool call limit reached for this message. Stop and ask the user whether to continue.',
              isError: true);
        } else {
          toolCalls++;
          onEvent(AgentToolStarted(call));
          try {
            result = await executor.execute(call, approve);
          } on AppException catch (e) {
            result = ToolResult(e.message, isError: true);
          }
        }
        final tm = ChatMessage.toolResult(call, result.content, isError: result.isError);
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

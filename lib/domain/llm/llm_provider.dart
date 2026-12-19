import '../chat.dart';

/// A function the model may call. Defined once, adapted per provider.
class ToolSpec {
  const ToolSpec(this.name, this.description, this.parameters);
  final String name;
  final String description;

  /// JSON-schema (subset) for the arguments object.
  final Map<String, dynamic> parameters;
}

class LlmUsage {
  const LlmUsage(this.inputTokens, this.outputTokens);
  final int inputTokens;
  final int outputTokens;
  int get total => inputTokens + outputTokens;
}

sealed class LlmChunk {
  const LlmChunk();
}

class TextChunk extends LlmChunk {
  const TextChunk(this.text);
  final String text;
}

class ToolCallChunk extends LlmChunk {
  const ToolCallChunk(this.call);
  final ToolCall call;
}

class UsageChunk extends LlmChunk {
  const UsageChunk(this.usage);
  final LlmUsage usage;
}

/// Why a model turn ended abnormally. Providers normalise their own finish
/// reasons into these values; a normal end of turn yields no chunk at all.
enum StopReason {
  /// The reply hit the output-token limit and was cut off.
  length,

  /// The provider refused or filtered the reply (safety, recitation, ...).
  blocked,

  /// The model tried to call a tool but produced an unusable call.
  malformed,
}

class StopChunk extends LlmChunk {
  const StopChunk(this.reason);
  final StopReason reason;
}

/// Adding a new model backend = implementing this one class.
abstract class LlmProvider {
  String get id;
  String get label;

  Stream<LlmChunk> stream({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required List<ToolSpec> tools,
  });
}

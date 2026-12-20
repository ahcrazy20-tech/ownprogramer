import '../../core/errors.dart';
import '../agent/agent_loop.dart' show isTransientStatus;
import '../chat.dart';
import 'llm_provider.dart';

/// Wraps one provider instance per API key of the same provider family.
/// When a key hits quota (429) or a transient server error (408/5xx) before
/// any output was produced, the next key is used; the working key is kept for
/// later calls. After the last key the error is rethrown so the agent loop can
/// fall back to the next model.
class KeyRotatingProvider implements LlmProvider {
  KeyRotatingProvider(this.inner) : assert(inner.isNotEmpty);

  final List<LlmProvider> inner;
  int _current = 0;

  int get keyCount => inner.length;
  int get currentIndex => _current;

  @override
  String get id => inner.first.id;
  @override
  String get label => inner.first.label;

  static bool _rotatable(Object e) =>
      e is QuotaException || (e is LlmException && isTransientStatus(e.statusCode));

  @override
  Stream<LlmChunk> stream({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required List<ToolSpec> tools,
  }) async* {
    Object? lastError;
    for (var tried = 0; tried < inner.length; tried++) {
      final idx = (_current + tried) % inner.length;
      var emitted = false;
      try {
        await for (final c in inner[idx].stream(
          systemPrompt: systemPrompt,
          messages: messages,
          tools: tools,
        )) {
          emitted = true;
          yield c;
        }
        _current = idx;
        return;
      } catch (e) {
        if (emitted || !_rotatable(e)) rethrow;
        lastError = e;
      }
    }
    throw lastError!;
  }
}

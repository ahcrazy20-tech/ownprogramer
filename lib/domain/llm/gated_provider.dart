import '../../core/errors.dart';
import '../chat.dart';
import 'llm_provider.dart';

/// Wraps a weak model so it only runs after the user approved it in the app.
/// It sits at the end of the provider list, so it is reached only after every
/// strong model failed. A "no" ends the turn with a clear error instead of
/// silently running a weak model on code.
class GatedProvider implements LlmProvider {
  GatedProvider(this.inner, this.ask);

  final LlmProvider inner;

  /// Asks the user; true = run the weak model. Called once per turn per model
  /// by the caller (it should remember a "yes").
  final Future<bool> Function(String label) ask;

  @override
  String get id => inner.id;
  @override
  String get label => inner.label;

  @override
  Stream<LlmChunk> stream({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required List<ToolSpec> tools,
  }) async* {
    if (!await ask(inner.label)) {
      throw LlmException(
        'All strong models are unavailable and the weak model "${inner.label}" '
        'was not approved.',
        statusCode: 0,
      );
    }
    yield* inner.stream(
      systemPrompt: systemPrompt,
      messages: messages,
      tools: tools,
    );
  }
}

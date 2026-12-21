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
  KeyRotatingProvider(
    this.inner, {
    this.quotaCooldown = const Duration(minutes: 10),
    this.transientCooldown = const Duration(seconds: 30),
    DateTime Function()? now,
  }) : assert(inner.isNotEmpty),
       _now = now ?? DateTime.now,
       _coolUntil = List<DateTime?>.filled(inner.length, null);

  final List<LlmProvider> inner;

  /// How long a key that hit its quota (or a transient error) is skipped, so
  /// later calls go straight to a healthy key of the same model. If every key
  /// is cooling down they are all tried anyway.
  final Duration quotaCooldown;
  final Duration transientCooldown;
  final DateTime Function() _now;
  final List<DateTime?> _coolUntil;
  int _current = 0;

  bool _cooling(int i) {
    final t = _coolUntil[i];
    return t != null && _now().isBefore(t);
  }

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
    final order = <int>[
      for (var t = 0; t < inner.length; t++) (_current + t) % inner.length,
    ];
    final ready = order.where((i) => !_cooling(i)).toList();
    for (final idx in ready.isEmpty ? order : ready) {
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
        _coolUntil[idx] = null;
        return;
      } catch (e) {
        if (emitted || !_rotatable(e)) rethrow;
        lastError = e;
        _coolUntil[idx] = _now().add(
          e is QuotaException ? quotaCooldown : transientCooldown,
        );
      }
    }
    throw lastError!;
  }
}

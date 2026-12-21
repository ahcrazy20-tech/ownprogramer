import '../../core/errors.dart';
import '../agent/agent_loop.dart' show isTransientStatus;
import '../chat.dart';
import 'llm_provider.dart';

/// Wraps one provider instance per API key of the same provider family.
///
/// Rules (set by the user):
/// - A per-minute limit moves to the next key of the same model; the earlier
///   key is used again as soon as its minute window is over (keys are always
///   tried in order, first key first).
/// - A daily limit / empty balance parks that key until the next UTC day.
/// - Only when every key is out for the day is the error rethrown, so the
///   agent loop can fall back to another model. If all keys only hit the
///   minute limit, we wait for the first one to recover (at most
///   [maxMinuteWait]) instead of leaving the model.
class KeyRotatingProvider implements LlmProvider {
  KeyRotatingProvider(
    this.inner, {
    this.minuteCooldown = const Duration(seconds: 60),
    this.transientCooldown = const Duration(seconds: 30),
    this.maxMinuteWait = const Duration(seconds: 70),
    DateTime Function()? now,
    Future<void> Function(Duration)? sleep,
  }) : assert(inner.isNotEmpty),
       _now = now ?? DateTime.now,
       _sleep = sleep ?? Future<void>.delayed,
       _coolUntil = List<DateTime?>.filled(inner.length, null),
       _dailyOut = List<bool>.filled(inner.length, false);

  final List<LlmProvider> inner;
  final Duration minuteCooldown;
  final Duration transientCooldown;
  final Duration maxMinuteWait;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _sleep;
  final List<DateTime?> _coolUntil;
  final List<bool> _dailyOut;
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

  DateTime _nextMidnightUtc() {
    final t = _now().toUtc();
    return DateTime.utc(t.year, t.month, t.day + 1);
  }

  @override
  Stream<LlmChunk> stream({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required List<ToolSpec> tools,
  }) async* {
    Object? lastError;
    while (true) {
      final ready = [
        for (var i = 0; i < inner.length; i++)
          if (!_cooling(i)) i,
      ];
      if (ready.isEmpty) {
        // Everything is cooling. Wait only if the soonest recovery is a
        // minute-limit one; daily-out keys mean: let another model take over.
        final minuteKeys = [
          for (var i = 0; i < inner.length; i++)
            if (!_dailyOut[i]) _coolUntil[i]!,
        ]..sort();
        if (minuteKeys.isEmpty) throw lastError!;
        final wait = minuteKeys.first.difference(_now());
        if (wait > maxMinuteWait) throw lastError!;
        if (wait > Duration.zero) await _sleep(wait);
        continue;
      }
      for (final idx in ready) {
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
          // The model's upstream host failed: every key would hit the same
          // wall, so let the caller move to another model right away.
          if (e is QuotaException && e.upstream) rethrow;
          lastError = e;
          if (e is QuotaException && e.daily) {
            _dailyOut[idx] = true;
            _coolUntil[idx] = _nextMidnightUtc();
          } else if (e is QuotaException) {
            _dailyOut[idx] = false;
            final ra = e.retryAfter;
            _coolUntil[idx] = _now().add(
              ra != null && ra > Duration.zero ? ra : minuteCooldown,
            );
          } else {
            _dailyOut[idx] = false;
            _coolUntil[idx] = _now().add(transientCooldown);
          }
        }
      }
    }
  }
}

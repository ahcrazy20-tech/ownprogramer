import 'package:dio/dio.dart';

/// Remembers the most recent rate-limit headers each provider returned, so the
/// settings screen can show real remaining quota where the API exposes it.
class LimitsRegistry {
  static final Map<String, Map<String, String>> _byProvider = {};

  static void record(String providerId, Headers headers) {
    final found = <String, String>{};
    headers.forEach((name, values) {
      final n = name.toLowerCase();
      if ((n.contains('ratelimit') || n.contains('rate-limit')) &&
          values.isNotEmpty) {
        found[n] = values.first;
      }
    });
    if (found.isNotEmpty) _byProvider[providerId] = found;
  }

  /// Human-readable one-liner, or null if nothing was captured yet.
  static String? summary(String providerId) {
    final h = _byProvider[providerId];
    if (h == null) return null;
    String? pick(List<String> needles) {
      for (final e in h.entries) {
        if (needles.every(e.key.contains)) return e.value;
      }
      return null;
    }

    final parts = <String>[];
    final reqLeft = pick(['remaining', 'req']);
    final tokLeft = pick(['remaining', 'token']);
    if (reqLeft != null) parts.add('requests left: $reqLeft');
    if (tokLeft != null) parts.add('tokens left: $tokLeft');
    if (parts.isEmpty) {
      final any = pick(['remaining']);
      if (any != null) parts.add('remaining: $any');
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  static void clearForTest() => _byProvider.clear();
}

import 'package:flutter/foundation.dart';

final _secretPatterns = <RegExp>[
  RegExp(r'github_pat_[A-Za-z0-9_]{20,}'),
  RegExp(r'gh[pousr]_[A-Za-z0-9]{20,}'),
  RegExp(r'AIza[0-9A-Za-z_\-]{30,}'),
  RegExp(r'xai-[A-Za-z0-9]{20,}'),
  RegExp(r'sk-[A-Za-z0-9_\-]{20,}'),
  RegExp(r'Bearer\s+[A-Za-z0-9._\-]{16,}'),
];

/// Masks anything that looks like a credential. Used for every log line.
String redact(String input) {
  var out = input;
  for (final p in _secretPatterns) {
    out = out.replaceAll(p, '***');
  }
  return out;
}

/// The only logging entry point in the app: always redacted.
void logInfo(String message) {
  if (kDebugMode) debugPrint('[RepoPilot] ${redact(message)}');
}

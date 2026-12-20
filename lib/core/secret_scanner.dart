/// Detects credentials in text that is about to be committed.
class SecretFinding {
  const SecretFinding(this.path, this.kind, this.line);
  final String path;
  final String kind;
  final int line;
  @override
  String toString() => '$path:$line ($kind)';
}

class SecretScanner {
  static final _rules = <String, RegExp>{
    'GitHub token': RegExp(
      r'(github_pat_[A-Za-z0-9_]{20,}|gh[pousr]_[A-Za-z0-9]{20,})',
    ),
    'Google API key': RegExp(r'AIza[0-9A-Za-z_\-]{30,}'),
    'xAI key': RegExp(r'xai-[A-Za-z0-9]{20,}'),
    'OpenAI-style key': RegExp(r'\bsk-[A-Za-z0-9_\-]{20,}'),
    'AWS access key': RegExp(r'\bAKIA[0-9A-Z]{16}\b'),
    'Slack token': RegExp(r'\bxox[baprs]-[A-Za-z0-9\-]{10,}'),
    'Private key block': RegExp(r'-----BEGIN [A-Z ]*PRIVATE KEY-----'),
    'Hard-coded secret': RegExp(
      r'''(api[_-]?key|secret|passwd|password|token)\s*[:=]\s*["'][A-Za-z0-9/+_\-]{20,}["']''',
      caseSensitive: false,
    ),
  };

  /// Returns all findings in [content]; empty when clean.
  static List<SecretFinding> scan(String path, String content) {
    final findings = <SecretFinding>[];
    final lines = content.split('\n');
    for (var i = 0; i < lines.length; i++) {
      for (final e in _rules.entries) {
        if (e.value.hasMatch(lines[i])) {
          findings.add(SecretFinding(path, e.key, i + 1));
        }
      }
    }
    return findings;
  }
}

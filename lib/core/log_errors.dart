/// Pulls the first REAL errors out of a CI log (compiler / Gradle / test
/// failures) so the worker and the reviewers see the cause, not just the tail.
library;

final _ts = RegExp(r'^\d{4}-\d{2}-\d{2}T[\d:.]+Z ');

final _errorLine = RegExp(
  r'(^e: )|(Unresolved reference)|(\berror:)|(: Error:)|(Error resolving plugin)|'
  r'(Plugin \[id:)|(was not found)|(Could not (resolve|find|GET))|(What went wrong)|'
  r'(Execution failed for task)|(npm ERR!)|(Test failed)|(\[E\])|(FAILURE: )|'
  r'(Duplicate class)|(cannot find symbol)|(Manifest merger failed)|'
  r'(google-services)|(No matching client found)',
);

const _noise = [
  'Process completed with exit code',
  'Run with --stacktrace',
  'Get more help at',
  'Try:',
  '* Try',
  'BUILD FAILED in',
];

List<String> extractFirstErrors(String raw, {int max = 5}) {
  final seen = <String>{};
  final out = <String>[];
  final lines = raw.split('\n');
  for (var i = 0; i < lines.length && out.length < max; i++) {
    var l = lines[i].replaceFirst(_ts, '').replaceAll('##[error]', '').trim();
    if (l.isEmpty || !_errorLine.hasMatch(l)) continue;
    if (_noise.any(l.contains)) continue;
    if (l.contains('What went wrong')) {
      // The reason is on the next non-empty line(s).
      final next = <String>[];
      for (var j = i + 1; j < lines.length && next.length < 2; j++) {
        final n = lines[j].replaceFirst(_ts, '').trim();
        if (n.isEmpty) continue;
        if (n.startsWith('* ') || n.contains('##[error]')) break;
        if (_noise.any(n.contains)) break;
        next.add(n);
      }
      l = next.join(' ');
      if (l.isEmpty) continue;
    }
    if (l.length > 220) l = '${l.substring(0, 220)}…';
    if (seen.add(l)) out.add(l);
  }
  return out;
}

/// Compare errors between two runs ignoring line numbers and file paths'
/// positions (they shift between commits).
String normalizeError(String e) => e
    .replaceAll(RegExp(r':\d+(:\d+)?'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// 1 = setup / dependency / plugin resolution, 2 = compile, 3 = later
/// (tests, packaging). Lower means the build died earlier.
int buildStage(Iterable<String> errors) {
  var stage = 3;
  for (final e in errors) {
    final s = RegExp(
          r'Plugin \[id:|Error resolving plugin|Could not (resolve|find|GET)|was not found|Manifest merger|settings\.gradle',
        ).hasMatch(e)
        ? 1
        : RegExp(r'^e: |Unresolved reference|error:|cannot find symbol|: Error:').hasMatch(e)
            ? 2
            : 3;
    if (s < stage) stage = s;
  }
  return stage;
}

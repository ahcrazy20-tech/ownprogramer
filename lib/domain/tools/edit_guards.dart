/// Pure helpers behind the "safe edits" rules: patch application, task-size
/// intent, declared-symbol extraction and diff facts for the reviewers.
library;

import 'dart:convert';

import '../../core/line_diff.dart';
import '../entities.dart';

class EditFailure implements Exception {
  EditFailure(this.message);
  final String message;
}

/// Applies search/replace edits in order. Every `old_text` must occur exactly
/// once in the (already edited) text. When the exact text is missing, a
/// whitespace-tolerant line match is tried (indentation / trailing spaces),
/// like Aider's flexible matching; the replacement is re-indented to fit.
String applyEdits(String text, List<Map<String, String>> edits) {
  var out = text;
  for (var i = 0; i < edits.length; i++) {
    final oldT = edits[i]['old_text'] ?? '';
    final newT = edits[i]['new_text'] ?? '';
    if (oldT.trim().isEmpty) {
      throw EditFailure('Edit ${i + 1}: old_text is empty.');
    }
    final first = out.indexOf(oldT);
    if (first >= 0) {
      if (out.indexOf(oldT, first + 1) >= 0) {
        throw EditFailure(
          'Edit ${i + 1}: old_text matches more than once. Include more '
          'surrounding lines so it is unique.',
        );
      }
      out = out.replaceRange(first, first + oldT.length, newT);
      continue;
    }
    final fuzzy = _fuzzyApply(out, oldT, newT);
    if (fuzzy != null) {
      out = fuzzy;
      continue;
    }
    throw EditFailure(
      'Edit ${i + 1}: old_text was not found. It must match the file '
      'exactly. ${nearestSnippet(out, oldT)}',
    );
  }
  return out;
}

String? _fuzzyApply(String text, String oldT, String newT) {
  final lines = text.split('\n');
  final want = [
    for (final l in oldT.split('\n'))
      if (l.trim().isNotEmpty) l.trim(),
  ];
  if (want.isEmpty) return null;
  final hits = <int>[];
  for (var i = 0; i + want.length <= lines.length; i++) {
    if (lines[i].trim() != want[0]) continue;
    var j = i, k = 0;
    while (k < want.length && j < lines.length) {
      if (lines[j].trim().isEmpty && lines[j].trim() != want[k]) {
        j++;
        continue;
      }
      if (lines[j].trim() != want[k]) break;
      j++;
      k++;
    }
    if (k == want.length) hits.add(i * 100000 + (j - 1));
  }
  if (hits.length != 1) return null;
  final startLine = hits.first ~/ 100000;
  final endLine = hits.first % 100000;
  String indentOf(String l) => l.substring(0, l.length - l.trimLeft().length);
  final fileIndent = indentOf(lines[startLine]);
  final oldFirst = oldT.split('\n').firstWhere((l) => l.trim().isNotEmpty);
  final oldIndent = indentOf(oldFirst);
  final newLines = newT.split('\n').map((l) {
    if (l.trim().isEmpty) return l;
    if (fileIndent.length >= oldIndent.length) {
      return fileIndent.substring(0, fileIndent.length - oldIndent.length) + l;
    }
    final cut = oldIndent.length - fileIndent.length;
    return l.startsWith(' ' * cut) ? l.substring(cut) : l.trimLeft();
  }).toList();
  return [
    ...lines.sublist(0, startLine),
    ...newLines,
    ...lines.sublist(endLine + 1),
  ].join('\n');
}

/// Shows the part of [text] closest to the missing [oldT], so the model can
/// copy it exactly instead of guessing again.
String nearestSnippet(String text, String oldT) {
  final lines = text.split('\n');
  final probes = [
    for (final l in oldT.split('\n'))
      if (l.trim().length >= 6) l.trim(),
  ]..sort((a, b) => b.length.compareTo(a.length));
  for (final probe in probes.take(3)) {
    var idx = -1;
    for (final n in [30, 20, 14, 10]) {
      final key = probe.length > n ? probe.substring(0, n) : probe;
      idx = lines.indexWhere((l) => l.contains(key));
      if (idx >= 0) break;
    }
    if (idx >= 0) {
      final from = (idx - 2).clamp(0, lines.length);
      final to = (idx + 5).clamp(0, lines.length);
      return 'Closest text in the file (lines ${from + 1}-$to), copy from it:\n'
          '${lines.sublist(from, to).join('\n')}';
    }
  }
  return 'No similar line exists; read the file again (read_file) before editing.';
}

/// Net bracket balance of code (strings/comments ignored): `{}`, `()`, `[]`.
int bracketBalance(String code) {
  final c = _stripNoise(code);
  var n = 0;
  for (final ch in c.runes) {
    switch (String.fromCharCode(ch)) {
      case '{':
      case '(':
      case '[':
        n++;
      case '}':
      case ')':
      case ']':
        n--;
    }
  }
  return n;
}

/// Problems that would break the file, found without a compiler: JSON that
/// does not parse, or brackets that were balanced before and are not now.
String? syntaxProblem(String path, String? oldText, String newText) {
  final p = path.toLowerCase();
  if (p.endsWith('.json')) {
    try {
      jsonDecode(newText);
    } catch (_) {
      return '$path is no longer valid JSON.';
    }
    return null;
  }
  const code = ['.kt', '.java', '.dart', '.ts', '.tsx', '.js', '.jsx', '.swift', '.cs', '.go', '.rs'];
  if (!code.any(p.endsWith) || oldText == null) return null;
  if (bracketBalance(oldText) == 0 && bracketBalance(newText) != 0) {
    return '$path has unbalanced brackets after the edit (a { ( or [ is '
        'missing or extra).';
  }
  return null;
}

/// True when the user's request is big enough (new app, big feature, explicit
/// rewrite) that large changes to existing files are expected.
bool intentAllowsLargeChange(String text) {
  final t = text.toLowerCase();
  const words = [
    'rewrite',
    'refactor',
    'from scratch',
    'whole app',
    'entire app',
    'new app',
    'build an app',
    'build a app',
    'create an app',
    'create a app',
    'full app',
    'complete app',
    'redesign',
    'migrate',
    'اعادة كتابة',
    'إعادة كتابة',
    'اعد كتابة',
    'أعد كتابة',
    'من الصفر',
    'من الاول',
    'ريفاكتور',
    'تطبيق كامل',
    'تطبيق جديد',
    'ابني تطبيق',
    'ابنيلي تطبيق',
    'اعمل تطبيق',
    'اعملي تطبيق',
    'انشئ تطبيق',
    'عايز اعمل تطبيق',
    'عايز ابني تطبيق',
  ];
  return words.any(t.contains);
}

const _keywords = {
  'if',
  'for',
  'while',
  'switch',
  'return',
  'else',
  'catch',
  'when',
  'new',
  'await',
  'throw',
  'super',
  'this',
};

final _declRe = RegExp(
  r'^( {0,4}|\t{0,2})(?:[\w@]+\s+){0,4}?'
  r'(?:fun|val|var|class|object|interface|def|function|enum|typedef|struct)\s+'
  r'(?:<[^>]+>\s*)?(?:[\w.<>?]+\.)?([A-Za-z_]\w*)',
  multiLine: true,
);

final _methodRe = RegExp(
  r'^( {0,4}|\t{0,2})(?:(?:static|final|async|override|abstract|public|protected|external)\s+)*'
  r'[\w<>\[\]?,.]+\s+([A-Za-z_]\w*)\s*\([^;{]*\)\s*(?:async\s*)?(?:\{|=>)',
  multiLine: true,
);

/// Public top-level / member names declared in [code] (heuristic, any of
/// Kotlin, Dart, Java, TS). Private names and very short ones are skipped.
Set<String> declaredSymbols(String code) {
  final out = <String>{};
  void take(RegExpMatch m, int group) {
    final name = m.group(group)!;
    final line = code.substring(
      code.lastIndexOf('\n', m.start == 0 ? 0 : m.start) + 1,
      code.indexOf('\n', m.end) < 0 ? code.length : code.indexOf('\n', m.end),
    );
    if (name.length < 4 || name.startsWith('_')) return;
    if (_keywords.contains(name)) return;
    if (RegExp(r'\bprivate\b').hasMatch(line)) return;
    out.add(name);
  }

  for (final m in _declRe.allMatches(code)) {
    take(m, 2);
  }
  for (final m in _methodRe.allMatches(code)) {
    take(m, 2);
  }
  return out;
}

/// Names declared in [oldText] that no longer exist in [newText].
List<String> removedSymbols(String oldText, String? newText) {
  final before = declaredSymbols(oldText);
  final after = newText == null ? <String>{} : declaredSymbols(newText);
  return (before.difference(after).toList()..sort());
}

bool mentionsWord(String text, String name) =>
    RegExp('\\b${RegExp.escape(name)}\\b').hasMatch(text);

/// Facts about a unified diff computed by the app, so reviewers do not have
/// to guess: big deletions, rewritten files, removed declarations.
class DiffFacts {
  DiffFacts._(this.lines);

  final List<String> lines;

  bool isTruncated = false;

  /// Files that lost declarations: file -> names.
  final Map<String, List<String>> removedDecls = {};

  /// Problems the app itself found that must be fixed before approval.
  final List<String> blockers = [];

  bool get isEmpty => lines.isEmpty;
  String render() => lines.map((l) => '- $l').join('\n');

  static final _fileRe = RegExp(r'^### (.+?) \((\w+) \+(\d+) -(\d+)\)\s*$');

  /// Parses the output format of `GitHubService.diffAgainstDefault`.
  static DiffFacts analyze(String diffText, {bool allowLarge = false}) {
    final facts = <String>[];
    final blockers = <String>[];
    final removedDecls = <String, List<String>>{};
    final shown = <String>{};
    final summary = <String, String>{};
    String? file;
    String status = '';
    var added = 0, removed = 0;
    final buf = <String>[];

    void flush() {
      if (file == null) return;
      final f = file;
      shown.add(f);
      if (status == 'removed') {
        facts.add('$f was DELETED ($removed lines).');
      } else if (status == 'modified' && removed + added > 0) {
        if (removed >= 40 && removed >= added * 2) {
          facts.add(
            '$f loses a lot: +$added/-$removed lines. Check nothing needed was dropped.',
          );
        }
        if (!allowLarge && removed >= 80) {
          blockers.add(
            '$f: $removed lines removed (+$added). Too big for a small task: '
            'undo the deletion and make a small patch with edit_file.',
          );
        }
        if (removed >= 60 && added >= 60) {
          facts.add('$f is a large rewrite (+$added/-$removed).');
        }
      }
      final rm = declaredSymbols(
        buf.where((l) => l.startsWith('-')).map((l) => l.substring(1)).join('\n'),
      );
      final ad = declaredSymbols(
        buf.where((l) => l.startsWith('+')).map((l) => l.substring(1)).join('\n'),
      );
      final gone = rm.difference(ad).toList()..sort();
      if (gone.isNotEmpty) {
        removedDecls[f] = gone;
        facts.add(
          '$f no longer declares: ${gone.take(8).join(', ')} — verify no other file uses them.',
        );
      }
    }

    final summaryRe = RegExp(r'^FILE: (.+?) \((\w+) \+(\d+) -(\d+)\)\s*$');
    for (final raw in diffText.split('\n')) {
      final sm = summaryRe.firstMatch(raw);
      if (sm != null) {
        summary[sm.group(1)!] = '${sm.group(2)} +${sm.group(3)} -${sm.group(4)}';
        continue;
      }
      final m = _fileRe.firstMatch(raw);
      if (m != null) {
        flush();
        file = m.group(1);
        status = m.group(2)!;
        added = int.parse(m.group(3)!);
        removed = int.parse(m.group(4)!);
        buf.clear();
      } else {
        buf.add(raw);
      }
    }
    flush();
    final truncated = diffText.contains('truncated');
    for (final e in summary.entries) {
      if (!shown.contains(e.key)) {
        facts.add('${e.key} (${e.value}) is NOT shown in the diff below (cut off).');
      }
    }
    if (truncated) {
      facts.add(
        'The diff below is INCOMPLETE (truncated): you cannot see all of it.',
      );
      if (!allowLarge) {
        blockers.add(
          'The change is too large to review in full for a small task. Split it '
          'into smaller, focused commits (patch only what is needed).',
        );
      }
    }
    final r = DiffFacts._(facts)
      ..isTruncated = truncated
      ..blockers.addAll(blockers)
      ..removedDecls.addAll(removedDecls);
    return r;
  }
}

/// Fraction of [oldText] lines removed by [diff].
double removedRatio(String oldText, DiffResult diff) {
  final total = '\n'.allMatches(oldText).length + 1;
  return diff.removed / total;
}

int lineCount(String text) => '\n'.allMatches(text).length + 1;

/// Plain-language reading of a run's jobs: which step failed and, crucially,
/// whether the build / test steps never ran (so the run says nothing about
/// the code).
String analyzeJobs(List<JobInfo> jobs) {
  final lines = <String>[];
  final buildRe = RegExp(
    r'build|compile|assemble|test|analy|lint',
    caseSensitive: false,
  );
  for (final j in jobs) {
    final failed = j.steps.where((s) => s.conclusion == 'failure').toList();
    if (failed.isEmpty && j.conclusion != 'failure') continue;
    final skipped = [
      for (final s in j.steps)
        if (s.conclusion == 'skipped' && buildRe.hasMatch(s.name)) s.name,
    ];
    final first = failed.isEmpty ? 'unknown step' : failed.first.name;
    lines.add('Job "${j.name}" failed at step "$first".');
    final ranBuild = j.steps.any(
      (s) => s.conclusion == 'success' && buildRe.hasMatch(s.name),
    );
    if (skipped.isNotEmpty) {
      lines.add(
        'Steps that NEVER RAN: ${skipped.join(', ')}. Compile/tests did not '
        'run, so this failure says nothing about whether the code is correct '
        '(it is a setup/signing/infra problem). Do NOT claim the code is fine '
        'or broken from this alone.',
      );
    } else if (!ranBuild && !buildRe.hasMatch(first)) {
      lines.add(
        'No build/test step succeeded before the failure; the code was not verified.',
      );
    }
  }
  return lines.join('\n');
}

final _camelRe = RegExp(r'(?<![\w.$@])([a-z][a-z0-9]*[A-Z]\w{2,})\b(?!\s*[:=(]|\s*->)');

String _stripNoise(String code) => code
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), ' ')
    .replaceAll(RegExp(r'//[^\n]*'), ' ')
    .replaceAll(RegExp(r'"(?:\\.|[^"\\\n])*"'), '""')
    .replaceAll(RegExp(r"'(?:\\.|[^'\\\n])*'"), "''");

bool _declaredIn(String code, String name) {
  final n = RegExp.escape(name);
  return RegExp(
        '\\b(?:val|var|fun|final|const|let|def|late|class|object|enum|typedef)\\s*(?:<[^>]*>\\s*)?(?:[\\w.<>?]+\\.)?$n\\b',
      ).hasMatch(code) ||
      RegExp('\\b$n\\s*[:=](?!=)').hasMatch(code) ||
      RegExp('\\b[A-Z][\\w<>?,\\[\\]]*\\s+$n\\s*[,;)=]').hasMatch(code) ||
      RegExp('\\b(?:int|double|bool|var|String)\\s+$n\\b').hasMatch(code) ||
      RegExp('\\bimport\\b[^\\n]*\\b$n\\b').hasMatch(code);
}

/// camelCase identifiers that [newText] starts using (they do not occur in
/// [oldText]) but that are not declared in the file or in [elsewhere]
/// (other files written in this task). Catches things like
/// `fontSize = mushafFontSize` with no `val mushafFontSize` anywhere.
List<String> undeclaredNewIdentifiers(
  String oldText,
  String newText, {
  Iterable<String> elsewhere = const [],
}) {
  final cleanNew = _stripNoise(newText);
  final oldWords = RegExp(r'\w+').allMatches(oldText).map((m) => m.group(0)!).toSet();
  final seen = <String>{};
  final out = <String>[];
  for (final m in _camelRe.allMatches(cleanNew)) {
    final name = m.group(1)!;
    if (!seen.add(name) || oldWords.contains(name)) continue;
    if (_declaredIn(cleanNew, name)) continue;
    if (elsewhere.any((t) => mentionsWord(t, name))) continue;
    out.add(name);
  }
  return out;
}

/// True when a failed run never reached compile/test, so it proves nothing.
bool jobsNeverBuilt(List<JobInfo> jobs) {
  final buildRe = RegExp(r'build|compile|assemble|test|analy', caseSensitive: false);
  for (final j in jobs) {
    if (j.conclusion != 'failure') continue;
    final failed = j.steps.where((s) => s.conclusion == 'failure').toList();
    final first = failed.isEmpty ? '' : failed.first.name;
    if (j.steps.any((s) => s.conclusion == 'skipped' && buildRe.hasMatch(s.name))) {
      return true;
    }
    if (!buildRe.hasMatch(first) &&
        !j.steps.any((s) => s.conclusion == 'success' && buildRe.hasMatch(s.name))) {
      return true;
    }
  }
  return false;
}

/// A dependency / plugin version the worker wrote into a build file.
class DepRef {
  const DepRef(this.kind, this.name, this.version);
  final String kind; // maven | plugin | pub
  final String name;
  final String version;
  @override
  String toString() => '$name:$version';
}

final _buildFileRe = RegExp(
  r'(^|/)(build\.gradle(\.kts)?|settings\.gradle(\.kts)?|libs\.versions\.toml|pubspec\.yaml|pom\.xml|package\.json)$',
);

bool isBuildFile(String path) => _buildFileRe.hasMatch(path);

final _mavenRe = RegExp(r'''["']([\w.\-]+):([\w.\-]+):([\w.\-+]*\d[\w.\-+]*)["']''');
final _pluginRe = RegExp(
  r'''(?:id\s*\(\s*|id\s+)["']([\w.\-]+)["']\s*\)?\s*version\s*["']([^"']+)["']''',
);
final _pubRe = RegExp(r'^\s{2}([a-z][a-z0-9_]*):\s*\^?(\d+\.\d+\.\d+[\w.\-+]*)\s*$');

/// Dependencies with explicit versions found in [text] (added lines).
List<DepRef> extractDeps(String path, String text) {
  final out = <DepRef>[];
  if (path.endsWith('pubspec.yaml')) {
    for (final l in text.split('\n')) {
      final m = _pubRe.firstMatch(l);
      if (m != null) out.add(DepRef('pub', m.group(1)!, m.group(2)!));
    }
    return out;
  }
  for (final m in _mavenRe.allMatches(text)) {
    out.add(DepRef('maven', '${m.group(1)}:${m.group(2)}', m.group(3)!));
  }
  for (final m in _pluginRe.allMatches(text)) {
    final id = m.group(1)!;
    out.add(DepRef('plugin', id, m.group(2)!));
  }
  return out;
}

const _genericWords = {
  'version', 'implementation', 'plugin', 'plugins', 'classpath', 'api',
  'kapt', 'debug', 'release', 'android', 'kotlin', 'build', 'gradle', 'dependencies',
  'testimplementation', 'androidtestimplementation', 'alias', 'apply', 'false',
};

/// Words that identify what a changed build-file line is about.
Set<String> _depTokens(Iterable<String> lines) {
  final out = <String>{};
  for (final l in lines) {
    for (final m in RegExp(r'[A-Za-z][A-Za-z0-9_.\-]{3,}').allMatches(l)) {
      for (final part in m.group(0)!.split(RegExp(r'[.\-:_]'))) {
        final w = part.toLowerCase();
        if (w.length >= 3 && !_genericWords.contains(w) && !RegExp(r'^\d').hasMatch(w)) {
          out.add(w);
        }
      }
    }
  }
  return out;
}

/// Dependency/version edits are the classic way a small task breaks the
/// build. Returns a rejection message unless the CI errors, the plan or the
/// user's request justify the change.
String? dependencyChangeProblem({
  required String path,
  required DiffResult diff,
  required String ciErrors,
  required String plan,
  required bool userAsked,
  bool isNewFile = false,
}) {
  // Only edits of EXISTING build files can silently break a working build.
  // Creating a build file (e.g. porting an app to Android) is never blocked.
  if (!isBuildFile(path) || userAsked || isNewFile) return null;
  final changed = [
    for (final l in diff.lines)
      if (l.kind != DiffKind.same &&
          RegExp(r'version|id\s*\(|implementation|api\s*\(|classpath|plugin|ksp|kapt|alias|^\s{2,}[a-z_]+:\s*\^?\d', caseSensitive: false)
              .hasMatch(l.text))
        l.text,
  ];
  if (changed.isEmpty) return null;
  final tokens = _depTokens(changed);
  final haystack = '${ciErrors.toLowerCase()}\n${plan.toLowerCase()}';
  if (tokens.any(haystack.contains)) return null;
  return 'Rejected: $path changes dependency/plugin/version lines '
      '(${changed.take(3).map((l) => l.trim()).join(' | ')}) but no CI error or '
      'plan step is about them. Do not touch build files or versions to fix '
      'unrelated errors, and never guess version numbers. Fix the first real '
      'compile error in the source instead.';
}

/// True when the user's request itself is about dependencies/versions.
bool intentAllowsDependencyChange(String text) {
  final t = text.toLowerCase();
  const words = [
    'dependency', 'dependencies', 'library', 'upgrade', 'update version',
    'gradle', 'plugin', 'package', 'مكتبة', 'مكتبه', 'اعتمادية', 'اصدار', 'إصدار',
    'ترقية', 'حدث الاصدار',
  ];
  return words.any(t.contains);
}

/// File paths mentioned in the leader's plan that really exist in [tree]
/// (the rendered file tree), most specific first, at most [max].
List<String> planFiles(String plan, String tree, {int max = 4}) {
  final out = <String>[];
  for (final m in RegExp(r'[\w@./\-]+\.[A-Za-z0-9]{1,6}').allMatches(plan)) {
    var p = m.group(0)!.replaceAll(RegExp(r'^[./]+'), '');
    if (p.endsWith('.')) p = p.substring(0, p.length - 1);
    if (p.isEmpty || out.contains(p)) continue;
    if (!tree.contains(p)) continue;
    if (RegExp(r'\.(png|jpg|jpeg|webp|gif|ttf|otf|jar|apk|aar|so|zip|lock)$', caseSensitive: false).hasMatch(p)) {
      continue;
    }
    out.add(p);
    if (out.length >= max) break;
  }
  return out;
}

// ---- Test-file protection -------------------------------------------------

final _testPathRe = RegExp(
  r'(^|/)(test|tests|__tests__|androidtest|spec)/|[_.\-]?(test|tests|spec)\.[a-z]+$|Test\.(java|kt)$|Tests?\.(cs|swift)$',
  caseSensitive: false,
);

/// True for files that look like automated tests.
bool looksLikeTestFile(String path) => _testPathRe.hasMatch(path);

final _testMarkerRe = RegExp(
  r'(@Test\b|\btest\s*\(|\btestWidgets\s*\(|\bit\s*\(|\bdef\s+test_|\bfun\s+`?test|\bvoid\s+test\w*\s*\(|\bfunc\s+test\w*\s*\()',
);

/// Rough number of test cases in a test file.
int testCount(String text) => _testMarkerRe.allMatches(text).length;

/// Why a change to an existing test file must be refused, or null.
/// [wasRead]: the agent read the file before changing it.
/// [allowRemoval]: the user explicitly asked to remove or shrink tests.
String? testFileProblem({
  required String path,
  required String? oldText,
  required String? newText,
  required bool wasRead,
  required bool allowRemoval,
}) {
  if (oldText == null || !looksLikeTestFile(path) || oldText == newText) return null;
  if (newText == null) {
    return allowRemoval
        ? null
        : 'Blocked: "$path" is a test file and deleting tests is not allowed '
            'unless the user asked for it. Keep it, or fix the test instead.';
  }
  if (!wasRead) {
    return 'Blocked: "$path" is an existing test file you have not read. '
        'read_file it first and edit it with small edit_file patches that '
        'keep every existing test.';
  }
  final before = testCount(oldText);
  final after = testCount(newText);
  final oldLines = lineCount(oldText);
  final newLines = lineCount(newText);
  final fewerTests = after < before;
  final shrunk = oldLines >= 10 && newLines < oldLines * 0.7;
  if ((fewerTests || shrunk) && !allowRemoval) {
    return 'Blocked: this change shrinks the test file "$path" '
        '(tests $before -> $after, lines $oldLines -> $newLines). Existing '
        'tests must stay. Add new tests or fix the failing ones instead of '
        'deleting or rewriting them.';
  }
  return null;
}

/// True when the user explicitly asks to delete or shrink tests.
bool intentAllowsTestRemoval(String text) => RegExp(
  r'(remove|delete|drop|rewrite|replace)\s+(the\s+|all\s+|old\s+)?tests?|(احذف|امسح|شيل|اشيل|ازل|أزل)\s+(ال)?(اختبار|اختبارات|تيست|تستات)',
  caseSensitive: false,
).hasMatch(text);

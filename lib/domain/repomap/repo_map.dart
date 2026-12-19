import '../entities.dart';

/// A compact "map" of the code: per file its top-level symbols and which
/// other files use them. The model reads this instead of crawling files.
class RepoMap {
  RepoMap._();

  static const sourceExts = {
    'dart',
    'kt',
    'java',
    'py',
    'js',
    'ts',
    'tsx',
    'jsx',
    'go',
    'rs',
    'swift',
    'cs',
    'rb',
    'php',
  };
  static const _ignored = {
    '.git',
    'node_modules',
    'build',
    '.dart_tool',
    '.gradle',
    'dist',
    'Pods',
    'target',
    'generated',
    'test',
    'tests',
    '__tests__',
  };

  static final _decls = <RegExp>[
    // Dart / Kotlin / Java / C# / Swift / TS types
    RegExp(
      r'^\s*(?:abstract |final |sealed |base |data |open |export |public |private |internal )*'
      r'(?:class|interface|enum|mixin|extension|object|struct|protocol|trait|type)\s+([A-Za-z_]\w*)',
      multiLine: true,
    ),
    // Python
    RegExp(r'^(?:async\s+)?def\s+([A-Za-z_]\w*)', multiLine: true),
    RegExp(r'^class\s+([A-Za-z_]\w*)', multiLine: true),
    // JS / TS / Kotlin / Go / Rust functions
    RegExp(
      r'^\s*(?:export\s+)?(?:default\s+)?(?:async\s+)?(?:function|fun|func|fn)\s+([A-Za-z_]\w*)',
      multiLine: true,
    ),
    // Dart top-level function: `Future<void> main(` / `String foo(`
    RegExp(
      r'^[A-Za-z_][\w<>?,\s]*\s([a-z_]\w*)\s*\([^;{]*\)\s*(?:async\s*)?(?:\{|=>)',
      multiLine: true,
    ),
  ];

  static const _keywords = {
    'if',
    'for',
    'while',
    'switch',
    'catch',
    'return',
    'else',
    'main',
    'build',
    'when',
    'class',
  };

  static const _testDirs = {'test', 'tests', '__tests__'};

  static bool isSource(TreeEntry e, {bool includeTests = false}) {
    if (e.isDir) return false;
    final parts = e.path.split('/');
    final dirs = parts.sublist(0, parts.length - 1);
    if (dirs.any((d) => _ignored.contains(d) && !(includeTests && _testDirs.contains(d)))) return false;
    final dot = e.name.lastIndexOf('.');
    if (dot < 0) return false;
    return sourceExts.contains(e.name.substring(dot + 1).toLowerCase()) &&
        (e.size ?? 0) < 80000;
  }

  /// Top-level-ish declarations found in [text] (deduplicated, in order).
  static List<String> symbols(String text, {int max = 12}) {
    final seen = <String>{};
    for (final re in _decls) {
      for (final m in re.allMatches(text)) {
        final n = m.group(1)!;
        if (n.startsWith('_') || _keywords.contains(n) || n.length < 3) {
          continue;
        }
        seen.add(n);
        if (seen.length >= max) return seen.toList();
      }
    }
    return seen.toList();
  }

  /// Builds the rendered map from already-read file contents.
  static String render(
    Map<String, String> files, {
    int maxChars = 6000,
    int maxUsers = 4,
  }) {
    final syms = {for (final e in files.entries) e.key: symbols(e.value)};
    // Only class-like (capitalised) names are tracked for "used by".
    final tracked = <String, String>{}; // symbol -> defining file
    for (final e in syms.entries) {
      for (final s in e.value) {
        if (RegExp(r'^[A-Z]').hasMatch(s)) tracked.putIfAbsent(s, () => e.key);
      }
    }
    final users = <String, Set<String>>{}; // file -> files that use its symbols
    for (final f in files.entries) {
      for (final t in tracked.entries) {
        if (t.value == f.key) continue;
        if (f.value.contains(t.key)) {
          (users[t.value] ??= {}).add(f.key);
        }
      }
    }
    final paths = files.keys.toList()..sort();
    final b = StringBuffer();
    for (final p in paths) {
      final s = syms[p]!;
      if (s.isEmpty) continue;
      final u = (users[p] ?? {}).toList()..sort();
      final line = StringBuffer('$p: ${s.join(', ')}');
      if (u.isNotEmpty) {
        line.write(
          '  <- ${u.take(maxUsers).join(', ')}${u.length > maxUsers ? ' +${u.length - maxUsers}' : ''}',
        );
      }
      if (b.length + line.length + 1 > maxChars) {
        b.writeln('... (map truncated; use search_code / list_files)');
        break;
      }
      b.writeln(line);
    }
    return b.toString().trim();
  }
}

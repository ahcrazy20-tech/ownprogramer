/// Code navigation over already-read file texts: where a symbol is declared
/// and where it is used. Pure text analysis (no language server), tuned for
/// Dart, Kotlin, Java, TypeScript/JavaScript, Python, Swift and Go.
class CodeNav {
  CodeNav._();

  static final _ident = RegExp(r'^[A-Za-z_$][\w$]*$');

  static bool isIdentifier(String s) => _ident.hasMatch(s);

  /// A word-boundary pattern for [name] (`$` is escaped).
  static RegExp wordRe(String name) =>
      RegExp('(?<![\\w\$])${RegExp.escape(name)}(?![\\w\$])');

  /// Declaration forms: type-like, function-like, field/variable-like.
  static List<RegExp> _declRes(String n) {
    final e = RegExp.escape(n);
    return [
      RegExp(
        '^\\s*(?:@\\w+\\s+)*(?:(?:abstract|final|sealed|base|data|open|export|public|private|internal|protected|static|const|late|inline|value|enum|annotation)\\s+)*'
        '(?:class|interface|enum|mixin|extension|object|struct|protocol|trait|type|typedef)\\s+$e(?![\\w\$])',
      ),
      RegExp(
        '^\\s*(?:export\\s+)?(?:default\\s+)?(?:async\\s+)?(?:suspend\\s+)?(?:private\\s+|public\\s+|internal\\s+|protected\\s+)?'
        '(?:function|fun|func|fn|def)\\s+(?:\\w+\\.)?$e\\s*[<(]',
      ),
      // Dart / Java / C#-style methods: `Future<void> name(`, `String name(`, `void name(`.
      RegExp(
        '^\\s*(?:@\\w+\\s+)*(?:(?:static|final|public|private|protected|override|abstract|external|const|async)\\s+)*'
        '[A-Za-z_][\\w<>?,.\\[\\]\\s]*?\\s$e\\s*\\([^;]*\\)\\s*(?:async\\s*)?(?:\\{|=>|;|\$)',
      ),
      RegExp(
        '^\\s*(?:(?:static|final|late|const|var|val|let|private|public|protected|override|lateinit)\\s+)+'
        '(?:[A-Za-z_][\\w<>?,.\\[\\]]*\\s+)?$e(?![\\w\$])\\s*[:=;,)]',
      ),
    ];
  }

  static bool _isComment(String line) {
    final t = line.trimLeft();
    return t.startsWith('//') ||
        t.startsWith('#') ||
        t.startsWith('*') ||
        t.startsWith('/*');
  }

  /// Declarations of [name]: `path:line: <source line>`.
  static List<String> definitions(
    String name,
    Map<String, String> files, {
    int max = 12,
  }) {
    if (!isIdentifier(name)) return const [];
    final res = _declRes(name);
    final out = <String>[];
    final paths = files.keys.toList()..sort();
    for (final p in paths) {
      final lines = files[p]!.split('\n');
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i];
        if (!l.contains(name) || _isComment(l)) continue;
        if (res.any((r) => r.hasMatch(l))) {
          out.add('$p:${i + 1}: ${_clip(l)}');
          if (out.length >= max) return out;
        }
      }
    }
    return out;
  }

  /// Uses of [name] (word match, comments skipped, declarations excluded),
  /// grouped by file and capped.
  static List<String> references(
    String name,
    Map<String, String> files, {
    int max = 40,
  }) {
    if (!isIdentifier(name)) return const [];
    final re = wordRe(name);
    final decl = _declRes(name);
    final out = <String>[];
    final paths = files.keys.toList()..sort();
    for (final p in paths) {
      final lines = files[p]!.split('\n');
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i];
        if (!re.hasMatch(l) || _isComment(l)) continue;
        if (decl.any((r) => r.hasMatch(l))) continue;
        out.add('$p:${i + 1}: ${_clip(l)}');
        if (out.length >= max) {
          out.add('... more references (narrow the search or read the files)');
          return out;
        }
      }
    }
    return out;
  }

  static String _clip(String l) {
    final t = l.trim();
    return t.length > 140 ? '${t.substring(0, 140)}…' : t;
  }
}

/// Picks and renders the few files that tell the model what a project is:
/// project instructions, README and the build manifests. Sent once in the
/// system prompt so the worker does not spend requests discovering them.
class ProjectContext {
  ProjectContext._();

  static const maxFiles = 5;

  static const _docs = ['AGENTS.md', 'CLAUDE.md', 'README.md', 'readme.md'];
  static const _manifests = [
    'pubspec.yaml',
    'package.json',
    'settings.gradle.kts',
    'settings.gradle',
    'app/build.gradle.kts',
    'app/build.gradle',
    'build.gradle.kts',
    'build.gradle',
    'pom.xml',
    'pyproject.toml',
    'requirements.txt',
    'Cargo.toml',
    'go.mod',
  ];

  /// Root-level docs first, then manifests at the root or one folder down
  /// (e.g. `android/app/build.gradle.kts`), at most [maxFiles].
  static List<String> pick(Iterable<String> paths) {
    final all = paths.toSet();
    final out = <String>[];
    for (final d in _docs) {
      if (all.contains(d) && !out.contains(d)) out.add(d);
    }
    // One doc is enough of each kind: keep the first two found.
    if (out.length > 2) out.removeRange(2, out.length);
    for (final m in _manifests) {
      if (out.length >= maxFiles) break;
      if (all.contains(m)) {
        out.add(m);
        continue;
      }
      final nested = all.where((p) => p.endsWith('/$m') && '/'.allMatches(p).length <= m.split('/').length + 1);
      if (nested.isNotEmpty) out.add((nested.toList()..sort()).first);
    }
    return out.take(maxFiles).toList();
  }

  /// "### path" blocks, each cut to [perFile] characters, [total] overall.
  static String render(
    Map<String, String> texts, {
    int perFile = 1500,
    int total = 5000,
  }) {
    final b = StringBuffer();
    for (final e in texts.entries) {
      final body = e.value.trim();
      if (body.isEmpty) continue;
      final cut = body.length > perFile ? '${body.substring(0, perFile)}\n[cut]' : body;
      final block = '### ${e.key}\n$cut\n\n';
      if (b.length + block.length > total) break;
      b.write(block);
    }
    return b.toString().trim();
  }
}

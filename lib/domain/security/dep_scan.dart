import 'dart:convert';

/// A dependency pinned to an exact version, in OSV's naming.
class Dep {
  const Dep(this.ecosystem, this.name, this.version);
  final String ecosystem; // Pub, npm, PyPI, Maven
  final String name;
  final String version;

  @override
  bool operator ==(Object other) =>
      other is Dep &&
      other.ecosystem == ecosystem &&
      other.name == name &&
      other.version == version;

  @override
  int get hashCode => Object.hash(ecosystem, name, version);

  @override
  String toString() => '$name $version ($ecosystem)';
}

/// A dependency with known vulnerabilities (OSV ids such as GHSA-xxxx).
class VulnFinding {
  const VulnFinding(this.dep, this.ids);
  final Dep dep;
  final List<String> ids;
}

class DepScan {
  DepScan._();

  /// Lockfile / manifest names the scanner understands.
  static bool isDepFile(String path) {
    final n = path.split('/').last;
    return n == 'pubspec.lock' ||
        n == 'package-lock.json' ||
        n == 'requirements.txt' ||
        n == 'build.gradle' ||
        n == 'build.gradle.kts' ||
        n == 'libs.versions.toml';
  }

  static List<Dep> parse(String path, String text) {
    final n = path.split('/').last;
    switch (n) {
      case 'pubspec.lock':
        return parsePubspecLock(text);
      case 'package-lock.json':
        return parsePackageLock(text);
      case 'requirements.txt':
        return parseRequirements(text);
      case 'libs.versions.toml':
        return parseVersionCatalog(text);
      default:
        return parseGradle(text);
    }
  }

  /// `pubspec.lock`: only hosted packages have an advisory database entry.
  static List<Dep> parsePubspecLock(String text) {
    final out = <Dep>[];
    String? name;
    String? source;
    String? version;
    void flush() {
      if (name != null && version != null && source == 'hosted') {
        out.add(Dep('Pub', name!, version!));
      }
      name = null;
      source = null;
      version = null;
    }

    for (final raw in text.split('\n')) {
      if (RegExp(r'^  [A-Za-z0-9_]+:\s*$').hasMatch(raw)) {
        flush();
        name = raw.trim().replaceAll(':', '');
      } else if (name != null) {
        final m = RegExp(r'^    (source|version):\s*"?([^"\s]+)"?\s*$')
            .firstMatch(raw);
        if (m != null) {
          if (m.group(1) == 'source') {
            source = m.group(2);
          } else {
            version = m.group(2);
          }
        }
      }
    }
    flush();
    return out;
  }

  static List<Dep> parsePackageLock(String text) {
    try {
      final j = jsonDecode(text);
      if (j is! Map) return const [];
      final out = <Dep>{};
      final pk = j['packages'];
      if (pk is Map) {
        pk.forEach((k, v) {
          if (k is String && v is Map && k.contains('node_modules/')) {
            final name = k.split('node_modules/').last;
            final ver = v['version'];
            if (ver is String && name.isNotEmpty) {
              out.add(Dep('npm', name, ver));
            }
          }
        });
      } else if (j['dependencies'] is Map) {
        (j['dependencies'] as Map).forEach((k, v) {
          if (k is String && v is Map && v['version'] is String) {
            out.add(Dep('npm', k, v['version'] as String));
          }
        });
      }
      return out.toList();
    } on FormatException {
      return const [];
    }
  }

  /// Only exact pins (`name==1.2.3`) can be checked.
  static List<Dep> parseRequirements(String text) {
    final out = <Dep>[];
    for (final l in text.split('\n')) {
      final m = RegExp(
        r'^\s*([A-Za-z0-9_.\-]+)(?:\[[^\]]*\])?\s*==\s*([A-Za-z0-9_.\-+]+)',
      ).firstMatch(l);
      if (m != null) out.add(Dep('PyPI', m.group(1)!, m.group(2)!));
    }
    return out;
  }

  /// `implementation("group:artifact:1.2.3")` and `'group:artifact:1.2.3'`.
  static List<Dep> parseGradle(String text) {
    final out = <Dep>{};
    final re = RegExp(
      r'''["']([A-Za-z0-9_.\-]+):([A-Za-z0-9_.\-]+):([0-9][A-Za-z0-9_.\-+]*)["']''',
    );
    for (final m in re.allMatches(text)) {
      out.add(Dep('Maven', '${m.group(1)}:${m.group(2)}', m.group(3)!));
    }
    return out.toList();
  }

  /// `[libraries] x = { module = "g:a", version = "1.2.3" }` (literal versions only).
  static List<Dep> parseVersionCatalog(String text) {
    final out = <Dep>[];
    final re = RegExp(
      r'''module\s*=\s*["']([^"':]+:[^"':]+)["']\s*,\s*version\s*=\s*["']([^"']+)["']''',
    );
    for (final m in re.allMatches(text)) {
      out.add(Dep('Maven', m.group(1)!, m.group(2)!));
    }
    return out;
  }

  static Map<String, dynamic> batchBody(List<Dep> deps) => {
    'queries': [
      for (final d in deps)
        {
          'package': {'name': d.name, 'ecosystem': d.ecosystem},
          'version': d.version,
        },
    ],
  };

  /// Maps an OSV `querybatch` answer back to the queried dependencies.
  static List<VulnFinding> parseBatch(List<Dep> deps, Object? response) {
    if (response is! Map || response['results'] is! List) return const [];
    final results = response['results'] as List;
    final out = <VulnFinding>[];
    for (var i = 0; i < results.length && i < deps.length; i++) {
      final r = results[i];
      if (r is! Map || r['vulns'] is! List) continue;
      final ids = [
        for (final v in r['vulns'] as List)
          if (v is Map && v['id'] is String) v['id'] as String,
      ];
      if (ids.isNotEmpty) out.add(VulnFinding(deps[i], ids));
    }
    return out;
  }

  static String render(
    List<VulnFinding> found,
    int scanned, {
    int maxLines = 25,
  }) {
    if (found.isEmpty) {
      return 'No known vulnerabilities in $scanned checked dependencies (OSV database).';
    }
    final b = StringBuffer(
      '${found.length} of $scanned dependencies have known vulnerabilities (OSV):\n',
    );
    for (final f in found.take(maxLines)) {
      b.writeln(
        '- ${f.dep}: ${f.ids.take(4).join(', ')}${f.ids.length > 4 ? ' +${f.ids.length - 4}' : ''}',
      );
    }
    if (found.length > maxLines) {
      b.writeln('... ${found.length - maxLines} more');
    }
    b.write(
      'Only upgrade when a fixed version exists (see https://osv.dev/<ID>); never guess a version.',
    );
    return b.toString();
  }
}

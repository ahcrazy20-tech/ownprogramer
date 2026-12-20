import 'dart:convert';

import 'package:dio/dio.dart';

/// Fetches live package documentation and latest version metadata from public
/// registries (pub.dev, npm, PyPI, GitHub README) so the agent never guesses
/// outdated APIs or dependency versions.
class PackageDocsService {
  PackageDocsService({Dio? dio})
    : _dio = dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 12),
              validateStatus: (s) => s != null && s < 500,
            ),
          );

  final Dio _dio;
  static const _maxChars = 4000;

  Future<String> lookup(String ecosystem, String name) async {
    final eco = ecosystem.trim().toLowerCase();
    final pkg = name.trim();
    if (pkg.isEmpty) {
      return 'ERROR: package name must be a non-empty string.';
    }
    try {
      switch (eco) {
        case 'pub':
          return await _pub(pkg);
        case 'npm':
          return await _npm(pkg);
        case 'pypi':
          return await _pypi(pkg);
        case 'github':
          return await _github(pkg);
        default:
          return 'ERROR: unsupported ecosystem "$ecosystem". Use one of: pub, npm, pypi, github.';
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        return 'Package "$pkg" not found in $eco.';
      }
      return 'ERROR: network error while fetching docs for $eco:$pkg (${e.message ?? e.type.name}).';
    } catch (e) {
      return 'ERROR: failed to parse docs for $eco:$pkg ($e).';
    }
  }

  Future<String> _pub(String pkg) async {
    final res = await _dio.get<dynamic>(
      'https://pub.dev/api/packages/${Uri.encodeComponent(pkg)}',
    );
    if (res.statusCode == 404) {
      return 'Package "$pkg" not found on pub.dev.';
    }
    if (res.statusCode != 200 || res.data is! Map) {
      return 'pub.dev returned HTTP ${res.statusCode} for "$pkg".';
    }
    final data = res.data as Map;
    final latest = (data['latest'] as Map?) ?? const {};
    final version = '${latest['version'] ?? 'unknown'}';
    final pubspec = (latest['pubspec'] as Map?) ?? const {};
    final desc = '${pubspec['description'] ?? ''}'.trim();
    final env = (pubspec['environment'] as Map?) ?? const {};
    final sdk = env['sdk'];
    final deps = (pubspec['dependencies'] as Map?)?.keys.take(15).join(', ');
    final repo = pubspec['repository'] ?? pubspec['homepage'];
    final versionsRaw = (data['versions'] as List?) ?? const [];
    final recent = versionsRaw
        .map((v) => v is Map ? '${v['version'] ?? ''}' : '')
        .where((s) => s.isNotEmpty)
        .toList();
    final lastFive = recent.length > 5
        ? recent.sublist(recent.length - 5).reversed.join(', ')
        : recent.reversed.join(', ');

    final b = StringBuffer()
      ..writeln('pub.dev: $pkg @ $version')
      ..writeln('Description: ${desc.isEmpty ? '(none)' : desc}');
    if (sdk != null) b.writeln('SDK constraint: $sdk');
    if (lastFive.isNotEmpty) b.writeln('Recent versions: $lastFive');
    if (deps != null && deps.isNotEmpty) b.writeln('Dependencies: $deps');
    if (repo != null) b.writeln('Repository: $repo');
    return _cap(b.toString().trim());
  }

  Future<String> _npm(String pkg) async {
    final encoded = pkg.startsWith('@')
        ? '@${pkg.substring(1).split('/').map(Uri.encodeComponent).join('/')}'
        : Uri.encodeComponent(pkg);
    final res = await _dio.get<dynamic>('https://registry.npmjs.org/$encoded');
    if (res.statusCode == 404) {
      return 'Package "$pkg" not found on npm.';
    }
    if (res.statusCode != 200 || res.data is! Map) {
      return 'npm registry returned HTTP ${res.statusCode} for "$pkg".';
    }
    final data = res.data as Map;
    final tags = (data['dist-tags'] as Map?) ?? const {};
    final latest = '${tags['latest'] ?? 'unknown'}';
    final desc = '${data['description'] ?? ''}'.trim();
    final versions = (data['versions'] as Map?) ?? const {};
    final vInfo = (versions[latest] as Map?) ?? const {};
    final engines = vInfo['engines'];
    final peers = (vInfo['peerDependencies'] as Map?)?.keys.take(15).join(', ');
    final readme = '${data['readme'] ?? ''}'.trim();

    final b = StringBuffer()
      ..writeln('npm: $pkg @ $latest')
      ..writeln('Description: ${desc.isEmpty ? '(none)' : desc}');
    if (engines is Map && engines.isNotEmpty) {
      b.writeln('Engines: ${jsonEncode(engines)}');
    }
    if (peers != null && peers.isNotEmpty) b.writeln('Peer dependencies: $peers');
    if (readme.isNotEmpty) {
      b
        ..writeln()
        ..writeln('README excerpt:')
        ..writeln(readme.length > 2000 ? readme.substring(0, 2000) : readme);
    }
    return _cap(b.toString().trim());
  }

  Future<String> _pypi(String pkg) async {
    final res = await _dio.get<dynamic>(
      'https://pypi.org/pypi/${Uri.encodeComponent(pkg)}/json',
    );
    if (res.statusCode == 404) {
      return 'Package "$pkg" not found on PyPI.';
    }
    if (res.statusCode != 200 || res.data is! Map) {
      return 'PyPI returned HTTP ${res.statusCode} for "$pkg".';
    }
    final info = ((res.data as Map)['info'] as Map?) ?? const {};
    final version = '${info['version'] ?? 'unknown'}';
    final requiresPython = info['requires_python'];
    final summary = '${info['summary'] ?? ''}'.trim();
    final requiresDist = ((info['requires_dist'] as List?) ?? const [])
        .map((e) => '$e')
        .take(15)
        .join(', ');
    final description = '${info['description'] ?? ''}'.trim();

    final b = StringBuffer()
      ..writeln('PyPI: $pkg @ $version')
      ..writeln('Summary: ${summary.isEmpty ? '(none)' : summary}');
    if (requiresPython != null && '$requiresPython'.isNotEmpty) {
      b.writeln('Requires Python: $requiresPython');
    }
    if (requiresDist.isNotEmpty) b.writeln('Dependencies: $requiresDist');
    if (description.isNotEmpty) {
      b
        ..writeln()
        ..writeln('Description excerpt:')
        ..writeln(
          description.length > 2000 ? description.substring(0, 2000) : description,
        );
    }
    return _cap(b.toString().trim());
  }

  Future<String> _github(String ownerRepo) async {
    final parts = ownerRepo.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.length != 2) {
      return 'ERROR: GitHub lookup expects "owner/repo", got "$ownerRepo".';
    }
    final res = await _dio.get<dynamic>(
      'https://api.github.com/repos/${Uri.encodeComponent(parts[0])}/${Uri.encodeComponent(parts[1])}/readme',
      options: Options(
        validateStatus: (s) => s != null && s < 500,
        headers: {
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
        },
      ),
    );
    if (res.statusCode == 404) {
      return 'README not found for GitHub repo "$ownerRepo".';
    }
    if (res.statusCode != 200 || res.data is! Map) {
      return 'GitHub returned HTTP ${res.statusCode} for "$ownerRepo".';
    }
    final raw = ((res.data as Map)['content'] as String?) ?? '';
    final cleaned = raw.replaceAll('\n', '');
    if (cleaned.isEmpty) {
      return 'README for "$ownerRepo" is empty.';
    }
    final text = utf8.decode(base64.decode(cleaned), allowMalformed: true);
    final excerpt = text.length > 3500 ? '${text.substring(0, 3500)}\n[truncated]' : text;
    return _cap('GitHub README ($ownerRepo):\n$excerpt');
  }

  static String _cap(String s) =>
      s.length <= _maxChars ? s : '${s.substring(0, _maxChars)}\n[truncated]';
}

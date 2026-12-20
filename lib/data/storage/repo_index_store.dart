import 'dart:convert';
import 'dart:io';

/// Persists a repo's source-file index on disk keyed by commit SHA, so symbol
/// navigation (`find_references`, `go_to_definition`) stays instant across app
/// restarts without re-fetching dozens of files from GitHub.
class RepoIndexStore {
  RepoIndexStore(this._dirProvider);

  final Future<Directory> Function() _dirProvider;
  static const _maxFileBytes = 80 * 1024;
  static const _maxTotalBytes = 2 * 1024 * 1024;

  static String _safeName(String repoFullName) =>
      repoFullName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

  Future<File> _fileFor(String repoFullName) async {
    final dir = await _dirProvider();
    return File('${dir.path}${Platform.pathSeparator}repo_index_${_safeName(repoFullName)}.json');
  }

  Future<Map<String, String>?> read(String repoFullName, String sha) async {
    if (sha.isEmpty) return null;
    try {
      final f = await _fileFor(repoFullName);
      if (!await f.exists()) return null;
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is! Map || decoded['sha'] != sha) return null;
      final rawFiles = decoded['files'];
      if (rawFiles is! Map) return null;
      return {
        for (final e in rawFiles.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      };
    } catch (_) {
      return null;
    }
  }

  Future<void> write(
    String repoFullName,
    String sha,
    Map<String, String> files,
  ) async {
    if (sha.isEmpty || files.isEmpty) return;
    try {
      final filtered = <String, String>{};
      var total = 0;
      final paths = files.keys.toList()..sort();
      for (final p in paths) {
        final content = files[p]!;
        final size = utf8.encode(content).length;
        if (size > _maxFileBytes) continue;
        if (total + size > _maxTotalBytes) break;
        filtered[p] = content;
        total += size;
      }
      if (filtered.isEmpty) return;
      final f = await _fileFor(repoFullName);
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode({'sha': sha, 'files': filtered}));
      await tmp.rename(f.path);
    } catch (_) {
      // Cache writes are best effort.
    }
  }

  Future<void> clear(String repoFullName) async {
    try {
      final f = await _fileFor(repoFullName);
      if (await f.exists()) await f.delete();
    } catch (_) {
      // Best effort.
    }
  }
}

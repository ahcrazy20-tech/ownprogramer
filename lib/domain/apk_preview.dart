/// A test build of a PR: the successful CI run for the PR's head commit that
/// uploaded an APK artifact. When [artifactId] is known, the app can download
/// the zip directly with the GitHub token, extract the APK, and open it.
class ApkPreview {
  const ApkPreview({
    required this.runUrl,
    required this.artifactName,
    required this.sizeBytes,
    this.artifactId,
  });
  final String runUrl;
  final String artifactName;
  final int sizeBytes;
  final int? artifactId;

  String get sizeLabel => sizeBytes >= 1024 * 1024
      ? '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
      : '${(sizeBytes / 1024).round()} KB';

  /// Picks the APK artifact from a `GET /actions/runs/{id}/artifacts` list:
  /// name contains "apk", not expired. Returns (name, size) or null.
  static (String, int)? pick(List<dynamic> artifacts) {
    final hit = pickWithId(artifacts);
    return hit == null ? null : (hit.$2, hit.$3);
  }

  /// Picks the APK artifact including its numeric id for direct download.
  static (int?, String, int)? pickWithId(List<dynamic> artifacts) {
    for (final a in artifacts) {
      if (a is! Map) continue;
      final name = (a['name'] as String?) ?? '';
      if (!name.toLowerCase().contains('apk')) continue;
      if (a['expired'] == true) continue;
      final id = a['id'] is int ? a['id'] as int : null;
      return (id, name, (a['size_in_bytes'] as int?) ?? 0);
    }
    return null;
  }
}

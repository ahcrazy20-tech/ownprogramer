/// A test build of a PR: the successful CI run for the PR's head commit that
/// uploaded an APK artifact. The artifact itself needs the user's GitHub
/// login to download, so the app opens the run page (artifacts section).
class ApkPreview {
  const ApkPreview({
    required this.runUrl,
    required this.artifactName,
    required this.sizeBytes,
  });
  final String runUrl;
  final String artifactName;
  final int sizeBytes;

  String get sizeLabel => sizeBytes >= 1024 * 1024
      ? '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
      : '${(sizeBytes / 1024).round()} KB';

  /// Picks the APK artifact from a `GET /actions/runs/{id}/artifacts` list:
  /// name contains "apk", not expired. Returns (name, size) or null.
  static (String, int)? pick(List<dynamic> artifacts) {
    for (final a in artifacts) {
      if (a is! Map) continue;
      final name = (a['name'] as String?) ?? '';
      if (!name.toLowerCase().contains('apk')) continue;
      if (a['expired'] == true) continue;
      return (name, (a['size_in_bytes'] as int?) ?? 0);
    }
    return null;
  }
}

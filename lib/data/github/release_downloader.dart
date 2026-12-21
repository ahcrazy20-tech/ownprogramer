import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/errors.dart';
import '../../core/zip_extract.dart';
import '../../domain/entities.dart';
import 'github_extras.dart';

class ReleaseAssetInfo {
  const ReleaseAssetInfo({
    required this.id,
    required this.name,
    required this.sizeBytes,
    required this.downloadUrl,
    required this.contentType,
  });

  final int id;
  final String name;
  final int sizeBytes;
  final String downloadUrl;
  final String contentType;

  bool get isApk => name.toLowerCase().endsWith('.apk');
  String get sizeLabel => formatFileSize(sizeBytes);

  factory ReleaseAssetInfo.fromJson(Map<String, dynamic> j) => ReleaseAssetInfo(
    id: (j['id'] as int?) ?? 0,
    name: (j['name'] as String?) ?? 'asset',
    sizeBytes: (j['size'] as int?) ?? 0,
    downloadUrl: (j['browser_download_url'] as String?) ?? '',
    contentType: (j['content_type'] as String?) ?? '',
  );
}

class ReleaseInfo {
  const ReleaseInfo({
    required this.id,
    required this.tagName,
    required this.name,
    required this.htmlUrl,
    required this.publishedAt,
    required this.assets,
  });

  final int id;
  final String tagName;
  final String name;
  final String htmlUrl;
  final DateTime? publishedAt;
  final List<ReleaseAssetInfo> assets;

  factory ReleaseInfo.fromJson(Map<String, dynamic> j) => ReleaseInfo(
    id: (j['id'] as int?) ?? 0,
    tagName: (j['tag_name'] as String?) ?? '',
    name: (j['name'] as String?) ?? (j['tag_name'] as String?) ?? '',
    htmlUrl: (j['html_url'] as String?) ?? '',
    publishedAt: DateTime.tryParse((j['published_at'] as String?) ?? ''),
    assets: [
      for (final a in (j['assets'] as List?) ?? const [])
        if (a is Map)
          ReleaseAssetInfo.fromJson(Map<String, dynamic>.from(a)),
    ],
  );
}

class RepoArtifactInfo {
  const RepoArtifactInfo({
    required this.id,
    required this.name,
    required this.sizeBytes,
    required this.expired,
    required this.branch,
    required this.createdAt,
  });

  final int id;
  final String name;
  final int sizeBytes;
  final bool expired;
  final String branch;
  final DateTime? createdAt;

  String get sizeLabel => formatFileSize(sizeBytes);

  factory RepoArtifactInfo.fromJson(Map<String, dynamic> j) {
    final wf = j['workflow_run'];
    final branch = wf is Map ? (wf['head_branch'] as String?) ?? '' : '';
    return RepoArtifactInfo(
      id: (j['id'] as int?) ?? 0,
      name: (j['name'] as String?) ?? 'artifact',
      sizeBytes: (j['size_in_bytes'] as int?) ?? 0,
      expired: (j['expired'] as bool?) ?? false,
      branch: branch,
      createdAt: DateTime.tryParse((j['created_at'] as String?) ?? ''),
    );
  }
}

String formatFileSize(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}

Dio _apiDio(String token) => Dio(
  BaseOptions(
    baseUrl: 'https://api.github.com',
    connectTimeout: const Duration(seconds: 20),
    receiveTimeout: const Duration(seconds: 120),
    headers: {
      'Authorization': 'Bearer $token',
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
    },
  ),
);

/// Lists recent GitHub Releases and their downloadable assets (e.g. APK).
Future<List<ReleaseInfo>> listRepoReleases(
  String token,
  RepoRef repo, {
  Dio? dio,
  int perPage = 15,
}) async {
  final client = dio ?? _apiDio(token);
  try {
    final res = await client.get<dynamic>(
      '/repos/${repo.owner}/${repo.name}/releases',
      queryParameters: {'per_page': perPage},
    );
    final list = (res.data as List?) ?? const [];
    return [
      for (final r in list)
        if (r is Map) ReleaseInfo.fromJson(Map<String, dynamic>.from(r)),
    ];
  } on DioException catch (e) {
    throw GitHubException(
      'Could not load releases: ${e.message ?? e.type.name}',
    );
  }
}

/// Lists recent non-expired GitHub Actions artifacts across all branches.
Future<List<RepoArtifactInfo>> listRepoArtifacts(
  String token,
  RepoRef repo, {
  Dio? dio,
  int perPage = 25,
}) async {
  final client = dio ?? _apiDio(token);
  try {
    final res = await client.get<dynamic>(
      '/repos/${repo.owner}/${repo.name}/actions/artifacts',
      queryParameters: {'per_page': perPage},
    );
    final list = ((res.data as Map?)?['artifacts'] as List?) ?? const [];
    return [
      for (final a in list)
        if (a is Map && a['expired'] != true)
          RepoArtifactInfo.fromJson(Map<String, dynamic>.from(a)),
    ];
  } on DioException catch (e) {
    throw GitHubException(
      'Could not load artifacts: ${e.message ?? e.type.name}',
    );
  }
}

String _safeFileName(String raw) =>
    raw.split('/').last.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

/// Downloads a GitHub Release asset directly to the temp directory without
/// forwarding the Authorization header to the signed storage redirect.
Future<String> downloadReleaseAssetToFile(
  String token,
  RepoRef repo,
  ReleaseAssetInfo asset, {
  Dio? dio,
  Future<Directory> Function()? tempDir,
  void Function(int received, int total)? onProgress,
}) async {
  final client = dio ?? _apiDio(token);
  try {
    final apiRes = await client.get<dynamic>(
      '/repos/${repo.owner}/${repo.name}/releases/assets/${asset.id}',
      options: Options(
        followRedirects: false,
        responseType: ResponseType.bytes,
        headers: {'Accept': 'application/octet-stream'},
        validateStatus: (s) => s != null && s < 400,
      ),
    );
    final dir = await (tempDir ?? getTemporaryDirectory)();
    final outPath = '${dir.path}/${_safeFileName(asset.name)}';
    final loc = apiRes.headers.value('location');
    if (loc != null) {
      final plain = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(minutes: 5),
        ),
      );
      await plain.download(
        loc,
        outPath,
        onReceiveProgress: onProgress,
      );
      return outPath;
    }
    final data = apiRes.data;
    final bytes = data is List<int> ? data : const <int>[];
    await File(outPath).writeAsBytes(bytes, flush: true);
    return outPath;
  } on DioException catch (e) {
    throw GitHubException(
      'Release asset download failed: ${e.message ?? e.type.name}',
    );
  }
}

/// Downloads a GitHub Actions artifact zip, extracts the APK if one exists,
/// or saves the raw `.zip` file so the user can open/share it directly.
Future<({String path, bool isApk})> downloadArtifactToFile(
  String token,
  RepoRef repo,
  RepoArtifactInfo artifact, {
  Dio? dio,
  Future<Directory> Function()? tempDir,
}) async {
  final client = dio ?? _apiDio(token);
  final zipBytes = await downloadArtifactZipBytes(client, repo, artifact.id);
  final dir = await (tempDir ?? getTemporaryDirectory)();
  final apk = extractFirstApkFromZip(zipBytes);
  if (apk != null) {
    final outPath = '${dir.path}/${_safeFileName(apk.name)}';
    await File(outPath).writeAsBytes(apk.bytes, flush: true);
    return (path: outPath, isApk: true);
  }
  final outPath = '${dir.path}/${_safeFileName(artifact.name)}.zip';
  await File(outPath).writeAsBytes(zipBytes, flush: true);
  return (path: outPath, isApk: false);
}

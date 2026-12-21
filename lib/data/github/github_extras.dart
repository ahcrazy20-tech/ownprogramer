import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/errors.dart';
import '../../core/zip_extract.dart';
import '../../domain/apk_preview.dart';
import '../../domain/entities.dart';

Dio _authedDio(String token) => Dio(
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

/// Lists branch names for [repo], putting the default branch first and sorting
/// the rest alphabetically (`ai/*` branches stay easy to browse).
Future<List<String>> listRepoBranches(
  String token,
  RepoRef repo, {
  Dio? dio,
  int perPage = 100,
}) async {
  final client = dio ?? _authedDio(token);
  try {
    final res = await client.get<dynamic>(
      '/repos/${repo.owner}/${repo.name}/branches',
      queryParameters: {'per_page': perPage},
    );
    final list = (res.data as List?) ?? const [];
    final names = <String>[
      for (final b in list)
        if (b is Map && b['name'] is String) b['name'] as String,
    ];
    names.sort((a, b) {
      if (a == repo.defaultBranch) return -1;
      if (b == repo.defaultBranch) return 1;
      final aAi = a.startsWith('ai/');
      final bAi = b.startsWith('ai/');
      if (aAi != bAi) return aAi ? -1 : 1;
      return a.compareTo(b);
    });
    if (!names.contains(repo.defaultBranch)) {
      names.insert(0, repo.defaultBranch);
    }
    return names;
  } on DioException catch (e) {
    throw GitHubException('Could not list branches: ${e.message ?? e.type.name}');
  }
}

/// Finds the APK artifact for [headSha], downloads its zip, extracts the APK
/// to the temporary directory, and returns the extracted file path.
/// Returns `null` when no successful APK artifact exists yet.
Future<({String path, String name, String sizeLabel, String runUrl})?>
downloadTestApkForCommit(
  String token,
  RepoRef repo,
  String headSha, {
  Dio? dio,
  Future<Directory> Function()? tempDir,
}) async {
  final client = dio ?? _authedDio(token);
  final runsRes = await client.get<dynamic>(
    '/repos/${repo.owner}/${repo.name}/actions/runs',
    queryParameters: {'per_page': 30, 'head_sha': headSha},
  );
  final runs = ((runsRes.data as Map?)?['workflow_runs'] as List?) ?? const [];
  for (final raw in runs) {
    if (raw is! Map) continue;
    if (raw['status'] != 'completed' || raw['conclusion'] != 'success') {
      continue;
    }
    final runId = raw['id'];
    final runUrl = (raw['html_url'] as String?) ?? '';
    final artRes = await client.get<dynamic>(
      '/repos/${repo.owner}/${repo.name}/actions/runs/$runId/artifacts',
    );
    final artifacts = ((artRes.data as Map?)?['artifacts'] as List?) ?? const [];
    final hit = ApkPreview.pickWithId(artifacts);
    if (hit == null || hit.$1 == null) continue;
    final preview = ApkPreview(
      runUrl: runUrl,
      artifactName: hit.$2,
      sizeBytes: hit.$3,
      artifactId: hit.$1,
    );

    final zipBytes = await downloadArtifactZipBytes(
      client,
      repo,
      hit.$1!,
    );
    final extracted = extractFirstApkFromZip(zipBytes);
    if (extracted == null) {
      throw GitHubException(
        'Artifact "${preview.artifactName}" did not contain an APK file.',
      );
    }
    final dir = await (tempDir ?? getTemporaryDirectory)();
    final safeName = extracted.name
        .split('/')
        .last
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final file = File('${dir.path}/$safeName');
    await file.writeAsBytes(extracted.bytes, flush: true);
    return (
      path: file.path,
      name: preview.artifactName,
      sizeLabel: preview.sizeLabel,
      runUrl: runUrl,
    );
  }
  return null;
}

/// Downloads a GitHub Actions artifact zip, handling the redirect to the
/// signed URL WITHOUT forwarding the Authorization header.
Future<Uint8List> downloadArtifactZipBytes(
  Dio client,
  RepoRef repo,
  int artifactId,
) async {
  try {
    final res = await client.get<dynamic>(
      '/repos/${repo.owner}/${repo.name}/actions/artifacts/$artifactId/zip',
      options: Options(
        followRedirects: false,
        responseType: ResponseType.bytes,
        validateStatus: (s) => s != null && s < 400,
      ),
    );
    final loc = res.headers.value('location');
    if (loc != null) {
      final plain = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 120),
          responseType: ResponseType.bytes,
        ),
      );
      final downloaded = await plain.get<List<int>>(loc);
      return Uint8List.fromList(downloaded.data ?? const []);
    }
    final data = res.data;
    if (data is Uint8List) return data;
    if (data is List<int>) return Uint8List.fromList(data);
    throw GitHubException('Unexpected artifact download response.');
  } on DioException catch (e) {
    throw GitHubException(
      'Artifact download failed: ${e.message ?? e.type.name}',
    );
  }
}

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/errors.dart';

const kUpdateRepoOwner = 'ahcrazy20-tech';
const kUpdateRepoName = 'ownprogramer';
const kApkAssetName = 'repopilot.apk';

class UpdateInfo {
  const UpdateInfo({
    required this.build,
    required this.tag,
    required this.notes,
    required this.apkUrl,
    required this.sizeBytes,
  });
  final int build;
  final String tag;
  final String notes;
  final String apkUrl;
  final int sizeBytes;
}

/// Self-update from GitHub Releases: the CI tags `v1.0.<build>` and attaches
/// `repopilot.apk`. The build number is compared with the installed one.
class UpdateService {
  UpdateService({Dio? dio}) : _dio = dio ?? Dio();
  final Dio _dio;

  /// Extracts the trailing integer of a tag such as `v1.0.42`.
  static int? buildFromTag(String tag) {
    final m = RegExp(r'(\d+)$').firstMatch(tag.trim());
    return m == null ? null : int.parse(m.group(1)!);
  }

  /// Returns an [UpdateInfo] when a newer release exists, otherwise null.
  Future<UpdateInfo?> check(int currentBuild) async {
    try {
      final res = await _dio.get<dynamic>(
        'https://api.github.com/repos/$kUpdateRepoOwner/$kUpdateRepoName/releases/latest',
        options: Options(headers: {'Accept': 'application/vnd.github+json'}),
      );
      final j = res.data as Map;
      final tag = j['tag_name'] as String;
      final build = buildFromTag(tag);
      if (build == null || build <= currentBuild) return null;
      final assets = ((j['assets'] as List?) ?? []).cast<Map>();
      final apk = assets.where((a) => a['name'] == kApkAssetName).toList();
      if (apk.isEmpty) return null;
      return UpdateInfo(
        build: build,
        tag: tag,
        notes: (j['body'] as String?) ?? '',
        apkUrl: apk.first['browser_download_url'] as String,
        sizeBytes: (apk.first['size'] as int?) ?? 0,
      );
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null; // no release yet
      throw AppException('Update check failed: ${e.message ?? e.type.name}');
    }
  }

  Future<File> download(
    UpdateInfo info,
    void Function(double) onProgress,
  ) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/repopilot-${info.build}.apk');
    try {
      await _dio.download(
        info.apkUrl,
        file.path,
        onReceiveProgress: (r, t) {
          final total = t > 0 ? t : info.sizeBytes;
          if (total > 0) onProgress(r / total);
        },
      );
    } on DioException catch (e) {
      throw AppException('Download failed: ${e.message ?? e.type.name}');
    }
    return file;
  }

  /// Hands the APK to Android's package installer.
  Future<void> install(File apk) async {
    final r = await OpenFilex.open(
      apk.path,
      type: 'application/vnd.android.package-archive',
    );
    if (r.type != ResultType.done) {
      throw AppException('Could not open installer: ${r.message}');
    }
  }
}

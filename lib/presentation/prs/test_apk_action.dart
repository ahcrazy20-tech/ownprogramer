import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../core/errors.dart';
import '../../data/github/github_extras.dart';
import '../../domain/entities.dart';

/// Downloads the test APK artifact for [headSha], extracts it, and opens the
/// installer via `open_filex`. Falls back to opening the GitHub Actions run
/// page if direct download or extraction fails.
Future<void> downloadAndInstallPrApk({
  required BuildContext context,
  required WidgetRef ref,
  required RepoRef repo,
  required String headSha,
}) async {
  final s = S.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final token = ref.read(authProvider).value;
  final gh = ref.read(githubProvider);
  if (gh == null || token == null) {
    messenger.showSnackBar(
      SnackBar(content: Text(s.error('Not signed in to GitHub.'))),
    );
    return;
  }

  messenger.showSnackBar(
    SnackBar(
      content: Text(
        s.isAr ? 'جاري تحميل APK الاختبار...' : 'Downloading test APK...',
      ),
    ),
  );

  try {
    final result = await downloadTestApkForCommit(token, repo, headSha);
    if (result == null) {
      messenger.showSnackBar(SnackBar(content: Text(s.noTestBuild)));
      return;
    }
    messenger.showSnackBar(
      SnackBar(content: Text('${result.name} (${result.sizeLabel})')),
    );
    final opened = await OpenFilex.open(
      result.path,
      type: 'application/vnd.android.package-archive',
    );
    if (opened.type != ResultType.done && result.runUrl.isNotEmpty) {
      await launchUrl(
        Uri.parse(result.runUrl),
        mode: LaunchMode.externalApplication,
      );
    }
  } on AppException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(s.error(e.message))));
    try {
      final p = await gh.apkPreview(repo, headSha);
      if (p != null) {
        await launchUrl(
          Uri.parse(p.runUrl),
          mode: LaunchMode.externalApplication,
        );
      }
    } catch (_) {}
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(s.error('$e'))));
  }
}

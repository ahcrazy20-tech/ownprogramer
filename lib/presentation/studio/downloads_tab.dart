import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../data/github/release_downloader.dart';
import '../../domain/entities.dart';

final _releasesProvider = FutureProvider.autoDispose
    .family<List<ReleaseInfo>, RepoRef>((ref, repo) async {
      final token = ref.watch(authProvider).value;
      if (token == null) return const [];
      return listRepoReleases(token, repo);
    });

final _artifactsProvider = FutureProvider.autoDispose
    .family<List<RepoArtifactInfo>, RepoRef>((ref, repo) async {
      final token = ref.watch(authProvider).value;
      if (token == null) return const [];
      return listRepoArtifacts(token, repo);
    });

/// Direct in-app center to download & install GitHub Releases (e.g. APK)
/// and Actions Artifacts without leaving RepoPilot.
class DownloadsTab extends ConsumerStatefulWidget {
  const DownloadsTab({super.key, required this.repo});
  final RepoInfo repo;

  @override
  ConsumerState<DownloadsTab> createState() => _DownloadsTabState();
}

class _DownloadsTabState extends ConsumerState<DownloadsTab> {
  String? _activeId;
  double? _progress;

  Future<void> _downloadAsset(ReleaseAssetInfo asset, String releaseUrl) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final token = ref.read(authProvider).value;
    if (token == null || _activeId != null) return;

    setState(() {
      _activeId = 'asset_${asset.id}';
      _progress = 0;
    });
    try {
      final path = await downloadReleaseAssetToFile(
        token,
        widget.repo.ref,
        asset,
        onProgress: (received, total) {
          if (!mounted || total <= 0) return;
          setState(() => _progress = received / total);
        },
      );
      final opened = await OpenFilex.open(
        path,
        type: asset.isApk ? 'application/vnd.android.package-archive' : null,
      );
      if (opened.type != ResultType.done && releaseUrl.isNotEmpty) {
        await launchUrl(
          Uri.parse(releaseUrl),
          mode: LaunchMode.externalApplication,
        );
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              s.isAr ? 'تم تحميل ${asset.name}' : 'Downloaded ${asset.name}',
            ),
          ),
        );
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(s.error('$e'))));
    } finally {
      if (mounted) {
        setState(() {
          _activeId = null;
          _progress = null;
        });
      }
    }
  }

  Future<void> _downloadArtifact(RepoArtifactInfo artifact) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final token = ref.read(authProvider).value;
    if (token == null || _activeId != null) return;

    setState(() {
      _activeId = 'art_${artifact.id}';
      _progress = null;
    });
    try {
      final res = await downloadArtifactToFile(
        token,
        widget.repo.ref,
        artifact,
      );
      final opened = await OpenFilex.open(
        res.path,
        type: res.isApk ? 'application/vnd.android.package-archive' : null,
      );
      if (opened.type != ResultType.done) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              s.isAr
                  ? 'تم الحفظ في: ${res.path}'
                  : 'Saved to: ${res.path}',
            ),
          ),
        );
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(s.error('$e'))));
    } finally {
      if (mounted) {
        setState(() {
          _activeId = null;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final releases = ref.watch(_releasesProvider(widget.repo.ref));
    final artifacts = ref.watch(_artifactsProvider(widget.repo.ref));

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(_releasesProvider(widget.repo.ref));
        ref.invalidate(_artifactsProvider(widget.repo.ref));
      },
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (_activeId != null) ...[
            LinearProgressIndicator(value: _progress),
            const SizedBox(height: 10),
          ],
          Text(
            s.isAr ? 'الإصدارات (Releases)' : 'Releases',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          releases.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Text(s.error('$e')),
            data: (list) => list.isEmpty
                ? Text(
                    s.isAr
                        ? 'لا توجد إصدارات بعد.'
                        : 'No releases published yet.',
                  )
                : Column(
                    children: [
                      for (final r in list)
                        Card(
                          child: ExpansionTile(
                            initiallyExpanded: r == list.first,
                            title: Text('${r.tagName} · ${r.name}'),
                            subtitle: r.publishedAt == null
                                ? null
                                : Text(
                                    r.publishedAt!
                                        .toLocal()
                                        .toString()
                                        .split('.')
                                        .first,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                            children: [
                              if (r.assets.isEmpty)
                                ListTile(
                                  title: Text(
                                    s.isAr
                                        ? 'لا توجد ملفات مرفقة'
                                        : 'No attached files',
                                  ),
                                  trailing: IconButton(
                                    icon: const Icon(Icons.open_in_new),
                                    onPressed: () => launchUrl(
                                      Uri.parse(r.htmlUrl),
                                      mode: LaunchMode.externalApplication,
                                    ),
                                  ),
                                )
                              else
                                for (final a in r.assets)
                                  ListTile(
                                    leading: Icon(
                                      a.isApk
                                          ? Icons.android
                                          : Icons.insert_drive_file_outlined,
                                      color: a.isApk ? Colors.green : null,
                                    ),
                                    title: Text(a.name),
                                    subtitle: Text(a.sizeLabel),
                                    trailing: FilledButton.tonalIcon(
                                      icon: const Icon(
                                        Icons.download,
                                        size: 16,
                                      ),
                                      label: Text(
                                        a.isApk
                                            ? (s.isAr ? 'تثبيت' : 'Install')
                                            : (s.isAr ? 'تحميل' : 'Download'),
                                      ),
                                      onPressed: _activeId != null
                                          ? null
                                          : () => _downloadAsset(a, r.htmlUrl),
                                    ),
                                  ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const Divider(height: 28),
          Text(
            s.isAr ? 'ملفات البناء (Artifacts)' : 'Actions Artifacts',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          artifacts.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Text(s.error('$e')),
            data: (list) => list.isEmpty
                ? Text(
                    s.isAr
                        ? 'لا توجد ملفات بناء متاحة حالياً.'
                        : 'No active artifacts found.',
                  )
                : Column(
                    children: [
                      for (final a in list)
                        Card(
                          child: ListTile(
                            leading: const Icon(Icons.archive_outlined),
                            title: Text(a.name),
                            subtitle: Text(
                              '${a.branch.isEmpty ? '-' : a.branch} · ${a.sizeLabel}',
                            ),
                            trailing: IconButton(
                              tooltip: s.isAr ? 'تحميل وفتح' : 'Download & Open',
                              icon: const Icon(Icons.download_for_offline_outlined),
                              onPressed: _activeId != null
                                  ? null
                                  : () => _downloadArtifact(a),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

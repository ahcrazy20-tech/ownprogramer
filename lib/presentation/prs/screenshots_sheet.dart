import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../data/github/github_extras.dart';
import '../../domain/entities.dart';
import '../../domain/screenshots.dart';
import '../../domain/screenshots_viewer.dart';

/// Downloads the screenshots artifact ZIP for [headSha] and shows an in-app
/// visual review gallery (with Before/After compare slider when 2+ images
/// are available) without leaving RepoPilot.
Future<void> showPrScreenshotsSheet({
  required BuildContext context,
  required WidgetRef ref,
  required RepoRef repo,
  required String headSha,
}) async {
  final token = ref.read(authProvider).value;
  final gh = ref.read(githubProvider);
  if (token == null || gh == null) return;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ScreenshotsSheet(repo: repo, headSha: headSha, token: token),
  );
}

class _ScreenshotsSheet extends StatefulWidget {
  const _ScreenshotsSheet({
    required this.repo,
    required this.headSha,
    required this.token,
  });
  final RepoRef repo;
  final String headSha;
  final String token;

  @override
  State<_ScreenshotsSheet> createState() => _ScreenshotsSheetState();
}

class _ScreenshotsSheetState extends State<_ScreenshotsSheet> {
  bool _loading = true;
  String? _error;
  String? _runUrl;
  List<({String name, Uint8List bytes})> _images = const [];
  int _selected = 0;
  bool _compareMode = false;
  double _split = 0.5;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final client = Dio(
        BaseOptions(
          baseUrl: 'https://api.github.com',
          headers: {
            'Authorization': 'Bearer ${widget.token}',
            'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28',
          },
        ),
      );
      final runsRes = await client.get<dynamic>(
        '/repos/${widget.repo.owner}/${widget.repo.name}/actions/runs',
        queryParameters: {'per_page': 20, 'head_sha': widget.headSha},
      );
      final runs = ((runsRes.data as Map?)?['workflow_runs'] as List?) ?? const [];
      for (final r in runs) {
        if (r is! Map || r['status'] != 'completed') continue;
        final runId = r['id'];
        _runUrl = r['html_url'] as String?;
        final artRes = await client.get<dynamic>(
          '/repos/${widget.repo.owner}/${widget.repo.name}/actions/runs/$runId/artifacts',
        );
        final artifacts = ((artRes.data as Map?)?['artifacts'] as List?) ?? const [];
        final hit = ScreenshotWorkflow.pick(artifacts);
        if (hit == null) continue;
        final art = artifacts.firstWhere(
          (a) => a is Map && a['name'] == hit.$1,
          orElse: () => null,
        );
        final artId = art is Map && art['id'] is int ? art['id'] as int : null;
        if (artId == null) continue;
        final zip = await downloadArtifactZipBytes(client, widget.repo, artId);
        final imgs = extractImagesFromZip(zip);
        if (!mounted) return;
        setState(() {
          _images = imgs;
          _loading = false;
        });
        return;
      }
      if (!mounted) return;
      setState(() {
        _error = 'No screenshots artifact found for this commit.';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Widget _buildCompareView() {
    final beforeIdx = _selected == 0 ? 1 : 0;
    final after = _images[_selected].bytes;
    final before = _images[beforeIdx].bytes;
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              return Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: Image.memory(after, fit: BoxFit.contain),
                  ),
                  Positioned.fill(
                    child: ClipRect(
                      clipper: _LeftSplitClipper(_split),
                      child: Image.memory(before, fit: BoxFit.contain),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: (w * _split).clamp(0.0, w - 2),
                    child: Container(width: 2, color: Colors.white),
                  ),
                ],
              );
            },
          ),
        ),
        Slider(
          value: _split,
          onChanged: (v) => setState(() => _split = v),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.78,
        child: Column(
          children: [
            ListTile(
              title: Text(
                s.screenshots,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_images.length >= 2)
                    IconButton(
                      tooltip: s.isAr ? 'مقارنة قبل / بعد' : 'Before / After',
                      icon: Icon(
                        Icons.compare,
                        color: _compareMode
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                      onPressed: () =>
                          setState(() => _compareMode = !_compareMode),
                    ),
                  if (_runUrl != null)
                    IconButton(
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () => launchUrl(
                        Uri.parse(_runUrl!),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(_error!, textAlign: TextAlign.center),
                      ),
                    )
                  : _images.isEmpty
                  ? Center(child: Text(s.noScreenshots))
                  : Column(
                      children: [
                        Expanded(
                          child: _compareMode && _images.length >= 2
                              ? _buildCompareView()
                              : InteractiveViewer(
                                  child: Center(
                                    child: Image.memory(
                                      _images[_selected].bytes,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            _images[_selected].name,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        if (_images.length > 1)
                          SizedBox(
                            height: 68,
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              itemCount: _images.length,
                              itemBuilder: (_, i) => GestureDetector(
                                onTap: () => setState(() => _selected = i),
                                child: Container(
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: i == _selected
                                          ? Theme.of(context).colorScheme.primary
                                          : Colors.transparent,
                                      width: 2,
                                    ),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: Image.memory(
                                      _images[i].bytes,
                                      width: 56,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LeftSplitClipper extends CustomClipper<Rect> {
  _LeftSplitClipper(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fraction.clamp(0.0, 1.0), size.height);

  @override
  bool shouldReclip(_LeftSplitClipper oldClipper) =>
      oldClipper.fraction != fraction;
}

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../core/errors.dart';
import '../../data/github/upload_builder.dart';
import '../../domain/entities.dart';
import '../common/code_view.dart';

final _dirProvider = FutureProvider.autoDispose
    .family<List<TreeEntry>, (RepoRef, String)>((ref, arg) async {
      final gh = requireGitHub(ref);
      return gh.listDirectory(arg.$1, arg.$2);
    });

class FilesScreen extends ConsumerStatefulWidget {
  const FilesScreen({super.key, required this.repo});
  final RepoInfo repo;
  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  String _path = '';
  bool _uploading = false;

  void _up() {
    final i = _path.lastIndexOf('/');
    setState(() => _path = i < 0 ? '' : _path.substring(0, i));
  }

  Future<void> _uploadFiles() async {
    if (_uploading) return;
    final s = S.of(context);
    final isAr = s.isAr;
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty || !mounted) return;

    const maxBytes = 15 * 1024 * 1024;
    final raw = <String, List<int>>{};
    for (final file in picked) {
      final size = file.lengthSync() ?? await file.length();
      if (size != null && size > maxBytes) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isAr
                    ? 'الملف ${file.name} أكبر من 15 ميجا.'
                    : '${file.name} exceeds the 15 MB limit.',
              ),
            ),
          );
        }
        return;
      }
      raw[file.name] = await file.readAsBytes();
    }
    final plan = buildUploadPlan(_path, raw);
    if (plan.findings.isNotEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isAr
                  ? 'تم إيقاف الرفع: فيه بيانات سرية محتملة (${plan.findings.join(', ')}).'
                  : 'Upload blocked: possible secrets (${plan.findings.join(', ')}).',
            ),
          ),
        );
      }
      return;
    }
    final writes = plan.writes;

    if (writes.isEmpty || !mounted) return;
    setState(() => _uploading = true);
    try {
      final gh = ref.read(githubProvider);
      if (gh == null) throw GitHubAuthException('Not signed in to GitHub.');
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final branch = 'ai/upload-$stamp';
      await gh.createBranch(widget.repo.ref, branch);
      final label = writes.length == 1
          ? 'Upload ${writes.first.path}'
          : 'Upload ${writes.length} files';
      await gh.commitFiles(widget.repo.ref, branch, writes, label);
      final pr = await gh.openPullRequest(
        widget.repo.ref,
        title: label,
        body: writes.map((w) => '- `${w.path}`').join('\n'),
        head: branch,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'تم رفع ${writes.length} ملف وفتح PR #${pr.number}'
                : 'Uploaded ${writes.length} file(s) and opened PR #${pr.number}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(s.error('$e'))),
      );
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final dir = ref.watch(_dirProvider((widget.repo.ref, _path)));
    return PopScope(
      canPop: _path.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _path.isNotEmpty) _up();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _path.isEmpty ? '${widget.repo.name} / ${s.root}' : _path,
            style: const TextStyle(fontSize: 16),
          ),
          leading: _path.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: _up,
                ),
          actions: [
            IconButton(
              tooltip: s.isAr ? 'رفع ملفات' : 'Upload files',
              icon: _uploading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.upload_file),
              onPressed: _uploading ? null : _uploadFiles,
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: () =>
                  ref.invalidate(_dirProvider((widget.repo.ref, _path))),
            ),
          ],
        ),
        body: dir.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(s.error('$e')),
            ),
          ),
          data: (entries) => entries.isEmpty
              ? Center(child: Text(s.emptyDir))
              : ListView(
                  children: [
                    for (final e in entries)
                      ListTile(
                        dense: true,
                        leading: Icon(
                          e.isDir
                              ? Icons.folder
                              : Icons.insert_drive_file_outlined,
                        ),
                        title: Text(e.name),
                        onTap: () {
                          if (e.isDir) {
                            setState(() => _path = e.path);
                          } else {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => FileViewerScreen(
                                  repo: widget.repo.ref,
                                  path: e.path,
                                ),
                              ),
                            );
                          }
                        },
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

final _fileProvider = FutureProvider.autoDispose
    .family<FileContent, (RepoRef, String)>((ref, arg) async {
      return requireGitHub(ref).readFile(arg.$1, arg.$2, maxChars: 200000);
    });

class FileViewerScreen extends ConsumerWidget {
  const FileViewerScreen({super.key, required this.repo, required this.path});
  final RepoRef repo;
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final f = ref.watch(_fileProvider((repo, path)));
    return Scaffold(
      appBar: AppBar(title: Text(path.split('/').last)),
      body: f.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(s.error('$e')),
          ),
        ),
        data: (c) => ListView(
          padding: const EdgeInsets.all(8),
          children: [CodeView(code: c.text, language: languageFor(path))],
        ),
      ),
    );
  }
}

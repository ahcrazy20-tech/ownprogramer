import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../core/errors.dart';
import '../../data/github/github_extras.dart';
import '../../data/github/github_service.dart';
import '../../data/github/upload_builder.dart';
import '../../domain/entities.dart';
import '../common/code_view.dart';

final _branchesProvider = FutureProvider.autoDispose
    .family<List<String>, RepoRef>((ref, repo) async {
      final token = ref.watch(authProvider).value;
      if (token == null) return [repo.defaultBranch];
      return listRepoBranches(token, repo);
    });

final _dirProvider = FutureProvider.autoDispose
    .family<List<TreeEntry>, (RepoRef, String, String)>((ref, arg) async {
      final gh = requireGitHub(ref);
      return gh.listDirectory(arg.$1, arg.$2, ref: arg.$3);
    });

class FilesScreen extends ConsumerStatefulWidget {
  const FilesScreen({super.key, required this.repo});
  final RepoInfo repo;
  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  String _path = '';
  late String _branch;
  bool _uploading = false;

  @override
  void initState() {
    super.initState();
    _branch = widget.repo.defaultBranch;
  }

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
      await gh.createBranch(widget.repo.ref, branch, fromBranch: _branch);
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
      ref.invalidate(_branchesProvider(widget.repo.ref));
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
    final branchesAsync = ref.watch(_branchesProvider(widget.repo.ref));
    final branches = branchesAsync.value ?? [widget.repo.defaultBranch];
    final safeBranch = branches.contains(_branch)
        ? _branch
        : widget.repo.defaultBranch;
    final dir = ref.watch(_dirProvider((widget.repo.ref, _path, safeBranch)));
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
              onPressed: () {
                ref.invalidate(_branchesProvider(widget.repo.ref));
                ref.invalidate(
                  _dirProvider((widget.repo.ref, _path, safeBranch)),
                );
              },
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(44),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Row(
                children: [
                  const Icon(Icons.account_tree_outlined, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        isDense: true,
                        value: safeBranch,
                        items: [
                          for (final b in branches)
                            DropdownMenuItem(
                              value: b,
                              child: Text(
                                b,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null && v != _branch) {
                            setState(() {
                              _branch = v;
                              _path = '';
                            });
                          }
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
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
                                  branch: safeBranch,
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
    .family<FileContent, (RepoRef, String, String)>((ref, arg) async {
      return requireGitHub(ref).readFile(
        arg.$1,
        arg.$2,
        ref: arg.$3,
        maxChars: 200000,
      );
    });

class FileViewerScreen extends ConsumerStatefulWidget {
  const FileViewerScreen({
    super.key,
    required this.repo,
    required this.path,
    this.branch,
  });
  final RepoRef repo;
  final String path;
  final String? branch;

  @override
  ConsumerState<FileViewerScreen> createState() => _FileViewerScreenState();
}

class _FileViewerScreenState extends ConsumerState<FileViewerScreen> {
  bool _editing = false;
  bool _saving = false;
  TextEditingController? _controller;

  String get _branch => widget.branch ?? widget.repo.defaultBranch;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _saveEdit(String originalText) async {
    final s = S.of(context);
    final isAr = s.isAr;
    final nextText = _controller?.text ?? '';
    if (nextText == originalText) {
      setState(() => _editing = false);
      return;
    }
    final msgC = TextEditingController(
      text: 'Edit ${widget.path.split('/').last}',
    );
    final message = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(isAr ? 'حفظ التعديل' : 'Commit Edit'),
        content: TextField(
          controller: msgC,
          autofocus: true,
          decoration: InputDecoration(
            labelText: isAr ? 'رسالة الـ Commit' : 'Commit message',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(d, msgC.text.trim()),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (message == null || message.isEmpty || !mounted) return;
    setState(() => _saving = true);
    try {
      final gh = ref.read(githubProvider);
      if (gh == null) throw GitHubAuthException('Not signed in to GitHub.');
      var targetBranch = _branch;
      PullRequestInfo? pr;
      if (targetBranch == widget.repo.defaultBranch) {
        final stamp = DateTime.now().millisecondsSinceEpoch;
        targetBranch = 'ai/edit-$stamp';
        await gh.createBranch(widget.repo, targetBranch);
      }
      await gh.commitFiles(
        widget.repo,
        targetBranch,
        [FileWrite(widget.path, nextText)],
        message,
      );
      if (_branch == widget.repo.defaultBranch) {
        pr = await gh.openPullRequest(
          widget.repo,
          title: message,
          body: 'Updated `${widget.path}` from Files editor.',
          head: targetBranch,
        );
      }
      ref.invalidate(_fileProvider((widget.repo, widget.path, _branch)));
      if (!mounted) return;
      setState(() => _editing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            pr != null
                ? (isAr
                      ? 'تم الحفظ وفتح PR #${pr.number}'
                      : 'Committed and opened PR #${pr.number}')
                : (isAr
                      ? 'تم الحفظ على $targetBranch'
                      : 'Committed to $targetBranch'),
          ),
        ),
      );
    } on AppException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(s.error(e.message))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final f = ref.watch(_fileProvider((widget.repo, widget.path, _branch)));
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.path.split('/').last, style: const TextStyle(fontSize: 16)),
            Text(_branch, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        actions: [
          if (f.value != null && !f.value!.truncated)
            _editing
                ? IconButton(
                    tooltip: s.save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check),
                    onPressed: _saving ? null : () => _saveEdit(f.value!.text),
                  )
                : IconButton(
                    tooltip: s.isAr ? 'تعديل الملف' : 'Edit file',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () {
                      _controller?.dispose();
                      _controller = TextEditingController(text: f.value!.text);
                      setState(() => _editing = true);
                    },
                  ),
        ],
      ),
      body: f.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(s.error('$e')),
          ),
        ),
        data: (c) => _editing
            ? Padding(
                padding: const EdgeInsets.all(8),
                child: TextField(
                  controller: _controller,
                  maxLines: null,
                  expands: true,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(8),
                children: [
                  CodeView(code: c.text, language: languageFor(widget.path)),
                ],
              ),
      ),
    );
  }
}

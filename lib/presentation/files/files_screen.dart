import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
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

  void _up() {
    final i = _path.lastIndexOf('/');
    setState(() => _path = i < 0 ? '' : _path.substring(0, i));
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

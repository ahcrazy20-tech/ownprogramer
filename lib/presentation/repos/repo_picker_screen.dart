import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../core/errors.dart';
import '../../domain/entities.dart';
import '../common/update_flow.dart';
import '../settings/settings_screen.dart';
import 'repo_home_screen.dart';

class RepoPickerScreen extends ConsumerStatefulWidget {
  const RepoPickerScreen({super.key});
  @override
  ConsumerState<RepoPickerScreen> createState() => _RepoPickerScreenState();
}

class _RepoPickerScreenState extends ConsumerState<RepoPickerScreen> {
  String _q = '';

  @override
  void initState() {
    super.initState();
    // Silent update check on startup: only prompts when a newer build exists.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) checkForUpdates(context, ref, silent: true);
    });
  }

  void _open(RepoInfo r) {
    ref.read(recentReposProvider).touch(r.fullName);
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => RepoHomeScreen(repo: r)))
        .then((_) => setState(() {}));
  }

  Future<void> _createRepo() async {
    final s = S.of(context);
    final gh = ref.read(githubProvider);
    if (gh == null) return;
    final nameC = TextEditingController();
    final descC = TextEditingController();
    var isPrivate = true;
    var busy = false;
    String? err;

    final created = await showDialog<RepoInfo>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: Text(s.newRepo),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameC,
                autofocus: true,
                decoration: InputDecoration(labelText: s.repoName),
              ),
              TextField(
                controller: descC,
                decoration: InputDecoration(labelText: s.repoDesc),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.privateRepo),
                value: isPrivate,
                onChanged: busy ? null : (v) => setD(() => isPrivate = v),
              ),
              if (err != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    err!,
                    style: TextStyle(color: Theme.of(d).colorScheme.error),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(d),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final name = nameC.text.trim();
                      if (name.isEmpty) return;
                      setD(() {
                        busy = true;
                        err = null;
                      });
                      try {
                        final repo = await gh.createRepository(
                          name: name,
                          description: descC.text.trim(),
                          isPrivate: isPrivate,
                        );
                        if (d.mounted) Navigator.pop(d, repo);
                      } on AppException catch (e) {
                        setD(() {
                          busy = false;
                          err = e.message;
                        });
                      } catch (e) {
                        setD(() {
                          busy = false;
                          err = '$e';
                        });
                      }
                    },
              child: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(s.create),
            ),
          ],
        ),
      ),
    );
    nameC.dispose();
    descC.dispose();
    if (created == null || !mounted) return;
    ref.invalidate(reposProvider);
    _open(created);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final repos = ref.watch(reposProvider);
    final recent = ref.read(recentReposProvider).load();
    return Scaffold(
      appBar: AppBar(
        title: Text(s.chooseRepo),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: s.newRepo,
            onPressed: _createRepo,
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: s.settings,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
              decoration: InputDecoration(
                hintText: s.searchRepos,
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: repos.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.error('$e'), textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () => ref.invalidate(reposProvider),
                        child: Text(s.retry),
                      ),
                    ],
                  ),
                ),
              ),
              data: (all) {
                final list = all
                    .where(
                      (r) =>
                          _q.isEmpty || r.fullName.toLowerCase().contains(_q),
                    )
                    .toList();
                final recentRepos = _q.isEmpty
                    ? recent
                          .map((n) => all.where((r) => r.fullName == n))
                          .where((m) => m.isNotEmpty)
                          .map((m) => m.first)
                          .toList()
                    : <RepoInfo>[];
                return RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(reposProvider);
                    await ref.read(reposProvider.future);
                  },
                  child: list.isEmpty
                      ? ListView(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(40),
                              child: Center(child: Text(s.noRepos)),
                            ),
                          ],
                        )
                      : ListView(
                          children: [
                            if (recentRepos.isNotEmpty) ...[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  8,
                                  16,
                                  0,
                                ),
                                child: Text(
                                  s.recent,
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                              ),
                              SizedBox(
                                height: 48,
                                child: ListView(
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  children: [
                                    for (final r in recentRepos)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 6,
                                        ),
                                        child: ActionChip(
                                          label: Text(r.name),
                                          onPressed: () => _open(r),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const Divider(),
                            ],
                            for (final r in list)
                              ListTile(
                                leading: Icon(
                                  r.isPrivate
                                      ? Icons.lock_outline
                                      : Icons.folder_open,
                                ),
                                title: Text(r.fullName),
                                subtitle: r.description == null
                                    ? null
                                    : Text(
                                        r.description!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                trailing: r.language == null
                                    ? null
                                    : Text(r.language!),
                                onTap: () => _open(r),
                              ),
                          ],
                        ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

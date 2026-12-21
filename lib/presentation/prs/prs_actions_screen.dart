import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../core/errors.dart';
import '../../domain/conflict_resolver.dart';
import '../../domain/entities.dart';
import '../../domain/issue_task.dart';
import '../common/code_view.dart';
import 'test_apk_action.dart';

final prsProvider = FutureProvider.autoDispose
    .family<List<PullRequestInfo>, RepoRef>(
      (ref, repo) => requireGitHub(ref).listPullRequests(repo),
    );

final issuesProvider = FutureProvider.autoDispose
    .family<List<IssueInfo>, RepoRef>(
      (ref, repo) => requireGitHub(ref).listIssues(repo),
    );

final runsProvider = FutureProvider.autoDispose
    .family<List<WorkflowRunInfo>, RepoRef>(
      (ref, repo) => requireGitHub(ref).listRuns(repo),
    );

final ciProvider = FutureProvider.autoDispose
    .family<CiState, (RepoRef, String)>(
      (ref, a) => requireGitHub(ref).ciState(a.$1, a.$2),
    );

Future<void> _open(String url) =>
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

class PrsActionsScreen extends ConsumerWidget {
  const PrsActionsScreen({
    super.key,
    required this.repo,
    required this.onAskAi,
  });
  final RepoInfo repo;
  final void Function(String prompt) onAskAi;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(s.prsActions, style: const TextStyle(fontSize: 16)),
          bottom: TabBar(
            tabs: [
              Tab(text: s.pullRequests),
              Tab(text: s.actions),
              Tab(text: s.issues),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _PrList(repo: repo, onAskAi: onAskAi),
            _RunList(repo: repo, onAskAi: onAskAi),
            _IssueList(repo: repo, onAskAi: onAskAi),
          ],
        ),
      ),
    );
  }
}

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.label, this.color, {super.key, this.icon});
  final String label;
  final Color color;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: color.withValues(alpha: 0.6)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 3),
        ],
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

const _green = Color(0xFF2EA043);
const _red = Color(0xFFF85149);
const _purple = Color(0xFFA371F7);
const _amber = Color(0xFFD29922);

class _PrList extends ConsumerWidget {
  const _PrList({required this.repo, required this.onAskAi});
  final RepoInfo repo;
  final void Function(String) onAskAi;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final prs = ref.watch(prsProvider(repo.ref));
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(prsProvider(repo.ref));
        await ref.read(prsProvider(repo.ref).future);
      },
      child: prs.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ListView(
          children: [
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(s.error('$e')),
            ),
          ],
        ),
        data: (list) => list.isEmpty
            ? ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(40),
                    child: Center(child: Text(s.noPrs)),
                  ),
                ],
              )
            : ListView(
                children: [
                  for (final pr in list)
                    ListTile(
                      title: Text(
                        '#${pr.number} ${pr.title}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            pr.merged
                                ? StatusBadge(
                                    s.stateMerged,
                                    _purple,
                                    icon: Icons.merge,
                                  )
                                : pr.isOpen
                                ? StatusBadge(
                                    s.stateOpen,
                                    _green,
                                    icon: Icons.call_split,
                                  )
                                : StatusBadge(
                                    s.stateClosed,
                                    _red,
                                    icon: Icons.close,
                                  ),
                            if (pr.isOpen && pr.mergeable == false)
                              StatusBadge(
                                s.isAr ? 'تعارض' : 'Conflict',
                                _red,
                                icon: Icons.warning_amber_rounded,
                              ),
                            if (pr.isOpen)
                              _CiBadge(repo: repo.ref, sha: pr.headSha),
                            Text(
                              pr.headRef,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PrDetailScreen(
                            repo: repo.ref,
                            number: pr.number,
                            onAskAi: onAskAi,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _IssueList extends ConsumerWidget {
  const _IssueList({required this.repo, required this.onAskAi});
  final RepoInfo repo;
  final void Function(String) onAskAi;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final issues = ref.watch(issuesProvider(repo.ref));
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(issuesProvider(repo.ref));
        await ref.read(issuesProvider(repo.ref).future);
      },
      child: issues.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ListView(
          children: [
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(s.error('$e')),
            ),
          ],
        ),
        data: (list) => list.isEmpty
            ? ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(40),
                    child: Center(child: Text(s.noIssues)),
                  ),
                ],
              )
            : ListView(
                children: [
                  for (final i in list)
                    ListTile(
                      title: Text(
                        '#${i.number} ${i.title}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: i.labels.isEmpty
                          ? null
                          : Text(i.labels.join(' · ')),
                      trailing: FilledButton.tonal(
                        onPressed: () => onAskAi(
                          issueTaskPrompt(i, arabic: s.isAr),
                        ),
                        child: Text(s.solveWithAi),
                      ),
                      onLongPress: () => _open(i.url),
                    ),
                ],
              ),
      ),
    );
  }
}

class _CiBadge extends ConsumerWidget {
  const _CiBadge({required this.repo, required this.sha});
  final RepoRef repo;
  final String sha;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final ci = ref.watch(ciProvider((repo, sha)));
    return ci.when(
      loading: () => const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      error: (_, _) => const SizedBox.shrink(),
      data: (c) => switch (c) {
        CiState.success => StatusBadge(
          s.ciPassing,
          _green,
          icon: Icons.check_circle,
        ),
        CiState.failure => StatusBadge(s.ciFailing, _red, icon: Icons.cancel),
        CiState.pending => StatusBadge(
          s.ciPending,
          _amber,
          icon: Icons.timelapse,
        ),
        CiState.none => StatusBadge(s.ciNone, Colors.grey),
      },
    );
  }
}

final _prDetailProvider = FutureProvider.autoDispose
    .family<(PullRequestInfo, List<FileDiff>), (RepoRef, int)>((ref, a) async {
      final gh = requireGitHub(ref);
      final pr = await gh.getPullRequest(a.$1, a.$2);
      final files = await gh.pullRequestFiles(a.$1, a.$2);
      return (pr, files);
    });

class PrDetailScreen extends ConsumerStatefulWidget {
  const PrDetailScreen({
    super.key,
    required this.repo,
    required this.number,
    this.onAskAi,
  });
  final RepoRef repo;
  final int number;
  final void Function(String)? onAskAi;
  @override
  ConsumerState<PrDetailScreen> createState() => _PrDetailScreenState();
}

class _PrDetailScreenState extends ConsumerState<PrDetailScreen> {
  bool _busy = false;

  Future<bool> _confirm(String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) {
          final s = S.of(c);
          return AlertDialog(
            content: Text(text),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(s.confirm),
              ),
            ],
          );
        },
      ) ??
      false;

  Future<void> _run(Future<void> Function() action) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await action();
      ref.invalidate(_prDetailProvider((widget.repo, widget.number)));
      ref.invalidate(prsProvider(widget.repo));
    } on AppException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(s.error(e.message))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final d = ref.watch(_prDetailProvider((widget.repo, widget.number)));
    return Scaffold(
      appBar: AppBar(title: Text('PR #${widget.number}')),
      body: d.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(s.error('$e')),
          ),
        ),
        data: (data) {
          final pr = data.$1;
          final files = data.$2;
          final gh = ref.read(githubProvider)!;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Text(pr.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  pr.merged
                      ? StatusBadge(s.stateMerged, _purple, icon: Icons.merge)
                      : pr.isOpen
                      ? StatusBadge(s.stateOpen, _green, icon: Icons.call_split)
                      : StatusBadge(s.stateClosed, _red, icon: Icons.close),
                  if (pr.isOpen && pr.mergeable == false)
                    StatusBadge(
                      s.isAr ? 'تعارضات دمج' : 'Merge Conflicts',
                      _red,
                      icon: Icons.warning_amber_rounded,
                    ),
                  if (pr.isOpen) _CiBadge(repo: widget.repo, sha: pr.headSha),
                  Text(
                    '${pr.headRef} → ${pr.baseRef}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              if (pr.body.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                SelectableText(pr.body),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (pr.isOpen)
                    FilledButton.icon(
                      icon: const Icon(Icons.merge),
                      label: Text(s.merge),
                      onPressed: _busy
                          ? null
                          : () async {
                              if (await _confirm(s.mergeConfirm)) {
                                await _run(
                                  () => gh.mergePullRequest(
                                    widget.repo,
                                    pr.number,
                                  ),
                                );
                              }
                            },
                    ),
                  if (pr.isOpen &&
                      pr.mergeable == false &&
                      widget.onAskAi != null)
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.auto_fix_high),
                      label: Text(
                        s.isAr
                            ? 'حل التعارض بالذكاء'
                            : 'Resolve Conflicts with AI',
                      ),
                      onPressed: _busy
                          ? null
                          : () {
                              Navigator.of(context).pop();
                              widget.onAskAi!(
                                ConflictResolver.buildPrPrompt(
                                  prNumber: pr.number,
                                  headRef: pr.headRef,
                                  baseRef: pr.baseRef,
                                  files: [for (final f in files) f.path],
                                  arabic: s.isAr,
                                ),
                              );
                            },
                    ),
                  if (pr.isOpen)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.android),
                      label: Text(s.testBuild),
                      onPressed: _busy
                          ? null
                          : () async {
                              setState(() => _busy = true);
                              try {
                                await downloadAndInstallPrApk(
                                  context: context,
                                  ref: ref,
                                  repo: widget.repo,
                                  headSha: pr.headSha,
                                );
                              } finally {
                                if (mounted) setState(() => _busy = false);
                              }
                            },
                    ),
                  if (pr.isOpen)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: Text(s.screenshots),
                      onPressed: _busy
                          ? null
                          : () async {
                              final messenger = ScaffoldMessenger.of(context);
                              try {
                                final p = await gh.screenshotPreview(
                                  widget.repo,
                                  pr.headSha,
                                );
                                if (p == null) {
                                  messenger.showSnackBar(
                                    SnackBar(content: Text(s.noScreenshots)),
                                  );
                                } else {
                                  await _open(p.runUrl);
                                }
                              } on AppException catch (e) {
                                messenger.showSnackBar(
                                  SnackBar(content: Text(s.error(e.message))),
                                );
                              }
                            },
                    ),
                  if (pr.isOpen && widget.onAskAi != null)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.rate_review_outlined),
                      label: Text(s.applyReview),
                      onPressed: _busy
                          ? null
                          : () async {
                              final messenger = ScaffoldMessenger.of(context);
                              final nav = Navigator.of(context);
                              setState(() => _busy = true);
                              try {
                                final notes = await gh.listReviewNotes(
                                  widget.repo,
                                  pr.number,
                                );
                                if (notes.isEmpty) {
                                  messenger.showSnackBar(
                                    SnackBar(content: Text(s.noReviewComments)),
                                  );
                                  return;
                                }
                                nav.pop();
                                widget.onAskAi!(
                                  reviewTaskPrompt(
                                    pr.number,
                                    pr.headRef,
                                    notes,
                                    arabic: s.isAr,
                                  ),
                                );
                              } on AppException catch (e) {
                                messenger.showSnackBar(
                                  SnackBar(content: Text(s.error(e.message))),
                                );
                              } finally {
                                if (mounted) setState(() => _busy = false);
                              }
                            },
                    ),
                  if (pr.isOpen || pr.merged)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.undo),
                      label: Text(s.undo),
                      onPressed: _busy
                          ? null
                          : () async {
                              final messenger = ScaffoldMessenger.of(context);
                              if (await _confirm(
                                pr.merged
                                    ? s.undoMergedConfirm
                                    : s.undoOpenConfirm,
                              )) {
                                await _run(() async {
                                  final revert = await gh.undoPullRequest(
                                    widget.repo,
                                    pr,
                                  );
                                  if (revert != null) {
                                    messenger.showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          '${s.revertOpened}: #${revert.number}',
                                        ),
                                      ),
                                    );
                                  }
                                });
                              }
                            },
                    ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.open_in_new),
                    label: Text(s.openOnGitHub),
                    onPressed: () => _open(pr.url),
                  ),
                ],
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: LinearProgressIndicator(),
                ),
              const SizedBox(height: 16),
              Text(
                s.changedFiles,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              for (final f in files)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(f.path, style: const TextStyle(fontSize: 13)),
                  subtitle: Text(
                    '${f.status} · +${f.additions} −${f.deletions}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  children: [
                    if (f.patch != null)
                      PatchView(patch: f.patch!, language: languageFor(f.path)),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

class _RunList extends ConsumerWidget {
  const _RunList({required this.repo, required this.onAskAi});
  final RepoInfo repo;
  final void Function(String) onAskAi;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final runs = ref.watch(runsProvider(repo.ref));
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.play_arrow),
        label: Text(s.runWorkflow),
        onPressed: () => _dispatchDialog(context, ref),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(runsProvider(repo.ref));
          await ref.read(runsProvider(repo.ref).future);
        },
        child: runs.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            children: [
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(s.error('$e')),
              ),
            ],
          ),
          data: (list) => list.isEmpty
              ? ListView(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(40),
                      child: Center(child: Text(s.noRuns)),
                    ),
                  ],
                )
              : ListView(
                  padding: const EdgeInsets.only(bottom: 80),
                  children: [
                    for (final r in list)
                      ListTile(
                        leading: _runIcon(r),
                        title: Text(
                          r.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text('${r.branch} · ${r.event}'),
                        trailing: StatusBadge(
                          s.runState(r.status, r.conclusion),
                          _runColor(r),
                        ),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => RunDetailScreen(
                              repo: repo.ref,
                              run: r,
                              onAskAi: onAskAi,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Future<void> _dispatchDialog(BuildContext context, WidgetRef ref) async {
    final s = S.of(context);
    final gh = ref.read(githubProvider)!;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final wfs = (await gh.listWorkflows(repo.ref))
          .where((w) => w.state == 'active')
          .toList();
      if (!context.mounted) return;
      if (wfs.isEmpty) {
        messenger.showSnackBar(SnackBar(content: Text(s.noWorkflows)));
        return;
      }
      final chosen = await showDialog<WorkflowInfo>(
        context: context,
        builder: (c) => SimpleDialog(
          title: Text(s.runWorkflow),
          children: [
            for (final w in wfs)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(c, w),
                child: Text('${w.name}\n${w.fileName}'),
              ),
          ],
        ),
      );
      if (chosen == null) return;
      await gh.dispatchWorkflow(
        repo.ref,
        chosen.fileName,
        repo.defaultBranch,
        {},
      );
      messenger.showSnackBar(SnackBar(content: Text(s.triggered)));
      await Future<void>.delayed(const Duration(seconds: 3));
      ref.invalidate(runsProvider(repo.ref));
    } on AppException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(s.error(e.message))));
    }
  }
}

Color _runColor(WorkflowRunInfo r) {
  if (!r.isCompleted) return _amber;
  return switch (r.conclusion) {
    'success' => _green,
    'failure' || 'timed_out' => _red,
    _ => Colors.grey,
  };
}

Widget _runIcon(WorkflowRunInfo r) {
  if (!r.isCompleted) {
    return const SizedBox(
      width: 20,
      height: 20,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }
  return switch (r.conclusion) {
    'success' => const Icon(Icons.check_circle, color: _green),
    'failure' || 'timed_out' => const Icon(Icons.cancel, color: _red),
    _ => const Icon(Icons.remove_circle_outline, color: Colors.grey),
  };
}

final _jobsProvider = FutureProvider.autoDispose
    .family<List<JobInfo>, (RepoRef, int)>(
      (ref, a) => requireGitHub(ref).listJobs(a.$1, a.$2),
    );

class RunDetailScreen extends ConsumerStatefulWidget {
  const RunDetailScreen({
    super.key,
    required this.repo,
    required this.run,
    required this.onAskAi,
  });
  final RepoRef repo;
  final WorkflowRunInfo run;
  final void Function(String) onAskAi;
  @override
  ConsumerState<RunDetailScreen> createState() => _RunDetailScreenState();
}

class _RunDetailScreenState extends ConsumerState<RunDetailScreen> {
  String? _logs;
  bool _loadingLogs = false;
  bool _busy = false;

  Future<void> _loadLogs() async {
    final s = S.of(context);
    setState(() => _loadingLogs = true);
    try {
      final t = await ref
          .read(githubProvider)!
          .failingLogTail(widget.repo, widget.run.id);
      if (mounted) setState(() => _logs = t);
    } on AppException catch (e) {
      if (mounted) setState(() => _logs = s.error(e.message));
    } finally {
      if (mounted) setState(() => _loadingLogs = false);
    }
  }

  Future<void> _rerun(bool failedOnly) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final gh = ref.read(githubProvider)!;
      failedOnly
          ? await gh.rerunFailedJobs(widget.repo, widget.run.id)
          : await gh.rerunAll(widget.repo, widget.run.id);
      ref.invalidate(runsProvider(widget.repo));
      messenger.showSnackBar(SnackBar(content: Text(s.triggered)));
    } on AppException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(s.error(e.message))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final run = widget.run;
    final jobs = ref.watch(_jobsProvider((widget.repo, run.id)));
    return Scaffold(
      appBar: AppBar(
        title: Text(run.name, style: const TextStyle(fontSize: 16)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusBadge(
                s.runState(run.status, run.conclusion),
                _runColor(run),
              ),
              Text('${run.branch} · ${run.event}'),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (run.isFailure)
                FilledButton.icon(
                  icon: const Icon(Icons.auto_fix_high),
                  label: Text(s.fixWithAi),
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onAskAi(s.fixRunPrompt(run.id, run.name));
                  },
                ),
              if (run.isCompleted)
                OutlinedButton.icon(
                  icon: const Icon(Icons.replay),
                  label: Text(run.isFailure ? s.rerunFailed : s.rerunAll),
                  onPressed: _busy ? null : () => _rerun(run.isFailure),
                ),
              OutlinedButton.icon(
                icon: const Icon(Icons.open_in_new),
                label: Text(s.openOnGitHub),
                onPressed: () => _open(run.url),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(s.jobs, style: Theme.of(context).textTheme.titleMedium),
          jobs.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(16),
              child: LinearProgressIndicator(),
            ),
            error: (e, _) => Text(s.error('$e')),
            data: (list) => Column(
              children: [
                for (final j in list)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    leading: Icon(
                      j.conclusion == 'success'
                          ? Icons.check_circle
                          : j.conclusion == 'failure'
                          ? Icons.cancel
                          : Icons.timelapse,
                      color: j.conclusion == 'success'
                          ? _green
                          : j.conclusion == 'failure'
                          ? _red
                          : _amber,
                    ),
                    title: Text(j.name),
                    children: [
                      for (final st in j.steps)
                        ListTile(
                          dense: true,
                          leading: Icon(
                            st.conclusion == 'success'
                                ? Icons.check
                                : st.conclusion == 'failure'
                                ? Icons.close
                                : Icons.remove,
                            size: 16,
                            color: st.conclusion == 'failure' ? _red : null,
                          ),
                          title: Text(st.name),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          if (run.isFailure) ...[
            const SizedBox(height: 12),
            Text(s.failingLogs, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            if (_logs == null)
              OutlinedButton(
                onPressed: _loadingLogs ? null : _loadLogs,
                child: _loadingLogs
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(s.loadLogs),
              )
            else
              CodeView(code: _logs!, maxLines: 200),
          ],
        ],
      ),
    );
  }
}

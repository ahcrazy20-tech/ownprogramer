import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../data/github/github_service.dart';
import '../../domain/app_factory.dart';
import '../../domain/arena.dart';
import '../../domain/backlog_autopilot.dart';
import '../../domain/entities.dart';
import '../../domain/issue_task.dart';
import '../../domain/routing/adaptive_router.dart';
import '../../domain/routing/router.dart';
import '../chat/chat_controller.dart';
import '../prs/prs_actions_screen.dart';

/// Unified hub exposing RepoPilot v2 breakthroughs:
/// 1. Parallel Agent Arena (Best-of-N PR comparison)
/// 2. One-Prompt App Factory (idea -> new repo + CI + starter PR)
/// 3. Overnight Backlog Autopilot + Morning Digest
/// 4. Adaptive Router Health & Auto-Reorder
class StudioScreen extends ConsumerWidget {
  const StudioScreen({super.key, required this.repo});
  final RepoInfo repo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            s.isAr ? 'استوديو RepoPilot' : 'RepoPilot Studio',
            style: const TextStyle(fontSize: 16),
          ),
          bottom: TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: s.isAr ? 'حلبة الوكلاء' : 'Arena'),
              Tab(text: s.isAr ? 'مصنع التطبيقات' : 'App Factory'),
              Tab(text: s.isAr ? 'الطيار الآلي' : 'Autopilot'),
              Tab(text: s.isAr ? 'ذكاء التوجيه' : 'Adaptive Router'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _ArenaTab(repo: repo),
            const _AppFactoryTab(),
            _AutopilotTab(repo: repo),
            const _AdaptiveRouterTab(),
          ],
        ),
      ),
    );
  }
}

class _ArenaTab extends ConsumerStatefulWidget {
  const _ArenaTab({required this.repo});
  final RepoInfo repo;
  @override
  ConsumerState<_ArenaTab> createState() => _ArenaTabState();
}

class _ArenaTabState extends ConsumerState<_ArenaTab> {
  final _taskC = TextEditingController();
  bool _launching = false;

  @override
  void dispose() {
    _taskC.dispose();
    super.dispose();
  }

  Future<void> _launchTwo() async {
    final task = _taskC.text.trim();
    if (task.isEmpty || _launching) return;
    final s = S.of(context);
    final ctrl = ref.read(chatControllerProvider(widget.repo.ref).notifier);
    setState(() => _launching = true);
    try {
      await ctrl.newThread('Arena A · ${task.substring(0, task.length.clamp(0, 18))}');
      await ctrl.send(task);
      await ctrl.newThread('Arena B (Cloud) · ${task.substring(0, task.length.clamp(0, 18))}');
      await ctrl.runInCloud(task);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isAr
                ? 'تم إطلاق مسارين متوازيين (Arena A + Arena B).'
                : 'Launched 2 parallel Arena runs (A + B).',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final prs = ref.watch(prsProvider(widget.repo.ref)).value ?? const [];
    final openPrs = prs.where((p) => p.isOpen).toList();
    final scored = ArenaScorer.rank([
      for (final p in openPrs)
        ArenaCandidate(
          label: '#${p.number} ${p.title}',
          branch: p.headRef,
          prNumber: p.number,
          ci: ref.watch(ciProvider((widget.repo.ref, p.headSha))).value ??
              CiState.none,
        ),
    ]);

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Text(
          s.isAr
              ? 'شغّل حلّين بالتوازي على فرعين مستقلين، وقارنهم لاختيار الأفضل.'
              : 'Run two approaches in parallel on separate branches and pick the winner.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _taskC,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            hintText: s.isAr
                ? 'اكتب المهمة الصعبة لإطلاق حلّين...'
                : 'Describe the hard task for Best-of-2...',
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          icon: const Icon(Icons.compare_arrows),
          label: Text(s.isAr ? 'إطلاق حلّين بالتوازي' : 'Launch 2 Approaches'),
          onPressed: _launching ? null : _launchTwo,
        ),
        const Divider(height: 28),
        Text(
          s.isAr ? 'ترتيب الـ PRs المفتوحة' : 'Open PR Ranking',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        if (scored.isEmpty)
          Text(s.noPrs)
        else
          for (var i = 0; i < scored.length; i++)
            Card(
              child: ListTile(
                leading: CircleAvatar(child: Text('${i + 1}')),
                title: Text(
                  scored[i].candidate.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(scored[i].summary),
                trailing: Text(scored[i].score.toStringAsFixed(0)),
              ),
            ),
      ],
    );
  }
}

class _AppFactoryTab extends ConsumerStatefulWidget {
  const _AppFactoryTab();
  @override
  ConsumerState<_AppFactoryTab> createState() => _AppFactoryTabState();
}

class _AppFactoryTabState extends ConsumerState<_AppFactoryTab> {
  String _selectedId = AppBlueprint.all.first.id;
  final _nameC = TextEditingController();
  final _ideaC = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _nameC.dispose();
    _ideaC.dispose();
    super.dispose();
  }

  Future<void> _createApp() async {
    final name = _nameC.text.trim();
    final idea = _ideaC.text.trim();
    if (name.isEmpty || idea.isEmpty || _busy) return;
    final s = S.of(context);
    final bp = AppBlueprint.all.firstWhere((b) => b.id == _selectedId);
    setState(() => _busy = true);
    try {
      final gh = ref.read(githubProvider);
      if (gh == null) throw Exception('Not signed in to GitHub.');
      final created = await gh.createRepository(
        name: name,
        description: idea,
        isPrivate: true,
        autoInit: true,
      );
      final branch = 'ai/bootstrap';
      await gh.createBranch(created.ref, branch);
      await gh.commitFiles(
        created.ref,
        branch,
        [
          FileWrite(bp.ciWorkflowPath, bp.ciWorkflowYaml),
          FileWrite(
            'SPEC.md',
            '# ${created.name}\n\n${bp.readmeNotes}\n\n## Idea\n$idea\n',
          ),
        ],
        'Bootstrap ${bp.nameEn} CI and specification',
      );
      final pr = await gh.openPullRequest(
        created.ref,
        title: 'Bootstrap ${bp.nameEn}',
        body: bp.buildTaskPrompt(idea, arabic: s.isAr),
        head: branch,
      );
      ref.invalidate(reposProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isAr
                ? 'تم إنشاء ${created.name} وفتح PR #${pr.number}!'
                : 'Created ${created.name} and opened PR #${pr.number}!',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(s.error('$e'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Text(
          s.isAr
              ? 'اختر قالب واكتب فكرة تطبيقك — سيتم إنشاء ريبو جديد مع CI وPR جاهز.'
              : 'Pick a stack and describe your idea to create a new repo with CI and a starter PR.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final bp in AppBlueprint.all)
              ChoiceChip(
                label: Text(s.isAr ? bp.nameAr : bp.nameEn),
                selected: bp.id == _selectedId,
                onSelected: (_) => setState(() => _selectedId = bp.id),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _nameC,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: s.isAr ? 'اسم الريبو الجديد' : 'New repository name',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _ideaC,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: s.isAr ? 'فكرة التطبيق في سطرين' : 'App idea in 2 lines',
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.rocket_launch_outlined),
          label: Text(s.isAr ? 'أنشئ المشروع الآن' : 'Create Project'),
          onPressed: _busy ? null : _createApp,
        ),
      ],
    );
  }
}

class _AutopilotTab extends ConsumerStatefulWidget {
  const _AutopilotTab({required this.repo});
  final RepoInfo repo;
  @override
  ConsumerState<_AutopilotTab> createState() => _AutopilotTabState();
}

class _AutopilotTabState extends ConsumerState<_AutopilotTab> {
  final Set<int> _selected = {};
  final List<BacklogTask> _results = [];
  bool _running = false;

  Future<void> _runSelected(List<IssueInfo> issues) async {
    if (_selected.isEmpty || _running) return;
    final ctrl = ref.read(chatControllerProvider(widget.repo.ref).notifier);
    setState(() {
      _running = true;
      _results.clear();
    });
    try {
      for (final issue in issues.where((i) => _selected.contains(i.number))) {
        final task = BacklogTask(
          issueNumber: issue.number,
          title: issue.title,
          status: BacklogStatus.running,
        );
        setState(() => _results.add(task));
        await ctrl.newThread('Issue #${issue.number}');
        await ctrl.send('Fix issue #${issue.number}: ${issue.title}\n${issue.body}');
        final st = ref.read(chatControllerProvider(widget.repo.ref));
        final done = task.copyWith(
          status: st.error != null
              ? BacklogStatus.failed
              : st.prNumber != null
              ? BacklogStatus.prReady
              : BacklogStatus.needsDecision,
          prNumber: st.prNumber,
          note: st.error?.message ?? '',
          tokensUsed: st.chatTokens,
        );
        setState(() {
          _results[_results.length - 1] = done;
        });
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final issues = ref.watch(issuesProvider(widget.repo.ref)).value ?? const [];
    final digest = _results.isEmpty
        ? null
        : MorningDigest.build(_results, arabic: s.isAr);

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Text(
          s.isAr
              ? 'اختر الـ Issues لتنفيذها بالتتابع في Threads منفصلة وإنتاج ملخص صباحي.'
              : 'Select issues to run sequentially in separate threads and generate a Morning Digest.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (issues.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Center(child: Text(s.noIssues)),
          )
        else
          for (final i in issues)
            CheckboxListTile(
              dense: true,
              value: _selected.contains(i.number),
              onChanged: _running
                  ? null
                  : (v) => setState(() {
                      if (v == true) {
                        _selected.add(i.number);
                      } else {
                        _selected.remove(i.number);
                      }
                    }),
              title: Text('#${i.number} ${i.title}'),
            ),
        const SizedBox(height: 8),
        FilledButton.icon(
          icon: const Icon(Icons.nightlight_round),
          label: Text(
            _running
                ? (s.isAr ? 'جاري التنفيذ...' : 'Running…')
                : (s.isAr
                      ? 'تشغيل المهام (${_selected.length})'
                      : 'Run Queue (${_selected.length})'),
          ),
          onPressed: (_running || _selected.isEmpty)
              ? null
              : () => _runSelected(issues),
        ),
        if (digest != null) ...[
          const Divider(height: 24),
          SelectableText(digest),
          TextButton.icon(
            icon: const Icon(Icons.copy),
            label: Text(s.copy),
            onPressed: () => Clipboard.setData(ClipboardData(text: digest)),
          ),
        ],
      ],
    );
  }
}

class _AdaptiveRouterTab extends ConsumerWidget {
  const _AdaptiveRouterTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final settings = ref.watch(settingsProvider);
    final router = ref.watch(routerStoreProvider);
    final limits = {for (final m in settings.models) m.id: m.dailyLimit};
    final health = AdaptiveRouter.evaluate(
      chain: settings.workerChain,
      tier: TaskTier.standard,
      state: router,
      dailyLimits: limits,
    );

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Text(
          s.isAr
              ? 'الترتيب المقترح تلقائيًا بناءً على نسبة النجاح والحصة المتبقية:'
              : 'Auto-ranked order based on empirical success rate and remaining quota:',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        for (final h in health)
          Card(
            child: ListTile(
              leading: Icon(
                h.quarantined ? Icons.block : Icons.check_circle_outline,
                color: h.quarantined ? Colors.red : Colors.green,
              ),
              title: Text(settings.modelById(h.modelId).label),
              subtitle: Text(h.reason),
              trailing: Text(
                h.quarantined ? 'OFF' : '${(h.score * 100).round()}',
              ),
            ),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: const Icon(Icons.auto_awesome),
          label: Text(
            s.isAr ? 'تطبيق الترتيب التكيّفي' : 'Apply Adaptive Reorder',
          ),
          onPressed: () {
            final next = AdaptiveRouter.reorderChain(
              chain: settings.workerChain,
              tier: TaskTier.standard,
              state: router,
              dailyLimits: limits,
            );
            ref.read(settingsProvider.notifier).setWorkerChain(next);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  s.isAr
                      ? 'تم تحديث ترتيب سلسلة الـ Worker تلقائيًا.'
                      : 'Worker chain reordered automatically.',
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

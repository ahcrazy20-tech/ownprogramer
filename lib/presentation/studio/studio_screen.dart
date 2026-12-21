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
import '../../domain/chat.dart';
import '../../domain/entities.dart';
import '../../domain/idea_spec.dart';
import '../../domain/issue_task.dart';
import '../../domain/repo_brain.dart';
import '../../domain/routing/adaptive_router.dart';
import '../../domain/routing/router.dart';
import '../chat/chat_controller.dart';
import '../prs/prs_actions_screen.dart';
import 'downloads_tab.dart';
import 'v4_tabs.dart';

/// Unified hub exposing RepoPilot v2, v3 & v4 breakthroughs:
/// 1. Downloads Center (Releases APKs & Actions Artifacts)
/// 2. PR Matrix, Safe Merge Train & Changelog
/// 3. Pre-Flight Static Guard & Model Specialization Detector
/// 4. Parallel Agent Arena (Best-of-N PR comparison)
/// 5. One-Prompt App Factory (idea -> new repo + CI + starter PR)
/// 6. Persistent Overnight Backlog Autopilot + Morning Digest
/// 7. Adaptive Router Health + Token Savings Ledger
/// 8. Repo Brain (Long-Term BM25 Project Memory)
/// 9. Idea -> Spec Builder (raw idea -> structured prompt)
/// Plus AppBar button for Time-Travel Replay of the active thread.
class StudioScreen extends ConsumerWidget {
  const StudioScreen({super.key, required this.repo});
  final RepoInfo repo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    return DefaultTabController(
      length: 9,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            s.isAr ? 'استوديو RepoPilot' : 'RepoPilot Studio',
            style: const TextStyle(fontSize: 16),
          ),
          actions: [
            IconButton(
              tooltip: s.isAr ? 'إعادة التشغيل الزمني' : 'Time-Travel Replay',
              icon: const Icon(Icons.history_toggle_off),
              onPressed: () => _showReplaySheet(context, ref, repo.ref),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: s.isAr ? 'التحميلات' : 'Downloads'),
              Tab(text: s.isAr ? 'مصفوفة PRs' : 'PR Matrix'),
              Tab(text: s.isAr ? 'فحص ذكي' : 'Pre-Flight'),
              Tab(text: s.isAr ? 'حلبة الوكلاء' : 'Arena'),
              Tab(text: s.isAr ? 'مصنع التطبيقات' : 'App Factory'),
              Tab(text: s.isAr ? 'الطيار الآلي' : 'Autopilot'),
              Tab(text: s.isAr ? 'ذكاء التوجيه' : 'Adaptive Router'),
              Tab(text: s.isAr ? 'ذاكرة المشروع' : 'Repo Brain'),
              Tab(text: s.isAr ? 'محوّل الأفكار' : 'Idea → Spec'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            DownloadsTab(repo: repo),
            PrMatrixTab(repo: repo),
            const PreFlightTab(),
            _ArenaTab(repo: repo),
            const _AppFactoryTab(),
            _AutopilotTab(repo: repo),
            const _AdaptiveRouterTab(),
            _RepoBrainTab(repo: repo),
            _IdeaSpecTab(repo: repo),
          ],
        ),
      ),
    );
  }
}

Future<void> _showReplaySheet(
  BuildContext context,
  WidgetRef ref,
  RepoRef repo,
) async {
  final state = ref.read(chatControllerProvider(repo));
  final msgs = state.messages.where((m) => !m.hidden).toList();
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _TimeTravelSheet(repo: repo, messages: msgs),
  );
}

class _TimeTravelSheet extends ConsumerStatefulWidget {
  const _TimeTravelSheet({required this.repo, required this.messages});
  final RepoRef repo;
  final List<ChatMessage> messages;

  @override
  ConsumerState<_TimeTravelSheet> createState() => _TimeTravelSheetState();
}

class _TimeTravelSheetState extends ConsumerState<_TimeTravelSheet> {
  int _step = 0;

  @override
  void initState() {
    super.initState();
    if (widget.messages.isNotEmpty) {
      _step = widget.messages.length - 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final msgs = widget.messages;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Column(
          children: [
            ListTile(
              title: Text(
                s.isAr ? 'إعادة التشغيل الزمني' : 'Time-Travel Replay',
              ),
              subtitle: Text(
                msgs.isEmpty
                    ? (s.isAr ? 'لا توجد رسائل بعد' : 'No steps yet')
                    : '${_step + 1} / ${msgs.length}',
              ),
              trailing: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            const Divider(height: 1),
            if (msgs.isEmpty)
              Expanded(
                child: Center(
                  child: Text(s.isAr ? 'المحادثة فارغة.' : 'No history yet.'),
                ),
              )
            else ...[
              Slider(
                min: 0,
                max: (msgs.length - 1).toDouble(),
                divisions: msgs.length > 1 ? msgs.length - 1 : null,
                value: _step.toDouble().clamp(0, (msgs.length - 1).toDouble()),
                onChanged: (v) => setState(() => _step = v.round()),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${msgs[_step].role.name.toUpperCase()}'
                              '${msgs[_step].toolName == null ? '' : ' · ${msgs[_step].toolName}'}',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: msgs[_step].isError
                                    ? Colors.red
                                    : Theme.of(context).colorScheme.primary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SelectableText(
                              msgs[_step].text.isEmpty
                                  ? '[tool call(s): ${msgs[_step].toolCalls.map((c) => c.name).join(', ')}]'
                                  : msgs[_step].text,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.icon(
                  icon: const Icon(Icons.alt_route),
                  label: Text(
                    s.isAr
                        ? 'تفرّع وأكمل من الخطوة دي'
                        : 'Fork & Continue From Here',
                  ),
                  onPressed: () async {
                    final nav = Navigator.of(context);
                    final excerpt = msgs[_step].text.length > 300
                        ? msgs[_step].text.substring(0, 300)
                        : msgs[_step].text;
                    final prompt = s.isAr
                        ? 'كمّل من الخطوة ${_step + 1} (Fork Replay):\n$excerpt'
                        : 'Continue from step ${_step + 1} (Fork Replay):\n$excerpt';
                    final ctrl = ref.read(
                      chatControllerProvider(widget.repo).notifier,
                    );
                    nav.pop();
                    await ctrl.newThread('Fork @#${_step + 1}');
                    await ctrl.send(prompt);
                  },
                ),
              ),
            ],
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

  Future<void> _launchContest() async {
    final task = _taskC.text.trim();
    if (task.isEmpty || _launching) return;
    final ctrl = ref.read(chatControllerProvider(widget.repo.ref).notifier);
    setState(() => _launching = true);
    try {
      await ctrl.newThread('Contest · ${task.substring(0, task.length.clamp(0, 18))}');
      await ctrl.runContest(task);
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  Future<void> _launchTeam() async {
    final task = _taskC.text.trim();
    if (task.isEmpty || _launching) return;
    final ctrl = ref.read(chatControllerProvider(widget.repo.ref).notifier);
    setState(() => _launching = true);
    try {
      await ctrl.newThread('Team · ${task.substring(0, task.length.clamp(0, 18))}');
      await ctrl.runTeam(task);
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
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.emoji_events_outlined),
          label: Text(s.contestButton),
          onPressed: _launching ? null : _launchContest,
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.groups_outlined),
          label: Text(s.teamButton),
          onPressed: _launching ? null : _launchTeam,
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
  List<BacklogTask> _results = [];
  bool _running = false;

  String get _prefsKey => 'backlog_digest_${widget.repo.fullName}';

  @override
  void initState() {
    super.initState();
    final raw = ref.read(prefsProvider).getString(_prefsKey) ?? '';
    _results = BacklogQueueCodec.decode(raw);
  }

  Future<void> _saveResults() async {
    await ref
        .read(prefsProvider)
        .setString(_prefsKey, BacklogQueueCodec.encode(_results));
  }

  Future<void> _runSelected(List<IssueInfo> issues) async {
    if (_selected.isEmpty || _running) return;
    final ctrl = ref.read(chatControllerProvider(widget.repo.ref).notifier);
    setState(() {
      _running = true;
      _results = [];
    });
    try {
      for (final issue in issues.where((i) => _selected.contains(i.number))) {
        final task = BacklogTask(
          issueNumber: issue.number,
          title: issue.title,
          status: BacklogStatus.running,
          attempts: 1,
        );
        setState(() => _results = [..._results, task]);
        await _saveResults();
        await ctrl.newThread('Issue #${issue.number}');
        await ctrl.send(
          'Fix issue #${issue.number}: ${issue.title}\n${issue.body}',
        );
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
          _results = [
            for (var i = 0; i < _results.length - 1; i++) _results[i],
            done,
          ];
        });
        await _saveResults();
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
              ? 'اختر الـ Issues لتنفيذها بالتتابع وحفظ ملخص الصباح تلقائياً.'
              : 'Select issues to run sequentially with persistent Morning Digest.',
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
          Row(
            children: [
              TextButton.icon(
                icon: const Icon(Icons.copy),
                label: Text(s.copy),
                onPressed: () => Clipboard.setData(ClipboardData(text: digest)),
              ),
              TextButton.icon(
                icon: const Icon(Icons.delete_outline),
                label: Text(s.isAr ? 'مسح الملخص' : 'Clear'),
                onPressed: () async {
                  setState(() => _results = []);
                  await _saveResults();
                },
              ),
            ],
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
    final streaks = router.allConsecutiveFailures();
    final health = AdaptiveRouter.evaluate(
      chain: settings.workerChain,
      tier: TaskTier.standard,
      state: router,
      dailyLimits: limits,
      consecutiveFailures: streaks,
    );
    final savedToday = router.savedTokensToday();
    final savedTotal = router.savedTokensTotal();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.savings_outlined, color: Colors.green),
            title: Text(
              s.isAr ? 'التوكنز التي تم توفيرها' : 'Tokens Saved Ledger',
            ),
            subtitle: Text(
              s.isAr
                  ? 'اليوم: $savedToday · الإجمالي: $savedTotal token'
                  : 'Today: $savedToday · Total: $savedTotal tokens',
            ),
          ),
        ),
        const SizedBox(height: 8),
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
              consecutiveFailures: streaks,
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

class _RepoBrainTab extends ConsumerStatefulWidget {
  const _RepoBrainTab({required this.repo});
  final RepoInfo repo;
  @override
  ConsumerState<_RepoBrainTab> createState() => _RepoBrainTabState();
}

class _RepoBrainTabState extends ConsumerState<_RepoBrainTab> {
  final _searchC = TextEditingController();
  final _addC = TextEditingController();
  List<BrainEntry> _entries = [];

  String get _prefsKey => 'repo_brain_${widget.repo.fullName}';

  @override
  void initState() {
    super.initState();
    final raw = ref.read(prefsProvider).getString(_prefsKey) ?? '';
    _entries = RepoBrain.decodeList(raw);
  }

  @override
  void dispose() {
    _searchC.dispose();
    _addC.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await ref
        .read(prefsProvider)
        .setString(_prefsKey, RepoBrain.encodeList(_entries));
  }

  Future<void> _addNote() async {
    final text = _addC.text.trim();
    if (text.isEmpty) return;
    final extracted = RepoBrain.extractFromText(text, source: 'manual');
    final entry = extracted.isNotEmpty
        ? extracted.first
        : BrainEntry(
            id: '${DateTime.now().microsecondsSinceEpoch}',
            text: text,
            kind: BrainKind.convention,
            tags: RepoBrain.tokenize(text).take(6).toList(),
            source: 'manual',
            updatedAt: DateTime.now(),
          );
    setState(() => _entries = [entry, ..._entries]);
    _addC.clear();
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final results = RepoBrain.search(_entries, _searchC.text, limit: 20);
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        TextField(
          controller: _searchC,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            border: const OutlineInputBorder(),
            hintText: s.isAr
                ? 'ابحث في ذاكرة المشروع (BM25)...'
                : 'Search Repo Brain (BM25)…',
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _addC,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  hintText: s.isAr
                      ? 'أضف قاعدة أو تحذير للمشروع...'
                      : 'Add a convention or pitfall…',
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _addNote,
              child: Text(s.isAr ? 'حفظ' : 'Save'),
            ),
          ],
        ),
        const Divider(height: 24),
        if (results.isEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                s.isAr
                    ? 'لا توجد ذكريات محفوظة بعد.'
                    : 'No project memories saved yet.',
              ),
            ),
          )
        else
          for (final e in results)
            Card(
              child: ListTile(
                title: Text(e.text),
                subtitle: Text(e.kind.name),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    setState(
                      () => _entries = _entries.where((x) => x.id != e.id).toList(),
                    );
                    await _save();
                  },
                ),
              ),
            ),
      ],
    );
  }
}

class _IdeaSpecTab extends ConsumerStatefulWidget {
  const _IdeaSpecTab({required this.repo});
  final RepoInfo repo;
  @override
  ConsumerState<_IdeaSpecTab> createState() => _IdeaSpecTabState();
}

class _IdeaSpecTabState extends ConsumerState<_IdeaSpecTab> {
  final _ideaC = TextEditingController();
  IdeaSpec? _spec;

  @override
  void dispose() {
    _ideaC.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final prompt = _spec?.toPrompt(arabic: s.isAr);
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Text(
          s.isAr
              ? 'اكتب فكرتك بالعامية أو الإنجليزي وسنحولها لمواصفات هندسية جاهزة.'
              : 'Type a quick idea to turn it into a structured engineering spec.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _ideaC,
          minLines: 3,
          maxLines: 6,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            hintText: s.isAr
                ? 'مثال: عايز زرار في الإعدادات يصدر الشات JSON...'
                : 'e.g. Add a button in settings to export chat as JSON…',
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          icon: const Icon(Icons.auto_fix_high),
          label: Text(s.isAr ? 'حوّل لمواصفات' : 'Build Spec'),
          onPressed: () {
            final raw = _ideaC.text.trim();
            if (raw.isEmpty) return;
            setState(() => _spec = IdeaSpecBuilder.build(raw, arabic: s.isAr));
          },
        ),
        if (prompt != null) ...[
          const Divider(height: 24),
          SelectableText(prompt),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.copy),
                label: Text(s.copy),
                onPressed: () => Clipboard.setData(ClipboardData(text: prompt)),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.send),
                label: Text(s.isAr ? 'ابدأ التنفيذ الآن' : 'Launch Task'),
                onPressed: () async {
                  final ctrl = ref.read(
                    chatControllerProvider(widget.repo.ref).notifier,
                  );
                  await ctrl.newThread('Spec · ${_spec!.title.substring(0, _spec!.title.length.clamp(0, 18))}');
                  await ctrl.send(prompt);
                  if (!context.mounted) return;
                  Navigator.of(context).pop();
                },
              ),
            ],
          ),
        ],
      ],
    );
  }
}

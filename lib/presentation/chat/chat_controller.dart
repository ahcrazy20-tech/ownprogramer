import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/mcp_servers.dart';
import '../../app/providers.dart';
import '../../data/docs/package_docs_service.dart';
import '../../data/github/github_service.dart';
import '../../data/github/cloud_swarm.dart';
import '../../data/github/workflow_runner.dart';
import '../../app/settings.dart';
import '../../core/errors.dart';
import '../../data/storage/local_stores.dart';
import '../../data/storage/router_store.dart';
import '../../data/storage/task_stats_store.dart';
import '../../domain/agent/agent_loop.dart';
import '../../domain/agent/ci_fix_loop.dart';
import '../../domain/agent/context_monitor.dart';
import '../../domain/test_first.dart';
import '../../domain/agent/leader.dart';
import '../../domain/agent/orchestrator.dart';
import '../../domain/agent/skeptic.dart';
import '../../domain/self_improve/analysis.dart';
import '../../domain/verify/sandbox.dart';
import '../../domain/agent/post_merge.dart';
import '../../domain/model_config.dart';
import '../../domain/platform_scope.dart';
import '../../domain/routing/router.dart';
import '../../domain/agent/approval.dart';
import '../../domain/mcp/mcp_hub.dart';
import '../../domain/agent/auto_merge.dart';
import '../../domain/agent/context_builder.dart';
import '../../domain/chat.dart';
import '../../domain/llm/llm_provider.dart';
import '../../domain/pr_lessons.dart';
import '../../domain/supervisor/supervisor.dart';
import '../../domain/entities.dart';
import '../../domain/tools/tool_defs.dart';
import '../../data/security/osv_service.dart';
import '../../data/version_checker.dart';
import '../../data/github/cloud_agent_service.dart';
import '../../domain/cloud/cloud_agent.dart';
import '../../domain/cloud/scheduled_task.dart';
import '../../domain/report.dart';
import '../../domain/status_question.dart';
import '../../domain/tools/edit_guards.dart';
import '../../domain/tools/tool_executor.dart';
import 'chat_state.dart';
import 'provider_selection.dart';
import 'repo_context.dart';

export 'chat_state.dart';

/// Claude's "RepoPilot feedback" section from a review comment on the PR, if any.
final claudeFeedbackProvider = FutureProvider.autoDispose
    .family<String?, (RepoRef, int)>((ref, a) async {
      final comments = await requireGitHub(ref).listIssueComments(a.$1, a.$2);
      for (final (login, body) in comments.reversed) {
        if (!login.toLowerCase().startsWith('claude')) continue;
        final f = Supervisor.extractFeedback(body);
        if (f != null) return f;
      }
      return null;
    });

/// Live status of the PR shown in the chat's merge bar.
final prBarProvider = FutureProvider.autoDispose
    .family<(PullRequestInfo, CiState), (RepoRef, int)>((ref, a) async {
      final gh = requireGitHub(ref);
      final pr = await gh.getPullRequest(a.$1, a.$2);
      final ci = pr.isOpen ? await gh.ciState(a.$1, pr.headSha) : CiState.none;
      return (pr, ci);
    });

class ChatController extends Notifier<ChatState> {
  ChatController(this.repo);
  final RepoRef repo;

  final List<ChatMessage> _history = [];
  final SessionState _session = SessionState();
  String _threadId = ChatThread.defaultId;
  String? _tree;
  String? _repoMap;
  String? _projectContext;
  bool _cancelled = false;

  @override
  ChatState build() {
    final store = ref.read(chatStoreProvider);
    _threadId = store.activeThreadId(repo.fullName);
    return _loadThreadState(store, _threadId);
  }

  ChatState _loadThreadState(ChatStore store, String threadId, {String? modelId}) {
    final saved = store.load(repo.fullName, threadId: threadId);
    _history
      ..clear()
      ..addAll(_sanitize(saved));
    _session.workingBranch = null;
    _session.openPrNumber = null;
    _session.taskPlan.clear();
    _session.taskTree.clear();
    _session.failedRunObservations = 0;
    _session.readThisTurn.clear();
    _session.seedFromHistory(_history);
    final snap = store.loadSession(repo.fullName, threadId: threadId);
    _session.workingBranch = snap.branch;
    _session.openPrNumber = snap.pr;
    final settings = ref.read(settingsProvider);
    return ChatState(
      messages: List.of(_history),
      branch: snap.branch,
      prNumber: snap.pr,
      interrupted: historyInterrupted(_history),
      modelId: modelId ??
          (settings.smartRouting ? 'auto' : settings.defaultModelId),
      chatTokens: ref.read(usageStoreProvider).forChat(repo.fullName),
      planItems: List.of(_session.taskPlan.items),
      threadId: threadId,
      threads: store.listThreads(repo.fullName),
    );
  }

  /// Switches the active chat thread for this repo.
  Future<void> switchThread(String threadId) async {
    if (state.running || threadId == _threadId) return;
    final store = ref.read(chatStoreProvider);
    await store.setActiveThread(repo.fullName, threadId);
    _threadId = threadId;
    state = _loadThreadState(store, threadId, modelId: state.modelId);
  }

  /// Creates a new named thread and switches to it immediately.
  Future<void> newThread(String title) async {
    if (state.running) return;
    final store = ref.read(chatStoreProvider);
    final t = await store.createThread(repo.fullName, title);
    _threadId = t.id;
    state = _loadThreadState(store, t.id, modelId: state.modelId);
  }

  Future<void> renameThread(String threadId, String title) async {
    final store = ref.read(chatStoreProvider);
    await store.renameThread(repo.fullName, threadId, title);
    state = state.copyWith(threads: store.listThreads(repo.fullName));
  }

  Future<void> deleteThread(String threadId) async {
    if (state.running) return;
    final store = ref.read(chatStoreProvider);
    await store.deleteThread(repo.fullName, threadId);
    final active = store.activeThreadId(repo.fullName);
    _threadId = active;
    state = _loadThreadState(store, active, modelId: state.modelId);
  }

  /// Compresses older tool outputs and drops older images to save free-tier
  /// tokens while keeping recent messages and tool-call pairs intact.
  Future<CompressResult> compressContext({int budgetTokens = 32000}) async {
    final result = ContextMonitor.compress(
      _history,
      budgetTokens: budgetTokens,
    );
    if (result.savedTokens > 0) {
      _history
        ..clear()
        ..addAll(result.messages);
      final isAr = ref.read(settingsProvider).languageCode == 'ar';
      _note(
        isAr
            ? '🗜️ تم ضغط السياق: وفّرت ${ContextStats.formatTokens(result.savedTokens)} token (${result.savedPercent}%).'
            : '🗜️ Context compressed: saved ${ContextStats.formatTokens(result.savedTokens)} tokens (${result.savedPercent}%).',
      );
      await _saveProgress();
    }
    return result;
  }

  /// Zero-touch autonomous loop: watches the open PR's CI, extracts the first
  /// real failure lines, runs a fix turn, and repeats until green or exhausted.
  Future<void> autoFixOpenPr({int maxAttempts = 3}) async {
    final n = _session.openPrNumber ?? state.prNumber;
    if (n == null || state.running) return;
    final settings = ref.read(settingsProvider);
    final isAr = settings.languageCode == 'ar';
    final gh = requireGitHub(ref);
    _cancelled = false;
    final loop = CiFixLoop(
      maxAttempts: maxAttempts,
      isCancelled: () => _cancelled,
      fetchCi: () async {
        final pr = await gh.getPullRequest(repo, n);
        return gh.ciStateScoped(repo, pr.headSha, _session.platformScope);
      },
      fetchErrors: () async {
        final pr = await gh.getPullRequest(repo, n);
        final runs = await gh.listRuns(repo, branch: pr.headRef, perPage: 10);
        final failed = runs.where((r) => r.isFailure).toList();
        if (failed.isEmpty) return const [];
        return gh.failingErrors(repo, failed.first.id);
      },
      runFixTurn: (prompt, attempt) async {
        await send(prompt);
      },
      delay: () => Future<void>.delayed(const Duration(seconds: 20)),
      onProgress: (msg) => _session.log('ci-fix: $msg'),
    );
    _note(
      isAr
          ? '🔄 بدأت حلقة الإصلاح الذاتي للـ CI على PR #$n...'
          : '🔄 Started autonomous CI-to-Fix loop for PR #$n…',
    );
    final outcome = await loop.run(prNumber: n, arabic: isAr);
    final summary = switch (outcome) {
      CiFixOutcome.fixed =>
        isAr
            ? '✅ نجح الـ CI على PR #$n تلقائيًا! الـ APK جاهز للتثبيت.'
            : '✅ CI passed automatically on PR #$n! APK is ready to install.',
      CiFixOutcome.noErrors =>
        isAr
            ? '⚠️ فشل الـ CI لكن لم يتم العثور على سطور أخطاء واضحة.'
            : '⚠️ CI failed, but no clear error lines were found.',
      CiFixOutcome.cancelled =>
        isAr ? '⏹️ تم إيقاف حلقة الإصلاح التلقائي.' : '⏹️ CI-to-Fix loop cancelled.',
      CiFixOutcome.exhausted =>
        isAr
            ? '⚠️ انتهت محاولات الإصلاح التلقائي على PR #$n.'
            : '⚠️ Autonomous CI-to-Fix attempts exhausted on PR #$n.',
    };
    _note(summary);
    if (outcome == CiFixOutcome.fixed && settings.notificationsEnabled) {
      await ref.read(notifierProvider).show('RepoPilot', summary);
    }
  }

  /// Removes a trailing assistant turn whose tool calls were never answered.
  static List<ChatMessage> _sanitize(List<ChatMessage> l) {
    final out = List.of(l);
    while (out.isNotEmpty) {
      final last = out.last;
      if (last.role == ChatRole.assistant && last.toolCalls.isNotEmpty) {
        out.removeLast();
      } else if (last.role == ChatRole.tool) {
        // Keep only if the whole group of results is complete.
        var i = out.length - 1;
        while (i >= 0 && out[i].role == ChatRole.tool) {
          i--;
        }
        final asst = i >= 0 ? out[i] : null;
        final answered = out.length - 1 - i;
        if (asst != null && asst.toolCalls.length == answered) break;
        out.removeRange(i < 0 ? 0 : i, out.length);
      } else {
        break;
      }
    }
    return out;
  }

  void setModel(String id) => state = state.copyWith(modelId: id);

  Future<void> clear() async {
    _history.clear();
    _session.workingBranch = null;
    _session.openPrNumber = null;
    _session.taskPlan.clear();
    _session.taskTree.clear();
    _session.failedRunObservations = 0;
    _session.readThisTurn.clear();
    final store = ref.read(chatStoreProvider);
    await store.clear(repo.fullName, threadId: _threadId);
    await ref.read(usageStoreProvider).resetChat(repo.fullName);
    state = ChatState(
      modelId: state.modelId,
      threadId: _threadId,
      threads: store.listThreads(repo.fullName),
    );
  }

  void stop() {
    _cancelled = true;
    state = state.copyWith(queue: const []);
    final p = state.pending;
    if (p != null && !p.completer.isCompleted) p.completer.complete(false);
    answerQuestion(null);
  }

  /// The user's answer to an ask_user question (null = dismissed).
  void answerQuestion(String? answer) {
    final q = state.asking;
    if (q != null && !q.completer.isCompleted) q.completer.complete(answer);
  }

  void resolveApproval(bool ok) {
    final p = state.pending;
    if (p != null && !p.completer.isCompleted) p.completer.complete(ok);
  }

  Future<void> send(String text, {List<String> images = const []}) async {
    final t = text.trim();
    if (t.isEmpty && images.isEmpty) return;
    if (state.running && images.isEmpty && isStatusQuestion(t)) {
      // Answered at once from settings, even while a task is running.
      _history.add(
        ChatMessage.note('${t.isEmpty ? '' : '❓ $t\n\n'}${statusText()}'),
      );
      state = state.copyWith(messages: List.of(_history));
      return;
    }
    if (state.running) {
      // Background queue: it starts right after the current task.
      if (images.isEmpty) state = state.copyWith(queue: [...state.queue, t]);
      return;
    }
    await _startTask(t, images);
    // Drain the queue while tasks finish cleanly; each starts a fresh branch.
    while (!_cancelled && state.error == null && state.queue.isNotEmpty) {
      final next = state.queue.first;
      state = state.copyWith(queue: state.queue.sublist(1));
      _session.workingBranch = null;
      _session.openPrNumber = null;
      await _startTask(next, const []);
    }
    if (_cancelled) state = state.copyWith(queue: const []);
  }

  void removeQueued(int i) {
    if (i < 0 || i >= state.queue.length) return;
    state = state.copyWith(queue: [...state.queue]..removeAt(i));
  }

  /// Describes the configured leader / worker / reviewers from app settings
  /// (the model is not asked, so the answer is always accurate).
  String statusText() {
    final settings = ref.read(settingsProvider);
    final s = S(settings.languageCode);
    String label(String id) {
      final m = settings.modelById(id);
      return m.model.isEmpty ? m.label : '${m.label} (${m.model})';
    }

    String chain(List<String> ids) => ids.isEmpty
        ? s.notSet
        : ids
              .where((i) => settings.models.any((m) => m.id == i))
              .map(label)
              .join(' > ');
    final worker = state.modelId == 'auto'
        ? chain(settings.workerChain)
        : label(state.modelId);
    final fb = settings.fallbackModelId;
    final dbg = settings.debugReviewerId;
    return [
      s.statusTitle,
      s.roleLine(
        s.leaderRole,
        settings.leaderMode ? chain(settings.leaderChain) : s.notSet,
      ),
      s.roleLine(s.workerRole, worker),
      s.roleLine(s.debugRole, dbg == null ? s.notSet : label(dbg)),
      s.roleLine(s.fallbackRole, fb == null ? s.notSet : label(fb)),
    ].join('\n');
  }

  /// "ادمج" / "merge": merge the open PR through the same guarded path as
  /// the merge button, or say exactly why it cannot be done.
  Future<void> _handleMergeRequest(String t) async {
    _history.add(ChatMessage.user(t));
    state = state.copyWith(messages: List.of(_history), running: true);
    final s = S(ref.read(settingsProvider).languageCode);
    try {
      final gh = requireGitHub(ref);
      var n = _session.openPrNumber ?? state.prNumber;
      final branch = _session.workingBranch;
      if (n == null && branch != null) {
        final open = await gh.listPullRequests(repo, state: 'open');
        for (final p in open) {
          if (p.headRef == branch) n = p.number;
        }
      }
      if (n == null) {
        _note(s.mergeNoPr(branch));
        return;
      }
      final pr = await gh.getPullRequest(repo, n);
      if (pr.merged) {
        _note(s.mergeAlready(n));
        return;
      }
      final ci = await gh.ciStateScoped(
        repo,
        pr.headSha,
        _session.platformScope,
      );
      if (ci == CiState.pending) {
        _note(s.mergeCiPending(n));
        return;
      }
      _session.openPrNumber = n;
      state = state.copyWith(prNumber: n);
      await mergeOpenPr();
      _note(s.mergeDone(n));
    } on AppException catch (e) {
      _note(s.mergeRefused(e.message));
    } finally {
      state = state.copyWith(running: false);
    }
  }

  Future<void> _startTask(String t, List<String> images) async {
    if (images.isEmpty && isMergeRequest(t)) {
      await _handleMergeRequest(t);
      return;
    }
    if (images.isEmpty && isStatusQuestion(t)) {
      _history.add(ChatMessage.user(t));
      _history.add(ChatMessage.note(statusText()));
      state = state.copyWith(messages: List.of(_history));
      return;
    }
    final msg = ChatMessage.user(t, images: images);
    _history.add(msg);
    unawaited(_saveProgress());
    _session.turn++;
    if (_session.taskPlan.allDone) _session.taskPlan.clear();
    _requestsThisTurn = 0;
    _session.commitsThisTurn = 0;
    _session.ciHintGiven = false;
    _session.riskyThisTurn = false;
    state = state.copyWith(
      messages: List.of(_history),
      planItems: List.of(_session.taskPlan.items),
      limitReached: false,
      error: null,
      notice: null,
    );
    await _runTurn();
  }

  /// Re-runs the last turn after an error (e.g. after switching model).
  Future<void> retry() async {
    if (state.running) return;
    state = state.copyWith(
      error: null,
      notice: null,
      limitReached: false,
      interrupted: false,
    );
    await _runTurn();
  }

  bool _forceStrong = false;
  bool _restartStrong = false;

  /// A light (read-only) turn that tries to change something is stopped, the
  /// user is asked, and on "yes" the turn restarts on the strong tier with
  /// leader and test-first on.
  Future<void> _runTurn() async {
    _forceStrong = false;
    _restartStrong = false;
    await _runTurnOnce();
    if (_restartStrong) {
      _restartStrong = false;
      _forceStrong = true;
      try {
        await _runTurnOnce();
      } finally {
        _forceStrong = false;
      }
    }
  }

  Future<void> _runTurnOnce() async {
    _cancelled = false;
    _weakApproved.clear();
    state = state.copyWith(
      running: true,
      streaming: '',
      error: null,
      interrupted: false,
    );
    final settings = ref.read(settingsProvider);
    final store = ref.read(secureStoreProvider);
    final router = ref.read(routerStoreProvider);
    final keepAlive = ref.read(keepAliveProvider);
    unawaited(keepAlive.start('RepoPilot', repo.fullName));
    final lastUser = _history.lastWhere(
      (m) => m.role == ChatRole.user && !m.hidden,
      orElse: () => ChatMessage.user(''),
    );
    final classified = TaskClassifier.classifyInContext(
      lastUser.text,
      [
        for (final m in _history)
          if (m.role == ChatRole.user && !m.hidden) m.text,
      ],
    );
    final tier = _forceStrong && classified == TaskTier.light
        ? TaskTier.standard
        : classified;
    // A light turn is read-only: the executor refuses every mutating tool.
    _session.writeLocked = tier == TaskTier.light;
    _session.writeAttempted = false;
    final turnStart = _history.length;
    String? usedWorkerId;
    var ok = false;
    try {
      final gh = requireGitHub(ref);
      final workers = await ProviderSelector(state.modelId)
          .workers(settings, store, router, tier, askWeak: _askWeak);
      Leader? leader;
      if ((settings.leaderMode || tier != TaskTier.light) &&
          TaskClassifier.useLeader(tier)) {
        final leaders = await ProviderSelector(state.modelId)
            .leaders(settings, store, router, tier);
        if (leaders.isNotEmpty) {
          leader = Leader(
            leaders,
            onRequest: (id) => router.countRequest(id),
            onFailure: (id, e) => _recordFailure(router, id, tier, e),
            onUsage: (id, u) =>
                ref.read(usageStoreProvider).add(repo.fullName, id, u.total),
          );
        }
      }
      Leader? debugger;
      final dbgId = settings.debugReviewerId;
      if (dbgId != null &&
          settings.models.any((m) => m.id == dbgId) &&
          settings.maxDebugRounds > 0 &&
          tier != TaskTier.light) {
        try {
          final p = await buildLlmProvider(settings.modelById(dbgId), store, extraKeyRefs: settings.extraKeyRefs);
          debugger = Leader(
            [p],
            onRequest: (id) => router.countRequest(id),
            onFailure: (id, e) => _recordFailure(router, id, tier, e),
            onUsage: (id, u) =>
                ref.read(usageStoreProvider).add(repo.fullName, id, u.total),
          );
        } on AppException {
          // Debug reviewer has no key; skip it silently.
        }
      }
      Leader? comparer;
      final cmpId = settings.compareModelId;
      if (leader != null &&
          cmpId != null &&
          settings.models.any((m) => m.id == cmpId) &&
          tier == TaskTier.hard) {
        try {
          comparer = Leader(
            [await buildLlmProvider(settings.modelById(cmpId), store, extraKeyRefs: settings.extraKeyRefs)],
            onRequest: (id) => router.countRequest(id),
            onFailure: (id, e) => _recordFailure(router, id, tier, e),
            onUsage: (id, u) =>
                ref.read(usageStoreProvider).add(repo.fullName, id, u.total),
          );
        } on AppException {
          // Second planner has no key; plan with the leader alone.
        }
      }
      _tree ??= await _loadTree(gh);
      _repoMap ??= await loadRepoMap(gh, repo, ref.read(repoMapStoreProvider));
      // Questions never need the pre-read project files; skipping them saves
      // GitHub requests and thousands of prompt tokens on every message.
      if (tier != TaskTier.light) {
        _projectContext ??= await loadProjectContext(gh, repo);
      }
      _session.testFirst = settings.testFirst || tier != TaskTier.light;
      final notesStore = ref.read(notesStoreProvider);
      if (!_scopeLoaded) {
        _scopeLoaded = true;
        try {
          final saved = scopeFromNotes(await notesStore.read(repo.fullName));
          if (saved != PlatformScope.any) _session.platformScope = saved;
        } catch (_) {}
      }
      if (!_lessonsLoaded) {
        _lessonsLoaded = true;
        try {
          final existing = await notesStore.read(repo.fullName);
          final closed = await gh.listPullRequests(repo, state: 'closed');
          for (final line in rejectedPrLessons(closed, existing)) {
            await notesStore.append(repo.fullName, line);
          }
        } catch (_) {
          // Learning is best effort.
        }
      }
      final detected = detectPlatformScope(lastUser.text);
      if (detected != PlatformScope.any && detected != _session.platformScope) {
        _session.platformScope = detected;
        _baselineChecked = false; // other platform's CI no longer counts
        _session.baselineBroken = null;
        _session.log('platform scope: ${platformLabel(detected)} only');
        try {
          await notesStore.append(repo.fullName, scopeNoteLine(detected));
        } catch (_) {}
      }
      await _checkBaseline(gh);
      await _loadLearnedRules();
      if (tier != TaskTier.light && workers.isNotEmpty) {
        _warnBudget(router, settings, workers.first.id);
      }
      _session.attachTrace = settings.attachTrace;
      _session.log(
        'turn start: tier=${tier.name}, workers=${workers.map((w) => w.id).join('>')}, '
        'leader=${leader == null ? 'off' : 'on'}, debug=${debugger == null ? 'off' : 'on'}, '
        'compare=${comparer == null ? 'off' : 'on'}, testFirst=${settings.testFirst}, '
        'request="${_clip(lastUser.text, 120)}"',
      );
      final notes = await ref.read(notesStoreProvider).read(repo.fullName);
      // Small request limits (e.g. Groq's 8000 tokens) need a lean prompt.
      final firstId = workers.first.id;
      final firstLimit =
          router.learnedRequestLimit(firstId) ??
          knownRequestLimit(settings.modelById(firstId));
      final small = firstLimit != null && firstLimit < 16000;
      final indexStore = ref.read(repoIndexStoreProvider);
      // External MCP tools (Settings > MCP). A dead server never stops a task.
      final mcpServers = ref.read(mcpServersProvider);
      final secure = ref.read(secureStoreProvider);
      final mcp = mcpServers.any((m) => m.enabled)
          ? await McpHub.connect(mcpServers, secure.mcpKey)
          : McpHub(const []);
      for (final e in mcp.errors.entries) {
        _session.log('mcp "${e.key}" unavailable: ${e.value}');
      }
      final executor = ToolExecutor(
        github: gh,
        repo: repo,
        state: _session,
        notes: ref.read(notesStoreProvider),
        maxFileChars: small ? 6000 : 15000,
        versionExists: VersionChecker().exists,
        vulnScan: OsvService().scan,
        lookupDocs: PackageDocsService().lookup,
        loadSourceIndex: (sha) => indexStore.read(repo.fullName, sha),
        saveSourceIndex: (sha, files) =>
            indexStore.write(repo.fullName, sha, files),
        askUser: _askUser,
        mcpCall: (c) => mcp.call(c, _askUser),
        explore: (q, paths) =>
            _explore(gh, workers, router, tier, small, q, paths),
        sandbox: ActionsWorkflowRunner(gh, repo),
      );
      final langName = settings.languageCode == 'ar'
          ? 'Arabic (Egyptian dialect is fine)'
          : 'English';
      final loop = AgentLoop(
        providers: workers,
        executor: executor,
        // Small-limit models (e.g. 8K tokens) cannot afford extra tool schemas.
        tools: small ? workerTools : [...workerTools, ...mcp.specs],
        requestTokenLimit: (id) =>
            router.learnedRequestLimit(id) ??
            knownRequestLimit(settings.modelById(id)),
        onLimitLearned: (id, tokens) =>
            unawaited(router.learnRequestLimit(id, tokens)),
      );
      final orchestrator = TurnOrchestrator(
        worker: loop,
        leader: leader,
        maxReviewRounds: settings.maxReviewRounds,
        debugger: debugger,
        comparer: comparer,
        onLesson: _lesson,
        maxDebugRounds: settings.maxDebugRounds,
        skeptic: (debugger ?? leader) == null || small
            ? null
            : (req, summary, diff) => _skeptic(gh, (debugger ?? leader)!, langName, req, summary, diff),
        languageName: langName,
        repoName: repo.fullName,
        tree: _tree!,
        notes: notes,
        repoMap: small ? '' : _mapFor(tier),
        projectContext: small || tier == TaskTier.light
            ? ''
            : (_projectContext ?? ''),
        commitsThisTurn: () => _session.commitsThisTurn,
        fetchDiff: () => gh.diffAgainstDefault(repo, _session.workingBranch!),
        allowLargeChange: () => _session.allowLargeChange,
        usageCheck: (removed) => findRemovedUsages(gh, repo, removed),
        preload: small || tier == TaskTier.light
            ? null
            : (plan) => preloadPlanFiles(gh, repo, _session, plan, _tree ?? ''),
        ciFacts: () async => [
          if (_session.verification.isNotEmpty)
            'Build: ${_session.verification}'
          else
            'Build: no CI result is available for this branch (NOT verified).',
          if (_session.platformScope != PlatformScope.any)
            'Task scope: ${platformLabel(_session.platformScope)} only. CI and files of other platforms are out of scope and must not be touched or judged.',
          if (_session.baselineBroken != null)
            '${repo.defaultBranch} CI was already failing: ${_session.baselineBroken}',
          if (_session.failedEdits.isNotEmpty)
            'Failed edits: ${_session.failedEdits.keys.join(', ')}',
        ],
      );
      final outcome = await orchestrator.run(
        history: _history,
        systemPrompt: (plan) {
          _session.plan = plan;
          _session.allowDependencyChange = intentAllowsDependencyChange(
            lastUser.text,
          );
          _session.requireTest =
              isBugFixRequest(lastUser.text) && treeHasTests(_tree ?? '');
          _session.testGateShown = false;
          _session.requireRootCause = isBugFixRequest(lastUser.text);
          _session.rootCauseGateShown = false;
          _session.allowTestRemoval = intentAllowsTestRemoval(lastUser.text);
          _session.allowLargeChange =
              intentAllowsLargeChange(lastUser.text) ||
              RegExp(r'SIZE:\s*big', caseSensitive: false).hasMatch(plan);
          return ContextBuilder.systemPrompt(
            repo: repo,
            tree: small ? _leanTree(_tree!) : _tree!,
            notes: small && notes.length > 1200
                ? notes.substring(notes.length - 1200)
                : notes,
            languageName: langName,
            workingBranch: _session.workingBranch,
            leaderPlan: small && plan.length > 1200
                ? plan.substring(0, 1200)
                : plan,
            repoMap: small ? '' : _mapFor(tier),
            projectContext: small || tier == TaskTier.light
                ? ''
                : (_projectContext ?? ''),
            bugFixTest: _session.requireTest,
            testFirst: settings.testFirst || tier != TaskTier.light,
            platformScope: _session.platformScope,
            taskPlan: [
              _session.taskPlan.render(),
              if (!_session.taskTree.isEmpty) 'TASK TREE (plan_tree):\n${_session.taskTree.render()}',
            ].where((e) => e.isNotEmpty).join('\n\n'),
            facts: [
              if (_session.writeLocked)
                'READ-ONLY TURN: answer the user\'s question using read tools only. '
                    'Do NOT continue any earlier unfinished task and do not change files, '
                    'branches or PRs. If the user wants changes, say so in one sentence.',
              if (_session.misplacedWorkflows.isNotEmpty)
                'Workflow file(s) outside .github/workflows/ (GitHub never runs them): ${_session.misplacedWorkflows.join(', ')}',
              if (_session.baselineBroken != null)
                '${repo.defaultBranch} CI is already failing: ${_session.baselineBroken}',
              ..._learnedRules,
            ],
          );
        },
        approve: _requestApproval,
        onEvent: (e) => _onEvent(e, router, tier),
        isCancelled: () => _cancelled || _session.writeAttempted,
        overBudget: () {
          final b = ref.read(settingsProvider).tokenBudget;
          return b > 0 &&
              ref.read(usageStoreProvider).forChat(repo.fullName) >= b;
        },
      );
      usedWorkerId = loop.lastProviderId;
      if (_session.writeAttempted && !_cancelled) {
        // Nothing was written. Drop the partial turn, then ask the user.
        _history.removeRange(turnStart, _history.length);
        state = state.copyWith(messages: List.of(_history));
        final sl = S(ref.read(settingsProvider).languageCode);
        final yes = sl.writeModeYes;
        final answer = await _askUser(sl.writeModeQuestion, [yes, sl.writeModeNo]);
        _session.writeAttempted = false;
        _session.writeLocked = false;
        if (answer == yes) {
          _restartStrong = true;
        } else {
          _note(sl.writeModeDeclined);
        }
        return;
      }
      ok = true;
      String? bigDiffReason;
      if (_session.commitsThisTurn > 0) {
        _mergeBlock =
            outcome.leaderApproved == false || outcome.debugApproved == false
            ? 'leader/debug review not approved'
            : null;
      }
      if (_session.commitsThisTurn > 0 && !_cancelled) {
        bigDiffReason = await _postReport(gh, outcome);
      }
      if (settings.autoMerge &&
          !_cancelled &&
          _session.openPrNumber != null &&
          _session.commitsThisTurn > 0) {
        await _autoMerge(gh, outcome);
      }
      if (settings.claudeAutoReview &&
          !_cancelled &&
          _session.openPrNumber != null &&
          _session.commitsThisTurn > 0) {
        final why = _session.riskyThisTurn
            ? 'the safety guard flagged a sensitive edit (unread files, large rewrite, workflows or deletes)'
            : (!outcome.allApproved && leader != null)
            ? 'the leader or debug reviewer did not approve'
            : bigDiffReason;
        if (why != null) await askClaude(why);
      }
      unawaited(_notifyIfBackground());
    } on QuotaException catch (e) {
      state = state.copyWith(error: ChatError(ChatErrorKind.quota, e.message));
    } on LlmAuthException catch (e) {
      state = state.copyWith(error: ChatError(ChatErrorKind.auth, e.message));
    } on LlmException catch (e) {
      final gone =
          e.statusCode == 404 ||
          (e.statusCode == 400 && e.message.toLowerCase().contains('model'));
      state = state.copyWith(
        error: ChatError(
          gone ? ChatErrorKind.model : ChatErrorKind.other,
          e.message,
        ),
      );
    } on AppException catch (e) {
      state = state.copyWith(error: ChatError(ChatErrorKind.other, e.message));
    } catch (e) {
      state = state.copyWith(
        error: ChatError(ChatErrorKind.other, 'Unexpected error: $e'),
      );
    } finally {
      _session.writeLocked = false;
      if (ok && usedWorkerId != null) {
        unawaited(router.recordResult(usedWorkerId, tier, success: true));
      }
      unawaited(keepAlive.stop());
      state = state.copyWith(
        running: false,
        streaming: '',
        currentTool: null,
        pending: null,
        messages: List.of(_history),
        branch: _session.workingBranch,
        prNumber: _session.openPrNumber,
        planItems: List.of(_session.taskPlan.items),
      );
      await _saveProgress();
    }
  }

  static String _leanTree(String tree) {
    final lines = tree.split('\n');
    return lines.length <= 60
        ? tree
        : '${lines.take(60).join('\n')}\n... (${lines.length - 60} more entries; use list_files)';
  }

  /// One-line lesson into the repo memory (read by the leader and worker).
  void _lesson(String text) {
    final one = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (one.isEmpty) return;
    unawaited(
      ref
          .read(notesStoreProvider)
          .append(
            repo.fullName,
            one.length > 220 ? '${one.substring(0, 220)}…' : one,
          ),
    );
  }

  static String _clip(String s, int max) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > max ? '${t.substring(0, max)}…' : t;
  }

  /// Self-doubt step: another model writes tests that try to break the change
  /// and the sandbox runs them. Skipped (null) when the sandbox cannot run.
  Future<SkepticReport?> _skeptic(
    GitHubService gh,
    Leader model,
    String langName,
    String request,
    String summary,
    String diff,
  ) async {
    final branch = _session.workingBranch;
    if (branch == null) return null;
    final root = await gh.listDirectory(repo, '', ref: branch);
    final kind = SandboxWorkflow.kindFor(root.map((e) => e.name));
    final (framework, dir) = switch (kind) {
      'flutter' => ('Dart flutter_test (import package:flutter_test/flutter_test.dart)', 'test'),
      'python' => ('Python pytest', 'tests'),
      'node' => ('Jest', 'tests'),
      _ => ('', ''),
    };
    if (framework.isEmpty) return null;
    final wf = await gh.readFileOrNull(repo, SandboxWorkflow.path, ref: branch, maxChars: 50);
    if (wf == null) {
      _session.log('skeptic skipped: sandbox workflow not on the branch');
      return null;
    }
    return Skeptic(model, ActionsWorkflowRunner(gh, repo)).challenge(
      languageName: langName,
      request: request,
      workerSummary: summary,
      diff: diff,
      branch: branch,
      testFramework: framework,
      testDir: dir,
    );
  }

  /// Runs [task] inside GitHub Actions (real checkout, real build), then
  /// opens a PR for the pushed branch. The model key goes to an Actions
  /// secret, encrypted; it is never committed or logged.
  Future<void> runInCloud(String task) async {
    if (state.running || task.trim().isEmpty) return;
    final settings = ref.read(settingsProvider);
    final s = S(settings.languageCode);
    final store = ref.read(secureStoreProvider);
    _cancelled = false;
    state = state.copyWith(running: true, error: null);
    _history.add(ChatMessage.user(task.trim()));
    state = state.copyWith(messages: List.of(_history));
    try {
      final gh = requireGitHub(ref);
      final svc = CloudAgentService(gh);
      final usable = await ProviderSelector(state.modelId)
          .usable(settings, store);
      final id = state.modelId != 'auto'
          ? state.modelId
          : settings.workerChain.firstWhere(usable.contains, orElse: () => '');
      if (id.isEmpty || !settings.models.any((m) => m.id == id)) {
        _note(s.cloudNoModel);
        return;
      }
      final model = settings.modelById(id);
      final key = await store.aiKey(model.keyRef);
      if (key == null || key.isEmpty || model.model.isEmpty) {
        _note(s.cloudNoModel);
        return;
      }
      if (!await svc.isInstalled(repo)) {
        final pr = await svc.install(repo);
        if (pr != null) {
          _session.openPrNumber = pr.number;
          state = state.copyWith(prNumber: pr.number);
          _note(s.cloudInstallOpened(pr.number));
        }
        return;
      }
      await svc.uploadKey(repo, key);
      final tree = await gh.getTree(repo);
      final cmd = CloudAgent.buildCommandFor(tree.map((e) => e.path));
      final targetBase = CloudAgent.baseUrlFor(model);
      final fallbacks = <String>{
        for (final fid in settings.workerChain)
          if (settings.models.any((m) => m.id == fid))
            for (final m in [settings.modelById(fid)])
              if (CloudAgent.baseUrlFor(m) == targetBase &&
                  m.model.isNotEmpty &&
                  m.model != model.model)
                CloudAgent.modelFor(m),
      }.join(',');
      final slug = task
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
      final branch =
          'ai/cloud-${slug.isEmpty ? 'task' : slug.substring(0, slug.length.clamp(0, 24))}-${DateTime.now().millisecondsSinceEpoch % 100000}';
      _session.log('cloud agent: $branch model=${model.id} build="$cmd"');
      _note(s.cloudStarted(model.label, cmd.isEmpty ? '-' : cmd));
      var last = '';
      final result = await svc.run(
        repo,
        task: task.trim(),
        branch: branch,
        model: CloudAgent.modelFor(model),
        baseUrl: targetBase,
        buildCmd: cmd,
        fallbackModels: fallbacks,
        isCancelled: () => _cancelled,
        onStatus: (st) {
          if (st != last) {
            last = st;
            _session.log('cloud run: $st');
          }
        },
      );
      if (!result.pushed) {
        _note(s.cloudFailed(result.conclusion ?? '-', result.runUrl));
        return;
      }
      final verification = switch (result.built) {
        true => '✅ The agent ran the build in GitHub Actions and it passed.',
        false => '⚠️ The agent could not make the build pass (see the run).',
        null => '⚠️ No build command ran: NOT verified.',
      };
      // New workflows open the PR themselves (assigned to you, so GitHub
      // notifies your phone); older ones leave it to the app.
      final selfPr = result.prNumber;
      final prNumber = selfPr ??
          (await gh.openPullRequest(
            repo,
            title: _clip(task.trim(), 70),
            body:
                '${result.summary.isEmpty ? task.trim() : result.summary}\n\n'
                '**Verification:** $verification\n\n'
                'Files: ${result.changed.join(', ')}\n\n'
                'Cloud run: ${result.runUrl}',
            head: branch,
          ))
              .number;
      final pr = (number: prNumber);
      _session.workingBranch = branch;
      _session.openPrNumber = pr.number;
      _session.verification = verification;
      _session.commitsThisTurn = 1;
      state = state.copyWith(prNumber: pr.number, branch: branch);
      _note(s.cloudDone(pr.number, result.built, result.runUrl));
    } on AppException catch (e) {
      _note(s.cloudError(e.message));
    } finally {
      state = state.copyWith(running: false);
    }
  }

  /// Prompt rules the weekly self-improvement PR keeps up to date
  /// (assets/learned_rules.json); loaded once.
  List<String> _learnedRules = const [];
  bool _learnedLoaded = false;

  Future<void> _loadLearnedRules() async {
    if (_learnedLoaded) return;
    _learnedLoaded = true;
    try {
      _learnedRules = rulesFromJson(await rootBundle.loadString('assets/learned_rules.json'))
          .map((r) => 'Lesson from past PRs: $r')
          .toList();
    } catch (_) {
      // Missing asset: no extra rules.
    }
  }

  /// Shared setup of parallel cloud runs (contest, team): the model key is
  /// uploaded as an Actions secret, the workflow must support parallel runs,
  /// and up to three distinct models of the first usable provider are picked.
  /// Returns null after telling the user what is missing.
  Future<({CloudAgentService svc, String baseUrl, List<String> models, String cmd})?>
  _swarmSetup(GitHubService gh, {required int minModels}) async {
    final settings = ref.read(settingsProvider);
    final s = S(settings.languageCode);
    final store = ref.read(secureStoreProvider);
    final svc = CloudAgentService(gh);
    final usable = await ProviderSelector(state.modelId).usable(settings, store);
    final id = state.modelId != 'auto'
        ? state.modelId
        : settings.workerChain.firstWhere(usable.contains, orElse: () => '');
    if (id.isEmpty || !settings.models.any((m) => m.id == id)) {
      _note(s.cloudNoModel);
      return null;
    }
    final first = settings.modelById(id);
    final key = await store.aiKey(first.keyRef);
    if (key == null || key.isEmpty || first.model.isEmpty) {
      _note(s.cloudNoModel);
      return null;
    }
    if (!await svc.isInstalled(repo) || !await svc.supportsParallel(repo)) {
      final pr = await svc.install(repo, upgrade: true);
      if (pr != null) {
        _session.openPrNumber = pr.number;
        state = state.copyWith(prNumber: pr.number);
        _note(s.cloudInstallOpened(pr.number));
      }
      return null;
    }
    final baseUrl = CloudAgent.baseUrlFor(first);
    final models = SolutionContest.pickModels([
      CloudAgent.modelFor(first),
      for (final fid in settings.workerChain)
        if (settings.models.any((m) => m.id == fid))
          if (CloudAgent.baseUrlFor(settings.modelById(fid)) == baseUrl)
            CloudAgent.modelFor(settings.modelById(fid)),
    ]);
    if (models.length < minModels) {
      _note(s.contestNeedsModels);
      return null;
    }
    await svc.uploadKey(repo, key);
    final tree = await gh.getTree(repo);
    return (
      svc: svc,
      baseUrl: baseUrl,
      models: models,
      cmd: CloudAgent.buildCommandFor(tree.map((e) => e.path)),
    );
  }

  /// Best-of-3: the same hard task goes to up to three different models of one
  /// provider, each in its own cloud run and branch; the one whose own build
  /// and tests pass wins and gets the PR.
  Future<void> runContest(String task) async {
    if (state.running || task.trim().isEmpty) return;
    final s = S(ref.read(settingsProvider).languageCode);
    _cancelled = false;
    state = state.copyWith(running: true, error: null);
    _history.add(ChatMessage.user(task.trim()));
    state = state.copyWith(messages: List.of(_history));
    try {
      final gh = requireGitHub(ref);
      final setup = await _swarmSetup(gh, minModels: 2);
      if (setup == null) return;
      _note(s.contestStarted(setup.models.length));
      final outcome = await SolutionContest(CloudSwarm(setup.svc), gh).run(
        repo,
        task.trim(),
        swarmSlug(task),
        setup.models,
        baseUrl: setup.baseUrl,
        buildCmd: setup.cmd,
        isCancelled: () => _cancelled,
        onStatus: (m, st) => _session.log('contest ${m.label}: $st'),
      );
      final pr = outcome.pr;
      if (pr == null) {
        _note(s.contestNoWinner);
        return;
      }
      _session.workingBranch = outcome.ranked.first.candidate.branch;
      _session.openPrNumber = pr.number;
      state = state.copyWith(prNumber: pr.number, branch: _session.workingBranch);
      _note(s.contestDone(pr.number, [
        for (final r in outcome.ranked) '${r.candidate.label}: ${r.summary}',
      ].join('\n')));
    } on AppException catch (e) {
      _note(s.cloudError(e.message));
    } finally {
      state = state.copyWith(running: false);
    }
  }

  /// Team of cloud agents: the leader splits the task by file ownership, the
  /// agents work in parallel on separate branches, the leader merges them into
  /// one PR. Falls back to a single cloud agent when the task cannot be split.
  Future<void> runTeam(String task) async {
    if (state.running || task.trim().isEmpty) return;
    final settings = ref.read(settingsProvider);
    final s = S(settings.languageCode);
    final store = ref.read(secureStoreProvider);
    _cancelled = false;
    state = state.copyWith(running: true, error: null);
    _history.add(ChatMessage.user(task.trim()));
    state = state.copyWith(messages: List.of(_history));
    try {
      final gh = requireGitHub(ref);
      final router = ref.read(routerStoreProvider);
      final leaders = await ProviderSelector(state.modelId)
          .leaders(settings, store, router, TaskTier.hard);
      final lead = Leader(leaders.isNotEmpty
          ? leaders
          : await ProviderSelector(state.modelId).workers(settings, store, router, TaskTier.hard));
      final tree = await gh.getTree(repo);
      final plan = await CloudTeam.plan(
        lead,
        settings.languageCode == 'ar' ? 'Arabic' : 'English',
        tree.where((e) => !e.isDir).take(300).map((e) => e.path).join('\n'),
        task.trim(),
      );
      if (plan == null) {
        _note(s.teamNotSplittable);
        _history.removeLast();
        state = state.copyWith(running: false, messages: List.of(_history));
        await runInCloud(task);
        return;
      }
      final setup = await _swarmSetup(gh, minModels: 1);
      if (setup == null) return;
      _note(s.teamStarted(plan.tasks.map((t) => t.title).toList()));
      final out = await CloudTeam(CloudSwarm(setup.svc), gh).run(
        repo,
        plan,
        task.trim(),
        swarmSlug(task),
        setup.models,
        baseUrl: setup.baseUrl,
        buildCmd: setup.cmd,
        isCancelled: () => _cancelled,
        onStatus: (m, st) => _session.log('team ${m.label}: $st'),
      );
      final pr = out.pr;
      if (pr == null) {
        _note(s.teamNoPr(out.failed, out.conflicted));
        return;
      }
      _session.workingBranch = out.integrationBranch;
      _session.openPrNumber = pr.number;
      state = state.copyWith(prNumber: pr.number, branch: out.integrationBranch);
      _note(s.teamDone(pr.number, out.merged.length, out.conflicted, out.failed));
    } on AppException catch (e) {
      _note(s.cloudError(e.message));
    } finally {
      state = state.copyWith(running: false);
    }
  }

  /// Installs a recurring task: a PR adding a schedule workflow that runs the
  /// cloud agent. The model key goes to an Actions secret, encrypted.
  Future<void> scheduleTask(ScheduledTask t) async {
    if (state.running || t.task.trim().isEmpty) return;
    final settings = ref.read(settingsProvider);
    final s = S(settings.languageCode);
    final store = ref.read(secureStoreProvider);
    state = state.copyWith(running: true, error: null);
    try {
      final gh = requireGitHub(ref);
      final svc = CloudAgentService(gh);
      final usable = await ProviderSelector(state.modelId)
          .usable(settings, store);
      final id = state.modelId != 'auto'
          ? state.modelId
          : settings.workerChain.firstWhere(usable.contains, orElse: () => '');
      if (id.isEmpty || !settings.models.any((m) => m.id == id)) {
        _note(s.cloudNoModel);
        return;
      }
      final model = settings.modelById(id);
      final key = await store.aiKey(model.keyRef);
      if (key == null || key.isEmpty || model.model.isEmpty) {
        _note(s.cloudNoModel);
        return;
      }
      if (!await svc.isInstalled(repo)) {
        final pr = await svc.install(repo);
        if (pr != null) {
          _session.openPrNumber = pr.number;
          state = state.copyWith(prNumber: pr.number);
          _note(s.cloudInstallOpened(pr.number));
        }
        return;
      }
      await svc.uploadKey(repo, key);
      final tree = await gh.getTree(repo);
      final pr = await svc.installSchedule(
        repo,
        t,
        model: CloudAgent.modelFor(model),
        baseUrl: CloudAgent.baseUrlFor(model),
        buildCmd: CloudAgent.buildCommandFor(tree.map((e) => e.path)),
      );
      _session.openPrNumber = pr.number;
      state = state.copyWith(prNumber: pr.number);
      _note(s.scheduleOpened(pr.number, t.describe(arabic: s.isAr)));
    } on AppException catch (e) {
      _note(s.cloudError(e.message));
    } finally {
      state = state.copyWith(running: false);
    }
  }

  /// Posts an `@claude` review request (with the run trace) on the open PR.
  /// Once per PR per chat; needs the supervisor workflow + token in that repo.
  Future<void> askClaude(String reason) async {
    final n = _session.openPrNumber ?? state.prNumber;
    if (n == null || state.claudeAsked.contains(n)) return;
    final s = S(ref.read(settingsProvider).languageCode);
    try {
      final info = await ref.read(packageInfoProvider.future);
      await requireGitHub(ref).commentOnIssue(
        repo,
        n,
        Supervisor.reviewRequest(
          repo: repo.fullName,
          pr: n,
          reason: reason,
          trace: Supervisor.renderTrace(_session.trace),
          appVersion: '${info.version}+${info.buildNumber}',
          isAppRepo: repo == kAppRepo,
        ),
      );
      state = state.copyWith(claudeAsked: {...state.claudeAsked, n});
      _session.log('asked Claude to review PR #$n: $reason');
      _note(s.claudeAsked(n));
    } on AppException catch (e) {
      _note(s.claudeAskFailed(e.message));
    }
  }

  /// Opens an issue in the app's own repo so Claude can fix RepoPilot itself.
  Future<String> sendFeedbackToApp(String feedback, int pr) async {
    final url = await requireGitHub(ref).createIssue(
      kAppRepo,
      'Supervisor feedback: ${_clip(feedback, 60)}',
      Supervisor.feedbackIssueBody(
        feedback: feedback,
        sourceRepo: repo.fullName,
        sourceIsPublicApp: repo == kAppRepo,
      ),
    );
    _note(S(ref.read(settingsProvider).languageCode).feedbackSent(url));
    return url;
  }

  void _note(String text) {
    final m = ChatMessage.note(text);
    _history.add(m);
    state = state.copyWith(messages: List.of(_history));
  }

  /// Non-null when the PR's latest CI run failed before compile/tests ran:
  /// merging would ship code nobody has built.
  /// Set when the leader / debug reviewer / app checks rejected the PR.
  String? _mergeBlock;

  /// Merges the open PR (squash) and resets the working branch so the next
  /// task starts on a fresh `ai/...` branch.
  Future<void> mergeOpenPr() async {
    final n = _session.openPrNumber ?? state.prNumber;
    if (n == null) return;
    final gh0 = requireGitHub(ref);
    final ciBlock = await ciMergeBlock(gh0, repo, _session, n);
    if (ciBlock != null) throw AppException(ciBlock);
    final blocked = _mergeBlock;
    if (blocked != null) {
      throw AppException(
        'Merge blocked: the review rejected this PR ($blocked). '
        'Ask the worker to fix it first.',
      );
    }
    await requireGitHub(ref).mergePullRequest(repo, n);
    _lesson('Merged PR #$n on ${_session.workingBranch ?? 'branch'}');
    _session.openPrNumber = null;
    _session.workingBranch = null;
    if (_session.baselineBroken == null) unawaited(_watchAfterMerge(n));
  }

  /// After a merge, watches CI of the default branch. If the merge turned it
  /// red, tells the user right away and points the PR bar at the merged PR,
  /// so the one-tap rollback is ready.
  Future<void> _watchAfterMerge(int n) async {
    try {
      final gh = requireGitHub(ref);
      final pr = await gh.getPullRequest(repo, n);
      final sha = pr.mergeCommitSha;
      if (sha == null) return;
      final result = await PostMergeWatcher(
        fetch: () => gh.ciStateScoped(repo, sha, _session.platformScope),
        delay: () => Future<void>.delayed(const Duration(seconds: 20)),
      ).run();
      if (result != PostMergeResult.broken) return;
      final s = S(ref.read(settingsProvider).languageCode);
      _lesson('CI failed on ${repo.defaultBranch} after merging PR #$n');
      state = state.copyWith(prNumber: n);
      _note(s.mergeBrokeMain(n));
      if (ref.read(settingsProvider).notificationsEnabled) {
        await ref.read(notifierProvider).show('RepoPilot', s.mergeBrokeMain(n));
      }
    } catch (_) {
      // Best effort: the user can still see CI in the PRs tab.
    }
  }

  /// One-tap rollback: opens a revert PR for the merged PR shown in the bar.
  Future<void> rollbackMerged() async {
    final n = state.prNumber;
    if (n == null) return;
    final gh = requireGitHub(ref);
    final pr = await gh.getPullRequest(repo, n);
    final revert = await gh.undoPullRequest(repo, pr);
    _lesson('Rolled back PR #$n (${pr.title})');
    if (revert != null) {
      _session.openPrNumber = revert.number;
      state = state.copyWith(prNumber: revert.number);
      _note(S(ref.read(settingsProvider).languageCode).rollbackOpened);
    }
  }

  /// Posts the app's report; returns why the PR counts as large (or null).
  Future<String?> _postReport(GitHubService gh, TurnOutcome outcome) async {
    try {
      final branch = _session.workingBranch;
      if (branch == null) return null;
      final diff = await gh.diffAgainstDefault(repo, branch);
      final report = TurnReport.build(
        arabic: ref.read(settingsProvider).languageCode == 'ar',
        prNumber: _session.openPrNumber,
        diffText: diff,
        verification: _session.verification,
        failedEdits: Map.of(_session.failedEdits),
        leaderApproved: outcome.leaderApproved,
        debugApproved: outcome.debugApproved,
        baselineBroken: _session.baselineBroken,
        committedPaths: Set.of(_session.committedPaths),
        requests: _requestsThisTurn,
      );
      _note(report);
      final level = levelOfReport(report);
      if (level != null) {
        await ref
            .read(taskStatsStoreProvider)
            .add(
              TaskRecord(
                repo: repo.fullName,
                level: level,
                requests: _requestsThisTurn,
                at: DateTime.now(),
              ),
            );
      }
      return largeDiffReason(diff);
    } catch (_) {
      return null;
    }
  }

  /// Requests the worker made in the current turn (for the report/budget).
  int _requestsThisTurn = 0;

  /// Lines of the run trace (requests, tools, tokens, stops) for the UI.
  List<String> get traceLines => List.unmodifiable(_session.trace);

  /// Warns before a task that the worker's daily quota may not cover.
  void _warnBudget(RouterStore router, AppSettings s, String? workerId) {
    if (workerId == null || !s.models.any((m) => m.id == workerId)) return;
    final limit = s.modelById(workerId).dailyLimit;
    if (limit <= 0) return;
    final left = limit - router.usedToday(workerId);
    if (left < 9) {
      _note(S(s.languageCode).budgetWarning(workerId, left));
    }
  }

  bool _baselineChecked = false;
  bool _scopeLoaded = false;
  bool _lessonsLoaded = false;

  /// Once per chat: does the default branch already fail CI? Then a failing
  /// branch is not the worker's fault and the user should fix CI first.
  Future<void> _checkBaseline(GitHubService gh) async {
    if (_baselineChecked) return;
    _baselineChecked = true;
    try {
      final runs =
          (await gh.listRuns(repo, branch: repo.defaultBranch, perPage: 10))
              .where(
                (r) =>
                    r.isCompleted &&
                    workflowMatchesScope(
                      _session.platformScope,
                      classifyWorkflow(r.name, r.path),
                    ),
              )
              .toList();
      if (runs.isEmpty || !runs.first.isFailure) return;
      final jobs = await gh.listJobs(repo, runs.first.id);
      final a = analyzeJobs(jobs);
      var where = '';
      for (final j in jobs) {
        for (final st in j.steps) {
          if (st.conclusion == 'failure' && where.isEmpty) {
            where = '${j.name} / ${st.name}';
          }
        }
      }
      _session.baselineBroken = where.isEmpty
          ? 'CI fails'
          : 'fails at "$where"';
      final s = S(ref.read(settingsProvider).languageCode);
      _note(s.baselineWarning(repo.defaultBranch, where, a));
      _session.log(
        'baseline: ${repo.defaultBranch} CI already failing: $where',
      );
    } catch (_) {
      // Best effort: CI info may be unavailable.
    }
  }

  Future<void> _autoMerge(GitHubService gh, TurnOutcome outcome) async {
    final s = S(ref.read(settingsProvider).languageCode);
    final n = _session.openPrNumber!;
    if (!outcome.allApproved) {
      _note(s.autoMergeStopped(s.whyNoApproval));
      return;
    }
    _note(s.autoMergeWaiting);
    try {
      final result = await AutoMerger(
        fetch: () async {
          final pr = await gh.getPullRequest(repo, n);
          if (pr.merged) return (true, CiState.none);
          return (
            false,
            await gh.ciStateScoped(repo, pr.headSha, _session.platformScope),
          );
        },
        merge: mergeOpenPr,
        delay: () => Future<void>.delayed(const Duration(seconds: 20)),
        isCancelled: () => _cancelled,
      ).run();
      switch (result) {
        case AutoMergeResult.merged:
          _note(s.autoMergeDone(n));
        case AutoMergeResult.ciFailed:
          _note(s.autoMergeStopped(s.whyCiFailed));
          if (ref.read(settingsProvider).claudeAutoReview) {
            await askClaude('CI failed on this PR');
          }
        case AutoMergeResult.timedOut:
          _note(s.autoMergeStopped(s.whyCiTimeout));
        case AutoMergeResult.alreadyMerged:
        case AutoMergeResult.cancelled:
          break;
      }
    } on AppException {
      _note(s.autoMergeStopped(s.whyNotMergeable));
    }
  }

  /// Light tasks (questions) get a short slice of the code map so the first
  /// request stays small; edits get the whole map.
  String _mapFor(TaskTier tier) {
    final map = _repoMap ?? '';
    const lightCap = 6000;
    return tier == TaskTier.light && map.length > lightCap
        ? '${map.substring(0, lightCap)}\n... (map truncated; use search/read tools)'
        : map;
  }

  void _recordFailure(RouterStore router, String id, TaskTier tier, Object e) {
    unawaited(router.recordResult(id, tier, success: false));
    if (e is QuotaException) {
      unawaited(router.setCooldown(id, ModelRouter.cooldownFor(e)));
    }
  }

  Future<String> _loadTree(dynamic gh) async {
    try {
      final entries = (await gh.getTree(repo)) as List<TreeEntry>;
      _session.misplacedWorkflows = findMisplacedWorkflows(
        entries.where((e) => !e.isDir).map((e) => e.path),
      );
      return ContextBuilder.renderTree(entries);
    } on GitHubException {
      return '(file tree unavailable; use list_files)';
    }
  }

  /// Read-only helper with a fresh context: its tool results never enter the
  /// worker's history, only the short answer does.
  Future<String> _explore(
    GitHubService gh,
    List<LlmProvider> workers,
    RouterStore router,
    TaskTier tier,
    bool small,
    String question,
    List<String> paths,
  ) async {
    final settings = ref.read(settingsProvider);
    final sub = SessionState()..workingBranch = _session.workingBranch;
    sub.sourceCache = _session.sourceCache;
    sub.sourceCacheRef = _session.sourceCacheRef;
    final executor = ToolExecutor(
      github: gh,
      repo: repo,
      state: sub,
      notes: ref.read(notesStoreProvider),
      maxFileChars: small ? 6000 : 15000,
      readOnly: true,
    );
    final loop = AgentLoop(
      providers: workers,
      executor: executor,
      tools: exploreTools,
      maxToolCalls: 8,
      requestTokenLimit: (id) =>
          router.learnedRequestLimit(id) ??
          knownRequestLimit(settings.modelById(id)),
    );
    final history = <ChatMessage>[
      ChatMessage.user(
        paths.isEmpty
            ? question
            : '$question\nStart from: ${paths.join(', ')}',
      ),
    ];
    final system = ContextBuilder.explorerPrompt(
      repo: repo,
      tree: small ? _leanTree(_tree ?? '') : (_tree ?? ''),
      languageName: settings.languageCode == 'ar'
          ? 'Arabic (Egyptian dialect is fine)'
          : 'English',
    );
    await loop.run(
      history: history,
      systemPrompt: () => system,
      approve: (_) async => false,
      isCancelled: () => _cancelled,
      onEvent: (e) {
        // Only accounting reaches the chat; the helper's messages do not.
        if (e is AgentUsageEvent || e is AgentRequestStarted) {
          _onEvent(e, router, tier);
        }
      },
    );
    _session.sourceCache = sub.sourceCache;
    _session.sourceCacheRef = sub.sourceCacheRef;
    for (var i = history.length - 1; i >= 0; i--) {
      final m = history[i];
      if (m.role == ChatRole.assistant && m.text.trim().isNotEmpty) {
        return m.text;
      }
    }
    return '';
  }

  final Set<String> _weakApproved = {};

  /// Weak models run only after every strong one failed AND the user says yes.
  Future<bool> _askWeak(String label) async {
    if (_weakApproved.contains(label)) return true;
    final sl = S(ref.read(settingsProvider).languageCode);
    final yes = sl.weakApprovalYes;
    final answer = await _askUser(sl.weakApprovalQuestion(label), [
      yes,
      sl.weakApprovalNo,
    ]);
    final ok = answer == yes;
    if (ok) _weakApproved.add(label);
    return ok;
  }

  Future<String?> _askUser(String question, List<String> options) {
    final q = PendingQuestion(question, options);
    state = state.copyWith(asking: q);
    return q.completer.future.whenComplete(() {
      state = state.copyWith(asking: null);
    });
  }

  Future<bool> _requestApproval(ApprovalRequest r) {
    final p = PendingApproval(r);
    state = state.copyWith(pending: p);
    return p.completer.future.whenComplete(() {
      state = state.copyWith(pending: null);
    });
  }

  /// Saves the chat and its branch/PR after every message, so a task that is
  /// cut off (app closed, crash, no connection) can be resumed.
  Future<void> _saveProgress() async {
    final store = ref.read(chatStoreProvider);
    await store.save(repo.fullName, _history, threadId: _threadId);
    await store.saveSession(
      repo.fullName,
      _session.workingBranch,
      _session.openPrNumber,
      threadId: _threadId,
    );
    state = state.copyWith(threads: store.listThreads(repo.fullName));
  }

  void _onEvent(AgentEvent e, RouterStore router, TaskTier tier) {
    switch (e) {
      case AgentTextDelta(:final text):
        state = state.copyWith(streaming: state.streaming + text);
      case AgentStreamReset():
        state = state.copyWith(streaming: '');
      case AgentMessageAdded(:final message):
        if (message.role == ChatRole.note) {
          _session.log('note: ${_clip(message.text, 300)}');
        } else if (message.role == ChatRole.user && message.hidden) {
          _session.log(
            'NUDGE: worker announced a plan but called no tool; pushed it to act',
          );
        } else if (message.role == ChatRole.assistant &&
            message.text.isNotEmpty) {
          _session.log('assistant: ${_clip(message.text, 160)}');
        }
        state = state.copyWith(
          messages: List.of(_history),
          streaming: '',
          currentTool: null,
          pending: null,
          branch: _session.workingBranch,
          prNumber: _session.openPrNumber,
          planItems: List.of(_session.taskPlan.items),
        );
        unawaited(_saveProgress());
      case AgentToolStarted(:final call):
        state = state.copyWith(currentTool: call);
      case AgentUsageEvent(:final usage, :final providerId):
        _session.log(
          'tokens in=${usage.inputTokens} out=${usage.outputTokens} [$providerId]',
        );
        final u = ref.read(usageStoreProvider);
        u.add(repo.fullName, providerId, usage.total);
        state = state.copyWith(chatTokens: u.forChat(repo.fullName));
      case AgentRequestStarted(:final providerId):
        _requestsThisTurn++;
        _session.log('request #$_requestsThisTurn [$providerId]');
        unawaited(router.countRequest(providerId));
      case AgentProviderSwitched(
        :final from,
        :final to,
        :final reason,
        :final fromId,
        :final error,
      ):
        _session.log('model switch: $from -> $to (${_clip(reason, 120)})');
        if (error != null) _recordFailure(router, fromId, tier, error);
        state = state.copyWith(
          notice:
              '$from → $to (${S(ref.read(settingsProvider).languageCode).switchReason(reason)})',
        );
      case AgentLimitReached():
        _session.log('tool call limit reached');
        state = state.copyWith(limitReached: true);
      case AgentStopped(:final reason):
        _session.log('turn stopped: ${reason?.name ?? 'empty reply'}');
        _note(S(ref.read(settingsProvider).languageCode).stoppedBecause(reason));
      case AgentBudgetReached():
        state = state.copyWith(
          error: const ChatError(ChatErrorKind.budget, 'Token budget reached.'),
        );
    }
  }

  Future<void> _notifyIfBackground() async {
    final s = WidgetsBinding.instance.lifecycleState;
    if (s == null || s == AppLifecycleState.resumed) return;
    if (!ref.read(settingsProvider).notificationsEnabled) return;
    final last = _history.lastWhere(
      (m) => m.role == ChatRole.assistant,
      orElse: () => ChatMessage(role: ChatRole.assistant, text: ''),
    );
    final body = last.text.isEmpty ? repo.fullName : last.text;
    await ref
        .read(notifierProvider)
        .show(
          'RepoPilot',
          body.length > 120 ? '${body.substring(0, 120)}…' : body,
        );
  }
}

final chatControllerProvider =
    NotifierProvider.family<ChatController, ChatState, RepoRef>(
      ChatController.new,
    );

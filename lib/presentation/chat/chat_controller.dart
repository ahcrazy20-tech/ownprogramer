import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../data/github/github_service.dart';
import '../../app/settings.dart';
import '../../core/errors.dart';
import '../../data/storage/router_store.dart';
import '../../data/storage/secure_store.dart';
import '../../domain/agent/agent_loop.dart';
import '../../domain/agent/leader.dart';
import '../../domain/agent/orchestrator.dart';
import '../../domain/llm/llm_provider.dart';
import '../../domain/model_config.dart';
import '../../domain/platform_scope.dart';
import '../../domain/routing/router.dart';
import '../../domain/agent/approval.dart';
import '../../domain/agent/auto_merge.dart';
import '../../domain/agent/context_builder.dart';
import '../../domain/chat.dart';
import '../../domain/repomap/repo_map.dart';
import '../../domain/supervisor/supervisor.dart';
import '../../domain/entities.dart';
import '../../domain/tools/tool_defs.dart';
import '../../data/version_checker.dart';
import '../../data/github/cloud_agent_service.dart';
import '../../domain/cloud/cloud_agent.dart';
import '../../domain/report.dart';
import '../../domain/status_question.dart';
import '../../domain/tools/edit_guards.dart';
import '../../domain/tools/tool_executor.dart';

class PendingApproval {
  PendingApproval(this.request) : completer = Completer<bool>();
  final ApprovalRequest request;
  final Completer<bool> completer;
}

enum ChatErrorKind { quota, auth, budget, model, other }

class ChatError {
  const ChatError(this.kind, this.message);
  final ChatErrorKind kind;
  final String message;
}

class ChatState {
  const ChatState({
    this.messages = const [],
    this.streaming = '',
    this.running = false,
    this.currentTool,
    this.pending,
    this.error,
    this.modelId = 'gemini',
    this.chatTokens = 0,
    this.limitReached = false,
    this.notice,
    this.branch,
    this.prNumber,
    this.queue = const [],
    this.claudeAsked = const {},
  });
  final List<ChatMessage> messages;
  final String streaming;
  final bool running;
  final ToolCall? currentTool;
  final PendingApproval? pending;
  final ChatError? error;
  final String modelId;
  final int chatTokens;
  final bool limitReached;

  /// Non-error info line, e.g. "switched to fallback model".
  final String? notice;
  final String? branch;

  /// The PR opened in this chat (shown in the merge bar).
  final int? prNumber;

  /// Tasks waiting to run after the current one.
  final List<String> queue;

  /// PR numbers already sent to Claude for review in this chat.
  final Set<int> claudeAsked;

  ChatState copyWith({
    List<ChatMessage>? messages,
    String? streaming,
    bool? running,
    Object? currentTool = _keep,
    Object? pending = _keep,
    Object? error = _keep,
    String? modelId,
    int? chatTokens,
    bool? limitReached,
    Object? notice = _keep,
    String? branch,
    int? prNumber,
    List<String>? queue,
    Set<int>? claudeAsked,
  }) => ChatState(
    messages: messages ?? this.messages,
    streaming: streaming ?? this.streaming,
    running: running ?? this.running,
    currentTool: identical(currentTool, _keep)
        ? this.currentTool
        : currentTool as ToolCall?,
    pending: identical(pending, _keep)
        ? this.pending
        : pending as PendingApproval?,
    error: identical(error, _keep) ? this.error : error as ChatError?,
    modelId: modelId ?? this.modelId,
    chatTokens: chatTokens ?? this.chatTokens,
    limitReached: limitReached ?? this.limitReached,
    notice: identical(notice, _keep) ? this.notice : notice as String?,
    branch: branch ?? this.branch,
    prNumber: prNumber ?? this.prNumber,
    queue: queue ?? this.queue,
    claudeAsked: claudeAsked ?? this.claudeAsked,
  );
}

const Object _keep = Object();

/// Claude's "RepoPilot feedback" section from a review comment on the PR, if any.
final claudeFeedbackProvider =
    FutureProvider.autoDispose.family<String?, (RepoRef, int)>((ref, a) async {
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
  String? _tree;
  String? _repoMap;
  bool _cancelled = false;

  @override
  ChatState build() {
    final saved = ref.read(chatStoreProvider).load(repo.fullName);
    _history
      ..clear()
      ..addAll(_sanitize(saved));
    _session.seedFromHistory(_history);
    return ChatState(
      messages: List.of(_history),
      modelId: ref.read(settingsProvider).smartRouting
          ? 'auto'
          : ref.read(settingsProvider).defaultModelId,
      chatTokens: ref.read(usageStoreProvider).forChat(repo.fullName),
    );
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
    _session.failedRunObservations = 0;
    _session.readThisTurn.clear();
    await ref.read(chatStoreProvider).clear(repo.fullName);
    await ref.read(usageStoreProvider).resetChat(repo.fullName);
    state = ChatState(modelId: state.modelId);
  }

  void stop() {
    _cancelled = true;
    state = state.copyWith(queue: const []);
    final p = state.pending;
    if (p != null && !p.completer.isCompleted) p.completer.complete(false);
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
      _history.add(ChatMessage.note('${t.isEmpty ? '' : '❓ $t\n\n'}${statusText()}'));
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
        : ids.where((i) => settings.models.any((m) => m.id == i)).map(label).join(' > ');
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
      final ci = await gh.ciStateScoped(repo, pr.headSha, _session.platformScope);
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
    _session.turn++;
    _requestsThisTurn = 0;
    _session.commitsThisTurn = 0;
    _session.ciHintGiven = false;
    _session.riskyThisTurn = false;
    state = state.copyWith(
      messages: List.of(_history),
      limitReached: false,
      error: null,
      notice: null,
    );
    await _runTurn();
  }

  /// Re-runs the last turn after an error (e.g. after switching model).
  Future<void> retry() async {
    if (state.running) return;
    state = state.copyWith(error: null, notice: null, limitReached: false);
    await _runTurn();
  }

  Future<void> _runTurn() async {
    _cancelled = false;
    state = state.copyWith(running: true, streaming: '', error: null);
    final settings = ref.read(settingsProvider);
    final store = ref.read(secureStoreProvider);
    final router = ref.read(routerStoreProvider);
    final keepAlive = ref.read(keepAliveProvider);
    unawaited(keepAlive.start('RepoPilot', repo.fullName));
    final lastUser = _history.lastWhere(
      (m) => m.role == ChatRole.user && !m.hidden,
      orElse: () => ChatMessage.user(''),
    );
    final tier = TaskClassifier.classify(lastUser.text);
    String? usedWorkerId;
    var ok = false;
    try {
      final gh = requireGitHub(ref);
      final workers = await _workerProviders(settings, store, router, tier);
      Leader? leader;
      if (settings.leaderMode && TaskClassifier.useLeader(tier)) {
        final leaders = await _leaderProviders(settings, store, router, tier);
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
          final p = await buildLlmProvider(settings.modelById(dbgId), store);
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
            [await buildLlmProvider(settings.modelById(cmpId), store)],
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
      _repoMap ??= await _loadRepoMap(gh);
      _session.testFirst = settings.testFirst;
      final notesStore = ref.read(notesStoreProvider);
      if (!_scopeLoaded) {
        _scopeLoaded = true;
        try {
          final saved = scopeFromNotes(await notesStore.read(repo.fullName));
          if (saved != PlatformScope.any) _session.platformScope = saved;
        } catch (_) {}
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
      final firstLimit = router.learnedRequestLimit(firstId) ??
          knownRequestLimit(settings.modelById(firstId));
      final small = firstLimit != null && firstLimit < 16000;
      final executor = ToolExecutor(
        github: gh,
        repo: repo,
        state: _session,
        notes: ref.read(notesStoreProvider),
        maxFileChars: small ? 6000 : 15000,
        versionExists: VersionChecker().exists,
      );
      final langName = settings.languageCode == 'ar'
          ? 'Arabic (Egyptian dialect is fine)'
          : 'English';
      final loop = AgentLoop(
        providers: workers,
        executor: executor,
        tools: workerTools,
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
        languageName: langName,
        repoName: repo.fullName,
        tree: _tree!,
        notes: notes,
        commitsThisTurn: () => _session.commitsThisTurn,
        fetchDiff: () => gh.diffAgainstDefault(repo, _session.workingBranch!),
        allowLargeChange: () => _session.allowLargeChange,
        usageCheck: (removed) => _removedUsages(gh, removed),
        preload: small || tier == TaskTier.light
            ? null
            : (plan) => _preloadPlanFiles(gh, plan),
        ciFacts: () async => [
          if (_session.verification.isNotEmpty) 'Build: ${_session.verification}'
          else 'Build: no CI result is available for this branch (NOT verified).',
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
            leaderPlan: small && plan.length > 1200 ? plan.substring(0, 1200) : plan,
            repoMap: small ? '' : (_repoMap ?? ''),
            testFirst: settings.testFirst,
            platformScope: _session.platformScope,
            facts: [
              if (_session.misplacedWorkflows.isNotEmpty)
                'Workflow file(s) outside .github/workflows/ (GitHub never runs them): ${_session.misplacedWorkflows.join(', ')}',
              if (_session.baselineBroken != null)
                '${repo.defaultBranch} CI is already failing: ${_session.baselineBroken}',
            ],
          );
        },
        approve: _requestApproval,
        onEvent: (e) => _onEvent(e, router, tier),
        isCancelled: () => _cancelled,
        overBudget: () {
          final b = ref.read(settingsProvider).tokenBudget;
          return b > 0 &&
              ref.read(usageStoreProvider).forChat(repo.fullName) >= b;
        },
      );
      usedWorkerId = loop.lastProviderId;
      ok = true;
      if (_session.commitsThisTurn > 0) {
        _mergeBlock = outcome.leaderApproved == false || outcome.debugApproved == false
            ? 'leader/debug review not approved'
            : null;
      }
      if (_session.commitsThisTurn > 0 && !_cancelled) {
        await _postReport(gh, outcome);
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
                : null;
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
      );
      await ref.read(chatStoreProvider).save(repo.fullName, _history);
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

  /// Code map, cached per default-branch commit. Built from up to 60 files.
  Future<String> _loadRepoMap(GitHubService gh) async {
    try {
      final store = ref.read(repoMapStoreProvider);
      final sha = await gh.branchSha(repo, repo.defaultBranch);
      final cached = store.read(repo.fullName, sha);
      if (cached != null) return cached;
      final tree = await gh.getTree(repo);
      final files = tree.where(RepoMap.isSource).take(60).toList();
      final texts = <String, String>{};
      for (var i = 0; i < files.length; i += 8) {
        final batch = files.skip(i).take(8);
        final got = await Future.wait(
          batch.map((f) async {
            try {
              return MapEntry(
                f.path,
                (await gh.readFile(repo, f.path, maxChars: 40000)).text,
              );
            } on AppException {
              return null;
            }
          }),
        );
        for (final e in got) {
          if (e != null) texts[e.key] = e.value;
        }
      }
      final map = RepoMap.render(texts);
      await store.write(repo.fullName, sha, map);
      return map;
    } on AppException {
      return '';
    }
  }

  static String _clip(String s, int max) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > max ? '${t.substring(0, max)}…' : t;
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
      final usable = await _usable(settings, store);
      final id = state.modelId != 'auto'
          ? state.modelId
          : settings.workerChain.firstWhere(
              usable.contains,
              orElse: () => '',
            );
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
        baseUrl: CloudAgent.baseUrlFor(model),
        buildCmd: cmd,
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
      final pr = await gh.openPullRequest(
        repo,
        title: _clip(task.trim(), 70),
        body: '${result.summary.isEmpty ? task.trim() : result.summary}\n\n'
            '**Verification:** $verification\n\n'
            'Files: ${result.changed.join(', ')}\n\n'
            'Cloud run: ${result.runUrl}',
        head: branch,
      );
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
  Future<String?> _ciNeverBuilt(GitHubService gh, int n) async {
    try {
      final pr = await gh.getPullRequest(repo, n);
      final runs = await gh.listRuns(repo, branch: pr.headRef, perPage: 5);
      final done = runs.where((r) => r.isCompleted).toList();
      if (done.isEmpty) return null;
      final latest = done.first;
      if (!latest.isFailure) return null;
      final jobs = await gh.listJobs(repo, latest.id);
      if (jobsNeverBuilt(jobs)) {
        return 'Merge blocked: CI failed before the code was built or tested '
            '("${latest.name}" stopped early), so nobody has verified this change. '
            'Fix the CI setup first, or ask the worker to fix it.';
      }
      if (_session.baselineBroken == null) {
        return 'Merge blocked: CI is failing on this PR. Ask the worker to fix '
            'the build first (the app does not merge red builds).';
      }
    } catch (_) {}
    return null;
  }

  /// Set when the leader / debug reviewer / app checks rejected the PR.
  String? _mergeBlock;

  /// Merges the open PR (squash) and resets the working branch so the next
  /// task starts on a fresh `ai/...` branch.
  Future<void> mergeOpenPr() async {
    final n = _session.openPrNumber ?? state.prNumber;
    if (n == null) return;
    final gh0 = requireGitHub(ref);
    final ciBlock = await _ciNeverBuilt(gh0, n);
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

  Future<void> _postReport(GitHubService gh, TurnOutcome outcome) async {
    try {
      final branch = _session.workingBranch;
      if (branch == null) return;
      final diff = await gh.diffAgainstDefault(repo, branch);
      _note(
        TurnReport.build(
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
        ),
      );
    } catch (_) {}
  }

  /// Requests the worker made in the current turn (for the report/budget).
  int _requestsThisTurn = 0;

  /// Reads the files the plan names and hands them to the worker up front,
  /// saving the read_file round trips (each is a request on a free quota).
  Future<String> _preloadPlanFiles(GitHubService gh, String plan) async {
    final paths = planFiles(plan, _tree ?? '');
    if (paths.isEmpty) return '';
    final b = StringBuffer(
      '\n\nFILES PRE-READ BY THE APP (do not read_file them again; copy old_text '
      'verbatim from here):\n',
    );
    var any = false;
    for (final p in paths) {
      try {
        final ref = _session.workingBranch;
        final f = await gh.readFileOrNull(
          repo,
          p,
          ref: ref,
          maxChars: 6000,
        );
        if (f == null) continue;
        _session.markSeen(p);
        any = true;
        b.writeln('### $p${f.truncated ? ' (TRUNCATED: use read_file with start_line for the rest)' : ''}');
        b.writeln('```');
        b.writeln(f.text);
        b.writeln('```');
      } catch (_) {
        // Pre-reading is best effort.
      }
    }
    _session.log('preloaded ${paths.length} plan file(s)');
    return any ? b.toString() : '';
  }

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

  /// Once per chat: does the default branch already fail CI? Then a failing
  /// branch is not the worker's fault and the user should fix CI first.
  Future<void> _checkBaseline(GitHubService gh) async {
    if (_baselineChecked) return;
    _baselineChecked = true;
    try {
      final runs = (await gh.listRuns(repo, branch: repo.defaultBranch, perPage: 10))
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
      _session.baselineBroken = where.isEmpty ? 'CI fails' : 'fails at "$where"';
      final s = S(ref.read(settingsProvider).languageCode);
      _note(s.baselineWarning(repo.defaultBranch, where, a));
      _session.log('baseline: ${repo.defaultBranch} CI already failing: $where');
    } catch (_) {
      // Best effort: CI info may be unavailable.
    }
  }

  /// Searches the default branch for users of declarations removed by the
  /// branch (the worker may have deleted something other files still call).
  Future<List<String>> _removedUsages(
    GitHubService gh,
    Map<String, List<String>> removed,
  ) async {
    final out = <String>[];
    var n = 0;
    for (final e in removed.entries) {
      for (final name in e.value) {
        if (n++ >= 8) return out;
        final hits = await gh.searchCode(repo, name);
        final users = {
          for (final h in hits)
            if (h['path'] != e.key &&
                (h['snippet'] == null ||
                    h['snippet']!.isEmpty ||
                    mentionsWord(h['snippet']!, name)))
              h['path']!,
        };
        if (users.isNotEmpty) {
          out.add(
            '"$name" was removed from ${e.key} but is still used in: '
            '${users.take(5).join(', ')}. Restore it or update the users.',
          );
        }
      }
    }
    return out;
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
          return (false, await gh.ciStateScoped(repo, pr.headSha, _session.platformScope));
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

  /// Config ids that can actually be used (key saved, model chosen).
  Future<Set<String>> _usable(AppSettings s, SecureStore store) async {
    final out = <String>{};
    for (final m in s.models) {
      final key = await store.aiKey(m.keyRef);
      if (key == null || key.isEmpty) continue;
      if (m.model.isEmpty) continue;
      if (m.kind == ProviderKind.openai && m.baseUrl.isEmpty) continue;
      out.add(m.id);
    }
    return out;
  }

  Map<String, int> _limits(AppSettings s) => {
    for (final m in s.models) m.id: m.dailyLimit,
  };

  Future<List<LlmProvider>> _workerProviders(
    AppSettings s,
    SecureStore store,
    RouterStore router,
    TaskTier tier,
  ) async {
    if (state.modelId == 'auto') {
      var ids = ModelRouter.order(
        chain: s.workerChain,
        available: await _usable(s, store),
        tier: tier,
        state: router,
        dailyLimits: _limits(s),
      );
      // Tiny per-request limits (e.g. Groq 8K) cannot hold an agent prompt:
      // keep them only for light tasks, or when nothing else is available.
      if (tier != TaskTier.light) {
        final roomy = ids.where((id) {
          final lim = knownRequestLimit(s.modelById(id));
          return lim == null || lim >= 12000;
        }).toList();
        if (roomy.isNotEmpty) ids = roomy;
      }
      if (ids.isEmpty) {
        throw LlmAuthException(
          'No worker model is ready. Add a key and pick a model in Settings.',
        );
      }
      return [
        for (final id in ids) await buildLlmProvider(s.modelById(id), store),
      ];
    }
    final primary = await buildLlmProvider(s.modelById(state.modelId), store);
    final providers = [primary];
    final fbId = s.fallbackModelId;
    if (fbId != null && fbId != state.modelId) {
      try {
        providers.add(await buildLlmProvider(s.modelById(fbId), store));
      } on AppException {
        // Fallback not configured; ignore.
      }
    }
    return providers;
  }

  Future<List<LlmProvider>> _leaderProviders(
    AppSettings s,
    SecureStore store,
    RouterStore router,
    TaskTier tier,
  ) async {
    final ids = ModelRouter.order(
      chain: s.leaderChain,
      available: await _usable(s, store),
      tier: tier,
      state: router,
      dailyLimits: _limits(s),
    );
    return [
      for (final id in ids) await buildLlmProvider(s.modelById(id), store),
    ];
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

  Future<bool> _requestApproval(ApprovalRequest r) {
    final p = PendingApproval(r);
    state = state.copyWith(pending: p);
    return p.completer.future.whenComplete(() {
      state = state.copyWith(pending: null);
    });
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
          _session.log('NUDGE: worker announced a plan but called no tool; pushed it to act');
        } else if (message.role == ChatRole.assistant && message.text.isNotEmpty) {
          _session.log('assistant: ${_clip(message.text, 160)}');
        }
        state = state.copyWith(
          messages: List.of(_history),
          streaming: '',
          currentTool: null,
          branch: _session.workingBranch,
          prNumber: _session.openPrNumber,
        );
      case AgentToolStarted(:final call):
        state = state.copyWith(currentTool: call);
      case AgentUsageEvent(:final usage, :final providerId):
        final u = ref.read(usageStoreProvider);
        u.add(repo.fullName, providerId, usage.total);
        state = state.copyWith(chatTokens: u.forChat(repo.fullName));
      case AgentRequestStarted(:final providerId):
        _requestsThisTurn++;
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
        state = state.copyWith(notice: '$from → $to');
      case AgentLimitReached():
        _session.log('tool call limit reached');
        state = state.copyWith(limitReached: true);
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

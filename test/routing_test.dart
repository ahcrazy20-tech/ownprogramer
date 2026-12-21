import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/core/errors.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/data/storage/router_store.dart';
import 'package:repopilot/domain/agent/agent_loop.dart';
import 'package:repopilot/domain/agent/leader.dart';
import 'package:repopilot/domain/agent/orchestrator.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/model_config.dart';
import 'package:repopilot/domain/routing/router.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

const repo = RepoRef('me', 'app', 'main');

class _Notes implements NotesStore {
  @override
  Future<void> append(String r, String n) async {}
  @override
  Future<String> read(String r) async => '';
}

class _Snap implements RouterSnapshot {
  _Snap({this.records = const {}, this.cool = const {}, this.used = const {}});
  final Map<String, (int, int)> records;
  final Map<String, DateTime> cool;
  final Map<String, int> used;
  @override
  (int, int) record(String id, TaskTier t) => records[id] ?? (0, 0);
  @override
  DateTime? cooldownUntil(String id) => cool[id];
  @override
  int usedToday(String id) => used[id] ?? 0;
}

AgentLoop workerLoop(FakeLlm llm) => AgentLoop(
  providers: [llm],
  executor: ToolExecutor(
    github: GitHubService(dioWith(FakeAdapter((o) => jsonBody({})))),
    repo: repo,
    state: SessionState(),
    notes: _Notes(),
  ),
  tools: workerTools,
  retryDelay: Duration.zero,
);

String verdictJson(String v, {String issue = ''}) =>
    '{"verdict":"$v","summary":"s","issues":[${issue.isEmpty ? '' : '{"file":"a.dart","problem":"$issue","fix":"f"}'}]}';

void main() {
  group('classifier', () {
    test('questions are light, edits standard, big edits hard', () {
      expect(TaskClassifier.classify('اشرحلي هيكل المشروع'), TaskTier.light);
      expect(
        TaskClassifier.classify('what does main.dart do?'),
        TaskTier.light,
      );
      expect(
        TaskClassifier.classify('fix the login button color'),
        TaskTier.standard,
      );
      expect(TaskClassifier.classify('ضيف شاشة إعدادات'), TaskTier.standard);
      expect(
        TaskClassifier.classify('refactor the whole app to use riverpod'),
        TaskTier.hard,
      );
      expect(TaskClassifier.useLeader(TaskTier.light), isFalse);
      expect(TaskClassifier.useLeader(TaskTier.hard), isTrue);
    });
  });

  group('router order', () {
    final chain = ['a', 'b', 'c'];
    test('keeps the user order by default and drops unavailable models', () {
      final o = ModelRouter.order(
        chain: chain,
        available: {'a', 'c'},
        tier: TaskTier.standard,
        state: _Snap(),
      );
      expect(o, ['a', 'c']);
    });

    test('skips models in cooldown or over their daily limit', () {
      final now = DateTime(2026, 12, 13, 12);
      final o = ModelRouter.order(
        chain: chain,
        available: {'a', 'b', 'c'},
        tier: TaskTier.standard,
        state: _Snap(
          cool: {'a': now.add(const Duration(minutes: 5))},
          used: {'b': 50},
        ),
        dailyLimits: {'b': 50},
        now: now,
      );
      expect(o, ['c']);
    });

    test('cooldown expires', () {
      final now = DateTime(2026, 12, 13, 12);
      final o = ModelRouter.order(
        chain: chain,
        available: {'a', 'b'},
        tier: TaskTier.standard,
        state: _Snap(cool: {'a': now.subtract(const Duration(minutes: 1))}),
        now: now,
      );
      expect(o.first, 'a');
    });

    test(
      'learns: a model that keeps succeeding outranks a failing earlier one',
      () {
        final o = ModelRouter.order(
          chain: chain,
          available: {'a', 'b', 'c'},
          tier: TaskTier.hard,
          state: _Snap(records: {'a': (0, 5), 'b': (6, 0)}),
        );
        expect(o.first, 'b');
        expect(o.last, 'a');
      },
    );

    test('everything blocked still returns the usable models', () {
      final now = DateTime(2026, 12, 13, 12);
      final until = now.add(const Duration(hours: 1));
      final o = ModelRouter.order(
        chain: chain,
        available: {'a', 'b'},
        tier: TaskTier.standard,
        state: _Snap(cool: {'a': until, 'b': until}),
        now: now,
      );
      expect(o, ['a', 'b']);
    });

    test('cooldown length: retry-after, daily limits, default', () {
      expect(
        ModelRouter.cooldownFor(
          QuotaException('x', retryAfter: const Duration(seconds: 30)),
        ),
        const Duration(seconds: 30),
      );
      expect(
        ModelRouter.cooldownFor(
          QuotaException('x'),
          now: DateTime.utc(2026, 1, 1, 22),
        ),
        const Duration(minutes: 15),
      );
      expect(
        ModelRouter.cooldownFor(
          QuotaException('free-models-per-day limit; requests per day'),
          now: DateTime.utc(2026, 1, 1, 22),
        ),
        const Duration(hours: 2),
      );
    });
  });

  test('RouterStore persists stats, cooldowns and daily counts', () async {
    SharedPreferences.setMockInitialValues({});
    final store = RouterStore(await SharedPreferences.getInstance());
    await store.recordResult('m', TaskTier.hard, success: true);
    await store.recordResult('m', TaskTier.hard, success: true);
    await store.recordResult('m', TaskTier.hard, success: false);
    expect(store.record('m', TaskTier.hard), (2, 1));
    expect(store.record('m', TaskTier.light), (0, 0));
    await store.setCooldown('m', const Duration(minutes: 10));
    expect(store.cooldownUntil('m')!.isAfter(DateTime.now()), isTrue);
    await store.countRequest('m');
    await store.countRequest('m');
    expect(store.usedToday('m'), 2);
    await store.reset();
    expect(store.usedToday('m'), 0);
  });

  test('default leader order starts with NVIDIA Kimi and uses free models', () {
    expect(ModelConfig.defaultLeaderChain.first, 'nvidia-kimi');
    for (final m in ModelConfig.leaderPresets) {
      expect(m.model, endsWith(':free'));
      expect(m.baseUrl, contains('openrouter.ai'));
    }
    for (final id in ModelConfig.defaultLeaderChain) {
      expect(ModelConfig.defaults.any((x) => x.id == id), isTrue, reason: id);
    }
  });

  group('leader', () {
    test('verdict parsing is lenient', () {
      expect(Leader.parseVerdict(verdictJson('approve')).approved, isTrue);
      final v = Leader.parseVerdict(
        'Sure!\n${verdictJson('changes', issue: 'bug')}',
      );
      expect(v.approved, isFalse);
      expect(v.issues.single.file, 'a.dart');
      expect(v.feedbackForWorker(), contains('a.dart: bug'));
      // "changes" without any issue cannot loop: treated as approved.
      expect(Leader.parseVerdict(verdictJson('changes')).approved, isTrue);
      expect(Leader.parseVerdict('looks fine to me').approved, isTrue);
    });

    test(
      'fails over to the next leader on quota errors and reports it',
      () async {
        final failed = <String>[];
        final first = FakeLlm([quota()], id: 'l1', label: 'L1');
        final second = FakeLlm(
          [
            [const TextChunk('plan!')],
          ],
          id: 'l2',
          label: 'L2',
        );
        final leader = Leader([
          first,
          second,
        ], onFailure: (id, e) => failed.add(id));
        final r = await leader.ask('sys', 'user');
        expect(r.text, 'plan!');
        expect(r.providerId, 'l2');
        expect(failed, ['l1']);
      },
    );

    test('all leaders failing raises LeaderUnavailable', () async {
      final leader = Leader([
        FakeLlm([quota()]),
      ]);
      await expectLater(
        leader.ask('s', 'u'),
        throwsA(isA<LeaderUnavailable>()),
      );
    });
  });

  group('orchestrator', () {
    TurnOrchestrator make(
      FakeLlm worker,
      Leader? leader, {
      int commits = 1,
      int rounds = 2,
      Leader? debugger,
      int debugRounds = 1,
    }) => TurnOrchestrator(
      worker: workerLoop(worker),
      leader: leader,
      maxReviewRounds: rounds,
      debugger: debugger,
      maxDebugRounds: debugRounds,
      languageName: 'English',
      repoName: 'me/app',
      tree: 'tree',
      notes: '',
      commitsThisTurn: () => commits,
      fetchDiff: () async => 'diff',
    );

    test('outcome reports approvals so auto-merge can decide', () async {
      TurnOutcome? out;
      Future<void> go(TurnOrchestrator o) async {
        out = await o.run(
          history: [ChatMessage.user('x')],
          systemPrompt: (p) => 's',
          approve: (_) async => true,
          onEvent: (_) {},
        );
      }

      await go(
        make(
          FakeLlm([
            [const TextChunk('d')],
          ]),
          Leader([
            FakeLlm([
              [const TextChunk('p')],
              [TextChunk(verdictJson('approve'))],
            ]),
          ]),
        ),
      );
      expect(out!.allApproved, isTrue);
      await go(
        make(
          FakeLlm([
            [const TextChunk('d')],
          ]),
          null,
        ),
      );
      expect(out!.allApproved, isFalse);
      await go(
        make(
          FakeLlm([
            [const TextChunk('d')],
          ]),
          Leader([
            FakeLlm([
              [const TextChunk('p')],
              [TextChunk(verdictJson('approve'))],
            ]),
          ]),
          debugger: Leader([
            FakeLlm([
              [TextChunk(verdictJson('changes', issue: 'b'))],
            ]),
          ]),
          debugRounds: 0,
        ),
      );
      expect(
        out!.allApproved,
        isTrue,
      ); // debug off (0 rounds): leader alone decides
    });

    Future<List<ChatMessage>> run(TurnOrchestrator o) async {
      final h = [ChatMessage.user('add a button')];
      await o.run(
        history: h,
        systemPrompt: (plan) => 'sys $plan',
        approve: (_) async => true,
        onEvent: (_) {},
      );
      return h;
    }

    test('without a leader it is just the worker', () async {
      final w = FakeLlm([
        [const TextChunk('done')],
      ]);
      final h = await run(make(w, null));
      expect(h.map((m) => m.role), [ChatRole.user, ChatRole.assistant]);
    });

    test('plan, work, approve = exactly 2 leader requests', () async {
      final w = FakeLlm([
        [const TextChunk('implemented')],
      ]);
      final lead = FakeLlm(
        [
          [const TextChunk('1. do it')],
          [TextChunk(verdictJson('approve'))],
        ],
        id: 'lead',
        label: 'Lead',
      );
      final h = await run(make(w, Leader([lead])));
      expect(lead.calls, 2);
      final notes = h
          .where((m) => m.role == ChatRole.note)
          .map((m) => m.text)
          .toList();
      expect(notes.first, contains('1. do it'));
      expect(notes.last, startsWith('✅'));
    });

    test(
      'debug reviewer runs after the leader and can send the worker back',
      () async {
        final w = FakeLlm([
          [const TextChunk('v1')],
          [const TextChunk('v2')],
        ]);
        final lead = FakeLlm(
          [
            [const TextChunk('plan')],
            [TextChunk(verdictJson('approve'))],
            [TextChunk(verdictJson('approve'))],
          ],
          id: 'lead',
          label: 'Lead',
        );
        final dbg = FakeLlm(
          [
            [TextChunk(verdictJson('changes', issue: 'null crash'))],
            [TextChunk(verdictJson('approve'))],
          ],
          id: 'dbg',
          label: 'Dbg',
        );
        final h = await run(make(w, Leader([lead]), debugger: Leader([dbg])));
        expect(dbg.calls, 2);
        expect(lead.calls, 3);
        expect(w.calls, 2);
        final notes = h
            .where((m) => m.role == ChatRole.note)
            .map((m) => m.text)
            .toList();
        expect(notes.any((n) => n.startsWith('🐞🔁')), isTrue);
        expect(notes.last, startsWith('🐞✅'));
        expect(h.any((m) => m.text.startsWith('DEBUG REVIEW')), isTrue);
      },
    );

    test('debug rounds are capped', () async {
      final w = FakeLlm([
        [const TextChunk('v1')],
        [const TextChunk('v2')],
      ]);
      final dbg = FakeLlm([
        [TextChunk(verdictJson('changes', issue: 'bug'))],
        [TextChunk(verdictJson('changes', issue: 'bug'))],
      ]);
      final h = await run(make(w, null, debugger: Leader([dbg])));
      expect(dbg.calls, 2);
      expect(h.last.text, startsWith('🐞⚠️'));
    });

    test(
      'plan reaches the worker system prompt, notes are never sent to models',
      () async {
        final w = FakeLlm([
          [const TextChunk('ok')],
        ]);
        String? seenSystem;
        final spy = _SpyLlm(w, (s) => seenSystem = s);
        final o = TurnOrchestrator(
          worker: AgentLoop(
            providers: [spy],
            executor: ToolExecutor(
              github: GitHubService(dioWith(FakeAdapter((o) => jsonBody({})))),
              repo: repo,
              state: SessionState(),
              notes: _Notes(),
            ),
            tools: workerTools,
          ),
          leader: Leader([
            FakeLlm([
              [const TextChunk('PLAN-XYZ')],
            ]),
          ]),
          languageName: 'English',
          repoName: 'r',
          tree: 't',
          notes: '',
          commitsThisTurn: () => 0,
          fetchDiff: () async => '',
        );
        await run(o);
        expect(seenSystem, contains('PLAN-XYZ'));
        expect(w.seen.single.any((m) => m.role == ChatRole.note), isFalse);
      },
    );

    test(
      'changes requested: feedback goes to the worker, then approval',
      () async {
        final w = FakeLlm([
          [const TextChunk('v1')],
          [const TextChunk('v2')],
        ]);
        final lead = FakeLlm([
          [const TextChunk('plan')],
          [TextChunk(verdictJson('changes', issue: 'null check'))],
          [TextChunk(verdictJson('approve'))],
        ]);
        final h = await run(make(w, Leader([lead])));
        expect(lead.calls, 3);
        expect(w.calls, 2);
        expect(
          h.any(
            (m) => m.role == ChatRole.user && m.text.contains('LEADER REVIEW'),
          ),
          isTrue,
        );
        expect(
          h.where((m) => m.role == ChatRole.note).last.text,
          startsWith('✅'),
        );
      },
    );

    test('review rounds are capped', () async {
      final w = FakeLlm([
        for (var i = 0; i < 5; i++) [TextChunk('v$i')],
      ]);
      final lead = FakeLlm([
        [const TextChunk('plan')],
        for (var i = 0; i < 5; i++)
          [TextChunk(verdictJson('changes', issue: 'bad'))],
      ]);
      final h = await run(make(w, Leader([lead]), rounds: 1));
      expect(w.calls, 2); // initial + one fix round
      expect(lead.calls, 3); // plan + 2 reviews
      expect(h.last.role, ChatRole.note);
      expect(h.last.text, startsWith('⚠️'));
    });

    test('no commits means no review request', () async {
      final w = FakeLlm([
        [const TextChunk('just an answer')],
      ]);
      final lead = FakeLlm([
        [const TextChunk('plan')],
      ]);
      await run(make(w, Leader([lead]), commits: 0));
      expect(lead.calls, 1);
    });

    test('unavailable leader degrades to a plain worker run', () async {
      final w = FakeLlm([
        [const TextChunk('done')],
      ]);
      final h = await run(
        make(
          w,
          Leader([
            FakeLlm([quota()]),
          ]),
        ),
      );
      expect(h.last.text, 'done');
      expect(
        h.any((m) => m.role == ChatRole.note && m.text.startsWith('⚠️')),
        isTrue,
      );
    });
  });
}

/// Wraps a [FakeLlm] to capture the system prompt.
class _SpyLlm implements LlmProvider {
  _SpyLlm(this.inner, this.onSystem);
  final FakeLlm inner;
  final void Function(String) onSystem;
  @override
  String get id => 'spy';
  @override
  String get label => 'Spy';
  @override
  Stream<LlmChunk> stream({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required List<ToolSpec> tools,
  }) {
    onSystem(systemPrompt);
    return inner.stream(
      systemPrompt: systemPrompt,
      messages: messages,
      tools: tools,
    );
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/agent/agent_loop.dart';
import 'package:repopilot/domain/agent/auto_merge.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';

const repo = RepoRef('me', 'app', 'main');

class _Notes implements NotesStore {
  @override
  Future<void> append(String r, String n) async {}
  @override
  Future<String> read(String r) async => '';
}

AgentLoop loopFor(FakeLlm llm) => AgentLoop(
  providers: [llm],
  executor: ToolExecutor(
    github: GitHubService(
      dioWith(FakeAdapter((o) => jsonBody({'sha': 's', 'content': 'aGk='}))),
    ),
    repo: repo,
    state: SessionState(),
    notes: _Notes(),
  ),
  tools: workerTools,
);

ToolCallChunk read(int i) => ToolCallChunk(
  ToolCall(id: 'c$i', name: ToolNames.readFile, args: {'path': 'a.txt'}),
);

Future<void> run(AgentLoop l, List<ChatMessage> h) => l.run(
  history: h,
  systemPrompt: () => 'sys',
  approve: (_) async => true,
  onEvent: (_) {},
);

void main() {
  group('worker must act after announcing a plan', () {
    test('plan-only answer is pushed back and the worker then calls tools', () async {
      final llm = FakeLlm([
        [const TextChunk('خطتنا السريعة:\n1. قراءة الملفات\n2. التحليل\nهبدأ بقراءة MainActivity.kt')],
        [read(1)],
        [const TextChunk('وجدت التالي: الأداء جيد.')],
      ]);
      final h = [ChatMessage.user('يلا بينا')];
      await run(loopFor(llm), h);
      expect(llm.calls, 3);
      expect(h.where((m) => m.role == ChatRole.user && m.hidden), hasLength(1));
      expect(h.any((m) => m.role == ChatRole.tool), isTrue);
      expect(h.last.text, contains('وجدت'));
    });

    test('English promise is nudged too', () async {
      final llm = FakeLlm([
        [const TextChunk("I'll start by reading the main file.")],
        [read(1)],
        [const TextChunk('Done: nothing to change.')],
      ]);
      await run(loopFor(llm), [ChatMessage.user('look at the app')]);
      expect(llm.calls, 3);
    });

    test('a real final answer after tools is never nudged', () async {
      final llm = FakeLlm([
        [read(1)],
        [const TextChunk('Summary:\n1. fixed a\n2. fixed b')],
      ]);
      await run(loopFor(llm), [ChatMessage.user('fix it')]);
      expect(llm.calls, 2);
    });

    test('a plain conversational answer is not nudged', () async {
      final llm = FakeLlm([
        [const TextChunk('Yes, I am working.')],
      ]);
      await run(loopFor(llm), [ChatMessage.user('are you there?')]);
      expect(llm.calls, 1);
    });

    test('a model that keeps only talking is nudged at most twice', () async {
      final llm = FakeLlm([
        [const TextChunk('Let me start.')],
        [const TextChunk('Let me start now.')],
        [const TextChunk("I'll start soon.")],
        [const TextChunk('never reached')],
      ]);
      await run(loopFor(llm), [ChatMessage.user('go')]);
      expect(llm.calls, 3);
    });

    test('detector: screenshot replies yes, finished reports no', () {
      expect(AgentLoop.looksLikeUnfulfilledPlan('هبدأ بقراءة ملف `MainActivity.kt`'), isTrue);
      expect(AgentLoop.looksLikeUnfulfilledPlan('خطة سريعة:\n1. فحص\n2. تنفيذ'), isTrue);
      expect(AgentLoop.looksLikeUnfulfilledPlan('تمام، خلصت التعديل وفتحت PR رقم 4.'), isFalse);
      expect(AgentLoop.looksLikeUnfulfilledPlan(''), isFalse);
    });

    test('hidden messages persist and stay hidden', () {
      final m = ChatMessage.hiddenUser('nudge');
      expect(ChatMessage.fromJson(m.toJson()).hidden, isTrue);
      expect(ChatMessage.user('x').hidden, isFalse);
    });
  });

  group('auto-merge', () {
    AutoMerger make(
      List<CiState> states,
      List<String> log, {
      bool Function()? cancelled,
      int maxPolls = 45,
    }) {
      var i = 0;
      return AutoMerger(
        fetch: () async => (false, states[i < states.length ? i++ : states.length - 1]),
        merge: () async => log.add('merge'),
        isCancelled: cancelled,
        maxPolls: maxPolls,
      );
    }

    test('waits for pending, then needs two successes in a row', () async {
      final log = <String>[];
      final r = await make([
        CiState.pending,
        CiState.success,
        CiState.pending,
        CiState.success,
        CiState.success,
      ], log).run();
      expect(r, AutoMergeResult.merged);
      expect(log, ['merge']);
    });

    test('a single early "no checks" does not merge (checks appear late)', () async {
      final log = <String>[];
      final r = await make([
        CiState.none,
        CiState.pending,
        CiState.pending,
        CiState.failure,
      ], log).run();
      expect(r, AutoMergeResult.ciFailed);
      expect(log, isEmpty);
    });

    test('repos without CI merge after the none state is stable', () async {
      final log = <String>[];
      final r = await make([CiState.none], log).run();
      expect(r, AutoMergeResult.merged);
      expect(log, hasLength(1));
    });

    test('failure never merges; timeout never merges; cancel stops', () async {
      final log = <String>[];
      expect(await make([CiState.failure], log).run(), AutoMergeResult.ciFailed);
      expect(await make([CiState.pending], log, maxPolls: 5).run(), AutoMergeResult.timedOut);
      expect(await make([CiState.success], log, cancelled: () => true).run(),
          AutoMergeResult.cancelled);
      expect(log, isEmpty);
    });

    test('already merged PR is left alone', () async {
      final log = <String>[];
      final r = await AutoMerger(
        fetch: () async => (true, CiState.none),
        merge: () async => log.add('merge'),
      ).run();
      expect(r, AutoMergeResult.alreadyMerged);
      expect(log, isEmpty);
    });
  });
}

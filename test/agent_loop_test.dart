import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/core/errors.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/agent/agent_loop.dart';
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

ToolExecutor executor() => ToolExecutor(
  github: GitHubService(
    dioWith(FakeAdapter((o) => jsonBody({'sha': 's', 'content': 'aGk='}))),
  ),
  repo: repo,
  state: SessionState(),
  notes: _Notes(),
);

ToolCallChunk readCall(int i) => ToolCallChunk(
  ToolCall(id: 'c$i', name: ToolNames.readFile, args: {'path': 'a.txt'}),
);

Future<List<AgentEvent>> runLoop(
  AgentLoop loop,
  List<ChatMessage> history,
) async {
  final events = <AgentEvent>[];
  await loop.run(
    history: history,
    systemPrompt: () => 'sys',
    approve: (_) async => true,
    onEvent: events.add,
  );
  return events;
}

void main() {
  test('plan -> tool call -> tool result -> final answer', () async {
    final llm = FakeLlm([
      [const TextChunk('Plan: read file'), readCall(1)],
      [const TextChunk('Done.'), const UsageChunk(LlmUsage(10, 5))],
    ]);
    final history = [ChatMessage.user('read it')];
    final events = await runLoop(
      AgentLoop(providers: [llm], executor: executor(), tools: workerTools),
      history,
    );
    expect(history.map((m) => m.role), [
      ChatRole.user,
      ChatRole.assistant,
      ChatRole.tool,
      ChatRole.assistant,
    ]);
    expect(history[2].text, 'hi');
    expect(history[3].text, 'Done.');
    expect(events.whereType<AgentToolStarted>().length, 1);
    expect(events.whereType<AgentUsageEvent>().single.usage.total, 15);
    // The second model turn must see the tool result.
    expect(llm.seen[1].last.role, ChatRole.tool);
  });

  test('stops after 15 tool calls and flags the limit', () async {
    final llm = FakeLlm([
      for (var i = 0; i < 20; i++) [readCall(i)],
    ]);
    final history = [ChatMessage.user('loop')];
    final events = await runLoop(
      AgentLoop(providers: [llm], executor: executor(), tools: workerTools),
      history,
    );
    expect(events.whereType<AgentToolStarted>().length, 15);
    expect(events.whereType<AgentLimitReached>().length, 1);
    expect(llm.calls, 15);
  });

  test('a quota error switches to the fallback provider', () async {
    final primary = FakeLlm([quota()], id: 'a', label: 'A');
    final fallback = FakeLlm(
      [
        [const TextChunk('from fallback')],
      ],
      id: 'b',
      label: 'B',
    );
    final history = [ChatMessage.user('hi')];
    final events = await runLoop(
      AgentLoop(
        providers: [primary, fallback],
        executor: executor(),
        tools: workerTools,
      ),
      history,
    );
    final sw = events.whereType<AgentProviderSwitched>().single;
    expect(sw.from, 'A');
    expect(sw.to, 'B');
    expect(history.last.text, 'from fallback');
  });

  test('a transient 503 switches to the fallback provider', () async {
    final primary = FakeLlm([LlmException('Gemini: HTTP 503', statusCode: 503)], id: 'a', label: 'A');
    final fallback = FakeLlm([
      [const TextChunk('ok')],
    ], id: 'b', label: 'B');
    final history = [ChatMessage.user('hi')];
    await runLoop(
        AgentLoop(providers: [primary, fallback], executor: executor(), tools: workerTools),
        history);
    expect(history.last.text, 'ok');
  });

  test('quota error without fallback propagates', () async {
    final primary = FakeLlm([quota()]);
    await expectLater(
      runLoop(
        AgentLoop(
          providers: [primary],
          executor: executor(),
          tools: workerTools,
        ),
        [ChatMessage.user('hi')],
      ),
      throwsA(anything),
    );
  });

  test('token budget stops the loop before calling the model', () async {
    final llm = FakeLlm([
      [const TextChunk('never')],
    ]);
    final events = <AgentEvent>[];
    await AgentLoop(
      providers: [llm],
      executor: executor(),
      tools: workerTools,
    ).run(
      history: [ChatMessage.user('x')],
      systemPrompt: () => 's',
      approve: (_) async => true,
      onEvent: events.add,
      overBudget: () => true,
    );
    expect(llm.calls, 0);
    expect(events.single, isA<AgentBudgetReached>());
  });

  group('abnormal turn endings are never silent', () {
    AgentLoop loopFor(FakeLlm llm) =>
        AgentLoop(providers: [llm], executor: executor(), tools: workerTools);

    test('cut-off reply is continued', () async {
      final llm = FakeLlm([
        [const TextChunk('half'), const StopChunk(StopReason.length)],
        [const TextChunk('rest done')],
      ]);
      final history = [ChatMessage.user('go')];
      final events = await runLoop(loopFor(llm), history);
      expect(llm.calls, 2);
      expect(events.whereType<AgentStopped>(), isEmpty);
      expect(history.any((m) => m.hidden && m.text.contains('cut off')), isTrue);
    });

    test('empty reply is retried, then reported', () async {
      final llm = FakeLlm([
        const <LlmChunk>[],
        const <LlmChunk>[],
        const <LlmChunk>[],
      ]);
      final events = await runLoop(loopFor(llm), [ChatMessage.user('go')]);
      expect(llm.calls, 3);
      final stopped = events.whereType<AgentStopped>().single;
      expect(stopped.reason, isNull);
    });

    test('malformed tool call is retried once then recovers', () async {
      final llm = FakeLlm([
        [const StopChunk(StopReason.malformed)],
        [const TextChunk('ok')],
      ]);
      final events = await runLoop(loopFor(llm), [ChatMessage.user('go')]);
      expect(llm.calls, 2);
      expect(events.whereType<AgentStopped>(), isEmpty);
    });

    test('blocked reply stops at once with a reason', () async {
      final llm = FakeLlm([
        [const StopChunk(StopReason.blocked)],
      ]);
      final events = await runLoop(loopFor(llm), [ChatMessage.user('go')]);
      expect(llm.calls, 1);
      expect(events.whereType<AgentStopped>().single.reason, StopReason.blocked);
    });
  });
}

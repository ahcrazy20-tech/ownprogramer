import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/agent/agent_loop.dart';
import 'package:repopilot/domain/agent/approval.dart';
import 'package:repopilot/domain/backlog_autopilot.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/idea_spec.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/pr_risk.dart';
import 'package:repopilot/domain/repo_brain.dart';
import 'package:repopilot/domain/run_replay.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

class _ScriptedProvider implements LlmProvider {
  _ScriptedProvider(this._replies);
  final List<List<LlmChunk>> _replies;
  int _idx = 0;

  @override
  String get id => 'scripted';
  @override
  String get label => 'Scripted';

  @override
  Stream<LlmChunk> stream({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required List<ToolSpec> tools,
  }) async* {
    final chunks = _idx < _replies.length ? _replies[_idx++] : const [];
    for (final c in chunks) {
      yield c;
    }
  }
}

class _CountingExecutor implements ToolExecutor {
  int readCount = 0;

  @override
  Future<ToolResult> execute(ToolCall call, ApprovalHandler approve) async {
    if (call.name == 'read_file') {
      readCount++;
      return ToolResult('content of ${call.args['path']} ($readCount)');
    }
    return const ToolResult('ok');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('RepoBrain', () {
    test('extracts pitfalls, conventions, and decisions', () {
      const sample = '''
- Always import package:material_ui/material_ui.dart for widgets.
- Never commit API keys or GitHub tokens directly to main.
- Decided to keep REST helpers inside lib/data/github/github_extras.dart.
- Short line
''';
      final entries = RepoBrain.extractFromText(sample, source: 'PR #42');
      expect(entries.length, 3);
      expect(entries[0].kind, BrainKind.convention);
      expect(entries[1].kind, BrainKind.pitfall);
      expect(entries[2].kind, BrainKind.decision);
    });

    test('BM25 search ranks Arabic and English matches cleanly', () {
      final now = DateTime(2026, 12, 21);
      final entries = [
        BrainEntry(
          id: '1',
          text: 'Never commit API keys or tokens in backups',
          kind: BrainKind.pitfall,
          tags: const ['api', 'keys', 'tokens'],
          updatedAt: now,
        ),
        BrainEntry(
          id: '2',
          text: 'استخدم ContextMonitor لضغط التوكنز تلقائياً',
          kind: BrainKind.convention,
          tags: const ['contextmonitor', 'التوكنز'],
          updatedAt: now,
        ),
      ];
      final resEn = RepoBrain.search(entries, 'tokens backup');
      expect(resEn.first.id, '1');
      final resAr = RepoBrain.search(entries, 'التوكنز');
      expect(resAr.first.id, '2');
      final block = RepoBrain.formatPromptBlock(resAr);
      expect(block, contains('Repo Brain'));
    });

    test('encode/decode roundtrip preserves entries', () {
      final list = [
        BrainEntry(
          id: 'x',
          text: 'Always run flutter analyze before merge',
          kind: BrainKind.convention,
          tags: const ['flutter', 'analyze'],
          source: 'CI',
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
      ];
      final decoded = RepoBrain.decodeList(RepoBrain.encodeList(list));
      expect(decoded.length, 1);
      expect(decoded.first.text, list.first.text);
      expect(decoded.first.kind, BrainKind.convention);
    });
  });

  group('PrRiskAnalyzer', () {
    test('flags low risk for small doc changes', () {
      const files = [
        FileDiff(path: 'README.md', status: 'modified', additions: 5, deletions: 2),
      ];
      final report = PrRiskAnalyzer.analyze(files);
      expect(report.level, PrRiskLevel.low);
      expect(report.warnings(arabic: false), isEmpty);
    });

    test('flags high risk for workflows and hardcoded secret pattern', () {
      const files = [
        FileDiff(
          path: '.github/workflows/ci.yml',
          status: 'modified',
          additions: 10,
          deletions: 1,
          patch: '+token=ghp_1234567890abcdefghij1234',
        ),
      ];
      final report = PrRiskAnalyzer.analyze(files);
      expect(report.level, PrRiskLevel.high);
      expect(report.warnings(arabic: true).length, greaterThanOrEqualTo(2));
    });
  });

  group('IdeaSpecBuilder', () {
    test('builds structured Arabic spec with UI & export sections', () {
      final spec = IdeaSpecBuilder.build(
        'عايز زرار في الإعدادات يعمل تصدير للشات json',
        arabic: true,
      );
      expect(spec.affectedAreas.isNotEmpty, isTrue);
      expect(spec.planSteps.length, greaterThanOrEqualTo(3));
      final prompt = spec.toPrompt(arabic: true);
      expect(prompt, contains('خطة التنفيذ'));
      expect(prompt, contains('معايير القبول'));
    });
  });

  group('RunReplay', () {
    test('parses trace lines and builds fork prompt', () {
      final steps = RunReplay.parse([
        '[t1] request #1 [gemini]',
        '[t1] tokens in=1200 out=80 [gemini]',
        '[t1] read_file(lib/a.dart) -> ok',
        '[t1] edit_file(lib/a.dart) -> ERROR: boom',
        '[t1] turn stopped: empty',
      ]);
      expect(steps.length, 5);
      expect(steps[0].kind, ReplayKind.model);
      expect(steps[1].inTokens, 1200);
      expect(steps[2].kind, ReplayKind.tool);
      expect(steps[3].kind, ReplayKind.error);
      expect(steps[4].kind, ReplayKind.stop);
      final fork = RunReplay.forkPrompt(steps, 3, arabic: false);
      expect(fork, contains('step #4'));
    });
  });

  group('BacklogQueueCodec', () {
    test('roundtrips JSON and respects dependency + priority ordering', () {
      const tasks = [
        BacklogTask(issueNumber: 1, title: 'Base schema', priority: 1),
        BacklogTask(
          issueNumber: 2,
          title: 'Dependent UI',
          dependsOnIssue: 1,
          priority: 10,
        ),
        BacklogTask(issueNumber: 3, title: 'Urgent bug', priority: 5),
      ];
      final decoded = BacklogQueueCodec.decode(BacklogQueueCodec.encode(tasks));
      expect(decoded.length, 3);
      // Issue #2 has highest priority (10) but is blocked by #1, so #3 runs first.
      expect(BacklogQueueCodec.nextRunnableTask(decoded)?.issueNumber, 3);
    });
  });

  group('AgentLoop v3', () {
    test('deduplicates repeated read_file calls within one turn', () async {
      final exec = _CountingExecutor();
      final provider = _ScriptedProvider([
        [
          ToolCallChunk(ToolCall(id: 'c1', name: 'read_file', args: {'path': 'a.dart'})),
        ],
        [
          ToolCallChunk(ToolCall(id: 'c2', name: 'read_file', args: {'path': 'a.dart'})),
        ],
        [const TextChunk('done')],
      ]);
      final loop = AgentLoop(
        providers: [provider],
        executor: exec,
        tools: const [],
      );
      final history = <ChatMessage>[ChatMessage.user('read a.dart twice')];
      await loop.run(
        history: history,
        systemPrompt: () => 'sys',
        approve: (_) async => true,
        onEvent: (_) {},
      );
      expect(exec.readCount, 1);
      final toolMsgs = history.where((m) => m.role == ChatRole.tool).toList();
      expect(toolMsgs.length, 2);
      expect(toolMsgs[1].text, contains('deduplicated'));
    });

    test('auto-compresses history when context hits threshold', () async {
      var saved = 0;
      final provider = _ScriptedProvider([
        [const TextChunk('ok')],
      ]);
      final loop = AgentLoop(
        providers: [provider],
        executor: _CountingExecutor(),
        tools: const [],
        requestTokenLimit: (_) => 2000,
        autoCompressThreshold: 0.4,
        onAutoCompressed: (n) => saved += n,
      );
      final bigDump = 'x' * 5000;
      final history = <ChatMessage>[
        for (var i = 0; i < 8; i++)
          ChatMessage(
            role: ChatRole.tool,
            text: bigDump,
            toolCallId: 't$i',
            toolName: 'read_file',
          ),
      ];
      await loop.run(
        history: history,
        systemPrompt: () => 'sys',
        approve: (_) async => true,
        onEvent: (_) {},
      );
      expect(saved, greaterThan(0));
      expect(history.first.text, contains('compressed by Context Monitor'));
    });
  });
}

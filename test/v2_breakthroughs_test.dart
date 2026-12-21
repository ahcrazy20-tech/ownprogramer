import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/agent/ci_fix_loop.dart';
import 'package:repopilot/domain/agent/context_monitor.dart';
import 'package:repopilot/domain/app_factory.dart';
import 'package:repopilot/domain/arena.dart';
import 'package:repopilot/domain/backlog_autopilot.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/issue_task.dart';
import 'package:repopilot/domain/routing/adaptive_router.dart';
import 'package:repopilot/domain/routing/router.dart';
import 'package:repopilot/domain/screenshots_viewer.dart';

class _FakeRouterSnapshot implements RouterSnapshot {
  _FakeRouterSnapshot({
    this.records = const {},
    this.used = const {},
    this.cooldowns = const {},
  });
  final Map<String, (int, int)> records;
  final Map<String, int> used;
  final Map<String, DateTime> cooldowns;

  @override
  DateTime? cooldownUntil(String modelId) => cooldowns[modelId];

  @override
  (int, int) record(String modelId, TaskTier tier) =>
      records['$modelId|${tier.name}'] ?? (0, 0);

  @override
  int usedToday(String modelId) => used[modelId] ?? 0;
}

Uint8List _storedZip(String filename, List<int> content) {
  final nameBytes = utf8.encode(filename);
  final out = BytesBuilder();
  void u16(BytesBuilder b, int v) => b.add([v & 0xff, (v >> 8) & 0xff]);
  void u32(BytesBuilder b, int v) => b.add([
    v & 0xff,
    (v >> 8) & 0xff,
    (v >> 16) & 0xff,
    (v >> 24) & 0xff,
  ]);

  u32(out, 0x04034b50);
  u16(out, 20);
  u16(out, 0);
  u16(out, 0);
  u16(out, 0);
  u16(out, 0);
  u32(out, 0);
  u32(out, content.length);
  u32(out, content.length);
  u16(out, nameBytes.length);
  u16(out, 0);
  out.add(nameBytes);
  out.add(content);

  final cdOffset = out.length;
  final cd = BytesBuilder();
  u32(cd, 0x02014b50);
  u16(cd, 20);
  u16(cd, 20);
  u16(cd, 0);
  u16(cd, 0);
  u16(cd, 0);
  u16(cd, 0);
  u32(cd, 0);
  u32(cd, content.length);
  u32(cd, content.length);
  u16(cd, nameBytes.length);
  u16(cd, 0);
  u16(cd, 0);
  u16(cd, 0);
  u16(cd, 0);
  u32(cd, 0);
  u32(cd, 0);
  cd.add(nameBytes);
  final cdBytes = cd.toBytes();
  out.add(cdBytes);

  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, 1);
  u16(out, 1);
  u32(out, cdBytes.length);
  u32(out, cdOffset);
  u16(out, 0);
  return out.toBytes();
}

void main() {
  test('ContextMonitor measures and compresses old tool dumps and images', () {
    final huge = 'a' * 4000;
    final msgs = <ChatMessage>[
      ChatMessage.user('start', images: const ['base64img']),
      ChatMessage(
        role: ChatRole.tool,
        text: huge,
        toolCallId: 'c1',
        toolName: 'read_file',
      ),
      ChatMessage.user('second'),
      ChatMessage.user('third'),
      ChatMessage.user('fourth'),
    ];
    final before = ContextMonitor.measure(msgs, budgetTokens: 3000);
    expect(before.imageTokens, ContextMonitor.imageTokenEstimate);
    expect(before.toolTokens, greaterThan(500));

    final result = ContextMonitor.compress(
      msgs,
      keepRecentMessages: 2,
      maxOldToolChars: 200,
      budgetTokens: 3000,
    );
    expect(result.savedTokens, greaterThan(500));
    expect(result.messages.first.images, isEmpty);
    expect(result.messages[1].text, contains('[compressed by Context Monitor]'));
  });

  test('CiFixLoop fixes a failing PR and stops on success', () async {
    var ciCalls = 0;
    var fixes = 0;
    final loop = CiFixLoop(
      fetchCi: () async {
        ciCalls++;
        return ciCalls == 1 ? CiState.failure : CiState.success;
      },
      fetchErrors: () async => ['lib/a.dart:10: undefined name foo'],
      runFixTurn: (prompt, attempt) async {
        fixes++;
        expect(prompt, contains('undefined name foo'));
      },
      delay: () async {},
      maxAttempts: 3,
    );
    final outcome = await loop.run(prNumber: 7, arabic: false);
    expect(outcome, CiFixOutcome.fixed);
    expect(fixes, 1);
  });

  test('AdaptiveRouter promotes reliable models and quarantines failing streaks', () {
    final snap = _FakeRouterSnapshot(
      records: {
        'm1|standard': (1, 9),
        'm2|standard': (9, 1),
      },
      used: {'m1': 10, 'm2': 2},
    );
    final ordered = AdaptiveRouter.reorderChain(
      chain: ['m1', 'm2', 'm3'],
      tier: TaskTier.standard,
      state: snap,
      dailyLimits: {'m1': 100, 'm2': 100},
      consecutiveFailures: {'m1': 3},
    );
    expect(ordered.first, 'm2');
    expect(ordered.last, 'm1');
  });

  test('ArenaScorer ranks CI-passing approved PR above failing PR', () {
    final ranked = ArenaScorer.rank(const [
      ArenaCandidate(label: 'B', branch: 'ai/b', ci: CiState.failure, linesChanged: 10),
      ArenaCandidate(
        label: 'A',
        branch: 'ai/a',
        ci: CiState.success,
        leaderApproved: true,
        linesChanged: 20,
        filesChanged: 2,
      ),
    ]);
    expect(ranked.first.candidate.label, 'A');
    expect(ranked.first.score, greaterThan(ranked.last.score));
  });

  test('AppBlueprint builds runnable starter prompt for Flutter Android', () {
    final bp = AppBlueprint.all.first;
    final p = bp.buildTaskPrompt('Expense tracker', arabic: false);
    expect(p, contains('Expense tracker'));
    expect(p, contains(bp.ciWorkflowPath));
  });

  test('MorningDigest groups ready, decision, and failed tasks', () {
    final digest = MorningDigest.build(const [
      BacklogTask(issueNumber: 1, title: 'Fix bug', status: BacklogStatus.prReady, prNumber: 10, tokensUsed: 1200),
      BacklogTask(issueNumber: 2, title: 'Refactor', status: BacklogStatus.needsDecision, note: 'scope?'),
      BacklogTask(issueNumber: 3, title: 'Flaky', status: BacklogStatus.failed, note: 'timeout'),
    ], arabic: false);
    expect(digest, contains('Morning Digest'));
    expect(digest, contains('PR #10'));
    expect(digest, contains('1200'));
  });

  test('extractImagesFromZip and singleReviewCommentPrompt work cleanly', () {
    final zip = _storedZip('shots/home.png', [137, 80, 78, 71]);
    final imgs = extractImagesFromZip(zip);
    expect(imgs.length, 1);
    expect(imgs.first.name, 'shots/home.png');

    final prompt = singleReviewCommentPrompt(
      12,
      'ai/fix',
      const ReviewNote(author: 'claude', text: 'Handle null', path: 'lib/x.dart', line: 5),
      arabic: false,
    );
    expect(prompt, contains('PR #12'));
    expect(prompt, contains('lib/x.dart:5'));
    expect(prompt, contains('Handle null'));
  });
}

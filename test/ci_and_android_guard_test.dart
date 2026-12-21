import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/core/errors.dart';
import 'package:repopilot/domain/agent/agent_loop.dart';
import 'package:repopilot/domain/agent/approval.dart';
import 'package:repopilot/domain/agent/leader.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/preflight_guard.dart';
import 'package:repopilot/domain/report.dart';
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

class _ReadCounter implements ToolExecutor {
  int reads = 0;

  @override
  Future<ToolResult> execute(ToolCall call, ApprovalHandler approve) async {
    if (call.name == 'read_file') {
      reads++;
      return ToolResult('file content #$reads');
    }
    return const ToolResult('ok');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('PreflightGuard Android Crash Guards', () {
    test('flags missing android: prefix before id in layout XML', () {
      const badXml = '''
<LinearLayout>
  <Button
    id="@+id/btnPermissions"
    android:layout_width="match_parent" />
</LinearLayout>
''';
      final report = PreflightGuard.scan({
        'app/src/main/res/layout/activity_main.xml': badXml,
      });
      expect(report.passed, isFalse);
      expect(
        report.issues.any((i) => i.code == 'missing_android_id_prefix'),
        isTrue,
      );
    });

    test('passes valid android:id prefix in layout XML', () {
      const goodXml = '''
<LinearLayout>
  <Button
    android:id="@+id/btnPermissions"
    android:layout_width="match_parent" />
</LinearLayout>
''';
      final report = PreflightGuard.scan({
        'app/src/main/res/layout/activity_main.xml': goodXml,
      });
      expect(report.passed, isTrue);
      expect(report.issues, isEmpty);
    });

    test('flags specialUse foreground service missing property in manifest', () {
      const manifest = '''
<manifest>
  <application>
    <service android:name=".AppLockService" android:foregroundServiceType="specialUse" />
  </application>
</manifest>
''';
      final report = PreflightGuard.scan({
        'app/src/main/AndroidManifest.xml': manifest,
      });
      expect(report.passed, isFalse);
      expect(
        report.issues.any((i) => i.code == 'missing_special_use_property'),
        isTrue,
      );
    });

    test('warns on 2-arg startForeground in Java/Kotlin', () {
      const java = '''
public class AppLockService extends Service {
  public void onCreate() {
    startForeground(1, notification);
  }
}
''';
      final report = PreflightGuard.scan({
        'app/src/main/java/AppLockService.java': java,
      });
      expect(
        report.issues.any((i) => i.code == 'start_foreground_missing_type'),
        isTrue,
      );
    });
  });

  group('Leader hardening', () {
    test('detects HTTP 400/404/422 as bad provider config', () {
      expect(
        Leader.isBadProviderConfig(LlmException('bad req', statusCode: 400)),
        isTrue,
      );
      expect(
        Leader.isBadProviderConfig(LlmException('not found', statusCode: 404)),
        isTrue,
      );
      expect(
        Leader.isBadProviderConfig(QuotaException('rate limit', statusCode: 429)),
        isFalse,
      );
    });
  });

  group('TurnReport', () {
    test('distinguishes manual workflow_dispatch and blocks rejected merges', () {
      final text = TurnReport.build(
        arabic: true,
        prNumber: 9,
        diffText: 'FILE: a.xml (modified +1 -1)',
        verification: '',
        failedEdits: const {},
        leaderApproved: false,
        debugApproved: null,
        ciDispatchedManually: true,
      );
      expect(text, contains('يدوياً'));
      final reason = TurnReport.mergeBlockedReason(
        leaderApproved: false,
        debugApproved: null,
        verification: '',
        failedEdits: const {},
        arabic: true,
      );
      expect(reason, isNotNull);
    });
  });

  group('AgentLoop sharedReadCache', () {
    test('persists read_file dedup across multiple review rounds', () async {
      final cache = <String, String>{};
      final exec = _ReadCounter();
      final history = <ChatMessage>[ChatMessage.user('fix crash')];

      final loop1 = AgentLoop(
        providers: [
          _ScriptedProvider([
            [ToolCallChunk(ToolCall(id: 'r1', name: 'read_file', args: {'path': 'AppLockService.java'}))],
            [const TextChunk('round 1 done')],
          ]),
        ],
        executor: exec,
        tools: const [],
        sharedReadCache: cache,
      );
      await loop1.run(
        history: history,
        systemPrompt: () => 'sys',
        approve: (_) async => true,
        onEvent: (_) {},
      );

      final loop2 = AgentLoop(
        providers: [
          _ScriptedProvider([
            [ToolCallChunk(ToolCall(id: 'r2', name: 'read_file', args: {'path': 'AppLockService.java'}))],
            [const TextChunk('round 2 done')],
          ]),
        ],
        executor: exec,
        tools: const [],
        sharedReadCache: cache,
      );
      await loop2.run(
        history: history,
        systemPrompt: () => 'sys',
        approve: (_) async => true,
        onEvent: (_) {},
      );

      expect(exec.reads, 1);
    });
  });
}

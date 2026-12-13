import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:repopilot/app/app.dart';
import 'package:repopilot/app/settings.dart';
import 'package:repopilot/core/line_diff.dart';
import 'package:repopilot/core/redact.dart';
import 'package:repopilot/core/secret_scanner.dart';
import 'package:repopilot/data/update/update_service.dart';
import 'package:repopilot/domain/agent/approval.dart';
import 'package:repopilot/domain/agent/context_builder.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('secret scanner finds tokens and ignores normal code', () {
    expect(
      SecretScanner.scan('a', "final t = 'github_pat_${'A' * 30}';"),
      isNotEmpty,
    );
    expect(
      SecretScanner.scan('a', '-----BEGIN RSA PRIVATE KEY-----'),
      isNotEmpty,
    );
    expect(
      SecretScanner.scan(
        'a',
        'const api_key = "abcdefghijklmnopqrstuvwxyz123456";',
      ),
      isNotEmpty,
    );
    expect(
      SecretScanner.scan('a', 'final x = apiKeyFromEnv();\nprint("hello");'),
      isEmpty,
    );
  });

  test('redact masks credentials', () {
    expect(redact('token ghp_${'a' * 30} end'), 'token *** end');
    expect(
      redact('Authorization: Bearer abcdefghijklmnopqrstuv'),
      contains('***'),
    );
  });

  test('line diff counts added and removed lines', () {
    final d = lineDiff('a\nb\nc', 'a\nB\nc\nd');
    expect(d.added, 2);
    expect(d.removed, 1);
    expect(lineDiff(null, 'x\ny').added, 2);
    expect(lineDiff('x', null).removed, 1);
  });

  test('approval risk rules', () {
    FileChange c(String p, {String? o, String? n = 'x'}) =>
        FileChange(path: p, oldText: o, newText: n);
    expect(
      ApprovalRequest(
        branch: 'b',
        commitMessage: 'm',
        changes: [c('a', o: 'y')],
      ).isRisky,
      isFalse,
    );
    expect(
      ApprovalRequest(
        branch: 'b',
        commitMessage: 'm',
        changes: [c('a', o: 'y', n: null)],
      ).riskReasons,
      contains('deletesFiles'),
    );
    expect(
      ApprovalRequest(
        branch: 'b',
        commitMessage: 'm',
        changes: [c('.github/workflows/x.yml')],
      ).riskReasons,
      contains('touchesWorkflows'),
    );
    expect(
      ApprovalRequest(
        branch: 'b',
        commitMessage: 'm',
        changes: [for (var i = 0; i < 11; i++) c('f$i')],
      ).riskReasons,
      contains('manyFiles'),
    );
  });

  test('release tag to build number', () {
    expect(UpdateService.buildFromTag('v1.0.42'), 42);
    expect(UpdateService.buildFromTag('nightly'), isNull);
  });

  test('file tree is capped, depth-limited and skips junk', () {
    final entries = [
      const TreeEntry('lib', true),
      const TreeEntry('lib/main.dart', false),
      const TreeEntry('node_modules/x/y.js', false),
      const TreeEntry('a/b/c/d/e.txt', false),
      for (var i = 0; i < 300; i++) TreeEntry('f$i.txt', false),
    ];
    final t = ContextBuilder.renderTree(entries, maxEntries: 10);
    expect(t, contains('lib/'));
    expect(t, isNot(contains('node_modules')));
    expect(t, isNot(contains('e.txt')));
    expect(t, contains('more entries'));
  });

  test('chat messages survive a JSON round trip', () {
    final call = ToolCall(id: 'i', name: 'n', args: {'a': 1}, meta: {'m': 'x'});
    final list = [
      ChatMessage.user('hi'),
      ChatMessage(role: ChatRole.assistant, text: 't', toolCalls: [call]),
      ChatMessage.toolResult(call, 'r', isError: true),
    ];
    final back = ChatMessage.decodeList(ChatMessage.encodeList(list));
    expect(back[1].toolCalls.single.meta['m'], 'x');
    expect(back[2].isError, isTrue);
    expect(back[2].toolCallId, 'i');
  });

  testWidgets('app starts in Arabic RTL on the onboarding screen', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    // No secure-storage plugin in tests: answer the channel with "no token".
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsProvider.overrideWithValue(prefs)],
        child: const RepoPilotApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('أهلاً بيك في RepoPilot'), findsOneWidget);
    final dir = Directionality.of(
      tester.element(find.text('أهلاً بيك في RepoPilot')),
    );
    expect(dir, TextDirection.rtl);
  });
}

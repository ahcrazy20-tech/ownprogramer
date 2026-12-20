import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:repopilot/domain/agent/approval.dart';
import 'package:repopilot/presentation/chat/approval_card.dart';

Widget _host(Widget child, {String lang = 'en'}) => MaterialApp(
  locale: Locale(lang),
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  supportedLocales: const [Locale('ar'), Locale('en')],
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

ApprovalRequest _safe() => ApprovalRequest(
  branch: 'ai/task',
  commitMessage: 'add hello',
  changes: [FileChange(path: 'docs/a.md', oldText: null, newText: 'hi')],
);

ApprovalRequest _risky() => ApprovalRequest(
  branch: 'ai/task',
  commitMessage: 'cleanup',
  changes: [FileChange(path: 'lib/old.dart', oldText: 'x\ny', newText: null)],
);

void main() {
  testWidgets('a safe change can be approved with one tap', (tester) async {
    bool? decision;
    await tester.pumpWidget(
      _host(ApprovalCard(request: _safe(), onDecision: (d) => decision = d)),
    );
    expect(find.text('ai/task'), findsNothing); // branch is inside a sentence
    expect(find.textContaining('ai/task'), findsOneWidget);
    expect(find.text('docs/a.md'), findsOneWidget);
    await tester.tap(find.text('Approve & commit'));
    expect(decision, isTrue);
  });

  testWidgets('reject reports false', (tester) async {
    bool? decision;
    await tester.pumpWidget(
      _host(ApprovalCard(request: _safe(), onDecision: (d) => decision = d)),
    );
    await tester.tap(find.text('Reject'));
    expect(decision, isFalse);
  });

  testWidgets('a risky change needs the explicit checkbox before approving', (
    tester,
  ) async {
    bool? decision;
    await tester.pumpWidget(
      _host(ApprovalCard(request: _risky(), onDecision: (d) => decision = d)),
    );
    final approve = find.widgetWithText(FilledButton, 'Approve & commit');
    expect(tester.widget<FilledButton>(approve).onPressed, isNull);
    await tester.tap(approve, warnIfMissed: false);
    expect(decision, isNull);

    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    expect(tester.widget<FilledButton>(approve).onPressed, isNotNull);
    await tester.tap(approve);
    expect(decision, isTrue);
  });

  testWidgets('the card renders in Arabic too', (tester) async {
    await tester.pumpWidget(
      _host(
        ApprovalCard(request: _safe(), onDecision: (_) {}),
        lang: 'ar',
      ),
    );
    expect(find.text('وافق واعمل Commit'), findsOneWidget);
    expect(find.text('ارفض'), findsOneWidget);
  });
}

import 'tools/edit_guards.dart';

/// Final report of a turn written by the app from facts, never from what the
/// model claims.
class TurnReport {
  static String build({
    required bool arabic,
    required int? prNumber,
    required String diffText,
    required String verification,
    required Map<String, String> failedEdits,
    required bool? leaderApproved,
    required bool? debugApproved,
    String? baselineBroken,
    Set<String> committedPaths = const {},
    int requests = 0,
    bool ciDispatchedManually = false,
  }) {
    String t(String ar, String en) => arabic ? ar : en;
    final files = <String>[];
    var added = 0, removed = 0;
    for (final m in RegExp(r'^FILE: (.+?) \((\w+) \+(\d+) -(\d+)\)\s*$', multiLine: true).allMatches(diffText)) {
      files.add(m.group(1)!);
      added += int.parse(m.group(3)!);
      removed += int.parse(m.group(4)!);
    }
    final facts = DiffFacts.analyze(diffText);
    final risk = _risk(
      verification: verification,
      failedEdits: failedEdits,
      leaderApproved: leaderApproved,
      debugApproved: debugApproved,
      baselineBroken: baselineBroken,
      factCount: facts.lines.length,
      reverted: committedPaths.where((p) => !files.contains(p)).length,
    );
    final b = StringBuffer(
      '${risk.$1} ${t(risk.$2, risk.$3)}\n',
    );
    b.write(t('📋 تقرير التطبيق (من الحقائق مش من كلام الموديل):', '📋 App report (from facts, not from the model):'));
    b.writeln();
    if (prNumber != null) b.writeln('• PR #$prNumber');
    if (requests > 0) b.writeln(t('• طلبات للموديل: $requests', '• Model requests: $requests'));
    b.writeln(t('• الملفات: ${files.length} (+$added / -$removed)', '• Files: ${files.length} (+$added / -$removed)'));
    b.writeln(
      verification.isEmpty
          ? (ciDispatchedManually
                ? t(
                    '• البناء: تم تشغيل workflow يدوياً — تحقق من نجاح الـ Run قبل الدمج',
                    '• Build: workflow dispatched manually — confirm run succeeded before merging',
                  )
                : t(
                    '• البناء: لم يتم التحقق ببناء حقيقي',
                    '• Build: NOT verified by a real build',
                  ))
          : '• ${t('البناء', 'Build')}: $verification',
    );
    if (baselineBroken != null) {
      b.writeln(t('• ⚠️ الفرع الرئيسي نفسه بيفشل في CI ($baselineBroken): لازم نصلح إعداد CI الأول.', '• ⚠️ The default branch already fails CI ($baselineBroken): fix the CI setup first.'));
    }
    if (failedEdits.isNotEmpty) {
      b.writeln(t('• ❌ تعديلات فشلت: ${failedEdits.keys.join(', ')}', '• ❌ Failed edits: ${failedEdits.keys.join(', ')}'));
    }
    final reverted = committedPaths.where((p) => !files.contains(p)).toList();
    if (reverted.isNotEmpty) {
      b.writeln(
        t(
          '• ⚠️ تعديلات اتعملت وبعدين اتلغت (الملف رجع زي ما كان): ${reverted.join(', ')}',
          '• ⚠️ Edited and then undone (file ended up unchanged): ${reverted.join(', ')}',
        ),
      );
    }
    final rev = leaderApproved == null
        ? t('لم تتم', 'not run')
        : (leaderApproved && debugApproved != false ? t('موافقة', 'approved') : t('مرفوضة', 'rejected'));
    b.writeln('• ${t('مراجعة القائد', 'Leader review')}: $rev');
    for (final f in facts.lines.take(4)) {
      b.writeln('• ⚠️ $f');
    }
    return b.toString().trimRight();
  }

  /// Returns a clear block reason when a PR should NOT be auto-merged.
  static String? mergeBlockedReason({
    required bool? leaderApproved,
    required bool? debugApproved,
    required String verification,
    required Map<String, String> failedEdits,
    bool arabic = true,
  }) {
    if (failedEdits.isNotEmpty) {
      return arabic
          ? 'توجد تعديلات فشلت (${failedEdits.keys.join(', ')}).'
          : 'Some edits failed (${failedEdits.keys.join(', ')}).';
    }
    if (leaderApproved == false) {
      return arabic ? 'مراجعة القائد مرفوضة.' : 'Leader review rejected this PR.';
    }
    if (debugApproved == false) {
      return arabic ? 'مراجعة الأخطاء (Debug) رفضت التعديل.' : 'Debug review rejected this PR.';
    }
    if (verification.contains('FAILED')) {
      return arabic ? 'بناء CI فشل.' : 'CI build failed.';
    }
    return null;
  }

  /// (badge, arabic, english) computed only from facts.
  static (String, String, String) _risk({
    required String verification,
    required Map<String, String> failedEdits,
    required bool? leaderApproved,
    required bool? debugApproved,
    required String? baselineBroken,
    required int factCount,
    required int reverted,
  }) {
    final built = verification.startsWith('✅');
    final bad = failedEdits.isNotEmpty ||
        leaderApproved == false ||
        debugApproved == false ||
        verification.contains('FAILED') ||
        (verification.contains('CI fails') && baselineBroken == null);
    if (bad) {
      return ('🔴', 'خطر عالي: ما تدمجش قبل ما تراجع', 'High risk: do not merge before reviewing');
    }
    if (!built || factCount > 0 || reverted > 0 || baselineBroken != null) {
      return ('🟡', 'خطر متوسط: مش متأكد منه ببناء حقيقي', 'Medium risk: not proven by a real build');
    }
    return ('🟢', 'خطر منخفض: البناء نجح والحقائق سليمة', 'Low risk: build passed and facts are clean');
  }
}

/// Why a PR is "big" enough for Claude's final review, or null when it is
/// small. Read from the same diff summary the report uses.
String? largeDiffReason(String diffText, {int maxFiles = 8, int maxLines = 400}) {
  var files = 0, lines = 0;
  for (final m in RegExp(
    r'^FILE: (.+?) \((\w+) \+(\d+) -(\d+)\)\s*$',
    multiLine: true,
  ).allMatches(diffText)) {
    files++;
    lines += int.parse(m.group(3)!) + int.parse(m.group(4)!);
  }
  if (files >= maxFiles) return 'the PR is large ($files files)';
  if (lines >= maxLines) return 'the PR is large ($lines changed lines)';
  return null;
}

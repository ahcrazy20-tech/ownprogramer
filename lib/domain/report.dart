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
    final b = StringBuffer(t('📋 تقرير التطبيق (من الحقائق مش من كلام الموديل):', '📋 App report (from facts, not from the model):'));
    b.writeln();
    if (prNumber != null) b.writeln('• PR #$prNumber');
    if (requests > 0) b.writeln(t('• طلبات للموديل: $requests', '• Model requests: $requests'));
    b.writeln(t('• الملفات: ${files.length} (+$added / -$removed)', '• Files: ${files.length} (+$added / -$removed)'));
    b.writeln(
      verification.isEmpty
          ? t('• البناء: لم يتم التحقق ببناء حقيقي', '• Build: NOT verified by a real build')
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
}

enum BacklogStatus { queued, running, prReady, needsDecision, failed }

class BacklogTask {
  const BacklogTask({
    required this.issueNumber,
    required this.title,
    this.status = BacklogStatus.queued,
    this.prNumber,
    this.note = '',
    this.tokensUsed = 0,
  });

  final int issueNumber;
  final String title;
  final BacklogStatus status;
  final int? prNumber;
  final String note;
  final int tokensUsed;

  BacklogTask copyWith({
    BacklogStatus? status,
    int? prNumber,
    String? note,
    int? tokensUsed,
  }) => BacklogTask(
    issueNumber: issueNumber,
    title: title,
    status: status ?? this.status,
    prNumber: prNumber ?? this.prNumber,
    note: note ?? this.note,
    tokensUsed: tokensUsed ?? this.tokensUsed,
  );
}

/// Generates a concise Morning Digest after an Overnight Backlog Autopilot run.
class MorningDigest {
  static String build(List<BacklogTask> tasks, {bool arabic = true}) {
    final ready = tasks.where((t) => t.status == BacklogStatus.prReady).toList();
    final decide = tasks
        .where((t) => t.status == BacklogStatus.needsDecision)
        .toList();
    final failed = tasks.where((t) => t.status == BacklogStatus.failed).toList();
    final totalTokens = tasks.fold<int>(0, (sum, t) => sum + t.tokensUsed);

    final buf = StringBuffer();
    if (arabic) {
      buf.writeln('🌅 **ملخص الصباح (Overnight Digest)**');
      buf.writeln('الإجمالي: ${tasks.length} مهمة · استهلاك: $totalTokens token');
      if (ready.isNotEmpty) {
        buf.writeln('\n✅ **جاهزة للمراجعة/التثبيت (${ready.length}):**');
        for (final t in ready) {
          buf.writeln('- #${t.issueNumber} ${t.title}${t.prNumber == null ? '' : ' → PR #${t.prNumber}'}');
        }
      }
      if (decide.isNotEmpty) {
        buf.writeln('\n⚠️ **تحتاج قرار (${decide.length}):**');
        for (final t in decide) {
          buf.writeln('- #${t.issueNumber} ${t.title}${t.note.isEmpty ? '' : ' (${t.note})'}');
        }
      }
      if (failed.isNotEmpty) {
        buf.writeln('\n❌ **فشلت (${failed.length}):**');
        for (final t in failed) {
          buf.writeln('- #${t.issueNumber} ${t.title}${t.note.isEmpty ? '' : ' (${t.note})'}');
        }
      }
      return buf.toString().trim();
    }

    buf.writeln('🌅 **Morning Digest**');
    buf.writeln('Total: ${tasks.length} task(s) · Tokens used: $totalTokens');
    if (ready.isNotEmpty) {
      buf.writeln('\n✅ **Ready (${ready.length}):**');
      for (final t in ready) {
        buf.writeln('- #${t.issueNumber} ${t.title}${t.prNumber == null ? '' : ' → PR #${t.prNumber}'}');
      }
    }
    if (decide.isNotEmpty) {
      buf.writeln('\n⚠️ **Needs Decision (${decide.length}):**');
      for (final t in decide) {
        buf.writeln('- #${t.issueNumber} ${t.title}${t.note.isEmpty ? '' : ' (${t.note})'}');
      }
    }
    if (failed.isNotEmpty) {
      buf.writeln('\n❌ **Failed (${failed.length}):**');
      for (final t in failed) {
        buf.writeln('- #${t.issueNumber} ${t.title}${t.note.isEmpty ? '' : ' (${t.note})'}');
      }
    }
    return buf.toString().trim();
  }
}

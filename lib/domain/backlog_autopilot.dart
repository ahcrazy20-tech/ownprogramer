import 'dart:convert';

enum BacklogStatus { queued, running, prReady, needsDecision, failed }

class BacklogTask {
  const BacklogTask({
    required this.issueNumber,
    required this.title,
    this.status = BacklogStatus.queued,
    this.prNumber,
    this.note = '',
    this.tokensUsed = 0,
    this.dependsOnIssue,
    this.priority = 0,
    this.maxRetries = 1,
    this.attempts = 0,
  });

  final int issueNumber;
  final String title;
  final BacklogStatus status;
  final int? prNumber;
  final String note;
  final int tokensUsed;

  /// Optional dependency: this task waits until [dependsOnIssue] is `prReady`.
  final int? dependsOnIssue;

  /// Higher priority runs first when multiple tasks are unblocked.
  final int priority;
  final int maxRetries;
  final int attempts;

  BacklogTask copyWith({
    BacklogStatus? status,
    int? prNumber,
    String? note,
    int? tokensUsed,
    int? dependsOnIssue,
    int? priority,
    int? maxRetries,
    int? attempts,
  }) => BacklogTask(
    issueNumber: issueNumber,
    title: title,
    status: status ?? this.status,
    prNumber: prNumber ?? this.prNumber,
    note: note ?? this.note,
    tokensUsed: tokensUsed ?? this.tokensUsed,
    dependsOnIssue: dependsOnIssue ?? this.dependsOnIssue,
    priority: priority ?? this.priority,
    maxRetries: maxRetries ?? this.maxRetries,
    attempts: attempts ?? this.attempts,
  );

  Map<String, dynamic> toJson() => {
    'issueNumber': issueNumber,
    'title': title,
    'status': status.name,
    'prNumber': prNumber,
    'note': note,
    'tokensUsed': tokensUsed,
    'dependsOnIssue': dependsOnIssue,
    'priority': priority,
    'maxRetries': maxRetries,
    'attempts': attempts,
  };

  factory BacklogTask.fromJson(Map<String, dynamic> j) => BacklogTask(
    issueNumber: j['issueNumber'] as int,
    title: (j['title'] as String?) ?? '',
    status: BacklogStatus.values.firstWhere(
      (s) => s.name == j['status'],
      orElse: () => BacklogStatus.queued,
    ),
    prNumber: j['prNumber'] as int?,
    note: (j['note'] as String?) ?? '',
    tokensUsed: (j['tokensUsed'] as int?) ?? 0,
    dependsOnIssue: j['dependsOnIssue'] as int?,
    priority: (j['priority'] as int?) ?? 0,
    maxRetries: (j['maxRetries'] as int?) ?? 1,
    attempts: (j['attempts'] as int?) ?? 0,
  );
}

/// Serialization and dependency-aware scheduling for Overnight Backlog Autopilot.
class BacklogQueueCodec {
  static String encode(List<BacklogTask> tasks) =>
      jsonEncode([for (final t in tasks) t.toJson()]);

  static List<BacklogTask> decode(String raw) {
    if (raw.trim().isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return [
        for (final item in list)
          BacklogTask.fromJson(Map<String, dynamic>.from(item as Map)),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Picks the highest-priority queued task whose dependency (if any) is
  /// already `prReady`.
  static BacklogTask? nextRunnableTask(List<BacklogTask> tasks) {
    final completed = {
      for (final t in tasks)
        if (t.status == BacklogStatus.prReady) t.issueNumber,
    };
    final ready = [
      for (final t in tasks)
        if (t.status == BacklogStatus.queued &&
            t.attempts < t.maxRetries &&
            (t.dependsOnIssue == null || completed.contains(t.dependsOnIssue)))
          t,
    ];
    if (ready.isEmpty) return null;
    ready.sort((a, b) => b.priority.compareTo(a.priority));
    return ready.first;
  }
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
          buf.writeln(
            '- #${t.issueNumber} ${t.title}${t.prNumber == null ? '' : ' → PR #${t.prNumber}'}',
          );
        }
      }
      if (decide.isNotEmpty) {
        buf.writeln('\n⚠️ **تحتاج قرار (${decide.length}):**');
        for (final t in decide) {
          buf.writeln(
            '- #${t.issueNumber} ${t.title}${t.note.isEmpty ? '' : ' (${t.note})'}',
          );
        }
      }
      if (failed.isNotEmpty) {
        buf.writeln('\n❌ **فشلت (${failed.length}):**');
        for (final t in failed) {
          buf.writeln(
            '- #${t.issueNumber} ${t.title}${t.note.isEmpty ? '' : ' (${t.note})'}',
          );
        }
      }
      return buf.toString().trim();
    }

    buf.writeln('🌅 **Morning Digest**');
    buf.writeln('Total: ${tasks.length} task(s) · Tokens used: $totalTokens');
    if (ready.isNotEmpty) {
      buf.writeln('\n✅ **Ready (${ready.length}):**');
      for (final t in ready) {
        buf.writeln(
          '- #${t.issueNumber} ${t.title}${t.prNumber == null ? '' : ' → PR #${t.prNumber}'}',
        );
      }
    }
    if (decide.isNotEmpty) {
      buf.writeln('\n⚠️ **Needs Decision (${decide.length}):**');
      for (final t in decide) {
        buf.writeln(
          '- #${t.issueNumber} ${t.title}${t.note.isEmpty ? '' : ' (${t.note})'}',
        );
      }
    }
    if (failed.isNotEmpty) {
      buf.writeln('\n❌ **Failed (${failed.length}):**');
      for (final t in failed) {
        buf.writeln(
          '- #${t.issueNumber} ${t.title}${t.note.isEmpty ? '' : ' (${t.note})'}',
        );
      }
    }
    return buf.toString().trim();
  }
}

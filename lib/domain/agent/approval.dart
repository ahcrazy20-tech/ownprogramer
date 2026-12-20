import '../../core/line_diff.dart';

class FileChange {
  FileChange({required this.path, this.oldText, this.newText})
    : diff = lineDiff(oldText, newText);
  final String path;
  final String? oldText;
  final String? newText;
  final DiffResult diff;

  /// Most of an existing sizeable file is replaced.
  bool get rewritesMost {
    if (oldText == null || newText == null) return false;
    final old = diff.removed;
    final total = '\n'.allMatches(oldText!).length + 1;
    return total > 30 && old > total * 0.8;
  }

  bool get isCreate => oldText == null && newText != null;
  bool get isDelete => newText == null;
}

/// What the user is asked to approve before a commit happens.
class ApprovalRequest {
  ApprovalRequest({
    required this.branch,
    required this.commitMessage,
    required this.changes,
    this.outOfScope = const [],
    this.guardWarnings = const [],
  });

  /// Safety limits the agent hit twice for the same file. The first hit makes
  /// it retry with a smaller change; the second asks the user ("allow once").
  final List<String> guardWarnings;

  /// Existing files the agent edits without having read them or the plan
  /// mentioning them (diff guard).
  final List<String> outOfScope;
  final String branch;
  final String commitMessage;
  final List<FileChange> changes;

  int get totalAdded => changes.fold(0, (a, c) => a + c.diff.added);
  int get totalRemoved => changes.fold(0, (a, c) => a + c.diff.removed);

  /// Reasons this change needs an extra, explicit confirmation.
  List<String> get riskReasons => [
    if (changes.any((c) => c.isDelete)) 'deletesFiles',
    if (changes.length > 10) 'manyFiles',
    if (outOfScope.isNotEmpty) 'unrelatedFiles',
    if (guardWarnings.isNotEmpty) 'guardOverride',
    if (changes.any((c) => c.rewritesMost)) 'rewritesFile',
    if (totalAdded + totalRemoved > 500) 'largeChange',
    if (changes.any((c) => c.path.startsWith('.github/workflows/')))
      'touchesWorkflows',
  ];

  bool get isRisky => riskReasons.isNotEmpty;
}

typedef ApprovalHandler = Future<bool> Function(ApprovalRequest request);

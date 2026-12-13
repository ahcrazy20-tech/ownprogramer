import '../../core/line_diff.dart';

class FileChange {
  FileChange({required this.path, this.oldText, this.newText})
      : diff = lineDiff(oldText, newText);
  final String path;
  final String? oldText;
  final String? newText;
  final DiffResult diff;

  bool get isCreate => oldText == null && newText != null;
  bool get isDelete => newText == null;
}

/// What the user is asked to approve before a commit happens.
class ApprovalRequest {
  ApprovalRequest({
    required this.branch,
    required this.commitMessage,
    required this.changes,
  });
  final String branch;
  final String commitMessage;
  final List<FileChange> changes;

  int get totalAdded => changes.fold(0, (a, c) => a + c.diff.added);
  int get totalRemoved => changes.fold(0, (a, c) => a + c.diff.removed);

  /// Reasons this change needs an extra, explicit confirmation.
  List<String> get riskReasons => [
        if (changes.any((c) => c.isDelete)) 'deletesFiles',
        if (changes.length > 10) 'manyFiles',
        if (totalAdded + totalRemoved > 500) 'largeChange',
        if (changes.any((c) => c.path.startsWith('.github/workflows/')))
          'touchesWorkflows',
      ];

  bool get isRisky => riskReasons.isNotEmpty;
}

typedef ApprovalHandler = Future<bool> Function(ApprovalRequest request);

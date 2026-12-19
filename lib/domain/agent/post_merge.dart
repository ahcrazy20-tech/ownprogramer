import '../entities.dart';

enum PostMergeResult { healthy, broken, unknown, cancelled }

/// Watches CI of the default branch after a merge. A merge that turns the
/// default branch red is reported at once so the user can roll it back with
/// one tap. Like [AutoMerger], one early reading is not trusted.
class PostMergeWatcher {
  PostMergeWatcher({
    required this.fetch,
    this.delay = _noDelay,
    this.isCancelled,
    this.maxPolls = 60,
    this.successPolls = 2,
    this.nonePolls = 6,
  });

  /// CI state of the merge commit on the default branch.
  final Future<CiState> Function() fetch;
  final Future<void> Function() delay;
  final bool Function()? isCancelled;
  final int maxPolls;
  final int successPolls;
  final int nonePolls;

  static Future<void> _noDelay() async {}

  Future<PostMergeResult> run() async {
    var ok = 0;
    var none = 0;
    for (var i = 0; i < maxPolls; i++) {
      if (isCancelled?.call() ?? false) return PostMergeResult.cancelled;
      final CiState ci;
      try {
        ci = await fetch();
      } catch (_) {
        return PostMergeResult.unknown;
      }
      switch (ci) {
        case CiState.failure:
          return PostMergeResult.broken;
        case CiState.success:
          none = 0;
          if (++ok >= successPolls) return PostMergeResult.healthy;
        case CiState.none:
          ok = 0;
          if (++none >= nonePolls) return PostMergeResult.unknown;
        case CiState.pending:
          ok = 0;
          none = 0;
      }
      await delay();
    }
    return PostMergeResult.unknown;
  }
}

import '../entities.dart';

enum AutoMergeResult { merged, alreadyMerged, ciFailed, timedOut, cancelled }

/// Waits for CI on a PR and merges it. A single early "success" or "no checks"
/// is not trusted: GitHub registers check runs a few seconds after a push, so
/// the state must stay the same over several polls first.
class AutoMerger {
  AutoMerger({
    required this.fetch,
    required this.merge,
    this.delay = _noDelay,
    this.isCancelled,
    this.maxPolls = 45,
    this.successPolls = 2,
    this.nonePolls = 4,
  });

  /// Latest (merged?, CI state of the PR head).
  final Future<(bool, CiState)> Function() fetch;
  final Future<void> Function() merge;
  final Future<void> Function() delay;
  final bool Function()? isCancelled;
  final int maxPolls;
  final int successPolls;
  final int nonePolls;

  static Future<void> _noDelay() async {}

  Future<AutoMergeResult> run() async {
    var stableSuccess = 0;
    var stableNone = 0;
    for (var i = 0; i < maxPolls; i++) {
      if (isCancelled?.call() ?? false) return AutoMergeResult.cancelled;
      final (merged, ci) = await fetch();
      if (merged) return AutoMergeResult.alreadyMerged;
      switch (ci) {
        case CiState.failure:
          return AutoMergeResult.ciFailed;
        case CiState.success:
          stableNone = 0;
          if (++stableSuccess >= successPolls) {
            await merge();
            return AutoMergeResult.merged;
          }
        case CiState.none:
          stableSuccess = 0;
          if (++stableNone >= nonePolls) {
            await merge();
            return AutoMergeResult.merged;
          }
        case CiState.pending:
          stableSuccess = 0;
          stableNone = 0;
      }
      await delay();
    }
    return AutoMergeResult.timedOut;
  }
}

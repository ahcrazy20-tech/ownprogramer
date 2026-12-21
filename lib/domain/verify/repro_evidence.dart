import 'test_report.dart';

enum ReproVerdict {
  /// Failed before the fix, passes after: the strongest evidence.
  proven,

  /// The test already passed on the old code: it does not reproduce the bug.
  notReproduced,

  /// The test still fails with the fix.
  stillFailing,

  /// Could not be measured (nothing ran, build error before and after, ...).
  inconclusive,
}

/// Result of running the same test on the old code and on the fix.
class ReproEvidence {
  const ReproEvidence({
    required this.testPath,
    required this.before,
    required this.after,
  });

  final String testPath;
  final TestReport before;
  final TestReport after;

  ReproVerdict get verdict {
    if (after.red) return ReproVerdict.stillFailing;
    if (!after.allPassed) return ReproVerdict.inconclusive;
    if (before.failed > 0 && before.ran) return ReproVerdict.proven;
    if (before.loadError) return ReproVerdict.inconclusive;
    if (before.allPassed) return ReproVerdict.notReproduced;
    return ReproVerdict.inconclusive;
  }

  bool get proven => verdict == ReproVerdict.proven;

  /// Instruction for the worker after a verify_fix run.
  String advice() => switch (verdict) {
        ReproVerdict.proven =>
          'VERIFIED: `$testPath` fails on the old code (${before.summary()}) and passes with your fix (${after.summary()}). You can open the PR.',
        ReproVerdict.notReproduced =>
          'NOT REPRODUCED: `$testPath` already passes on the old code (${before.summary()}), so it does not catch the bug. Rewrite the test so it fails without your fix (assert the buggy behaviour), commit it, and run verify_fix again.',
        ReproVerdict.stillFailing =>
          'STILL FAILING with your fix: ${after.summary()}. Read the failure (run_sandbox with the same test, or get_run_logs), fix the code, then run verify_fix again.',
        ReproVerdict.inconclusive =>
          'INCONCLUSIVE: before = ${before.summary()}; after = ${after.summary()}. Make sure the test file path is right and the tests build, then run verify_fix again.',
      };

  /// Block for the PR description.
  String prLine() => switch (verdict) {
        ReproVerdict.proven =>
          '✅ Reproduced and fixed: `$testPath` fails on the old code (${before.summary()}) and passes after the fix (${after.summary()}).',
        ReproVerdict.notReproduced =>
          '⚠️ `$testPath` passes on the old code too, so it does not prove the fix.',
        ReproVerdict.stillFailing =>
          '❌ `$testPath` still fails after the fix: ${after.summary()}.',
        ReproVerdict.inconclusive =>
          '⚠️ Fix verification inconclusive for `$testPath` (before: ${before.summary()}; after: ${after.summary()}).',
      };
}

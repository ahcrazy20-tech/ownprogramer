import '../entities.dart';

enum CiFixOutcome { fixed, exhausted, cancelled, noErrors }

/// Zero-touch autonomous loop: watches a PR's CI status, extracts the first
/// real errors on failure, triggers a targeted AI fix turn, and repeats until
/// CI turns green or [maxAttempts] is reached.
class CiFixLoop {
  CiFixLoop({
    required this.fetchCi,
    required this.fetchErrors,
    required this.runFixTurn,
    required this.delay,
    this.isCancelled,
    this.onProgress,
    this.maxAttempts = 3,
    this.maxPollsPerAttempt = 24,
  });

  final Future<CiState> Function() fetchCi;
  final Future<List<String>> Function() fetchErrors;
  final Future<void> Function(String prompt, int attempt) runFixTurn;
  final Future<void> Function() delay;
  final bool Function()? isCancelled;
  final void Function(String status)? onProgress;
  final int maxAttempts;
  final int maxPollsPerAttempt;

  static String buildFixPrompt({
    required int prNumber,
    required List<String> errors,
    required int attempt,
    required int maxAttempts,
    bool arabic = true,
  }) {
    final bullets = errors.take(6).map((e) => '- $e').join('\n');
    if (arabic) {
      return 'إصلاح تلقائي للـ CI على PR #$prNumber (محاولة $attempt/$maxAttempts).\n'
          'أول أخطاء ظهرت:\n$bullets\n'
          'أصلح السبب الجذري لأول خطأ بدقة بأقل تعديل ممكن واعمل commit على نفس الفرع.';
    }
    return 'Autonomous CI fix for PR #$prNumber (attempt $attempt/$maxAttempts).\n'
        'First errors:\n$bullets\n'
        'Fix the root cause of the first error with minimal changes and commit to the same branch.';
  }

  Future<CiFixOutcome> run({
    required int prNumber,
    bool arabic = true,
  }) async {
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      if (isCancelled?.call() == true) return CiFixOutcome.cancelled;
      final ci = await _waitForResult();
      if (isCancelled?.call() == true) return CiFixOutcome.cancelled;
      if (ci == CiState.success) {
        onProgress?.call('CI passed on attempt ${attempt - 1}.');
        return CiFixOutcome.fixed;
      }
      if (ci != CiState.failure) {
        return CiFixOutcome.exhausted;
      }
      final errors = await fetchErrors();
      if (errors.isEmpty) {
        onProgress?.call('CI failed but no error lines were found.');
        return CiFixOutcome.noErrors;
      }
      onProgress?.call('Fixing CI failure ($attempt/$maxAttempts)…');
      await runFixTurn(
        buildFixPrompt(
          prNumber: prNumber,
          errors: errors,
          attempt: attempt,
          maxAttempts: maxAttempts,
          arabic: arabic,
        ),
        attempt,
      );
    }

    // Final check after the last fix attempt.
    final finalCi = await _waitForResult();
    if (isCancelled?.call() == true) return CiFixOutcome.cancelled;
    return finalCi == CiState.success
        ? CiFixOutcome.fixed
        : CiFixOutcome.exhausted;
  }

  Future<CiState> _waitForResult() async {
    for (var i = 0; i < maxPollsPerAttempt; i++) {
      if (isCancelled?.call() == true) return CiState.none;
      final ci = await fetchCi();
      if (ci == CiState.success || ci == CiState.failure) return ci;
      await delay();
    }
    return CiState.pending;
  }
}

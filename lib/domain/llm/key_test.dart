import 'dart:async';

import '../../core/errors.dart';
import '../chat.dart';
import 'llm_provider.dart';

enum KeyTestStatus {
  works,
  slow,
  badKey,
  noBalance,
  rateLimit,
  upstream,
  wrongModel,
  error,
}

class KeyTestResult {
  const KeyTestResult(this.status, [this.detail = '']);
  final KeyTestStatus status;
  final String detail;
  bool get ok => status == KeyTestStatus.works;
}

/// Sends one tiny request through [provider] (built for a single key) and
/// maps the outcome to a reason the user can act on.
Future<KeyTestResult> testProvider(
  LlmProvider provider, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  try {
    await provider
        .stream(
          systemPrompt: 'Reply with the single word OK.',
          messages: [ChatMessage.user('ping')],
          tools: const [],
        )
        .firstWhere((c) => c is TextChunk || c is StopChunk || c is UsageChunk)
        .timeout(timeout);
    return const KeyTestResult(KeyTestStatus.works);
  } on TimeoutException {
    // Free endpoints (NVIDIA Build) queue requests; no answer is not an error.
    return KeyTestResult(
      KeyTestStatus.slow,
      'No answer within ${timeout.inSeconds}s',
    );
  } on LlmAuthException catch (e) {
    return KeyTestResult(KeyTestStatus.badKey, e.message);
  } on QuotaException catch (e) {
    return KeyTestResult(
      e.upstream
          ? KeyTestStatus.upstream
          : e.daily
          ? KeyTestStatus.noBalance
          : KeyTestStatus.rateLimit,
      e.message,
    );
  } on LlmException catch (e) {
    final m = e.message.toLowerCase();
    final wrong = e.statusCode == 404 ||
        m.contains('model') && (m.contains('not found') || m.contains('does not exist') || m.contains('invalid'));
    return KeyTestResult(
      wrong ? KeyTestStatus.wrongModel : KeyTestStatus.error,
      e.message,
    );
  } catch (e) {
    return KeyTestResult(KeyTestStatus.error, e.toString());
  }
}

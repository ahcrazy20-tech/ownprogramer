/// Base class for all errors surfaced to the UI.
class AppException implements Exception {
  AppException(this.message);
  final String message;
  @override
  String toString() => message;
}

class GitHubException extends AppException {
  GitHubException(super.message, {this.statusCode});
  final int? statusCode;
}

class GitHubAuthException extends GitHubException {
  GitHubAuthException(super.message) : super(statusCode: 401);
}

class GitHubNotFoundException extends GitHubException {
  GitHubNotFoundException(super.message) : super(statusCode: 404);
}

class RateLimitException extends GitHubException {
  RateLimitException(super.message, {this.resetAt, this.retryAfter})
    : super(statusCode: 429);
  final DateTime? resetAt;
  final Duration? retryAfter;
}

/// Thrown when something tries to write to the default branch.
class ProtectedBranchException extends AppException {
  ProtectedBranchException(String branch)
    : super(
        'Refusing to write to protected branch "$branch". '
        'Create an ai/<task> branch first.',
      );
}

class LlmException extends AppException {
  LlmException(super.message, {this.statusCode});
  final int? statusCode;
}

/// 429 / quota exhausted from an AI provider.
class QuotaException extends LlmException {
  QuotaException(
    super.message, {
    this.retryAfter,
    this.daily = false,
    this.upstream = false,
  })
    : super(statusCode: 429);
  final Duration? retryAfter;

  /// The daily quota (or the balance) is used up: waiting a minute will not
  /// help, so the next key / model must be used. False = per-minute limit.
  final bool daily;

  /// The 429 came from the model's upstream host (OpenRouter "Provider
  /// returned error"), not from this key's own limits.
  final bool upstream;
}

class LlmAuthException extends LlmException {
  LlmAuthException(super.message) : super(statusCode: 401);
}

/// The request is bigger than the model/provider accepts (HTTP 413, or a
/// per-minute token limit lower than the request itself). Retrying the same
/// request can never work: it must be shrunk or sent to another model.
class ContextTooLargeException extends LlmException {
  ContextTooLargeException(super.message, {this.limitTokens, this.requestedTokens})
      : super(statusCode: 413);
  final int? limitTokens;
  final int? requestedTokens;
}

/// Connection dropped or timed out while talking to an AI provider.
class LlmNetworkException extends LlmException {
  LlmNetworkException(super.message);
}

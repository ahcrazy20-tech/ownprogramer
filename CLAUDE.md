# RepoPilot – project conventions

Flutter (Dart 3, Material 3) Android app. Code and comments are in English; the UI is Arabic (default, RTL) and English.

## Architecture
- `lib/domain`: entities, `LlmProvider` interface, tool definitions, `ToolExecutor`, `AgentLoop`. No Flutter UI imports.
- `lib/data`: `GitHubService` (dio), LLM providers, storage, updater, notifications.
- `lib/presentation`: Riverpod + widgets. `lib/app`: theme, settings, providers, localization.
- Adding a model backend = one new class implementing `LlmProvider` (see `GeminiProvider`).

## Hard rules
- The worker never commits to the default branch: tasks use `ai/<name>` branches plus a PR (`GitHubService.commitFiles` throws `ProtectedBranchException`).
- Every write needs user approval (`ApprovalRequest`); `SecretScanner` blocks commits that contain credentials.
- Secrets live only in `flutter_secure_storage`. Never hardcode or log them; log through `logInfo` (redacts).
- Max 15 tool calls per user message; auto-fix retries are capped at 3.
- Strings go through `lib/app/l10n.dart` (both `ar` and `en`).

## Quality gates
- `flutter analyze` must be clean and `flutter test` green before merging.
- New logic in domain/data needs a unit test (mock HTTP through a fake Dio adapter, see `test/support`).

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

## Claude supervisor (workflow `.github/workflows/claude.yml`)
- `@claude` comments run Claude Code via `anthropics/claude-code-action` using the `CLAUDE_CODE_OAUTH_TOKEN` secret (Pro subscription). Keep runs cheap: Sonnet, `--max-turns 12`, 20-minute timeout.
- Issues titled "Supervisor feedback: ..." come from the app's supervisor loop: Claude reviewed a PR opened by RepoPilot and reported problems in the app's own behaviour. Fix the cause with a minimal change, add a test in `test/`, keep `flutter analyze` and `flutter test` green, open a PR and do not merge it.
- The run trace in PR bodies is built from `SessionState.trace` (`lib/domain/tools/tool_executor.dart`); keep it free of secrets and file contents.

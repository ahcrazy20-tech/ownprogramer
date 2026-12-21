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

## Safe edits (structural guards, `lib/domain/tools/edit_guards.dart`)
- Existing files are changed with `edit_file` (search/replace patches). `create_or_update_files` is for new files; overwriting an existing file over 60 lines is rejected.
- A change that removes more than 30% of an existing file (40+ lines) is rejected. New files are never limited.
- Removed/renamed public declarations are searched for in the repo; if still used the commit is blocked (also on delete_file).
- Big tasks (new app, explicit rewrite, leader says `SIZE: big`) relax the size/deletion limits via `SessionState.allowLargeChange`; the symbol check and honest verification always apply.
- After each turn the orchestrator re-checks the PR diff with `DiffFacts`; blockers (huge deletions, truncated diff, removed symbols still used) send the worker back without a model opinion, and a rejected review blocks the in-app merge.
- CI analysis (`get_run_status`/`get_run_logs`) names the failing step, steps that never ran, and whether the default branch also fails.
- New identifiers an edit starts using must be defined/imported somewhere (file, task, or repo search) or the commit is rejected.
- `open_pull_request` is refused while any `edit_file` failed (`SessionState.failedEdits`); the leader checks the PR description against the diff.
- In-app merge (and auto-merge) is blocked when the latest CI run failed before compile/tests ran (`jobsNeverBuilt`).
- Build gate (`_buildGate`): `open_pull_request` needs CI to have built the branch and passed. A branch failing the same step as the default branch (baseline) is allowed but marked NOT verified; no CI = hint once then "NOT verified". The PR body carries a Verification line; fix loop capped at 3.
- At the start of each chat the app checks whether the default branch already fails CI and warns the user (offer: fix CI setup first).
- The app posts a final report (`TurnReport`) from facts after every turn with commits; reviewers get CI facts too. Merge is blocked while CI is red (unless baseline was already broken).
- `edit_file` matching is whitespace tolerant and failed matches show the closest lines; edits that unbalance brackets or break JSON are rejected. Groq-size (<12K request limit) models are skipped as workers for non-light tasks.
- CI failures show the FIRST real errors (`extractFirstErrors`) to the worker; the gate also compares with the default branch: same errors = baseline, an earlier failing stage (e.g. plugin resolution where main reached compile) = regression and the PR is refused.
- Dependency/plugin/version lines in build files may only change when a CI error, the plan or the user's request names them, and new versions must exist in Maven Central / Google / Gradle Plugin Portal / pub.dev (`VersionChecker`; offline = no block).
- The final report lists edits that were committed and then undone.
- Fewer requests per task: after the leader's plan the app pre-reads the files the plan names (`planFiles`, orchestrator `preload`) and gives them to the worker; `edit_file` takes a `files` list (all-or-nothing, one commit); the report shows the number of model requests and the app warns before a task when the worker's daily quota is nearly spent.
- The app report starts with a risk badge (🟢/🟡/🔴) computed only from facts (build result, failed edits, review verdicts, guard facts, undone edits).

## Platform scope (`lib/domain/platform_scope.dart`)
- A user limit such as "Android only" is detected (`detectPlatformScope`, Arabic/English, negations like "no ios" ignored) and kept in `SessionState.platformScope` for the whole chat.
- With a scope, the build gate, `check_branch_ci`, the failure/baseline comparison, the start-of-chat baseline warning and the merge CI check only count workflows of that platform (and platform-neutral ones, via `classifyWorkflow`); other platforms' CI is ignored and never reported as a problem.
- The scope is persisted per repo in the repo notes (`Platform scope: android only`, `scopeFromNotes`) and loaded at the start of every chat, so a short "continue" keeps it.
- Workflow files outside `.github/workflows/` (e.g. `workflows/build-apk.yml`, `findMisplacedWorkflows`) are never run by GitHub: the app tells the worker (system prompt FACTS + build gate message) to move them instead of writing new ones.
- `open_pull_request` refuses once when the title/description names files that are not in the PR's committed paths (`filesClaimedButNotChanged`); the PR body always lists the real "Files changed".
- No CI for the scoped platform = the PR is refused (up to 4 times) and the worker gets `androidWorkflowTemplate` to add `.github/workflows/build-android.yml`; only after that does it fall back to a PR marked NOT verified.

## Cloud agent (`lib/domain/cloud`, `lib/data/github/cloud_agent_service.dart`)
- Menu "Run in the cloud": installs `.github/workflows/repopilot-agent.yml` + `.github/repopilot/agent.py` in the target repo through a PR, uploads the model key as the encrypted Actions secret `REPOPILOT_LLM_KEY` (sealed box via pinenacl; never committed or logged), dispatches the workflow and opens a PR for the pushed `ai/cloud-*` branch with the real build result.
- The agent script is stdlib-only Python; its source is `tool/cloud_agent/agent.py` and `agent_script.dart` must stay identical (a test checks it). The script cannot touch `.github/` or `.git`, strips secrets from command env, and never claims a build result it did not run.
- A short "merge" / "ادمج" message in the chat is handled by the app (`isMergeRequest`, `_handleMergeRequest`): finds the open PR, refuses while CI is pending or the guards block, else merges and says so. The worker has no merge tool.

## Never end a turn silently
- Providers turn `finishReason`/`finish_reason` into `StopChunk(StopReason)` (length, blocked, malformed). `AgentLoop` retries cut-off, malformed or empty replies up to `maxRecoveries` (2) with a hidden instruction, then emits `AgentStopped`, which the chat shows as a localized note. Gemini sends an explicit `maxOutputTokens`.
- `HistoryCompactor` also shrinks older tool results inside the current turn once they exceed 60K characters (newest 3 stay whole).
- The session trace records every request and token count; the chat menu "Run steps" screen (`trace_screen.dart`, `run_trace.dart`) shows it.
- Read-only helper tools: `read_files`, `file_outline`, `get_pr_diff`, `list_pr_comments`, `git_log`.

## Quality gates
- `flutter analyze` must be clean and `flutter test` green before merging.
- New logic in domain/data needs a unit test (mock HTTP through a fake Dio adapter, see `test/support`).

## Claude supervisor (workflow `.github/workflows/claude.yml`)
- `@claude` comments run Claude Code via `anthropics/claude-code-action` using the `CLAUDE_CODE_OAUTH_TOKEN` secret (Pro subscription). Keep runs cheap: Sonnet, `--max-turns 12`, 20-minute timeout.
- Issues titled "Supervisor feedback: ..." come from the app's supervisor loop: Claude reviewed a PR opened by RepoPilot and reported problems in the app's own behaviour. Fix the cause with a minimal change, add a test in `test/`, keep `flutter analyze` and `flutter test` green, open a PR and do not merge it.
- The run trace in PR bodies is built from `SessionState.trace` (`lib/domain/tools/tool_executor.dart`); keep it free of secrets and file contents.

## Chat internals, resume and metrics
- `chat_controller.dart` keeps orchestration only. State classes live in `chat_state.dart`, repo lookups in `repo_context.dart`, model selection in `provider_selection.dart`. Add new helpers there, not back into the controller.
- The chat and its working branch/PR are saved after every message (`_saveProgress`); `historyInterrupted` drives the "Resume task" card after a restart.
- Each task with a report is recorded in `TaskStatsStore` (risk level + request count) and shown on the usage screen.
- `claudeAutoReview` also asks Claude to review large PRs (`largeDiffReason`: 8+ files or 400+ lines).
- `test/e2e_task_test.dart` runs a scripted model through AgentLoop + ToolExecutor + a fake GitHub; extend it when a real failure is found.

## Code navigation, security, schedules and lessons
- `find_references` / `go_to_definition` (`lib/domain/repomap/code_nav.dart`) read up to 150 source files once per ref (`SessionState.sourceCache`); files written in the task shadow the repo copy.
- Test-first: `isBugFixRequest` + `treeHasTests` set `SessionState.requireTest`; `open_pull_request` is refused once if no committed path is a test file (`lib/domain/test_first.dart`).
- `check_dependencies` scans lockfiles through OSV (`lib/domain/security`, `lib/data/security`); offline never blocks.
- After an in-app merge `PostMergeWatcher` watches CI of the merge commit; a red default branch posts a warning and exposes the one-tap rollback.
- Issues tab and "Apply review comments" build prompts in `lib/domain/issue_task.dart`; scheduled tasks (`lib/domain/cloud/scheduled_task.dart`) are daily/weekly only and neutralise `{{ }}` in the task text.
- Closed-unmerged `ai/` PRs become repo notes once (`lib/domain/pr_lessons.dart`); the PR screen can open the successful run with an APK artifact (`ApkPreview`).

## Verification, deeper reasoning and autonomy
- Sandbox (`lib/domain/verify`, workflow `repopilot-sandbox.yml`, read-only token, no secrets): `run_sandbox` (test/analyze/script), `simulate_edit` (new analyzer errors an edit would cause), `verify_fix` (same test fails on the default branch, passes on the branch; evidence goes into the PR body), `probe_app_crash` (emulator crawl, needs the screenshot workflow with `repopilot-crawl-v1`).
- Skeptic (`agent/skeptic.dart`): after reviews approve, another model writes attack tests, the sandbox runs them, only failing ones go back to the worker. `plan_tree` keeps a task tree and replans only a failed node.
- Parallel cloud runs (`data/github/cloud_swarm.dart`): contest (best of 3 models, tests decide) and team (lead splits by disjoint file ownership, branches merged into `ai/team-*`, one PR). They need the cloud workflow with `run-name:` and `open_pr:`; the app opens an upgrade PR when missing. The agent opens its own PR (assigned to and review-requested from the person who ran it) unless `open_pr` is false.
- Weekly `self-improve.yml` runs `tool/self_improve.dart` (`domain/self_improve/analysis.dart`): repeated failure categories in `ai/` PRs become rules in `assets/learned_rules.json`, added to the worker prompt after a human reviews the PR. Model order is never changed automatically.

## Provider keys
- Every provider family in `ModelConfig.keyFamilies` (gemini, openrouter, groq, zai, moonshot, nvidia) has up to 4 key slots (`family`, `family#2..#4`); `KeyRotatingProvider` moves to the next key of the SAME model on 429/5xx, always trying the first key first. A per-minute limit parks a key for the `retry-after` (default 60 s) and the provider waits (max 70 s) rather than leave the model; a daily limit / empty balance (`QuotaException.daily`) parks it until the next UTC day, and only when every key is out for the day does the loop fall back to another model. Settings has a per-key test button (`domain/llm/key_test.dart`).
- Code-changing tasks: short continuations inherit the previous tier (`classifyInContext`), leader + test-first are forced on, `ModelConfig.lightOnly` models never run them, and existing test files cannot be edited unread, shrunk or deleted unless the user asks (`testFileProblem`).

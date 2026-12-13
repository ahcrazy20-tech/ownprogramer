import '../entities.dart';

/// Where RepoPilot's own code lives: supervisor feedback becomes issues here.
const kAppRepo = RepoRef('ahcrazy20-tech', 'ownprogramer', 'main');

/// Everything the "Claude supervisor" feature writes to GitHub: the review
/// request, the workflow file for a repo, and the feedback issue for the app.
class Supervisor {
  Supervisor._();

  static const feedbackHeading = '## RepoPilot feedback';
  static const workflowPath = '.github/workflows/claude.yml';

  /// Rolling log of what the agent did in this chat, rendered for Claude.
  static String renderTrace(List<String> events, {int maxChars = 12000}) {
    if (events.isEmpty) return '(no events recorded)';
    final lines = <String>[];
    var total = 0;
    // Keep the newest events when the trace is long.
    for (final e in events.reversed) {
      total += e.length + 1;
      if (total > maxChars) {
        lines.add('... (older events omitted)');
        break;
      }
      lines.add(e);
    }
    return lines.reversed.join('\n');
  }

  /// The `@claude` comment that asks for a review of an app-opened PR.
  static String reviewRequest({
    required String repo,
    required int pr,
    required String reason,
    required String trace,
    required String appVersion,
    required bool isAppRepo,
  }) {
    return '''
@claude please review this pull request, which was opened by **RepoPilot** (an Android app where an AI "worker" model edits repos through tools, supervised by a "leader" model).
Why you were asked: $reason

1. Review the diff for real bugs, broken builds, missing requirements and risky edits. If a bug is clear and small, fix it with a commit on this PR's branch. Do not refactor or restyle.
2. Read the run trace below. It shows what RepoPilot's agent did: plan, tool calls, errors, guard warnings, model switches.
3. End your reply with a section titled exactly `$feedbackHeading` ${isAppRepo ? '' : '(this section may be posted publicly, so do not copy private code or names from this repo into it) '}listing problems caused by RepoPilot's own behaviour (for example wasted tool calls, wrong plans, ignored instructions, false guard warnings, context/limit errors) and a concrete suggestion for each. If there are none, write "none".

Keep it short and economical.

<details><summary>RepoPilot run trace (app $appVersion, $repo PR #$pr)</summary>

```
$trace
```

</details>''';
  }

  /// Pulls the feedback section out of Claude's review comment.
  static String? extractFeedback(String commentBody) {
    final i = commentBody.indexOf(feedbackHeading);
    if (i < 0) return null;
    var text = commentBody.substring(i + feedbackHeading.length).trim();
    final next = RegExp(r'^#{1,2} ', multiLine: true).firstMatch(text);
    if (next != null) text = text.substring(0, next.start).trim();
    if (text.isEmpty || text.toLowerCase().startsWith('none')) return null;
    return text;
  }

  /// Replaces private repo names before text goes into the public app repo.
  static String redact(String text, String repoFullName) =>
      text.replaceAll(repoFullName, '<repo>');

  static String feedbackIssueBody({
    required String feedback,
    required String sourceRepo,
    required bool sourceIsPublicApp,
  }) {
    final src = sourceIsPublicApp ? sourceRepo : '<another repo>';
    return '''
@claude This issue was created from RepoPilot's supervisor loop. While reviewing a PR in $src, Claude reported these problems in RepoPilot's own behaviour:

${redact(feedback, sourceRepo)}

Please fix the cause in this repository with a minimal change:
- Follow CLAUDE.md. Add or adjust a test in `test/` for the fixed behaviour.
- `flutter analyze` must be clean and `flutter test` green.
- Open a pull request; do not merge it. If the report is not a real app problem, reply with why and close nothing.
''';
  }

  /// Workflow committed into a repo to let `@claude` comments run Claude.
  /// Economical by design: Sonnet, few turns, one run at a time, time limit.
  static const workflowYaml = r'''name: Claude supervisor

on:
  issue_comment:
    types: [created]
  pull_request_review_comment:
    types: [created]
  issues:
    types: [opened]

concurrency:
  group: claude-${{ github.event.issue.number || github.event.pull_request.number || github.run_id }}
  cancel-in-progress: false

jobs:
  claude:
    if: >
      (github.event_name == 'issue_comment' && contains(github.event.comment.body, '@claude')) ||
      (github.event_name == 'pull_request_review_comment' && contains(github.event.comment.body, '@claude')) ||
      (github.event_name == 'issues' && contains(github.event.issue.body, '@claude'))
    runs-on: ubuntu-latest
    timeout-minutes: 20
    permissions:
      contents: write
      pull-requests: write
      issues: write
      id-token: write
      actions: read
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 1
      - uses: anthropics/claude-code-action@v1
        with:
          claude_code_oauth_token: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
          claude_args: --max-turns 12 --model claude-sonnet-5-5
''';
}

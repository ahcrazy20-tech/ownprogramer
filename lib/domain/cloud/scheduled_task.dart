import 'dart:convert';

/// How often a scheduled task runs. Hourly runs are not offered: every run
/// spends model quota and Actions minutes.
enum ScheduleFrequency { daily, weekly }

/// A recurring task run by a GitHub Actions `schedule` workflow that
/// dispatches the cloud agent and opens a PR with its branch.
class ScheduledTask {
  const ScheduledTask({
    required this.task,
    required this.frequency,
    required this.hourUtc,
    this.weekday = 1,
  });

  final String task;
  final ScheduleFrequency frequency;

  /// 0-23, UTC (GitHub cron runs in UTC).
  final int hourUtc;

  /// 0 = Sunday ... 6 = Saturday (weekly only).
  final int weekday;

  /// Task text safe to place in a workflow: GitHub evaluates `${{ }}`
  /// anywhere in a YAML value, so it is neutralised; newlines are kept.
  static String sanitizeTask(String t) => t
      .trim()
      .replaceAll('{{', '{ {')
      .replaceAll('}}', '} }')
      .replaceAll('\r', '');

  String get cron {
    final h = hourUtc.clamp(0, 23);
    return frequency == ScheduleFrequency.daily
        ? '17 $h * * *'
        : '17 $h * * ${weekday.clamp(0, 6)}';
  }

  /// File name: `.github/workflows/repopilot-scheduled-<slug>.yml`.
  String get path {
    var slug = task
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (slug.length > 24) {
      slug = slug.substring(0, 24).replaceAll(RegExp(r'-+$'), '');
    }
    if (slug.isEmpty) slug = 'task';
    return '.github/workflows/repopilot-scheduled-$slug.yml';
  }

  String workflowYaml({
    required String model,
    required String baseUrl,
    required String buildCmd,
    String agentWorkflow = 'repopilot-agent.yml',
  }) {
    String q(String v) => jsonEncode(v); // JSON strings are valid YAML scalars
    return '''name: RepoPilot scheduled task
on:
  schedule:
    - cron: '$cron'
  workflow_dispatch:
permissions:
  actions: write
  contents: read
  pull-requests: write
jobs:
  scheduled:
    runs-on: ubuntu-latest
    timeout-minutes: 70
    env:
      GH_TOKEN: \${{ github.token }}
      TASK: ${q(sanitizeTask(task))}
      MODEL: ${q(model)}
      BASE_URL: ${q(baseUrl)}
      BUILD_CMD: ${q(buildCmd)}
      BRANCH: ai/cloud-sched-\${{ github.run_id }}
    steps:
      - name: Dispatch the cloud agent
        run: |
          gh workflow run $agentWorkflow --repo "\$GITHUB_REPOSITORY" --ref "\${{ github.event.repository.default_branch }}" \\
            -f task="\$TASK" -f branch="\$BRANCH" -f model="\$MODEL" -f base_url="\$BASE_URL" -f build_cmd="\$BUILD_CMD"
      - name: Wait for the agent run
        run: |
          sleep 30
          RUN=\$(gh run list --repo "\$GITHUB_REPOSITORY" --workflow $agentWorkflow --event workflow_dispatch --limit 1 --json databaseId --jq '.[0].databaseId')
          echo "agent run: \$RUN"
          gh run watch "\$RUN" --repo "\$GITHUB_REPOSITORY" --exit-status || true
      - name: Open a PR if the agent pushed a branch
        run: |
          if gh api "repos/\$GITHUB_REPOSITORY/branches/\$BRANCH" --silent 2>/dev/null; then
            gh pr create --repo "\$GITHUB_REPOSITORY" --head "\$BRANCH" --base "\${{ github.event.repository.default_branch }}" \\
              --title "Scheduled: \$(echo "\$TASK" | head -c 60)" \\
              --body "Created by the RepoPilot scheduled task. Review the diff and CI before merging." \\
              || echo "Could not open a PR (enable Settings > Actions > Allow GitHub Actions to create pull requests). Branch: \$BRANCH"
          else
            echo "The agent pushed no branch: nothing to review."
          fi
''';
  }

  /// Rough weekly/daily description for the confirmation message.
  String describe({required bool arabic}) {
    const daysAr = [
      'الأحد',
      'الاثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة',
      'السبت',
    ];
    const daysEn = [
      'Sunday',
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
    ];
    final hh = hourUtc.toString().padLeft(2, '0');
    if (frequency == ScheduleFrequency.daily) {
      return arabic ? 'كل يوم الساعة $hh:17 UTC' : 'every day at $hh:17 UTC';
    }
    final d = (arabic ? daysAr : daysEn)[weekday.clamp(0, 6)];
    return arabic ? 'كل $d الساعة $hh:17 UTC' : 'every $d at $hh:17 UTC';
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/cloud/scheduled_task.dart';

void main() {
  test('cron is daily or weekly at a fixed minute, hour clamped', () {
    expect(
      const ScheduledTask(
        task: 'x',
        frequency: ScheduleFrequency.daily,
        hourUtc: 3,
      ).cron,
      '17 3 * * *',
    );
    expect(
      const ScheduledTask(
        task: 'x',
        frequency: ScheduleFrequency.weekly,
        hourUtc: 99,
        weekday: 1,
      ).cron,
      '17 23 * * 1',
    );
  });

  test('workflow is valid-looking, safe against expression injection', () {
    final t = ScheduledTask(
      task: 'Update deps "now"\n\${{ secrets.X }}',
      frequency: ScheduleFrequency.weekly,
      hourUtc: 3,
    );
    final y = t.workflowYaml(
      model: 'm',
      baseUrl: 'https://x/v1',
      buildCmd: 'flutter test',
    );
    expect(y, contains("cron: '17 3 * * 1'"));
    expect(y, contains('gh workflow run repopilot-agent.yml'));
    expect(y, contains('pull-requests: write'));
    // The user's text never reaches a ${{ }} expression.
    expect(y, isNot(contains('secrets.X }}')));
    expect(y, isNot(contains('{{ secrets')));
    // Quotes and newlines are escaped (JSON string = YAML double-quoted scalar).
    expect(
      y,
      contains(r'TASK: "Update deps \"now\"\n${ { secrets.X } }"'),
    );
    expect(y, contains('BRANCH: ai/cloud-sched-'));
  });

  test('file name is a short slug and the description is readable', () {
    const t = ScheduledTask(
      task: 'Update the dependencies and open a PR, please!!',
      frequency: ScheduleFrequency.daily,
      hourUtc: 5,
    );
    expect(
      t.path,
      startsWith(
        '.github/workflows/repopilot-scheduled-update-the-dependencies',
      ),
    );
    expect(t.path, endsWith('.yml'));
    expect(t.path.length, lessThan(90));
    expect(t.describe(arabic: false), 'every day at 05:17 UTC');
    expect(
      const ScheduledTask(
        task: '',
        frequency: ScheduleFrequency.daily,
        hourUtc: 0,
      ).path,
      endsWith('-task.yml'),
    );
  });
}

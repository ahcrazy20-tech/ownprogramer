import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/bench/bench_runner.dart';
import 'package:repopilot/domain/bench/bench_tasks.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';

import 'support/fakes.dart';

LlmChunk _edit(String path, String old, String neu) => ToolCallChunk(
  ToolCall(
    id: 'c',
    name: ToolNames.editFile,
    args: {'path': path, 'old_text': old, 'new_text': neu},
  ),
);

void main() {
  test('20 tasks with unique ids; unmodified repos never pass', () {
    expect(benchTasks.length, 20);
    expect(benchTasks.map((t) => t.id).toSet().length, 20);
    for (final t in benchTasks) {
      expect(t.check(Map.of(t.files)), isFalse, reason: t.id);
    }
    for (final id in quickBenchIds) {
      expect(benchTasks.any((t) => t.id == id), isTrue, reason: id);
    }
  });

  test('a correct edit passes, doing nothing fails', () async {
    final t = benchTasks.firstWhere((t) => t.id == 'port');
    final good = FakeLlm([
      [_edit('config.json', '3000', '8080')],
      [const TextChunk('done'), const UsageChunk(LlmUsage(10, 5))],
    ]);
    final r = await runBenchTask(good, t);
    expect(r.passed, isTrue);
    expect(r.steps, 2);

    final idle = FakeLlm([
      [const TextChunk('nothing to do')],
    ]);
    expect((await runBenchTask(idle, t)).passed, isFalse);
  });

  test('a bad edit is rejected and the quota error is reported', () async {
    final t = benchTasks.firstWhere((t) => t.id == 'port');
    final wrong = FakeLlm([
      [_edit('config.json', 'nope', 'x')],
      [const TextChunk('ok')],
    ]);
    expect((await runBenchTask(wrong, t)).passed, isFalse);

    final limited = FakeLlm([quota()]);
    final r = await runBenchTask(limited, t);
    expect(r.passed, isFalse);
    expect(r.error, startsWith('quota'));
  });

  test('reference solutions pass the trickier checks', () {
    BenchTask t(String id) => benchTasks.firstWhere((t) => t.id == id);
    Map<String, String> fix(String id, Map<String, String> over) => {
      ...t(id).files,
      ...over,
    };
    expect(
      t('new_param').check(
        fix('new_param', {
          'lib/greet.dart': 'String greet(String name, {String greeting = "Hello"}) => "\$greeting \$name";\n',
          'lib/main.dart': "import 'greet.dart';\nvoid main() {\n  print(greet('Sam', greeting: 'Hi'));\n}\n",
        }),
      ),
      isTrue,
    );
    expect(
      t('enum_case').check(
        fix('enum_case', {
          'lib/status.dart': "enum Status { pending, paid, refunded }\nString label(Status s) {\n  switch (s) {\n    case Status.pending:\n      return 'Pending';\n    case Status.paid:\n      return 'Paid';\n    case Status.refunded:\n      return 'Refunded';\n  }\n}\n",
        }),
      ),
      isTrue,
    );
    expect(
      t('magic_number').check(
        fix('magic_number', {
          'lib/time.dart': 'const secondsPerDay = 86400;\nint days(int s) => s ~/ secondsPerDay;\nint rem(int s) => s % secondsPerDay;\nint toSeconds(int d) => d * secondsPerDay;\n',
        }),
      ),
      isTrue,
    );
    expect(
      t('tax_percent').check(
        fix('tax_percent', {'lib/tax.dart': 'double taxRate() => 0.08;\n'}),
      ),
      isTrue,
    );
    expect(
      t('sql_injection').check(
        fix('sql_injection', {
          'db.py': 'def find_user(cur, name):\n    cur.execute("SELECT * FROM users WHERE name = ?", (name,))\n    return cur.fetchall()\n',
        }),
      ),
      isTrue,
    );
    expect(
      t('typo_key').check(
        fix('typo_key', {
          'lib/http.dart': "import 'config.dart';\n\nint limit() => config['timeout']!;\nint limit2() => config['timeout']! * 2;\n",
        }),
      ),
      isTrue,
    );
  });
}

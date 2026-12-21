/// Facts read from the output of a test run (any supported stack).
class TestReport {
  const TestReport({
    required this.ran,
    required this.passed,
    required this.failed,
    this.failedNames = const [],
    this.loadError = false,
  });

  /// At least one test executed.
  final bool ran;
  final int passed;
  final int failed;
  final List<String> failedNames;

  /// The tests could not run at all (compile / load error).
  final bool loadError;

  bool get allPassed => ran && failed == 0 && !loadError;

  /// Something is red: tests failed or could not even load.
  bool get red => failed > 0 || loadError;

  String summary() {
    if (loadError) return 'tests could not run (compile/load error)';
    if (!ran) return 'no tests ran';
    return '$passed passed, $failed failed'
        '${failedNames.isEmpty ? '' : ' (${failedNames.take(5).join('; ')})'}';
  }
}

final _ts = RegExp(r'^\d{4}-\d\d-\d\dT[\d:.]+Z ', multiLine: true);

/// Parses flutter/dart, gradle (JUnit), pytest, jest and go test output.
TestReport parseTestOutput(String raw, {int? exitCode}) {
  final out = raw.replaceAll(_ts, '');
  final failedNames = <String>[];
  var passed = 0;
  var failed = 0;
  var ran = false;

  // flutter test / dart test: "00:03 +5 -1: name [E]", last counter wins.
  final counters = RegExp(r'^\d\d:\d\d\s+\+(\d+)(?:\s+~\d+)?(?:\s+-(\d+))?:', multiLine: true)
      .allMatches(out)
      .toList();
  if (counters.isNotEmpty) {
    ran = true;
    passed = int.parse(counters.last.group(1)!);
    failed = int.tryParse(counters.last.group(2) ?? '') ?? 0;
    for (final m in RegExp(
      r'^\d\d:\d\d\s+\+\d+(?:\s+~\d+)?(?:\s+-\d+)?:\s+(.*?)\s+\[E\]\s*$',
      multiLine: true,
    ).allMatches(out)) {
      final n = m.group(1)!.trim();
      if (!failedNames.contains(n)) failedNames.add(n);
    }
  }

  // Gradle / JUnit: "com.x.FooTest > bar FAILED", "5 tests completed, 1 failed".
  final g = RegExp(r'(\d+) tests? completed, (\d+) failed').firstMatch(out);
  if (g != null) {
    ran = true;
    failed = int.parse(g.group(2)!);
    passed = int.parse(g.group(1)!) - failed;
  }
  for (final m in RegExp(r'^(\S.* > .*) FAILED\s*$', multiLine: true).allMatches(out)) {
    final n = m.group(1)!.trim();
    if (!failedNames.contains(n)) failedNames.add(n);
    if (g == null) {
      ran = true;
      failed = failedNames.length;
    }
  }

  // pytest: "== 2 failed, 5 passed in 1.2s ==", "FAILED tests/x.py::t - msg".
  final py = RegExp(r'^=+ (.*?(?:passed|failed|error).*?) in [\d.]+s', multiLine: true)
      .allMatches(out)
      .toList();
  if (py.isNotEmpty) {
    ran = true;
    final line = py.last.group(1)!;
    passed = int.tryParse(RegExp(r'(\d+) passed').firstMatch(line)?.group(1) ?? '') ?? 0;
    failed = (int.tryParse(RegExp(r'(\d+) failed').firstMatch(line)?.group(1) ?? '') ?? 0) +
        (int.tryParse(RegExp(r'(\d+) errors?').firstMatch(line)?.group(1) ?? '') ?? 0);
    for (final m in RegExp(r'^FAILED (\S+)', multiLine: true).allMatches(out)) {
      final n = m.group(1)!;
      if (!failedNames.contains(n)) failedNames.add(n);
    }
  }

  // jest: "Tests:       1 failed, 4 passed, 5 total".
  final jest = RegExp(r'^Tests:\s+(.*?\d+ total)', multiLine: true).firstMatch(out);
  if (jest != null) {
    ran = true;
    final line = jest.group(1)!;
    passed = int.tryParse(RegExp(r'(\d+) passed').firstMatch(line)?.group(1) ?? '') ?? 0;
    failed = int.tryParse(RegExp(r'(\d+) failed').firstMatch(line)?.group(1) ?? '') ?? 0;
    for (final m in RegExp(r'^\s*●\s+(.+?)\s*$', multiLine: true).allMatches(out)) {
      final n = m.group(1)!;
      if (!failedNames.contains(n)) failedNames.add(n);
    }
  }

  // go test: "--- FAIL: TestX", "ok  pkg", "FAIL pkg".
  final goFails = RegExp(r'^--- FAIL: (\S+)', multiLine: true).allMatches(out).toList();
  final goOk = RegExp(r'^ok\s+\S+', multiLine: true).allMatches(out).length;
  if (goFails.isNotEmpty || goOk > 0) {
    ran = true;
    failed = goFails.length;
    passed = goOk;
    for (final m in goFails) {
      failedNames.add(m.group(1)!);
    }
  }

  final loadError = !ran &&
      RegExp(
        r'Failed to load|Compilation failed|error: Could not|Execution failed for task|SyntaxError|ModuleNotFoundError|cannot find package|build failed',
        caseSensitive: false,
      ).hasMatch(out);
  final noTests = RegExp(r'No tests ran|Test directory .* not found|no tests found|collected 0 items')
      .hasMatch(out);
  // Gradle prints no counters on success: trust a clean exit code.
  if (!ran && exitCode == 0 && !noTests && !loadError) {
    return const TestReport(ran: true, passed: 0, failed: 0);
  }
  return TestReport(
    ran: ran && !noTests,
    passed: passed,
    failed: failed,
    failedNames: failedNames,
    loadError: loadError || (ran == false && failed > 0),
  );
}

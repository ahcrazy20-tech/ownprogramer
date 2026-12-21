import 'dart:convert';

/// Weekly self-improvement: what failed in the agent's own PRs, turned into
/// prompt rules (reviewed by the user in a PR) and per-model success counts.
/// Pure logic, no Flutter or network (the script in tool/self_improve.dart
/// does the fetching).
enum FailureCategory {
  nullSafety,
  undefinedName,
  importOrDependency,
  testFailure,
  gradleOrAndroid,
  formatOrLint,
  unknown,
}

class PrSample {
  const PrSample({
    required this.number,
    required this.headRef,
    required this.merged,
    this.body = '',
    this.failureText = '',
    this.model = '',
  });
  final int number;
  final String headRef;
  final bool merged;
  final String body;

  /// Failing check output (names, titles, summaries) of the PR branch.
  final String failureText;
  final String model;
}

FailureCategory classifyFailure(String text) {
  final t = text.toLowerCase();
  bool has(String p) => RegExp(p).hasMatch(t);
  if (has(r"undefined (name|class|method|getter|identifier)|isn't defined|cannot find symbol|unresolved reference|is not defined")) {
    return FailureCategory.undefinedName;
  }
  if (has(r"can't be assigned to|null check|nullable|possibly null|nullpointer|non-nullable|lateinit")) {
    return FailureCategory.nullSafety;
  }
  if (has(r"target of uri doesn't exist|could not resolve|version solving failed|package .* not found|no matching version|import")) {
    return FailureCategory.importOrDependency;
  }
  if (has(r"some tests failed|test failed|assertionerror|expected:|\d+ failed")) {
    return FailureCategory.testFailure;
  }
  if (has(r"gradle|manifest|aapt|compilesdk|minsdk|kotlin|resource linking|android:")) {
    return FailureCategory.gradleOrAndroid;
  }
  if (has(r"dart format|lint|analyzer|unused_|prefer_|deprecated")) {
    return FailureCategory.formatOrLint;
  }
  return FailureCategory.unknown;
}

const _ruleFor = {
  FailureCategory.nullSafety:
      'Null-safety errors keep failing CI: before using a value that can be null, read its declaration, and prefer a check or `?.` over `!`.',
  FailureCategory.undefinedName:
      'Undefined names keep failing CI: before using a class, method or field, grep its definition (find_references / go_to_definition) and import it; use simulate_edit before renames or signature changes.',
  FailureCategory.importOrDependency:
      'Import and dependency errors keep failing CI: check the real package version with lookup_package_docs and the exact import path before adding or using a package.',
  FailureCategory.testFailure:
      'Tests keep failing after changes: run the affected test first with run_sandbox, fix the first failure, and prove bug fixes with verify_fix.',
  FailureCategory.gradleOrAndroid:
      'Android/Gradle config keeps breaking builds: do not touch gradle, manifest or SDK settings unless the error names them, and change one thing per commit.',
  FailureCategory.formatOrLint:
      'Lint and analyzer warnings keep failing CI: run analyze in the sandbox (run_sandbox mode analyze) before opening the PR.',
};

class ModelStat {
  const ModelStat(this.model, this.merged, this.closed);
  final String model;
  final int merged;
  final int closed;
  int get total => merged + closed;
  double get rate => total == 0 ? 0 : merged / total;
}

class LearnedRules {
  const LearnedRules({
    required this.generatedAt,
    required this.prs,
    required this.mergeRate,
    required this.categories,
    required this.rules,
    required this.models,
  });
  final String generatedAt;
  final int prs;
  final double mergeRate;
  final Map<String, int> categories;
  final List<String> rules;
  final List<ModelStat> models;

  Map<String, dynamic> toJson() => {
        'generated_at': generatedAt,
        'prs_analyzed': prs,
        'merge_rate': double.parse(mergeRate.toStringAsFixed(2)),
        'failure_categories': categories,
        'rules': rules,
        'models': [
          for (final m in models) {'model': m.model, 'merged': m.merged, 'closed': m.closed},
        ],
      };

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Human report for the weekly PR description.
  String report() {
    final b = StringBuffer('## Weekly self-improvement\n\n');
    b.writeln('Analyzed $prs agent PRs: ${(mergeRate * 100).round()}% merged.\n');
    if (categories.isNotEmpty) {
      b.writeln('**Failure categories:** ${categories.entries.map((e) => '${e.key} ×${e.value}').join(', ')}\n');
    }
    if (rules.isEmpty) {
      b.writeln('No recurring failure pattern: prompt rules unchanged.\n');
    } else {
      b.writeln('**Rules added to the worker prompt:**');
      for (final r in rules) {
        b.writeln('- $r');
      }
      b.writeln();
    }
    if (models.isNotEmpty) {
      b.writeln('**Per model (merged / closed without merge):**');
      for (final m in models) {
        b.writeln('- ${m.model}: ${m.merged} / ${m.closed} (${(m.rate * 100).round()}%)');
      }
      b.writeln('\nModel order is NOT changed automatically; adjust it in Settings if one model clearly lags.');
    }
    return b.toString();
  }
}

/// Reads the model name an agent PR body declares (`Model: x`).
String modelOfBody(String body) =>
    RegExp(r'^\**Model:?\**:?\s*`?([\w./:\-]+)`?', multiLine: true).firstMatch(body)?.group(1) ?? '';

/// Builds the rules from [samples]. A rule needs the same failure category in
/// at least [minCount] PRs, so one-off noise never becomes a rule.
LearnedRules analyze(
  List<PrSample> samples, {
  required String generatedAt,
  int minCount = 2,
  int maxRules = 5,
}) {
  final agent = [for (final s in samples) if (s.headRef.startsWith('ai/')) s];
  final counts = <FailureCategory, int>{};
  for (final s in agent) {
    if (s.failureText.trim().isEmpty) continue;
    final c = classifyFailure(s.failureText);
    if (c == FailureCategory.unknown) continue;
    counts.update(c, (v) => v + 1, ifAbsent: () => 1);
  }
  final ranked = counts.entries.where((e) => e.value >= minCount).toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final perModel = <String, List<int>>{};
  for (final s in agent) {
    final m = s.model.isEmpty ? modelOfBody(s.body) : s.model;
    if (m.isEmpty) continue;
    final v = perModel.putIfAbsent(m, () => [0, 0]);
    s.merged ? v[0]++ : v[1]++;
  }
  final models = [
    for (final e in perModel.entries) ModelStat(e.key, e.value[0], e.value[1]),
  ]..sort((a, b) => b.rate.compareTo(a.rate));
  final merged = agent.where((s) => s.merged).length;
  return LearnedRules(
    generatedAt: generatedAt,
    prs: agent.length,
    mergeRate: agent.isEmpty ? 0 : merged / agent.length,
    categories: {for (final e in counts.entries) e.key.name: e.value},
    rules: [for (final e in ranked.take(maxRules)) _ruleFor[e.key]!],
    models: models,
  );
}

/// Rules from the shipped JSON (empty on any problem: never breaks a task).
List<String> rulesFromJson(String raw) {
  try {
    final j = jsonDecode(raw);
    if (j is! Map) return const [];
    return [
      for (final r in (j['rules'] as List? ?? const []))
        if (r is String && r.trim().isNotEmpty && r.length < 400) r.trim(),
    ].take(8).toList();
  } catch (_) {
    return const [];
  }
}

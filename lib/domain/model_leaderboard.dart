enum TaskCategory { ui, ciFix, tests, refactor, docs, general }

class ModelCategoryScore {
  const ModelCategoryScore({
    required this.modelId,
    required this.category,
    required this.successes,
    required this.failures,
  });

  final String modelId;
  final TaskCategory category;
  final int successes;
  final int failures;

  int get total => successes + failures;
  double get rate => total == 0 ? 0.5 : (successes + 1) / (total + 2);
}

/// Detects the task specialization locally (zero API cost) so RepoPilot can
/// route each task to the model that performs best in that exact category.
class TaskCategoryDetector {
  static TaskCategory detect(String prompt) {
    final t = prompt.toLowerCase();
    if (_any(t, ['ci', 'analyze', 'build failed', 'workflow', 'actions', 'فشل', 'بيلد'])) {
      return TaskCategory.ciFix;
    }
    if (_any(t, ['test', 'unit test', 'widget test', 'اختبار', 'تيست'])) {
      return TaskCategory.tests;
    }
    if (_any(t, ['ui', 'screen', 'button', 'theme', 'rtl', 'شاشة', 'زرار', 'تصميم', 'ألوان'])) {
      return TaskCategory.ui;
    }
    if (_any(t, ['refactor', 'clean', 'architecture', 'هيكلة', 'تنظيف', 'ترتيب'])) {
      return TaskCategory.refactor;
    }
    if (_any(t, ['readme', 'doc', 'changelog', 'markdown', 'توثيق', 'شرح'])) {
      return TaskCategory.docs;
    }
    return TaskCategory.general;
  }

  static String label(TaskCategory c, {bool arabic = true}) => switch (c) {
    TaskCategory.ui => arabic ? 'واجهة UI' : 'UI',
    TaskCategory.ciFix => arabic ? 'إصلاح CI' : 'CI Fix',
    TaskCategory.tests => arabic ? 'اختبارات' : 'Tests',
    TaskCategory.refactor => arabic ? 'إعادة هيكلة' : 'Refactor',
    TaskCategory.docs => arabic ? 'توثيق' : 'Docs',
    TaskCategory.general => arabic ? 'عام' : 'General',
  };

  static bool _any(String text, List<String> terms) =>
      terms.any((k) => text.contains(k));
}

/// Ranks models per [TaskCategory] using Laplace-smoothed win rates.
class ModelLeaderboard {
  static List<ModelCategoryScore> rankFor({
    required TaskCategory category,
    required List<ModelCategoryScore> records,
    required List<String> fallbackChain,
  }) {
    final map = <String, ModelCategoryScore>{
      for (final r in records)
        if (r.category == category) r.modelId: r,
    };
    final out = <ModelCategoryScore>[
      for (final id in fallbackChain)
        map[id] ??
            ModelCategoryScore(
              modelId: id,
              category: category,
              successes: 0,
              failures: 0,
            ),
    ];
    out.sort((a, b) => b.rate.compareTo(a.rate));
    return out;
  }
}

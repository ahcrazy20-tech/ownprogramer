import '../../core/errors.dart';

/// How hard a user request looks. Decided locally (no model call).
enum TaskTier { light, standard, hard }

class TaskClassifier {
  static final _editVerbs = RegExp(
    r'(add|create|implement|fix|change|update|refactor|rename|remove|delete|write|build|migrate|convert|make|ضيف|اضف|أضف|صلح|صلّح|الغي|الغِ|ألغ|الغ|عيد|أعد|اعد|ارجع|رجّع|رجع|revert|undo|redo|cancel|retry|rollback|restore|close|اعمل|انشئ|أنشئ|اصلح|أصلح|عدّل|عدل|غيّر|غير|احذف|امسح|اكتب|برمج|حوّل|حول|طوّر|طور|نفّذ|نفذ)',
    caseSensitive: false,
  );
  static final _hardWords = RegExp(
    r'(refactor|architecture|migrate|redesign|entire|whole|all files|multiple|security|performance|database|from scratch|اعادة هيكلة|إعادة هيكلة|هيكلة|كل الملفات|كامل|بالكامل|من الصفر|امان|أمان|اداء|أداء|قاعدة بيانات|شاشات|ميزة جديدة|feature|\bport(ing)?\b|new app|android version|تطبيق جديد|نسخة (اندرويد|أندرويد|ايفون|آيفون)|ترحيل|نقل (المشروع|التطبيق))',
    caseSensitive: false,
  );
  static final _cloudWords = RegExp(
    r'(new app|from scratch|migrate|redesign|refactor|entire|whole|\bport(ing)?\b|android version|full feature|تطبيق جديد|من الصفر|اعادة هيكلة|إعادة هيكلة|كل الملفات|بالكامل|ترحيل|نسخة (اندرويد|أندرويد|ايفون|آيفون))',
    caseSensitive: false,
  );

  /// light = questions/explanations; hard = big or risky edits; else standard.
  static TaskTier classify(String text) {
    final t = text.trim();
    final edits = _editVerbs.hasMatch(t);
    if (!edits && t.length < 400) return TaskTier.light;
    if (_hardWords.hasMatch(t) || t.length > 500) return TaskTier.hard;
    return edits ? TaskTier.standard : TaskTier.light;
  }

  static final _continuation = RegExp(
    r'^(ok|okay|yes|go|go ahead|continue|start|proceed|do it|تمام|تمام ابدا|ابدا|ابدأ|ابدا يلا|يلا|كمل|كمّل|كملي|نفذ|نفّذ|اه|أه|ايوه|أيوه|موافق|ماشي|طيب|اشتغل|ابدأ يلا)[\s.!،؟?]*$',
    caseSensitive: false,
  );

  /// Short replies like "تمام ابدا" or "continue" carry no task words, so they
  /// inherit the strongest tier of the recent messages. Without this a big
  /// edit task fell to the weakest model as soon as the user said "go".
  static TaskTier classifyInContext(String text, List<String> userTexts) {
    final own = classify(text);
    final t = text.trim();
    if (own != TaskTier.light || !_continuation.hasMatch(t)) {
      return own;
    }
    var best = own;
    final recent = userTexts.length > 6
        ? userTexts.sublist(userTexts.length - 6)
        : userTexts;
    for (final u in recent) {
      final c = classify(u);
      if (c.index > best.index) best = c;
    }
    return best;
  }

  /// The leader (plan + review) is only worth its requests for real edits.
  static bool useLeader(TaskTier tier) => tier != TaskTier.light;

  /// True for hard tasks that benefit strongly from running inside the Cloud
  /// Agent sandbox (real checkout + build/test loop before opening a PR).
  static bool shouldSuggestCloud(String text) =>
      classify(text) == TaskTier.hard && _cloudWords.hasMatch(text.trim());
}

/// Read-only view of what the router remembers.
abstract class RouterSnapshot {
  /// (successes, failures) for a model on a tier.
  (int, int) record(String modelId, TaskTier tier);
  DateTime? cooldownUntil(String modelId);
  int usedToday(String modelId);
}

class ModelRouter {
  /// Orders [chain] (the user's preference order) for [tier]:
  /// - drops models without a usable key/model ([available]),
  /// - drops models cooling down after a 429 or past their daily limit,
  /// - then prefers models that have succeeded more often on this tier,
  ///   with the user's order as the prior/tie-break.
  /// If everything is filtered out it still returns the available models so
  /// the app always tries something.
  static List<String> order({
    required List<String> chain,
    required Set<String> available,
    required TaskTier tier,
    required RouterSnapshot state,
    Map<String, int> dailyLimits = const {},
    DateTime? now,
  }) {
    final t = now ?? DateTime.now();
    final usable = [
      for (final id in chain)
        if (available.contains(id)) id,
    ];

    bool blocked(String id) {
      final until = state.cooldownUntil(id);
      if (until != null && until.isAfter(t)) return true;
      final limit = dailyLimits[id] ?? 0;
      return limit > 0 && state.usedToday(id) >= limit;
    }

    final ok = usable.where((id) => !blocked(id)).toList();
    final pool = ok.isEmpty ? usable : ok;

    double score(String id) {
      final (s, f) = state.record(id, tier);
      final total = s + f;
      final rate = total >= 3 ? (s + 1) / (total + 2) : 0.5;
      return rate - 0.03 * chain.indexOf(id);
    }

    final sorted = List.of(pool)..sort((a, b) => score(b).compareTo(score(a)));
    return sorted;
  }

  /// Empirical success rate (0..1) for [modelId] on [tier], or null if unused.
  static double? successRate(
    String modelId,
    TaskTier tier,
    RouterSnapshot state,
  ) {
    final (s, f) = state.record(modelId, tier);
    final total = s + f;
    return total == 0 ? null : s / total;
  }

  /// Concise summary across all tiers, e.g. `"86% (12/14)"`, or `""` if unused.
  static String statsLabel(String modelId, RouterSnapshot state) {
    var successes = 0;
    var failures = 0;
    for (final tier in TaskTier.values) {
      final (s, f) = state.record(modelId, tier);
      successes += s;
      failures += f;
    }
    final total = successes + failures;
    if (total == 0) return '';
    final pct = ((successes / total) * 100).round();
    return '$pct% ($successes/$total)';
  }

  /// How long to avoid a model after a quota error.
  static Duration cooldownFor(QuotaException e, {DateTime? now}) {
    final retry = e.retryAfter;
    if (retry != null && retry > Duration.zero) return retry;
    final m = e.message.toLowerCase();
    if (m.contains('per day') ||
        m.contains('daily') ||
        m.contains('per-day') ||
        m.contains('requests per day')) {
      final t = (now ?? DateTime.now()).toUtc();
      final midnight = DateTime.utc(t.year, t.month, t.day + 1);
      return midnight.difference(t);
    }
    return const Duration(minutes: 15);
  }
}

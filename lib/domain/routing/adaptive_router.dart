import 'router.dart';

class ModelHealth {
  const ModelHealth({
    required this.modelId,
    required this.score,
    required this.successRate,
    required this.totalRuns,
    required this.quotaFractionLeft,
    required this.quarantined,
    required this.reason,
  });

  final String modelId;
  final double score; // 0..1+
  final double? successRate; // null when never used
  final int totalRuns;
  final double quotaFractionLeft; // 0..1
  final bool quarantined;
  final String reason;
}

/// Self-optimizing router that ranks models using empirical success rates,
/// remaining daily quota, and automatic quarantine for struggling models.
class AdaptiveRouter {
  static List<ModelHealth> evaluate({
    required List<String> chain,
    required TaskTier tier,
    required RouterSnapshot state,
    Map<String, int> dailyLimits = const {},
    Map<String, int> consecutiveFailures = const {},
    DateTime? now,
  }) {
    final t = now ?? DateTime.now();
    final out = <ModelHealth>[];

    for (var i = 0; i < chain.length; i++) {
      final id = chain[i];
      final (s, f) = state.record(id, tier);
      final total = s + f;
      final rate = total == 0 ? null : s / total;
      // Laplace-smoothed success prior.
      final smoothed = total >= 2 ? (s + 1) / (total + 2) : 0.6;

      final limit = dailyLimits[id] ?? 0;
      final used = state.usedToday(id);
      final quotaLeft = limit <= 0
          ? 1.0
          : ((limit - used) / limit).clamp(0.0, 1.0);

      final cooldown = state.cooldownUntil(id);
      final cooling = cooldown != null && cooldown.isAfter(t);
      final streak = consecutiveFailures[id] ?? 0;
      final quarantined = cooling || streak >= 3 || (limit > 0 && used >= limit);

      final priorBoost = 0.02 * (chain.length - i) / (chain.isEmpty ? 1 : chain.length);
      final score = quarantined
          ? -1.0
          : (smoothed * 0.72) + (quotaLeft * 0.26) + priorBoost;

      final reason = cooling
          ? 'cooling down'
          : (limit > 0 && used >= limit)
          ? 'daily limit reached'
          : streak >= 3
          ? 'quarantined ($streak failures)'
          : total == 0
          ? 'untested (prior)'
          : '${(rate! * 100).round()}% ok · ${(quotaLeft * 100).round()}% quota';

      out.add(
        ModelHealth(
          modelId: id,
          score: score,
          successRate: rate,
          totalRuns: total,
          quotaFractionLeft: quotaLeft,
          quarantined: quarantined,
          reason: reason,
        ),
      );
    }

    out.sort((a, b) => b.score.compareTo(a.score));
    return out;
  }

  /// Returns the auto-reordered chain putting healthiest models first while
  /// never dropping any model completely (quarantined ones move to the end).
  static List<String> reorderChain({
    required List<String> chain,
    required TaskTier tier,
    required RouterSnapshot state,
    Map<String, int> dailyLimits = const {},
    Map<String, int> consecutiveFailures = const {},
    DateTime? now,
  }) {
    return [
      for (final h in evaluate(
        chain: chain,
        tier: tier,
        state: state,
        dailyLimits: dailyLimits,
        consecutiveFailures: consecutiveFailures,
        now: now,
      ))
        h.modelId,
    ];
  }
}

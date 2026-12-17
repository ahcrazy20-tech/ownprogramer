import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../data/llm/limits_registry.dart';
import '../../data/storage/task_stats_store.dart';

/// Per-provider requests used today, cooldowns and reported rate limits.
class UsageScreen extends ConsumerWidget {
  const UsageScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final st = ref.watch(settingsProvider);
    final router = ref.watch(routerStoreProvider);
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(title: Text(s.usageDashboard)),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _QualityCard(stats: ref.watch(taskStatsStoreProvider).read()),
          for (final m in st.models.where(
            (m) => m.model.isNotEmpty || m.kind.name == 'gemini',
          ))
            Builder(
              builder: (context) {
                final used = router.usedToday(m.id);
                final limit = m.dailyLimit;
                final cool = router.cooldownUntil(m.id);
                final cooling = cool != null && cool.isAfter(now);
                final frac = limit > 0 ? (used / limit).clamp(0.0, 1.0) : null;
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.label,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: frac ?? 0),
                        const SizedBox(height: 6),
                        Text(limit > 0 ? '$used / $limit' : s.usedToday(used)),
                        if (cooling)
                          Text(
                            '⏳ ${cool.difference(now).inMinutes + 1} min',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        if (LimitsRegistry.summary(m.id) != null)
                          Text(
                            LimitsRegistry.summary(m.id)!,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _QualityCard extends StatelessWidget {
  const _QualityCard({required this.stats});
  final TaskStats stats;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.qualityTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            if (stats.total == 0)
              Text(s.qualityEmpty)
            else ...[
              Text(s.qualityTasks(stats.total)),
              Text(s.qualityGreen((stats.greenRate * 100).round())),
              Text(
                s.qualityMix(
                  stats.count(TaskLevel.yellow),
                  stats.count(TaskLevel.red),
                ),
              ),
              Text(s.qualityRequests(stats.avgRequests.toStringAsFixed(1))),
            ],
          ],
        ),
      ),
    );
  }
}

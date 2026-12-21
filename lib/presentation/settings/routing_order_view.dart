import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../domain/model_config.dart';
import '../../domain/routing/router.dart';
import '../chat/provider_selection.dart';

/// Shows the order the app will really use for each kind of task, with a
/// marker for models that have no saved key (they are skipped).
class RoutingOrderCard extends ConsumerWidget {
  const RoutingOrderCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final st = ref.watch(settingsProvider);
    final router = ref.watch(routerStoreProvider);
    final store = ref.watch(secureStoreProvider);
    return FutureBuilder<Set<String>>(
      future: const ProviderSelector('auto').usable(st, store),
      builder: (context, snap) {
        final usable = snap.data ?? <String>{};
        List<Widget> lines(List<String> ids, {bool leader = false}) {
          final shown = [
            ...ids,
            ...(leader ? st.leaderChain : st.workerChain).where(
              (id) => !ids.contains(id) && !ModelConfig.lightOnly.contains(id),
            ),
          ];
          return [
            for (var i = 0; i < shown.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  '${i + 1}. ${st.modelById(shown[i]).label}'
                  '${usable.contains(shown[i]) ? '' : '  ·  ${s.routeNoKey}'}',
                  style: usable.contains(shown[i])
                      ? null
                      : TextStyle(color: Theme.of(context).disabledColor),
                ),
              ),
          ];
        }

        List<String> w(TaskTier t) =>
            ProviderSelector.workerOrder(st, usable, t, router);
        return ExpansionTile(
          leading: const Icon(Icons.format_list_numbered),
          title: Text(s.routeOrderTitle),
          subtitle: Text(s.routeOrderHelp),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _title(context, s.routeHard),
            ...lines(w(TaskTier.hard)),
            _title(context, s.routeStandard),
            ...lines(w(TaskTier.standard)),
            _title(context, s.routeLight),
            ...lines(w(TaskTier.light)),
            _title(context, s.routeWeak),
            for (final id in ProviderSelector.weakOrder(st, usable))
              Text('• ${st.modelById(id).label}'),
            _title(context, s.routeLeader),
            ...lines(
              ProviderSelector.leaderOrder(st, usable, TaskTier.hard, router),
              leader: true,
            ),
          ],
        );
      },
    );
  }

  Widget _title(BuildContext context, String t) => Padding(
    padding: const EdgeInsets.only(top: 10, bottom: 2),
    child: Text(t, style: Theme.of(context).textTheme.titleSmall),
  );
}

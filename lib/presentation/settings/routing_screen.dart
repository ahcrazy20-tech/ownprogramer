import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../domain/model_config.dart';
import '../../domain/routing/router.dart';

final _readyProvider = FutureProvider.autoDispose<Set<String>>((ref) async {
  final s = ref.watch(settingsProvider);
  final store = ref.read(secureStoreProvider);
  final out = <String>{};
  for (final m in s.models) {
    final k = await store.aiKey(m.keyRef);
    if (k != null && k.isNotEmpty && m.model.isNotEmpty) out.add(m.id);
  }
  return out;
});

/// Leader & worker mode, smart router, and the fail-over order of each role.
class RoutingScreen extends ConsumerWidget {
  const RoutingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final st = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final routerStore = ref.watch(routerStoreProvider);
    final ready = ref.watch(_readyProvider).value ?? <String>{};
    return Scaffold(
      appBar: AppBar(title: Text(s.routing)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          SwitchListTile(
            title: Text(s.leaderMode),
            subtitle: Text(s.leaderModeHelp),
            value: st.leaderMode,
            onChanged: n.setLeaderMode,
          ),
          ListTile(
            title: Text(s.reviewRounds(st.maxReviewRounds)),
            subtitle: Slider(
              value: st.maxReviewRounds.toDouble(),
              min: 0,
              max: 4,
              divisions: 4,
              label: '${st.maxReviewRounds}',
              onChanged: (v) => n.setMaxReviewRounds(v.round()),
            ),
          ),
          ListTile(
            title: Text(s.debugReviewer),
            subtitle: Text(s.debugReviewerHelp),
            trailing: DropdownButton<String?>(
              value: st.models.any((m) => m.id == st.debugReviewerId)
                  ? st.debugReviewerId
                  : null,
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(s.none)),
                for (final m in st.models)
                  DropdownMenuItem<String?>(value: m.id, child: Text(m.label)),
              ],
              onChanged: n.setDebugReviewer,
            ),
          ),
          if (st.debugReviewerId != null)
            ListTile(
              title: Text(s.debugRounds(st.maxDebugRounds)),
              subtitle: Slider(
                value: st.maxDebugRounds.toDouble(),
                min: 0,
                max: 3,
                divisions: 3,
                label: '${st.maxDebugRounds}',
                onChanged: (v) => n.setMaxDebugRounds(v.round()),
              ),
            ),
          SwitchListTile(
            title: Text(s.claudeAutoReview),
            subtitle: Text(s.claudeAutoReviewHelp),
            value: st.claudeAutoReview,
            onChanged: n.setClaudeAutoReview,
          ),
          SwitchListTile(
            title: Text(s.attachTrace),
            subtitle: Text(s.attachTraceHelp),
            value: st.attachTrace,
            onChanged: n.setAttachTrace,
          ),
          SwitchListTile(
            title: Text(s.testFirst),
            subtitle: Text(s.testFirstHelp),
            value: st.testFirst,
            onChanged: n.setTestFirst,
          ),
          ListTile(
            title: Text(s.compareModel),
            subtitle: Text(s.compareModelHelp),
            trailing: DropdownButton<String?>(
              value: st.models.any((m) => m.id == st.compareModelId)
                  ? st.compareModelId
                  : null,
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(s.none)),
                for (final m in st.models)
                  DropdownMenuItem<String?>(value: m.id, child: Text(m.label)),
              ],
              onChanged: n.setCompareModel,
            ),
          ),
          SwitchListTile(
            title: Text(s.autoMerge),
            subtitle: Text(s.autoMergeHelp),
            value: st.autoMerge,
            onChanged: n.setAutoMerge,
          ),
          SwitchListTile(
            title: Text(s.smartRouting),
            subtitle: Text(s.smartRoutingHelp),
            value: st.smartRouting,
            onChanged: n.setSmartRouting,
          ),
          const Divider(),
          _ChainEditor(
            title: s.leaderOrder,
            chain: st.leaderChain,
            models: st.models,
            ready: ready,
            routerState: routerStore,
            onChanged: n.setLeaderChain,
          ),
          const Divider(),
          _ChainEditor(
            title: s.workerOrder,
            chain: st.workerChain,
            models: st.models,
            ready: ready,
            routerState: routerStore,
            onChanged: n.setWorkerChain,
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              s.privacyWarn,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.restart_alt),
            title: Text(s.resetRouter),
            onTap: () => ref.read(routerStoreProvider).reset(),
          ),
        ],
      ),
    );
  }
}

class _ChainEditor extends StatelessWidget {
  const _ChainEditor({
    required this.title,
    required this.chain,
    required this.models,
    required this.ready,
    required this.routerState,
    required this.onChanged,
  });
  final String title;
  final List<String> chain;
  final List<ModelConfig> models;
  final Set<String> ready;
  final RouterSnapshot routerState;
  final void Function(List<String>) onChanged;

  ModelConfig? _find(String id) {
    for (final m in models) {
      if (m.id == id) return m;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final items = [
      for (final id in chain)
        if (_find(id) != null) id,
    ];
    final addable = models.where((m) => !chain.contains(m.id)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(color: Theme.of(context).colorScheme.primary),
                ),
              ),
              if (addable.isNotEmpty)
                PopupMenuButton<String>(
                  icon: const Icon(Icons.add),
                  onSelected: (id) => onChanged([...items, id]),
                  itemBuilder: (_) => [
                    for (final m in addable)
                      PopupMenuItem(
                        value: m.id,
                        child: Text(
                          m.model.isEmpty ? m.label : '${m.label} · ${m.model}',
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: true,
          onReorderItem: (from, to) {
            final l = [...items];
            l.insert(to, l.removeAt(from));
            onChanged(l);
          },
          children: [
            for (var i = 0; i < items.length; i++)
              ListTile(
                key: ValueKey(items[i]),
                dense: true,
                leading: CircleAvatar(
                  radius: 12,
                  child: Text('${i + 1}', style: const TextStyle(fontSize: 12)),
                ),
                title: Text(_find(items[i])!.label),
                subtitle: Text(
                  [
                    _find(items[i])!.model.isEmpty
                        ? '-'
                        : _find(items[i])!.model,
                    if (ModelRouter.statsLabel(items[i], routerState)
                        case final stats when stats.isNotEmpty)
                      stats,
                    if (!ready.contains(items[i])) s.notReady,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => onChanged([...items]..removeAt(i)),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

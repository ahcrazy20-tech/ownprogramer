import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../data/storage/local_stores.dart';
import '../../domain/entities.dart';
import 'chat_controller.dart';

/// Shows a modal bottom sheet to switch, create, rename, or delete named chat
/// threads belonging to [repo].
Future<void> showThreadsSheet(
  BuildContext context,
  WidgetRef ref,
  RepoRef repo,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ThreadsSheet(repo: repo),
  );
}

class _ThreadsSheet extends ConsumerWidget {
  const _ThreadsSheet({required this.repo});
  final RepoRef repo;

  Future<void> _create(BuildContext context, WidgetRef ref, S s) async {
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(s.isAr ? 'محادثة جديدة' : 'New Thread'),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(
            hintText: s.isAr ? 'اسم المحادثة (اختياري)...' : 'Thread name...',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(d, c.text),
            child: Text(s.confirm),
          ),
        ],
      ),
    );
    if (name == null) return;
    await ref.read(chatControllerProvider(repo).notifier).newThread(name);
    if (context.mounted) Navigator.pop(context);
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    S s,
    ChatThread t,
  ) async {
    final c = TextEditingController(text: t.title);
    final name = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(s.isAr ? 'إعادة تسمية' : 'Rename Thread'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(d, c.text.trim()),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await ref
        .read(chatControllerProvider(repo).notifier)
        .renameThread(t.id, name);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final st = ref.watch(chatControllerProvider(repo));
    final ctrl = ref.read(chatControllerProvider(repo).notifier);
    final threads = st.threads;

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(
              s.isAr ? 'المحادثات' : 'Chat Threads',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            trailing: FilledButton.tonalIcon(
              icon: const Icon(Icons.add),
              label: Text(s.isAr ? 'جديدة' : 'New'),
              onPressed: st.running ? null : () => _create(context, ref, s),
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final t in threads)
                  ListTile(
                    selected: t.id == st.threadId,
                    leading: Icon(
                      t.id == st.threadId
                          ? Icons.chat_bubble
                          : Icons.chat_bubble_outline,
                    ),
                    title: Text(t.title),
                    subtitle: (t.branch != null || t.pr != null)
                        ? Text(
                            [
                              if (t.branch != null) t.branch!,
                              if (t.pr != null) 'PR #${t.pr}',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: () => _rename(context, ref, s, t),
                        ),
                        if (t.id != ChatThread.defaultId)
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: st.running
                                ? null
                                : () => ctrl.deleteThread(t.id),
                          ),
                      ],
                    ),
                    onTap: st.running
                        ? null
                        : () async {
                            await ctrl.switchThread(t.id);
                            if (context.mounted) Navigator.pop(context);
                          },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

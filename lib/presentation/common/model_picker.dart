import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../core/errors.dart';
import '../../data/llm/model_catalog.dart';
import '../../domain/model_config.dart';

String formatTokens(int? n) {
  if (n == null) return '?';
  return n >= 1000000
      ? '${(n / 1000000).toStringAsFixed(1)}M'
      : '${(n / 1000).round()}K';
}

/// Fetches the models the saved key can use, lets the user pick one and saves
/// it as the model of [cfg]. Returns the chosen model or null.
Future<RemoteModel?> chooseModelFor(
  BuildContext context,
  WidgetRef ref,
  ModelConfig cfg,
) async {
  final s = S.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final key = await ref.read(secureStoreProvider).aiKey(cfg.keyRef);
  if (key == null || key.isEmpty) {
    messenger.showSnackBar(SnackBar(content: Text(s.noKeyToFetch)));
    return null;
  }
  if (!context.mounted) return null;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(child: CircularProgressIndicator()),
  );
  List<RemoteModel> models;
  try {
    models = await ref.read(modelCatalogProvider).list(cfg, key);
  } on AppException catch (e) {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    messenger.showSnackBar(SnackBar(content: Text(s.error(e.message))));
    return null;
  }
  if (!context.mounted) return null;
  Navigator.of(context, rootNavigator: true).pop();
  final picked = await showModalBottomSheet<RemoteModel>(
    context: context,
    isScrollControlled: true,
    builder: (_) => ModelPickerSheet(models: models),
  );
  if (picked != null) {
    ref
        .read(settingsProvider.notifier)
        .updateModel(cfg.copyWith(model: picked.id));
  }
  return picked;
}

/// Searchable list of models with context size and tool support.
class ModelPickerSheet extends StatefulWidget {
  const ModelPickerSheet({super.key, required this.models});
  final List<RemoteModel> models;
  @override
  State<ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<ModelPickerSheet> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final list = widget.models
        .where(
          (m) =>
              _q.isEmpty ||
              m.id.toLowerCase().contains(_q) ||
              m.name.toLowerCase().contains(_q),
        )
        .toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                decoration: InputDecoration(
                  hintText: s.searchModels,
                  prefixIcon: const Icon(Icons.search),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final m in list)
                    ListTile(
                      dense: true,
                      title: Text(m.id),
                      subtitle: Text(
                        [
                          if (m.inputLimit != null)
                            s.contextLimit(formatTokens(m.inputLimit)),
                          if (m.supportsTools == true) s.toolsYes,
                          if (m.supportsTools == false) s.toolsNo,
                        ].join(' · '),
                      ),
                      onTap: () => Navigator.pop(context, m),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../domain/model_config.dart';
import '../common/update_flow.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final st = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final usage = ref.watch(usageStoreProvider);
    final info = ref.watch(packageInfoProvider).value;
    return Scaffold(
      appBar: AppBar(title: Text(s.settings)),
      body: ListView(children: [
        ListTile(
          title: Text(s.language),
          trailing: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'ar', label: Text('عربي')),
              ButtonSegment(value: 'en', label: Text('EN')),
            ],
            selected: {st.languageCode},
            onSelectionChanged: (v) => n.setLanguage(v.first),
          ),
        ),
        ListTile(
          title: Text(s.theme),
          trailing: DropdownButton<ThemeMode>(
            value: st.themeMode,
            onChanged: (m) => n.setTheme(m ?? ThemeMode.dark),
            items: [
              DropdownMenuItem(value: ThemeMode.dark, child: Text(s.dark)),
              DropdownMenuItem(value: ThemeMode.light, child: Text(s.light)),
              DropdownMenuItem(value: ThemeMode.system, child: Text(s.system)),
            ],
          ),
        ),
        SwitchListTile(
          title: Text(s.notifications),
          value: st.notificationsEnabled,
          onChanged: n.setNotifications,
        ),
        const Divider(),
        _Header(s.models),
        ListTile(
          title: Text(s.defaultModel),
          trailing: DropdownButton<String>(
            value: st.defaultModelId,
            onChanged: (v) => n.setDefaultModel(v!),
            items: [for (final m in st.models) DropdownMenuItem(value: m.id, child: Text(m.label))],
          ),
        ),
        ListTile(
          title: Text(s.fallbackModel),
          trailing: DropdownButton<String?>(
            value: st.fallbackModelId,
            onChanged: n.setFallbackModel,
            items: [
              DropdownMenuItem<String?>(value: null, child: Text(s.none)),
              for (final m in st.models) DropdownMenuItem<String?>(value: m.id, child: Text(m.label)),
            ],
          ),
        ),
        for (final m in st.models) _ModelTile(model: m),
        ListTile(
          title: Text(s.tokenBudget),
          subtitle: Text(st.tokenBudget == 0 ? s.unlimited : s.tokens(st.tokenBudget)),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () => _editBudget(context, n, st.tokenBudget),
        ),
        const Divider(),
        _Header(s.usage),
        ListTile(title: Text(s.totalTokens), trailing: Text('${usage.total()}')),
        for (final m in st.models)
          if (usage.forModel(m.id) > 0)
            ListTile(dense: true, title: Text(m.label), trailing: Text('${usage.forModel(m.id)}')),
        ListTile(
          title: Text(s.resetUsage),
          leading: const Icon(Icons.restart_alt),
          onTap: () async {
            await usage.resetAll();
            ref.invalidate(usageStoreProvider);
          },
        ),
        const Divider(),
        _Header(s.updates),
        ListTile(
          title: Text(info == null ? '...' : s.currentVersion('${info.version}+${info.buildNumber}')),
          subtitle: Text(s.checkUpdates),
          leading: const Icon(Icons.system_update),
          onTap: () => checkForUpdates(context, ref),
        ),
        const Divider(),
        ListTile(
          leading: Icon(Icons.logout, color: Theme.of(context).colorScheme.error),
          title: Text(s.signOut),
          onTap: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                content: Text(s.signOutConfirm),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c, false), child: Text(s.cancel)),
                  FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(s.confirm)),
                ],
              ),
            );
            if (ok == true) {
              await ref.read(secureStoreProvider).clearAll();
              await ref.read(authProvider.notifier).signOut();
              if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
            }
          },
        ),
      ]),
    );
  }

  Future<void> _editBudget(BuildContext context, SettingsNotifier n, int current) async {
    final s = S.of(context);
    final c = TextEditingController(text: current == 0 ? '' : '$current');
    final v = await showDialog<int>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(s.tokenBudget),
        content: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(hintText: s.unlimited),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(s.cancel)),
          FilledButton(
              onPressed: () => Navigator.pop(d, int.tryParse(c.text.trim()) ?? 0),
              child: Text(s.save)),
        ],
      ),
    );
    if (v != null) n.setTokenBudget(v < 0 ? 0 : v);
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(text,
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );
}

class _ModelTile extends ConsumerWidget {
  const _ModelTile({required this.model});
  final ModelConfig model;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final key = ref.watch(_keyProvider(model.keyRef));
    final hasKey = key.value ?? false;
    return ListTile(
      leading: Icon(hasKey ? Icons.vpn_key : Icons.vpn_key_off_outlined,
          color: hasKey ? Colors.green : null),
      title: Text(model.label),
      subtitle: Text('${model.model.isEmpty ? '-' : model.model} · ${hasKey ? s.keySaved : s.keyMissing}'),
      trailing: const Icon(Icons.edit_outlined),
      onTap: () => _edit(context, ref),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final s = S.of(context);
    final nameC = TextEditingController(text: model.model);
    final urlC = TextEditingController(text: model.baseUrl);
    final keyC = TextEditingController();
    final isOpenAi = model.kind == ProviderKind.openai;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(model.label),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: nameC, decoration: InputDecoration(labelText: s.modelName)),
            if (isOpenAi)
              TextField(
                  controller: urlC,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(labelText: s.baseUrl)),
            TextField(
              controller: keyC,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(labelText: s.apiKey, helperText: s.keySaved),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(s.cancel)),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(s.save)),
        ],
      ),
    );
    if (ok != true) return;
    ref.read(settingsProvider.notifier).updateModel(
        model.copyWith(model: nameC.text.trim(), baseUrl: urlC.text.trim()));
    if (keyC.text.trim().isNotEmpty) {
      await ref.read(secureStoreProvider).setAiKey(model.keyRef, keyC.text);
      ref.invalidate(_keyProvider(model.keyRef));
    }
  }
}

final _keyProvider = FutureProvider.autoDispose.family<bool, String>((ref, keyRef) async {
  final k = await ref.read(secureStoreProvider).aiKey(keyRef);
  return k != null && k.isNotEmpty;
});

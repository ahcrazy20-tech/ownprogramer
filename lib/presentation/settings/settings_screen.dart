import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../core/errors.dart';
import '../../data/llm/limits_registry.dart';
import '../../data/llm/model_catalog.dart';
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
      subtitle: Text([
        '${model.model.isEmpty ? '-' : model.model} · ${hasKey ? s.keySaved : s.keyMissing}',
        ?LimitsRegistry.summary(model.id),
      ].join('\n')),
      isThreeLine: LimitsRegistry.summary(model.id) != null,
      trailing: const Icon(Icons.edit_outlined),
      onTap: () => _edit(context, ref),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final result = await showDialog<_EditResult>(
      context: context,
      builder: (_) => _ModelEditDialog(model: model),
    );
    if (result == null) return;
    ref.read(settingsProvider.notifier).updateModel(
        model.copyWith(model: result.modelName, baseUrl: result.baseUrl));
    if (result.key.isNotEmpty) {
      await ref.read(secureStoreProvider).setAiKey(model.keyRef, result.key);
      ref.invalidate(_keyProvider(model.keyRef));
    }
  }
}

class _EditResult {
  const _EditResult(this.modelName, this.baseUrl, this.key);
  final String modelName;
  final String baseUrl;
  final String key;
}

class _ModelEditDialog extends ConsumerStatefulWidget {
  const _ModelEditDialog({required this.model});
  final ModelConfig model;
  @override
  ConsumerState<_ModelEditDialog> createState() => _ModelEditDialogState();
}

class _ModelEditDialogState extends ConsumerState<_ModelEditDialog> {
  late final _nameC = TextEditingController(text: widget.model.model);
  late final _urlC = TextEditingController(text: widget.model.baseUrl);
  final _keyC = TextEditingController();
  bool _busy = false;
  String? _info;
  String? _error;

  @override
  void dispose() {
    _nameC.dispose();
    _urlC.dispose();
    _keyC.dispose();
    super.dispose();
  }

  String _fmt(int? n) {
    if (n == null) return '?';
    return n >= 1000000 ? '${(n / 1000000).toStringAsFixed(1)}M' : '${(n / 1000).round()}K';
  }

  Future<void> _fetch() async {
    final s = S.of(context);
    final cfg = widget.model.copyWith(baseUrl: _urlC.text.trim());
    var key = _keyC.text.trim();
    if (key.isEmpty) key = await ref.read(secureStoreProvider).aiKey(cfg.keyRef) ?? '';
    if (key.isEmpty) {
      setState(() => _error = s.noKeyToFetch);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      final catalog = ref.read(modelCatalogProvider);
      final models = await catalog.list(cfg, key);
      final info = await catalog.keyInfo(cfg, key);
      if (!mounted) return;
      setState(() => _info = [s.modelsFound(models.length), ?info].join('\n'));
      final picked = await showModalBottomSheet<RemoteModel>(
        context: context,
        isScrollControlled: true,
        builder: (_) => _ModelPicker(models: models, fmt: _fmt),
      );
      if (picked != null) _nameC.text = picked.id;
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final isOpenAi = widget.model.kind == ProviderKind.openai;
    final limits = LimitsRegistry.summary(widget.model.id);
    return AlertDialog(
      title: Text(widget.model.label),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: _nameC, decoration: InputDecoration(labelText: s.modelName)),
          if (isOpenAi)
            TextField(
                controller: _urlC,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(labelText: s.baseUrl)),
          TextField(
            controller: _keyC,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(labelText: s.apiKey, helperText: s.keySaved),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy ? null : _fetch,
            icon: _busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.cloud_download_outlined),
            label: Text(s.fetchModels),
          ),
          if (_info != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_info!)),
          if (_error != null)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          if (limits != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(limits)),
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(s.quotaNote, style: Theme.of(context).textTheme.bodySmall)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(s.cancel)),
        FilledButton(
            onPressed: () => Navigator.pop(
                context, _EditResult(_nameC.text.trim(), _urlC.text.trim(), _keyC.text.trim())),
            child: Text(s.save)),
      ],
    );
  }
}

class _ModelPicker extends StatefulWidget {
  const _ModelPicker({required this.models, required this.fmt});
  final List<RemoteModel> models;
  final String Function(int?) fmt;
  @override
  State<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<_ModelPicker> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final list = widget.models
        .where((m) => _q.isEmpty || m.id.toLowerCase().contains(_q) || m.name.toLowerCase().contains(_q))
        .toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
              decoration: InputDecoration(
                  hintText: s.searchModels,
                  prefixIcon: const Icon(Icons.search),
                  border: const OutlineInputBorder(),
                  isDense: true),
            ),
          ),
          Expanded(
            child: ListView(children: [
              for (final m in list)
                ListTile(
                  dense: true,
                  title: Text(m.id),
                  subtitle: Text([
                    if (m.inputLimit != null) s.contextLimit(widget.fmt(m.inputLimit)),
                    if (m.supportsTools == true) s.toolsYes,
                    if (m.supportsTools == false) s.toolsNo,
                  ].join(' · ')),
                  onTap: () => Navigator.pop(context, m),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

final _keyProvider = FutureProvider.autoDispose.family<bool, String>((ref, keyRef) async {
  final k = await ref.read(secureStoreProvider).aiKey(keyRef);
  return k != null && k.isNotEmpty;
});

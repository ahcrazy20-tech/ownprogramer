import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../core/errors.dart';
import '../../data/llm/limits_registry.dart';
import '../../data/llm/model_catalog.dart';
import '../../domain/llm/key_test.dart';
import '../../domain/model_config.dart';
import '../common/model_picker.dart';
import 'backup_tile.dart';
import 'routing_order_view.dart';
import 'routing_screen.dart';
import 'bench_screen.dart';
import 'usage_screen.dart';
import '../common/update_flow.dart';
import 'mcp_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final st = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final usage = ref.watch(usageStoreProvider);
    final info = ref.watch(packageInfoProvider).value;
    final geminiModels =
        st.models.where((m) => m.kind == ProviderKind.gemini).toList();
    final openRouterModels = st.models
        .where((m) => m.kind != ProviderKind.gemini && m.keyFamily == 'openrouter')
        .toList();
    final groqModels = st.models
        .where((m) => m.kind != ProviderKind.gemini && m.keyFamily == 'groq')
        .toList();
    const known = ['openrouter', 'groq', 'zai', 'moonshot', 'nvidia'];
    List<ModelConfig> family(String f) => st.models
        .where((m) => m.kind != ProviderKind.gemini && m.keyFamily == f)
        .toList();
    final zaiModels = family('zai');
    final moonshotModels = family('moonshot');
    final nvidiaModels = family('nvidia');
    final otherModels = st.models
        .where(
          (m) => m.kind != ProviderKind.gemini && !known.contains(m.keyFamily),
        )
        .toList();
    final safeDefault = st.models.any((m) => m.id == st.defaultModelId)
        ? st.defaultModelId
        : st.models.first.id;
    final safeFallback =
        st.fallbackModelId != null &&
            st.models.any((m) => m.id == st.fallbackModelId)
        ? st.fallbackModelId
        : null;
    return Scaffold(
      appBar: AppBar(title: Text(s.settings)),
      body: ListView(
        children: [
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
                DropdownMenuItem(
                  value: ThemeMode.system,
                  child: Text(s.system),
                ),
              ],
            ),
          ),
          SwitchListTile(
            title: Text(s.notifications),
            value: st.notificationsEnabled,
            onChanged: n.setNotifications,
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.groups_outlined),
            title: Text(s.routing),
            subtitle: Text(
              s.leaderModeHelp,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const RoutingScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.science_outlined),
            title: Text(s.benchTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const BenchScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.speed_outlined),
            title: Text(s.usageDashboard),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const UsageScreen()),
            ),
          ),
          const Divider(),
          _Header(s.apiKeysHeader),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              s.apiKeysHelp,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const _ProviderKeysRow(title: 'Google Gemini', family: 'gemini'),
          const _ProviderKeysRow(title: 'OpenRouter', family: 'openrouter'),
          const _ProviderKeysRow(title: 'Groq', family: 'groq'),
          const _ProviderKeysRow(title: 'z.ai (GLM)', family: 'zai'),
          const _ProviderKeysRow(title: 'Moonshot (Kimi)', family: 'moonshot'),
          const _ProviderKeysRow(title: 'NVIDIA Build', family: 'nvidia'),
          const Divider(),
          _Header(s.models),
          const RoutingOrderCard(),
          ListTile(
            title: Text(s.defaultModel),
            trailing: DropdownButton<String>(
              value: safeDefault,
              onChanged: (v) => n.setDefaultModel(v!),
              items: [
                for (final m in st.models)
                  DropdownMenuItem(value: m.id, child: Text(m.label)),
              ],
            ),
          ),
          ListTile(
            title: Text(s.fallbackModel),
            trailing: DropdownButton<String?>(
              value: safeFallback,
              onChanged: n.setFallbackModel,
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(s.none)),
                for (final m in st.models)
                  DropdownMenuItem<String?>(value: m.id, child: Text(m.label)),
              ],
            ),
          ),
          if (geminiModels.isNotEmpty) ...[
            const _SubHeader('Google Gemini (Free · 1M)'),
            for (final m in geminiModels) _ModelTile(model: m),
          ],
          if (openRouterModels.isNotEmpty) ...[
            const _SubHeader('OpenRouter (Free :free)'),
            for (final m in openRouterModels) _ModelTile(model: m),
          ],
          if (groqModels.isNotEmpty) ...[
            const _SubHeader('Groq (Free · Fast)'),
            for (final m in groqModels) _ModelTile(model: m),
          ],
          if (nvidiaModels.isNotEmpty) ...[
            const _SubHeader('NVIDIA Build (Free · ~40 rpm)'),
            for (final m in nvidiaModels) _ModelTile(model: m),
          ],
          if (zaiModels.isNotEmpty) ...[
            const _SubHeader('z.ai (needs balance)'),
            for (final m in zaiModels) _ModelTile(model: m),
          ],
          if (moonshotModels.isNotEmpty) ...[
            const _SubHeader('Moonshot (needs balance)'),
            for (final m in moonshotModels) _ModelTile(model: m),
          ],
          if (otherModels.isNotEmpty) ...[
            const _SubHeader('Custom'),
            for (final m in otherModels) _ModelTile(model: m),
          ],
          ListTile(
            leading: const Icon(Icons.restore),
            title: Text(s.resetModels),
            onTap: () {
              n.resetModelsToDefaults();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(s.resetModelsDone)),
              );
            },
          ),
          ListTile(
            title: Text(s.tokenBudget),
            subtitle: Text(
              st.tokenBudget == 0 ? s.unlimited : s.tokens(st.tokenBudget),
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _editBudget(context, n, st.tokenBudget),
          ),
          ListTile(
            leading: const Icon(Icons.extension_outlined),
            title: Text(s.mcpTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => const McpScreen())),
          ),
          const Divider(),
          _Header(s.isAr ? 'النسخ الاحتياطي' : 'Backup & Restore'),
          const BackupRestoreTiles(),
          const Divider(),
          _Header(s.usage),
          ListTile(
            title: Text(s.totalTokens),
            trailing: Text('${usage.total()}'),
          ),
          for (final m in st.models)
            if (usage.forModel(m.id) > 0)
              ListTile(
                dense: true,
                title: Text(m.label),
                trailing: Text('${usage.forModel(m.id)}'),
              ),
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
            title: Text(
              info == null
                  ? '...'
                  : s.currentVersion('${info.version}+${info.buildNumber}'),
            ),
            subtitle: Text(s.checkUpdates),
            leading: const Icon(Icons.system_update),
            onTap: () => checkForUpdates(context, ref),
          ),
          const Divider(),
          ListTile(
            leading: Icon(
              Icons.logout,
              color: Theme.of(context).colorScheme.error,
            ),
            title: Text(s.signOut),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  content: Text(s.signOutConfirm),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: Text(s.cancel),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: Text(s.confirm),
                    ),
                  ],
                ),
              );
              if (ok == true) {
                await ref.read(secureStoreProvider).clearAll();
                await ref.read(authProvider.notifier).signOut();
                if (context.mounted) {
                  Navigator.of(context).popUntil((r) => r.isFirst);
                }
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _editBudget(
    BuildContext context,
    SettingsNotifier n,
    int current,
  ) async {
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
            child: Text(s.save),
          ),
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
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );
}

class _SubHeader extends StatelessWidget {
  const _SubHeader(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: Theme.of(context).colorScheme.secondary,
      ),
    ),
  );
}

class _ProviderKeysRow extends ConsumerWidget {
  const _ProviderKeysRow({required this.title, required this.family});
  final String title;
  final String family;

  Future<void> _editSlot(
    BuildContext context,
    WidgetRef ref,
    String keyRef,
    int accountIndex,
  ) async {
    final s = S.of(context);
    final c = TextEditingController();
    final saved = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('$title · ${s.accountN(accountIndex)}'),
        content: TextField(
          controller: c,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: s.apiKey),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(d, c.text.trim()),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (saved == null) return;
    await ref.read(secureStoreProvider).setAiKey(keyRef, saved);
    ref.invalidate(_keyProvider(keyRef));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refs = [
      family,
      for (var n = 2; n <= ModelConfig.maxKeySlots; n++) '$family#$n',
    ];
    final has = [
      for (final r in refs) ref.watch(_keyProvider(r)).value ?? false,
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: Theme.of(context).textTheme.bodyMedium),
          ),
          for (var i = 0; i < refs.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            ActionChip(
              visualDensity: VisualDensity.compact,
              avatar: Icon(
                has[i] ? Icons.check_circle : Icons.vpn_key_outlined,
                size: 16,
                color: has[i] ? Colors.green : null,
              ),
              label: Text('${i + 1}'),
              onPressed: () => _editSlot(context, ref, refs[i], i + 1),
            ),
          ],
        ],
      ),
    );
  }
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
      leading: Icon(
        hasKey ? Icons.vpn_key : Icons.vpn_key_off_outlined,
        color: hasKey ? Colors.green : null,
      ),
      title: Text(model.label),
      subtitle: Text(
        [
          '${model.model.isEmpty ? '-' : model.model} · ${hasKey ? s.keySaved : s.keyMissing}',
          ?LimitsRegistry.summary(model.id),
        ].join('\n'),
      ),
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
    final notifier = ref.read(settingsProvider.notifier);
    if (result.remove) {
      notifier.removeModel(model.id);
      return;
    }
    final keyRef = result.keyRef.isEmpty ? model.keyRef : result.keyRef;
    notifier.updateModel(
      model.copyWith(
        model: result.modelName,
        baseUrl: result.baseUrl,
        dailyLimit: result.dailyLimit,
        keyRef: keyRef,
      ),
    );
    if (result.addVariant) notifier.addVariant(model.copyWith(keyRef: keyRef));
    if (result.key.isNotEmpty) {
      await ref.read(secureStoreProvider).setAiKey(keyRef, result.key);
      ref.invalidate(_keyProvider(keyRef));
    }
  }
}

class _EditResult {
  const _EditResult(
    this.modelName,
    this.baseUrl,
    this.key,
    this.dailyLimit, {
    this.keyRef = '',
    this.remove = false,
    this.addVariant = false,
  });
  final String modelName;
  final String baseUrl;
  final String key;
  final int dailyLimit;
  final String keyRef;
  final bool remove;
  final bool addVariant;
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
  late final _limitC = TextEditingController(
    text: '${widget.model.dailyLimit}',
  );
  late String _keyRef = widget.model.keyRef;
  bool _busy = false;
  String? _info;
  String? _error;

  @override
  void dispose() {
    _nameC.dispose();
    _urlC.dispose();
    _keyC.dispose();
    _limitC.dispose();
    super.dispose();
  }

  /// The built-in model name for this preset (null for custom entries).
  String? _presetModelName() {
    for (final d in ModelConfig.defaults) {
      if (d.id == widget.model.id && d.model.isNotEmpty) return d.model;
    }
    return null;
  }

  Future<void> _testKeys() async {
    final s = S.of(context);
    final st = ref.read(settingsProvider);
    final store = ref.read(secureStoreProvider);
    final family = widget.model.keyFamily;
    final slots = <String>{
      family,
      ...st.extraKeyRefs.where((r) => r.split('#').first == family),
    }.toList();
    setState(() {
      _busy = true;
      _info = null;
      _error = null;
    });
    final lines = <String>[];
    for (final ref0 in slots) {
      var key = ref0 == _keyRef ? _keyC.text.trim() : '';
      if (key.isEmpty) key = await store.aiKey(ref0) ?? '';
      if (key.isEmpty) continue;
      final cfg = widget.model.copyWith(
        model: _nameC.text.trim(),
        baseUrl: _urlC.text.trim(),
      );
      final name = s.keyN(ref0.contains('#') ? ref0.split('#').last : '1');
      try {
        final r = await testProvider(buildSingleKeyProvider(cfg, key, maxTokens: 16));
        final label = switch (r.status) {
          KeyTestStatus.works => s.keyWorks,
          KeyTestStatus.badKey => s.keyBad,
          KeyTestStatus.noBalance => s.keyNoBalance,
          KeyTestStatus.rateLimit => s.keyRate,
          KeyTestStatus.upstream => s.keyUpstream,
          KeyTestStatus.slow => s.keySlow,
          KeyTestStatus.wrongModel => s.keyWrongModel,
          KeyTestStatus.error => s.keyError,
        };
        final d = r.detail.length > 400 ? r.detail.substring(0, 400) : r.detail;
        lines.add(s.keyTestLine(name, label, r.ok ? '' : d));
      } on AppException catch (e) {
        lines.add(s.keyTestLine(name, s.keyError, e.message));
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _info = lines.isEmpty ? s.noKeysToTest : lines.join('\n');
    });
  }

  Future<void> _fetch() async {
    final s = S.of(context);
    final cfg = widget.model.copyWith(
      baseUrl: _urlC.text.trim(),
      keyRef: _keyRef,
    );
    var key = _keyC.text.trim();
    if (key.isEmpty) {
      key = await ref.read(secureStoreProvider).aiKey(cfg.keyRef) ?? '';
    }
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
        builder: (_) => ModelPickerSheet(models: models),
      );
      if (picked != null) _nameC.text = picked.id;
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  _EditResult _result({bool addVariant = false}) => _EditResult(
    _nameC.text.trim(),
    _urlC.text.trim(),
    _keyC.text.trim(),
    int.tryParse(_limitC.text.trim()) ?? 0,
    keyRef: _keyRef,
    addVariant: addVariant,
  );

  Widget _keySlotPicker(S s) {
    final st = ref.watch(settingsProvider);
    final family = widget.model.keyFamily;
    final slots = <String>{
      family,
      _keyRef,
      ...st.extraKeyRefs.where((r) => r.split('#').first == family),
    }.toList();
    return DropdownButtonFormField<String>(
      initialValue: _keyRef,
      decoration: InputDecoration(labelText: s.keySlot),
      items: [
        for (final r in slots)
          DropdownMenuItem(
            value: r,
            child: Text(s.keyN(r.contains('#') ? r.split('#').last : '1')),
          ),
        DropdownMenuItem(value: '__new__', child: Text(s.addKeySlot)),
      ],
      onChanged: (v) {
        if (v == null) return;
        setState(
          () => _keyRef = v == '__new__'
              ? ref.read(settingsProvider.notifier).newKeySlot(family)
              : v,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final isOpenAi = widget.model.kind == ProviderKind.openai;
    final limits = LimitsRegistry.summary(widget.model.id);
    return AlertDialog(
      title: Text(widget.model.label),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameC,
              decoration: InputDecoration(labelText: s.modelName),
            ),
            if (isOpenAi)
              TextField(
                controller: _urlC,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(labelText: s.baseUrl),
              ),
            _keySlotPicker(s),
            TextField(
              controller: _keyC,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: s.apiKey,
                helperText: s.keySaved,
              ),
            ),
            TextField(
              controller: _limitC,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: s.dailyLimit,
                helperText: s.usedToday(
                  ref.read(routerStoreProvider).usedToday(widget.model.id),
                ),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy ? null : _fetch,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_download_outlined),
              label: Text(s.fetchModels),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _testKeys,
              icon: const Icon(Icons.vpn_key_outlined),
              label: Text(s.testKeys),
            ),
            if (_presetModelName() case final d? when d != _nameC.text.trim())
              TextButton.icon(
                onPressed: () => setState(() => _nameC.text = d),
                icon: const Icon(Icons.restore),
                label: Text(s.restoreModelName(d)),
              ),
            if (_info != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_info!),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (limits != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(limits),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                s.quotaNote,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.model.isVariant)
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              const _EditResult('', '', '', 0, remove: true),
            ),
            child: Text(s.removeModel),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context, _result(addVariant: true)),
          child: Text(s.addModel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _result()),
          child: Text(s.save),
        ),
      ],
    );
  }
}

final _keyProvider = FutureProvider.autoDispose.family<bool, String>((
  ref,
  keyRef,
) async {
  final k = await ref.read(secureStoreProvider).aiKey(keyRef);
  return k != null && k.isNotEmpty;
});

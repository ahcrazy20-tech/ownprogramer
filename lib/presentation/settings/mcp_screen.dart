import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../app/mcp_servers.dart';
import '../../app/providers.dart';
import '../../data/mcp/mcp_client.dart';
import '../../domain/mcp/mcp_server.dart';

/// Settings > External tools (MCP): add servers, test connections, inspect
/// discovered tools, and toggle individual tools on/off.
class McpScreen extends ConsumerStatefulWidget {
  const McpScreen({super.key});

  @override
  ConsumerState<McpScreen> createState() => _McpScreenState();
}

class _McpScreenState extends ConsumerState<McpScreen> {
  final Map<String, List<McpToolInfo>> _discovered = {};
  final Map<String, String> _errors = {};
  final Set<String> _testing = {};

  Future<void> _testServer(McpServerConfig m) async {
    setState(() {
      _testing.add(m.id);
      _errors.remove(m.id);
    });
    try {
      final key = await ref.read(secureStoreProvider).mcpKey(m.id);
      final tools = await McpClient(
        url: m.url,
        keyHeader: m.keyHeader,
        key: key,
      ).listTools();
      if (!mounted) return;
      setState(() => _discovered[m.id] = tools);
    } on McpException catch (e) {
      if (!mounted) return;
      setState(() => _errors[m.id] = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _errors[m.id] = 'Connection failed.');
    } finally {
      if (mounted) setState(() => _testing.remove(m.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final servers = ref.watch(mcpServersProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s.mcpTitle)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _add(context),
        icon: const Icon(Icons.add),
        label: Text(s.mcpAdd),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 88),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              s.mcpIntro,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (servers.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(child: Text(s.mcpNone)),
            ),
          for (final m in servers) _serverCard(context, s, m),
        ],
      ),
    );
  }

  Widget _serverCard(BuildContext context, S s, McpServerConfig m) {
    final testing = _testing.contains(m.id);
    final tools = _discovered[m.id];
    final err = _errors[m.id];
    final disabledCount = m.disabledTools.length;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.extension_outlined),
            title: Text(m.name),
            subtitle: Text(
              [
                m.url,
                if (tools != null) s.mcpTools(tools.length),
                if (disabledCount > 0)
                  s.isAr ? '$disabledCount معطّلة' : '$disabledCount disabled',
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: s.mcpTest,
                  icon: testing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.bolt),
                  onPressed: testing ? null : () => _testServer(m),
                ),
                Switch(
                  value: m.enabled,
                  onChanged: (v) =>
                      ref.read(mcpServersProvider.notifier).setEnabled(m.id, v),
                ),
              ],
            ),
            onTap: () => _edit(context, m),
          ),
          if (err != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  err,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            ),
          if (tools != null && tools.isNotEmpty)
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                initiallyExpanded: true,
                title: Text(
                  s.mcpTools(tools.length),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                children: [
                  for (final t in tools)
                    SwitchListTile(
                      dense: true,
                      title: Text(t.name),
                      subtitle: t.description.trim().isEmpty
                          ? null
                          : Text(
                              t.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                      value: !m.disabledTools.contains(t.name),
                      onChanged: (on) => ref
                          .read(mcpServersProvider.notifier)
                          .setToolEnabled(m.id, t.name, on),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _add(BuildContext context) async {
    final s = S.of(context);
    final picked = await showModalBottomSheet<McpPreset?>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final p in McpPreset.all)
              ListTile(
                title: Text(p.name),
                subtitle: Text(s.isAr ? p.descAr : p.descEn),
                onTap: () => Navigator.pop(c, p),
              ),
            ListTile(
              leading: const Icon(Icons.tune),
              title: Text(s.mcpCustom),
              onTap: () => Navigator.pop(c, null),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    await _edit(context, null, preset: picked);
  }

  Future<void> _edit(
    BuildContext context,
    McpServerConfig? existing, {
    McpPreset? preset,
  }) async {
    final s = S.of(context);
    final nameC = TextEditingController(
      text: existing?.name ?? preset?.name ?? '',
    );
    final urlC = TextEditingController(
      text: existing?.url ?? preset?.url ?? '',
    );
    final headerC = TextEditingController(
      text: existing?.keyHeader ?? preset?.keyHeader ?? 'Authorization',
    );
    final keyC = TextEditingController();
    final id =
        existing?.id ?? DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    String? err;
    String? status;
    var busy = false;
    List<McpToolInfo>? testedTools;

    McpServerConfig current() => McpServerConfig(
      id: id,
      name: nameC.text.trim().isEmpty ? 'MCP' : nameC.text.trim(),
      url: urlC.text.trim(),
      keyHeader: headerC.text.trim().isEmpty
          ? 'Authorization'
          : headerC.text.trim(),
      enabled: existing?.enabled ?? true,
      disabledTools: existing?.disabledTools ?? const {},
    );

    final action = await showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: Text(existing?.name ?? s.mcpAdd),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameC,
                  decoration: InputDecoration(labelText: s.mcpName),
                ),
                TextField(
                  controller: urlC,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: s.mcpUrl,
                    errorText: err,
                  ),
                ),
                TextField(
                  controller: headerC,
                  autocorrect: false,
                  decoration: InputDecoration(labelText: s.mcpKeyHeader),
                ),
                TextField(
                  controller: keyC,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: s.mcpKeyOptional,
                    helperText: existing == null ? null : s.keySaved,
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.bolt),
                  label: Text(busy ? s.mcpTesting : s.mcpTest),
                  onPressed: busy
                      ? null
                      : () async {
                          final cfg = current();
                          if (McpServerConfig.validateUrl(cfg.url) != null) {
                            setLocal(() => err = s.mcpBadUrl);
                            return;
                          }
                          setLocal(() {
                            err = null;
                            busy = true;
                            status = null;
                          });
                          String msg;
                          try {
                            final typed = keyC.text.trim();
                            final key = typed.isNotEmpty
                                ? typed
                                : await ref
                                      .read(secureStoreProvider)
                                      .mcpKey(id);
                            final tools = await McpClient(
                              url: cfg.url,
                              keyHeader: cfg.keyHeader,
                              key: key,
                            ).listTools();
                            testedTools = tools;
                            msg =
                                '${s.mcpTools(tools.length)}: '
                                '${tools.take(6).map((t) => t.name).join(', ')}'
                                '${tools.length > 6 ? ', …' : ''}';
                          } on McpException catch (e) {
                            msg = e.message;
                          } catch (_) {
                            msg = 'Connection failed.';
                          }
                          if (d.mounted) {
                            setLocal(() {
                              busy = false;
                              status = msg;
                            });
                          }
                        },
                ),
                if (status != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      status!,
                      style: Theme.of(d).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () => Navigator.pop(d, 'delete'),
                child: Text(
                  s.mcpDelete,
                  style: TextStyle(color: Theme.of(d).colorScheme.error),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () {
                if (McpServerConfig.validateUrl(urlC.text) != null) {
                  setLocal(() => err = s.mcpBadUrl);
                  return;
                }
                Navigator.pop(d, 'save');
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    if (action == 'save') {
      await ref
          .read(mcpServersProvider.notifier)
          .upsert(current(), key: keyC.text.trim().isEmpty ? null : keyC.text);
      if (testedTools != null && mounted) {
        setState(() => _discovered[id] = testedTools!);
      }
    } else if (action == 'delete' && existing != null) {
      await ref.read(mcpServersProvider.notifier).remove(existing.id);
      if (mounted) {
        setState(() {
          _discovered.remove(existing.id);
          _errors.remove(existing.id);
        });
      }
    }
  }
}

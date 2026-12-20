import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/mcp_servers.dart';
import '../../app/providers.dart';
import '../../data/mcp/mcp_client.dart';
import '../../domain/mcp/mcp_server.dart';

/// Settings > External tools (MCP): add servers, test them, switch them off.
class McpScreen extends ConsumerWidget {
  const McpScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final servers = ref.watch(mcpServersProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s.mcpTitle)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _add(context, ref),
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
          for (final m in servers)
            ListTile(
              leading: const Icon(Icons.extension_outlined),
              title: Text(m.name),
              subtitle: Text(
                m.url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Switch(
                value: m.enabled,
                onChanged: (v) =>
                    ref.read(mcpServersProvider.notifier).setEnabled(m.id, v),
              ),
              onTap: () => _edit(context, ref, m),
            ),
        ],
      ),
    );
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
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
    // Dismissing the sheet also returns null; a custom entry is a deliberate tap,
    // so an empty form is harmless either way.
    await _edit(context, ref, null, preset: picked);
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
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

    McpServerConfig current() => McpServerConfig(
      id: id,
      name: nameC.text.trim().isEmpty ? 'MCP' : nameC.text.trim(),
      url: urlC.text.trim(),
      keyHeader: headerC.text.trim().isEmpty
          ? 'Authorization'
          : headerC.text.trim(),
      enabled: existing?.enabled ?? true,
    );

    final action = await showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setState) => AlertDialog(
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
                            setState(() => err = s.mcpBadUrl);
                            return;
                          }
                          setState(() {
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
                            setState(() {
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
                  setState(() => err = s.mcpBadUrl);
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
    } else if (action == 'delete' && existing != null) {
      await ref.read(mcpServersProvider.notifier).remove(existing.id);
    }
  }
}

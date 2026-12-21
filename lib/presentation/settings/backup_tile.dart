import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../app/mcp_servers.dart';
import '../../app/settings.dart';
import '../../domain/settings_backup.dart';

/// Export/Import non-secret configuration (chains, models, MCP servers without
/// keys, and repo notes) as portable JSON via the clipboard or text dialog.
class BackupRestoreTiles extends ConsumerWidget {
  const BackupRestoreTiles({super.key});

  Future<void> _export(BuildContext context, WidgetRef ref) async {
    final s = S.of(context);
    final json = SettingsBackup.exportJson(ref.read(prefsProvider));
    await Clipboard.setData(ClipboardData(text: json));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          s.isAr
              ? 'تم نسخ النسخة الاحتياطية (بدون مفاتيح API) للحافظة.'
              : 'Backup JSON copied to clipboard (API keys excluded).',
        ),
      ),
    );
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final s = S.of(context);
    final c = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(s.isAr ? 'استعادة الإعدادات' : 'Restore Backup'),
        content: TextField(
          controller: c,
          minLines: 4,
          maxLines: 10,
          textDirection: TextDirection.ltr,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: InputDecoration(
            hintText: s.isAr
                ? 'الصق نص JSON هنا (بدون مفاتيح)...'
                : 'Paste backup JSON here (keys excluded)...',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(d, c.text.trim()),
            child: Text(s.isAr ? 'استعادة' : 'Restore'),
          ),
        ],
      ),
    );
    if (raw == null || raw.isEmpty || !context.mounted) return;
    try {
      final summary = await SettingsBackup.importJson(
        ref.read(prefsProvider),
        raw,
      );
      ref.invalidate(settingsProvider);
      ref.invalidate(mcpServersProvider);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isAr
                ? 'تمت الاستعادة: ${summary.models} موديل، ${summary.mcpServers} سيرفر MCP، ${summary.notes} ملاحظة.'
                : 'Restored ${summary.models} model(s), ${summary.mcpServers} MCP server(s), ${summary.notes} note(s).',
          ),
        ),
      );
    } on FormatException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(s.error(e.message))),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.upload_outlined),
          title: Text(s.isAr ? 'تصدير نسخة احتياطية (JSON)' : 'Export Backup (JSON)'),
          subtitle: Text(
            s.isAr
                ? 'ينسخ السلاسل وMCP والملاحظات بدون مفاتيح API'
                : 'Copies chains, MCP configs, and notes (no API keys)',
          ),
          onTap: () => _export(context, ref),
        ),
        ListTile(
          leading: const Icon(Icons.download_outlined),
          title: Text(s.isAr ? 'استيراد نسخة احتياطية (JSON)' : 'Import Backup (JSON)'),
          onTap: () => _import(context, ref),
        ),
      ],
    );
  }
}

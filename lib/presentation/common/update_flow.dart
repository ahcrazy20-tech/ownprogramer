import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../core/errors.dart';
import '../../data/update/update_service.dart';

/// Checks GitHub Releases for a newer build and offers to download+install it.
/// With [silent] nothing is shown unless an update exists.
Future<void> checkForUpdates(
  BuildContext context,
  WidgetRef ref, {
  bool silent = false,
}) async {
  final s = S.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final info = await ref.read(packageInfoProvider.future);
    final current = int.tryParse(info.buildNumber) ?? 0;
    final update = await ref.read(updateServiceProvider).check(current);
    if (!context.mounted) return;
    if (update == null) {
      if (!silent) messenger.showSnackBar(SnackBar(content: Text(s.upToDate)));
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _UpdateDialog(update: update),
    );
  } on AppException catch (e) {
    if (!silent) {
      messenger.showSnackBar(SnackBar(content: Text(s.error(e.message))));
    }
  } catch (_) {
    // Silent checks never bother the user (e.g. offline).
  }
}

class _UpdateDialog extends ConsumerStatefulWidget {
  const _UpdateDialog({required this.update});
  final UpdateInfo update;
  @override
  ConsumerState<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends ConsumerState<_UpdateDialog> {
  double? _progress;
  String? _error;

  Future<void> _go() async {
    final svc = ref.read(updateServiceProvider);
    setState(() {
      _progress = 0;
      _error = null;
    });
    try {
      final file = await svc.download(widget.update, (p) {
        if (mounted) setState(() => _progress = p);
      });
      await svc.install(file);
      if (mounted) Navigator.of(context).pop();
    } on AppException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final busy = _progress != null;
    return AlertDialog(
      title: Text(s.updateAvailable(widget.update.tag)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.update.notes.trim().isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: SingleChildScrollView(child: Text(widget.update.notes)),
            ),
          const SizedBox(height: 8),
          Text(s.installPrompt, style: Theme.of(context).textTheme.bodySmall),
          if (busy) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _progress),
            const SizedBox(height: 4),
            Text(s.downloading),
          ],
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.of(context).pop(),
          child: Text(s.later),
        ),
        FilledButton(onPressed: busy ? null : _go, child: Text(s.download)),
      ],
    );
  }
}

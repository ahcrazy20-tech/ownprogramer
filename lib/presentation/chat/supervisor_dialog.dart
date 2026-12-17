import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../core/errors.dart';
import '../../data/github/supervisor_installer.dart';
import '../../domain/entities.dart';

/// Explains the Claude supervisor setup and installs its workflow via a PR.
Future<void> showSupervisorDialog(
  BuildContext context,
  WidgetRef ref,
  RepoRef repo,
) {
  final s = S.of(context);
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(s.claudeSupervisor),
      content: SingleChildScrollView(child: SelectableText(s.supervisorHelp)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(s.cancel)),
        FilledButton(
          onPressed: () async {
            Navigator.pop(c);
            String msg;
            try {
              final gh = ref.read(githubProvider);
              if (gh == null) throw AppException('Not signed in to GitHub.');
              final url = await SupervisorInstaller(gh).install(repo);
              msg = url == null
                  ? s.supervisorExists
                  : s.supervisorPrOpened(url);
            } on AppException catch (e) {
              msg = e.message;
            }
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(msg),
                  duration: const Duration(seconds: 12),
                ),
              );
            }
          },
          child: Text(s.supervisorInstall),
        ),
      ],
    ),
  );
}

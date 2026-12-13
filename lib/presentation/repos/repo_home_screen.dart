import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../domain/entities.dart';
import '../chat/chat_controller.dart';
import '../chat/chat_screen.dart';
import '../files/files_screen.dart';
import '../prs/prs_actions_screen.dart';
import '../prs/run_watcher.dart';

class RepoHomeScreen extends ConsumerStatefulWidget {
  const RepoHomeScreen({super.key, required this.repo});
  final RepoInfo repo;
  @override
  ConsumerState<RepoHomeScreen> createState() => _RepoHomeScreenState();
}

class _RepoHomeScreenState extends ConsumerState<RepoHomeScreen> {
  int _tab = 0;

  /// Switches to chat and sends a prompt (used by "Fix with AI").
  void _askAi(String prompt) {
    setState(() => _tab = 0);
    ref.read(chatControllerProvider(widget.repo.ref).notifier).send(prompt);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    // Keeps the background poller alive while this repo is open.
    ref.watch(runWatcherProvider(widget.repo.ref));
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: [
          ChatScreen(repo: widget.repo),
          FilesScreen(repo: widget.repo),
          PrsActionsScreen(repo: widget.repo, onAskAi: _askAi),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.chat_bubble_outline),
            selectedIcon: const Icon(Icons.chat_bubble),
            label: s.chat,
          ),
          NavigationDestination(
            icon: const Icon(Icons.folder_outlined),
            selectedIcon: const Icon(Icons.folder),
            label: s.files,
          ),
          NavigationDestination(
            icon: const Icon(Icons.merge_type),
            label: s.prsActions,
          ),
        ],
      ),
    );
  }
}

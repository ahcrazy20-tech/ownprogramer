import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../domain/entities.dart';

/// Per-repo memory: durable notes sent to the model with every request.
class NotesScreen extends ConsumerStatefulWidget {
  const NotesScreen({super.key, required this.repo});
  final RepoRef repo;
  @override
  ConsumerState<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends ConsumerState<NotesScreen> {
  final _c = TextEditingController();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    ref.read(notesStoreProvider).read(widget.repo.fullName).then((t) {
      if (mounted) {
        setState(() {
          _c.text = t;
          _loaded = true;
        });
      }
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.repoNotes),
        actions: [
          TextButton(
            onPressed: !_loaded
                ? null
                : () async {
                    await ref
                        .read(notesStoreProvider)
                        .write(widget.repo.fullName, _c.text);
                    if (context.mounted) Navigator.of(context).pop();
                  },
            child: Text(s.save),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Text(s.repoNotesHint, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Expanded(
              child: TextField(
                controller: _c,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: const InputDecoration(border: OutlineInputBorder()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

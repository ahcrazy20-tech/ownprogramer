import 'package:material_ui/material_ui.dart';

/// Lightweight pure-Flutter Markdown renderer for in-app docs preview
/// (`README.md`, `SPEC.md`, changelogs) without adding external packages.
class MarkdownPreview extends StatelessWidget {
  const MarkdownPreview({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final lines = text.split('\n');
    final widgets = <Widget>[];
    final codeBuf = StringBuffer();
    var inCode = false;

    void flushCode() {
      if (codeBuf.isEmpty) return;
      widgets.add(
        Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: SelectableText(
            codeBuf.toString().trimRight(),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
      );
      codeBuf.clear();
    }

    for (final raw in lines) {
      if (raw.trimLeft().startsWith('```')) {
        if (inCode) {
          flushCode();
          inCode = false;
        } else {
          inCode = true;
        }
        continue;
      }
      if (inCode) {
        codeBuf.writeln(raw);
        continue;
      }
      final t = raw.trim();
      if (t.isEmpty) {
        widgets.add(const SizedBox(height: 6));
      } else if (t.startsWith('### ')) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 2),
            child: SelectableText(
              t.substring(4),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        );
      } else if (t.startsWith('## ')) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: SelectableText(
              t.substring(3),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        );
      } else if (t.startsWith('# ')) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: SelectableText(
              t.substring(2),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        );
      } else if (t.startsWith('- [x] ') || t.startsWith('- [X] ')) {
        widgets.add(
          Row(
            children: [
              const Icon(Icons.check_box, size: 16, color: Colors.green),
              const SizedBox(width: 6),
              Expanded(child: SelectableText(t.substring(6))),
            ],
          ),
        );
      } else if (t.startsWith('- [ ] ')) {
        widgets.add(
          Row(
            children: [
              const Icon(Icons.check_box_outline_blank, size: 16),
              const SizedBox(width: 6),
              Expanded(child: SelectableText(t.substring(6))),
            ],
          ),
        );
      } else if (t.startsWith('- ') || t.startsWith('* ')) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: SelectableText('• ${t.substring(2)}'),
          ),
        );
      } else if (t.startsWith('> ')) {
        widgets.add(
          Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              border: BorderDirectional(
                start: BorderSide(
                  width: 3,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
            child: SelectableText(t.substring(2)),
          ),
        );
      } else {
        widgets.add(SelectableText(t));
      }
    }
    if (inCode) flushCode();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }
}

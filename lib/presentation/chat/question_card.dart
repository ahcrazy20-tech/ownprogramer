import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';

/// Shows an agent question (ask_user) with tap-to-answer options and a free
/// text field.
class QuestionCard extends StatefulWidget {
  const QuestionCard({
    super.key,
    required this.question,
    required this.options,
    required this.onAnswer,
  });
  final String question;
  final List<String> options;
  final void Function(String? answer) onAnswer;

  @override
  State<QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends State<QuestionCard> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _sendTyped() {
    final t = _text.text.trim();
    if (t.isNotEmpty) widget.onAnswer(t);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.primary, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.help_outline, color: scheme.primary),
                const SizedBox(width: 8),
                Text(
                  s.questionTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(widget.question),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final o in widget.options)
                  FilledButton.tonal(
                    onPressed: () => widget.onAnswer(o),
                    child: Text(o),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    decoration: InputDecoration(
                      hintText: s.questionOther,
                      isDense: true,
                    ),
                    onSubmitted: (_) => _sendTyped(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: s.questionSend,
                  onPressed: _sendTyped,
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

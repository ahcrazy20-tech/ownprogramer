/// A short checklist the worker keeps up to date with the `update_plan` tool.
/// It is re-sent in the system prompt on every request, so it survives history
/// compaction and long tasks.
enum PlanStatus { todo, doing, done }

class PlanItem {
  const PlanItem(this.text, this.status);
  final String text;
  final PlanStatus status;
}

class TaskPlan {
  static const maxItems = 12;
  static const maxItemChars = 140;

  List<PlanItem> items = const [];

  bool get isEmpty => items.isEmpty;
  bool get allDone =>
      items.isNotEmpty && items.every((i) => i.status == PlanStatus.done);

  void clear() => items = const [];

  /// Replaces the plan from tool arguments:
  /// `{items: [{text, status: todo|doing|done}, ...]}`. Throws [FormatException]
  /// when nothing usable was given.
  void update(Object? raw) {
    if (raw is! List || raw.isEmpty) {
      throw const FormatException('"items" must be a non-empty list.');
    }
    final out = <PlanItem>[];
    for (final e in raw.take(maxItems)) {
      String text;
      var status = PlanStatus.todo;
      if (e is String) {
        text = e;
      } else if (e is Map) {
        text = '${e['text'] ?? ''}';
        final s = '${e['status'] ?? 'todo'}'.toLowerCase();
        status = switch (s) {
          'done' || 'completed' => PlanStatus.done,
          'doing' || 'in_progress' || 'active' => PlanStatus.doing,
          _ => PlanStatus.todo,
        };
      } else {
        continue;
      }
      text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isEmpty) continue;
      if (text.length > maxItemChars) {
        text = '${text.substring(0, maxItemChars)}…';
      }
      out.add(PlanItem(text, status));
    }
    if (out.isEmpty) {
      throw const FormatException('No plan item had any text.');
    }
    items = out;
  }

  /// Text for the tool result and the system prompt (empty when no plan).
  String render() {
    if (items.isEmpty) return '';
    return [
      for (var i = 0; i < items.length; i++)
        '${i + 1}. [${switch (items[i].status) {
          PlanStatus.done => 'x',
          PlanStatus.doing => '~',
          PlanStatus.todo => ' ',
        }}] ${items[i].text}',
    ].join('\n');
  }
}

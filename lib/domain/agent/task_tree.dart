/// Tree planning: a big task is split into small nodes, each with a clear
/// success condition. When a node fails, only that node is re-planned; the
/// finished siblings stay done. It is repeated in the system prompt on every
/// request, so it survives long runs.
enum NodeStatus { todo, doing, done, failed }

class TreeNode {
  TreeNode({
    required this.id,
    required this.title,
    required this.doneWhen,
    List<TreeNode>? children,
    this.status = NodeStatus.todo,
    this.note = '',
    this.attempts = 0,
  }) : children = children ?? [];

  final String id;
  String title;
  String doneWhen;
  final List<TreeNode> children;
  NodeStatus status;
  String note;
  int attempts;

  bool get isLeaf => children.isEmpty;
}

class TaskTree {
  static const maxNodes = 30;
  static const maxDepth = 3;
  static const maxAttempts = 3;

  final List<TreeNode> roots = [];

  bool get isEmpty => roots.isEmpty;
  void clear() => roots.clear();

  Iterable<TreeNode> _all([List<TreeNode>? from]) sync* {
    for (final n in from ?? roots) {
      yield n;
      yield* _all(n.children);
    }
  }

  TreeNode? find(String id) {
    for (final n in _all()) {
      if (n.id == id) return n;
    }
    return null;
  }

  int get count => _all().length;

  /// Replaces the whole tree. Raw form: `[{title, done_when, children: [...]}]`
  /// (ids are assigned as 1, 1.1, 1.2, 2, ...). Throws [FormatException].
  void set(Object? raw) {
    final nodes = _build(raw, '', 1);
    if (nodes.isEmpty) throw const FormatException('"nodes" must be a non-empty list.');
    roots
      ..clear()
      ..addAll(nodes);
    if (count > maxNodes) {
      roots.clear();
      throw const FormatException('Too many nodes (max $maxNodes). Merge small steps.');
    }
    _checkCriteria();
  }

  void _checkCriteria() {
    for (final n in _all()) {
      if (n.isLeaf && n.doneWhen.trim().isEmpty) {
        final id = n.id;
        roots.clear();
        throw FormatException('Leaf "$id" has no "done_when": every small task needs a concrete success condition (a test, a build, an observable result).');
      }
    }
  }

  List<TreeNode> _build(Object? raw, String prefix, int depth) {
    if (raw is! List) return [];
    final out = <TreeNode>[];
    var i = 0;
    for (final e in raw) {
      if (e is! Map) continue;
      final title = '${e['title'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (title.isEmpty) continue;
      i++;
      final id = prefix.isEmpty ? '$i' : '$prefix.$i';
      final kids = depth < maxDepth ? _build(e['children'], id, depth + 1) : <TreeNode>[];
      out.add(TreeNode(
        id: id,
        title: title.length > 120 ? '${title.substring(0, 120)}…' : title,
        doneWhen: '${e['done_when'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim(),
        children: kids,
      ));
    }
    return out;
  }

  /// Marks a node. A parent becomes done when all its children are done and
  /// failed when one child exhausted its attempts. Returns a hint for the model.
  String mark(String id, NodeStatus status, {String note = ''}) {
    final n = find(id);
    if (n == null) throw FormatException('No node "$id".');
    if (!n.isLeaf && status == NodeStatus.done && n.children.any((c) => c.status != NodeStatus.done)) {
      throw FormatException('Node $id still has unfinished children.');
    }
    n.status = status;
    n.note = note.trim();
    if (status == NodeStatus.failed) n.attempts++;
    _roll(roots);
    if (status == NodeStatus.failed) {
      return n.attempts >= maxAttempts
          ? 'Node $id failed ${n.attempts} times. Do not retry it the same way: replan it into different smaller steps (action "replan"), or tell the user it is blocked.'
          : 'Node $id failed (attempt ${n.attempts}/$maxAttempts). Use action "replan" to split ONLY this node into new smaller steps; finished nodes stay done.';
    }
    return '';
  }

  void _roll(List<TreeNode> nodes) {
    for (final n in nodes) {
      if (n.isLeaf) continue;
      _roll(n.children);
      if (n.children.every((c) => c.status == NodeStatus.done)) {
        n.status = NodeStatus.done;
      } else if (n.status == NodeStatus.done) {
        n.status = NodeStatus.doing;
      } else if (n.children.any((c) => c.status != NodeStatus.todo) && n.status == NodeStatus.todo) {
        n.status = NodeStatus.doing;
      }
    }
  }

  /// Re-plans one node: its subtree is replaced by [raw] children; the rest of
  /// the tree is untouched. Counts the old failure as an attempt.
  void replan(String id, Object? raw) {
    final n = find(id);
    if (n == null) throw FormatException('No node "$id".');
    final kids = _build(raw, id, id.split('.').length + 1);
    if (kids.isEmpty) throw const FormatException('"children" must be a non-empty list.');
    final before = n.children.length;
    n.children
      ..clear()
      ..addAll(kids);
    n.status = NodeStatus.doing;
    n.note = '';
    if (count > maxNodes) {
      n.children.clear();
      throw FormatException('Too many nodes (max $maxNodes).');
    }
    try {
      _checkCriteria();
    } on FormatException {
      n.children.clear();
      rethrow;
    } finally {
      if (before == 0 && n.children.isEmpty) n.status = NodeStatus.failed;
    }
  }

  /// First leaf that is not done and not blocked: what to work on next.
  TreeNode? get next {
    for (final n in _all()) {
      if (n.isLeaf && (n.status == NodeStatus.todo || n.status == NodeStatus.doing)) return n;
    }
    return null;
  }

  bool get allDone => roots.isNotEmpty && roots.every((n) => n.status == NodeStatus.done);

  String render() {
    if (roots.isEmpty) return '';
    final b = StringBuffer();
    void walk(List<TreeNode> ns, int depth) {
      for (final n in ns) {
        final mark = switch (n.status) {
          NodeStatus.done => 'x',
          NodeStatus.doing => '~',
          NodeStatus.failed => '!',
          NodeStatus.todo => ' ',
        };
        b.write('${'  ' * depth}[$mark] ${n.id} ${n.title}');
        if (n.doneWhen.isNotEmpty) b.write('  (done when: ${n.doneWhen})');
        if (n.status == NodeStatus.failed && n.note.isNotEmpty) b.write('  FAILED: ${n.note}');
        b.writeln();
        walk(n.children, depth + 1);
      }
    }

    walk(roots, 0);
    final nx = next;
    if (nx != null) b.write('NEXT: ${nx.id} ${nx.title}');
    return b.toString().trimRight();
  }
}

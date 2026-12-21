class BlastReport {
  const BlastReport({
    required this.target,
    required this.directDependents,
    required this.transitiveDependents,
    required this.relatedTests,
    required this.circularCycles,
  });

  final String target;
  final List<String> directDependents;
  final List<String> transitiveDependents;
  final List<String> relatedTests;
  final List<List<String>> circularCycles;
}

/// Pure-Dart dependency graph and blast-radius analyzer.
class BlastRadius {
  static final _importRe = RegExp(
    r"""^\s*(?:import|export)\s+['"]([^'"]+)['"]""",
    multiLine: true,
  );

  /// Parses relative Dart imports and resolves them against [filePaths].
  static Map<String, Set<String>> buildGraph(Map<String, String> files) {
    final allPaths = files.keys.toSet();
    final graph = <String, Set<String>>{
      for (final p in allPaths) p: <String>{},
    };

    for (final entry in files.entries) {
      final from = entry.key;
      final dir = _dirname(from);
      for (final m in _importRe.allMatches(entry.value)) {
        final uri = m.group(1)!;
        if (uri.startsWith('dart:') || uri.startsWith('package:')) continue;
        final resolved = _normalize('$dir/$uri');
        if (allPaths.contains(resolved)) {
          graph[from]!.add(resolved);
        }
      }
    }
    return graph;
  }

  static BlastReport impactOf(Map<String, String> files, String target) {
    final graph = buildGraph(files);
    final reverse = <String, Set<String>>{
      for (final p in graph.keys) p: <String>{},
    };
    for (final e in graph.entries) {
      for (final dep in e.value) {
        reverse[dep]?.add(e.key);
      }
    }

    final direct = (reverse[target] ?? const <String>{}).toList()..sort();
    final visited = <String>{};
    final queue = <String>[...direct];
    while (queue.isNotEmpty) {
      final cur = queue.removeAt(0);
      if (!visited.add(cur)) continue;
      for (final next in reverse[cur] ?? const <String>{}) {
        if (next != target && !visited.contains(next)) {
          queue.add(next);
        }
      }
    }
    final transitive = visited.toList()..sort();
    final tests = transitive
        .where((p) => p.startsWith('test/') || p.endsWith('_test.dart'))
        .toList();

    return BlastReport(
      target: target,
      directDependents: direct,
      transitiveDependents: transitive,
      relatedTests: tests,
      circularCycles: findCycles(graph),
    );
  }

  static List<List<String>> findCycles(Map<String, Set<String>> graph) {
    final cycles = <List<String>>[];
    final visited = <String>{};
    final inStack = <String>[];

    void dfs(String node) {
      visited.add(node);
      inStack.add(node);
      for (final next in graph[node] ?? const <String>{}) {
        final idx = inStack.indexOf(next);
        if (idx >= 0) {
          cycles.add([...inStack.sublist(idx), next]);
        } else if (!visited.contains(next)) {
          dfs(next);
        }
      }
      inStack.removeLast();
    }

    for (final node in graph.keys) {
      if (!visited.contains(node)) dfs(node);
    }
    return cycles;
  }

  static List<String> findOrphans(Map<String, String> files) {
    final graph = buildGraph(files);
    final referenced = <String>{};
    for (final deps in graph.values) {
      referenced.addAll(deps);
    }
    return [
      for (final p in files.keys)
        if (!referenced.contains(p) &&
            !p.endsWith('main.dart') &&
            !p.startsWith('test/') &&
            !p.endsWith('_test.dart'))
          p,
    ]..sort();
  }

  static String _dirname(String path) {
    final idx = path.lastIndexOf('/');
    return idx < 0 ? '' : path.substring(0, idx);
  }

  static String _normalize(String path) {
    final parts = <String>[];
    for (final seg in path.split('/')) {
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else {
        parts.add(seg);
      }
    }
    return parts.join('/');
  }
}

/// Minimal line-based diff (LCS) used to render approval cards.
enum DiffKind { same, added, removed }

class DiffLine {
  const DiffLine(this.kind, this.text);
  final DiffKind kind;
  final String text;
}

class DiffResult {
  const DiffResult(this.lines, this.added, this.removed);
  final List<DiffLine> lines;
  final int added;
  final int removed;
}

DiffResult lineDiff(String? oldText, String? newText) {
  final a = oldText == null || oldText.isEmpty
      ? <String>[]
      : oldText.split('\n');
  final b = newText == null || newText.isEmpty
      ? <String>[]
      : newText.split('\n');
  // Guard against quadratic blow-up on huge files.
  if (a.length * b.length > 4000000) {
    final lines = <DiffLine>[
      ...a.map((l) => DiffLine(DiffKind.removed, l)),
      ...b.map((l) => DiffLine(DiffKind.added, l)),
    ];
    return DiffResult(lines, b.length, a.length);
  }
  final n = a.length, m = b.length;
  final dp = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      dp[i][j] = a[i] == b[j]
          ? dp[i + 1][j + 1] + 1
          : (dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1]);
    }
  }
  final out = <DiffLine>[];
  var i = 0, j = 0, added = 0, removed = 0;
  while (i < n && j < m) {
    if (a[i] == b[j]) {
      out.add(DiffLine(DiffKind.same, a[i]));
      i++;
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      out.add(DiffLine(DiffKind.removed, a[i++]));
      removed++;
    } else {
      out.add(DiffLine(DiffKind.added, b[j++]));
      added++;
    }
  }
  while (i < n) {
    out.add(DiffLine(DiffKind.removed, a[i++]));
    removed++;
  }
  while (j < m) {
    out.add(DiffLine(DiffKind.added, b[j++]));
    added++;
  }
  return DiffResult(out, added, removed);
}

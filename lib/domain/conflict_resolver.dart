/// Helpers for detecting Git merge conflict markers and building prompts to
/// resolve conflicts safely with an AI model.
class ConflictHunk {
  const ConflictHunk({
    required this.ours,
    required this.theirs,
    this.oursLabel = '',
    this.theirsLabel = '',
  });
  final String ours;
  final String theirs;
  final String oursLabel;
  final String theirsLabel;
}

class ConflictResolver {
  static final _markerRe = RegExp(
    r'^<{7}[^\n]*\n([\s\S]*?)^={7}[^\n]*\n([\s\S]*?)^>{7}[^\n]*$',
    multiLine: true,
  );

  static bool hasConflictMarkers(String text) =>
      text.contains('<<<<<<<') &&
      text.contains('=======') &&
      text.contains('>>>>>>>');

  static List<ConflictHunk> parseHunks(String text) {
    final out = <ConflictHunk>[];
    for (final m in _markerRe.allMatches(text)) {
      final full = m.group(0) ?? '';
      final firstNl = full.indexOf('\n');
      final oursLabel = firstNl > 7 ? full.substring(7, firstNl).trim() : '';
      final lastLineStart = full.lastIndexOf('\n') + 1;
      final lastLine = full.substring(lastLineStart);
      final theirsLabel = lastLine.length > 7
          ? lastLine.substring(7).trim()
          : '';
      out.add(
        ConflictHunk(
          ours: m.group(1) ?? '',
          theirs: m.group(2) ?? '',
          oursLabel: oursLabel,
          theirsLabel: theirsLabel,
        ),
      );
    }
    return out;
  }

  /// Builds a concise prompt asking the coding agent to resolve merge conflicts
  /// for a pull request on its head branch.
  static String buildPrPrompt({
    required int prNumber,
    required String headRef,
    required String baseRef,
    List<String> files = const [],
    bool arabic = true,
  }) {
    final fileList = files.isEmpty
        ? ''
        : '\n${arabic ? 'الملفات المتأثرة:' : 'Affected files:'}\n${files.take(20).map((f) => '- $f').join('\n')}\n';
    if (arabic) {
      return 'الـ PR رقم #$prNumber على الفرع `$headRef` فيه تعارضات دمج (merge conflicts) مع `$baseRef`.$fileList'
          'افحص الملفات المتعارضة بين `$headRef` و `$baseRef`، وحافظ على التعديلات المهمة من الطرفين، '
          'واعرض التغييرات للموافقة ثم اعمل commit على `$headRef` بحيث يصبح الـ PR قابلًا للدمج بدون أخطاء.';
    }
    return 'PR #$prNumber on branch `$headRef` has merge conflicts with `$baseRef`.$fileList'
        'Inspect the conflicting files between `$headRef` and `$baseRef`, preserve the intended changes from both sides, '
        'ask for approval, and commit the resolution to `$headRef` so the PR becomes cleanly mergeable.';
  }

  /// Strips optional leading/trailing markdown code fences from an AI reply.
  static String stripCodeFence(String reply) {
    final t = reply.trim();
    final m = RegExp(r'^```[a-zA-Z0-9_+-]*\n([\s\S]*?)\n```$').firstMatch(t);
    return m == null ? t : (m.group(1) ?? t);
  }
}

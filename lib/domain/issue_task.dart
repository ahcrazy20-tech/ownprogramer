/// An open GitHub issue (pull requests are excluded).
class IssueInfo {
  const IssueInfo({
    required this.number,
    required this.title,
    required this.body,
    required this.labels,
    required this.url,
    this.comments = 0,
  });
  final int number;
  final String title;
  final String body;
  final List<String> labels;
  final String url;
  final int comments;

  /// Parses one element of `GET /issues`; null for pull requests.
  static IssueInfo? fromJson(Map<dynamic, dynamic> j) {
    if (j['pull_request'] != null) return null;
    return IssueInfo(
      number: j['number'] as int,
      title: (j['title'] as String?) ?? '',
      body: (j['body'] as String?) ?? '',
      labels: [
        for (final l in (j['labels'] as List?) ?? const [])
          if (l is Map && l['name'] is String) l['name'] as String,
      ],
      url: (j['html_url'] as String?) ?? '',
      comments: (j['comments'] as int?) ?? 0,
    );
  }
}

/// One line comment or review summary written by a reviewer on a PR.
class ReviewNote {
  const ReviewNote({
    required this.author,
    required this.text,
    this.path,
    this.line,
  });
  final String author;
  final String text;
  final String? path;
  final int? line;
}

String _clip(String s, int max) {
  final t = s.trim();
  return t.length <= max ? t : '${t.substring(0, max)}…';
}

/// The prompt that turns an issue into a task for the worker.
String issueTaskPrompt(
  IssueInfo i, {
  required bool arabic,
  List<String> comments = const [],
}) {
  final labels = i.labels.isEmpty ? '' : ' [${i.labels.join(', ')}]';
  final extra = comments.isEmpty
      ? ''
      : '\n\nComments:\n${comments.take(8).map((c) => '- ${_clip(c, 400)}').join('\n')}';
  final body = i.body.trim().isEmpty ? '(no description)' : _clip(i.body, 3000);
  final head = arabic
      ? 'اشتغل على الـ issue رقم ${i.number}: "${i.title}"$labels. اقرا الكود المتعلق بيه، حلّه في فرع جديد، وافتح PR فيه "Closes #${i.number}" في الوصف.'
      : 'Work on issue #${i.number}: "${i.title}"$labels. Read the related code, solve it on a new branch and open a PR whose description contains "Closes #${i.number}".';
  return '$head\n\n$body$extra';
}

/// The prompt that asks the worker to apply a reviewer's comments to an open PR.
String reviewTaskPrompt(
  int prNumber,
  String branch,
  List<ReviewNote> notes, {
  required bool arabic,
}) {
  final lines = [
    for (final n in notes.take(30))
      '- ${n.path == null ? '' : '${n.path}${n.line == null ? '' : ':${n.line}'}: '}${_clip(n.text, 500)} (${n.author})',
  ];
  final head = arabic
      ? 'المراجع كتب ملاحظات على PR #$prNumber (الفرع $branch). نفّذ كل ملاحظة على نفس الفرع بـ edit_file، من غير ما تفتح PR جديد، واشرح اللي اتغير.'
      : 'The reviewer left comments on PR #$prNumber (branch $branch). Apply each one on the SAME branch with edit_file, do not open a new PR, then explain what changed.';
  return '$head\n\n${lines.join('\n')}';
}

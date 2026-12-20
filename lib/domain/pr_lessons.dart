import 'entities.dart';

/// Learning from outcomes: pull requests the app opened (`ai/...`) that the
/// user closed WITHOUT merging become repo notes, so the next task does not
/// repeat the same approach. Merged PRs need no note (the code is the record).
const _marker = 'Rejected PR #';

/// New note lines for rejected app PRs not yet in [existingNotes] (max [max]).
List<String> rejectedPrLessons(
  List<PullRequestInfo> prs,
  String existingNotes, {
  int max = 3,
}) {
  final out = <String>[];
  for (final p in prs) {
    if (out.length >= max) break;
    if (p.isOpen || p.merged || !p.headRef.startsWith('ai/')) continue;
    // An undo is not a verdict on the approach.
    if (p.headRef.startsWith('ai/revert-pr-')) continue;
    if (existingNotes.contains('$_marker${p.number} ')) continue;
    final title = p.title.replaceAll(RegExp(r'\s+'), ' ').trim();
    out.add(
      '$_marker${p.number} ("${title.length > 80 ? '${title.substring(0, 80)}…' : title}"): '
      'the user closed it without merging. Do not repeat the same approach; '
      'ask or choose a different one for similar tasks.',
    );
  }
  return out;
}

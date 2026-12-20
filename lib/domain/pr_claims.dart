/// Files a PR title/description names that are NOT part of the PR's diff.
/// The description must only describe what is really committed.
List<String> filesClaimedButNotChanged(String text, Iterable<String> changed) {
  final changedNames = {
    for (final c in changed) c.split('/').last.toLowerCase(),
  };
  final changedFull = {for (final c in changed) c.toLowerCase()};
  final found = <String>{};
  final re = RegExp(
    r'[`\s(]([A-Za-z0-9_./-]*[A-Za-z0-9_-]\.(?:kt|java|dart|gradle|kts|xml|yml|yaml|pro|swift|json|py|ts|js|properties|toml|md))\b',
  );
  for (final m in re.allMatches(text)) {
    final token = m.group(1)!.toLowerCase();
    final name = token.split('/').last;
    if (changedFull.contains(token) || changedNames.contains(name)) continue;
    found.add(m.group(1)!);
  }
  return found.toList()..sort();
}

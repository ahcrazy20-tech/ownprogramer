/// Which platform a task is about. The user's "Android only" must limit what
/// CI the app looks at, not just what the model is told.
enum PlatformScope { any, android, ios }

/// Detects an explicit platform restriction in a user message (Arabic or
/// English). Returns [PlatformScope.any] when the text names none, or names
/// both (then nothing is excluded).
PlatformScope detectPlatformScope(String text) {
  final t = text.toLowerCase();
  final android = _positiveMention(t, r'android|ندرويد|اندروید|\bapk\b');
  final ios = _positiveMention(
    t,
    r'\bios\b|iphone|ipad|\bipa\b|آيفون|ايفون|أيفون|ايباد',
  );
  if (android && !ios) return PlatformScope.android;
  if (ios && !android) return PlatformScope.ios;
  return PlatformScope.any;
}

/// True when [pattern] appears and at least one mention is not negated
/// ("no ios", "مش عايز حاجة في ios" do not count as asking for iOS).
bool _positiveMention(String t, String pattern) {
  const neg =
      r'(?:\bnot\b|\bno\b|\bwithout\b|\bexcept\b|\bignore\b|\bskip\b|\bdon.?t\b|(?:^|\s)(?:مش|بدون|ماعدا|متلمسش|مفيش|ولا)(?:\s|$)|من غير)';
  for (final m in RegExp(pattern).allMatches(t)) {
    final from = m.start - 20 < 0 ? 0 : m.start - 20;
    final before = t.substring(from, m.start);
    if (!RegExp(neg).hasMatch(before)) return true;
  }
  return false;
}

/// Platform a workflow belongs to, from its name and file path. Workflows that
/// name no platform (plain "CI", "tests") are [PlatformScope.any].
PlatformScope classifyWorkflow(String name, String path) {
  final t = '$name $path'.toLowerCase();
  final ios = RegExp(
    r'\bios\b|[-_/ ]ios|\bipa\b|[-_/]ipa|xcode|swift|testflight|iphone',
  ).hasMatch(t);
  final android = RegExp(
    r'android|apk|\baab\b|gradle|play[-_ ]?store',
  ).hasMatch(t);
  if (ios && !android) return PlatformScope.ios;
  if (android && !ios) return PlatformScope.android;
  return PlatformScope.any;
}

/// Does a workflow count as evidence for a task limited to [scope]?
/// Generic workflows always count; other-platform ones never do.
bool workflowMatchesScope(PlatformScope scope, PlatformScope workflow) =>
    scope == PlatformScope.any ||
    workflow == PlatformScope.any ||
    workflow == scope;

String platformLabel(PlatformScope s) => switch (s) {
  PlatformScope.android => 'Android',
  PlatformScope.ios => 'iOS',
  PlatformScope.any => 'all platforms',
};

/// Minimal Android build workflow, offered to the worker when the repo has no
/// CI for Android. Runs on every ai/* push and by hand.
const androidWorkflowPath = '.github/workflows/build-android.yml';

const androidWorkflowTemplate = '''name: Build Android
on:
  push:
    branches: ['ai/**', 'claude/**']
  workflow_dispatch:
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'
      - uses: gradle/actions/setup-gradle@v4
      - name: Build debug APK
        working-directory: android
        run: |
          if [ -f gradlew ]; then chmod +x gradlew && ./gradlew assembleDebug --stacktrace; else gradle assembleDebug --stacktrace; fi
      - name: Build release APK (R8 check)
        working-directory: android
        run: |
          if [ -f gradlew ]; then ./gradlew assembleRelease --stacktrace; else gradle assembleRelease --stacktrace; fi
''';

/// Workflow files that sit outside `.github/workflows/` (e.g. `workflows/ci.yml`):
/// GitHub never runs them, so the repo effectively has no CI for them.
List<String> findMisplacedWorkflows(Iterable<String> paths) => [
  for (final p in paths)
    if (RegExp(r'(^|/)(workflows|\.workflows|\.workflow)/[^/]+\.ya?ml$').hasMatch(p) &&
        !p.startsWith('.github/workflows/'))
      p,
];

/// Persisted per repo in the notes, so "Android only" survives a short
/// follow-up like "continue" and an app restart.
const _scopeNotePrefix = 'Platform scope:';

String scopeNoteLine(PlatformScope s) => '$_scopeNotePrefix ${s.name} only';

PlatformScope scopeFromNotes(String notes) {
  PlatformScope found = PlatformScope.any;
  for (final line in notes.split('\n')) {
    final m = RegExp('^\\s*(?:-\\s*)?$_scopeNotePrefix\\s*(android|ios|any)', caseSensitive: false)
        .firstMatch(line);
    if (m != null) {
      found = PlatformScope.values.firstWhere(
        (v) => v.name == m.group(1)!.toLowerCase(),
      ); // the last line wins
    }
  }
  return found;
}

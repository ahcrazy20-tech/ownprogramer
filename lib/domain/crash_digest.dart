/// Reads a crash log (adb logcat, Flutter/Dart, Gradle or a CI log) and pulls
/// out what matters: the exception, the root "Caused by", the first frames in
/// the app's own code, and what that kind of failure usually means.
class CrashDigest {
  const CrashDigest({
    required this.exception,
    required this.rootCause,
    required this.appFrames,
    required this.hints,
    this.process,
  });
  final String exception;
  final String rootCause;
  final List<String> appFrames;
  final List<String> hints;
  final String? process;

  String render() {
    final b = StringBuffer();
    if (process != null) b.writeln('Process: $process');
    b.writeln('Exception: $exception');
    if (rootCause != exception) b.writeln('Root cause (deepest "Caused by"): $rootCause');
    if (appFrames.isNotEmpty) {
      b.writeln('First frames in the app\'s own code:');
      for (final f in appFrames) {
        b.writeln('  $f');
      }
    }
    if (hints.isNotEmpty) {
      b.writeln('What this usually means:');
      for (final h in hints) {
        b.writeln('  - $h');
      }
    }
    return b.toString().trimRight();
  }
}

final _exceptionLine = RegExp(
  r'((?:[a-zA-Z_][\w$]*\.)+[A-Z][\w$]*(?:Exception|Error|Failure)|[A-Z]\w*(?:Exception|Error))(: .*)?$',
);
final _frame = RegExp(r'^\s*(?:at\s+)?((?:[\w$<>.]+)\(([\w$.]+\.(?:kt|java|dart)):(\d+)\))');
const _platformPrefixes = [
  'android.', 'androidx.', 'java.', 'javax.', 'kotlin.', 'kotlinx.', 'dalvik.',
  'com.android.', 'sun.', 'libcore.', 'io.flutter.', 'org.jetbrains.',
];

final _hintRules = <(RegExp, String)>[
  (RegExp(r'MissingForegroundServiceTypeException|ForegroundServiceTypeException'),
      'Android 14+: the <service> needs android:foregroundServiceType and the type passed to startForeground().'),
  (RegExp(r'SecurityException.*FOREGROUND_SERVICE|requires permission.*FOREGROUND_SERVICE', caseSensitive: false),
      'Android 14+: add the matching android.permission.FOREGROUND_SERVICE_<TYPE> permission to the manifest.'),
  (RegExp(r'ForegroundServiceStartNotAllowedException|BackgroundServiceStartNotAllowed'),
      'A foreground service was started while the app was in the background; start it from a visible state or use an allowed exemption.'),
  (RegExp(r'ForegroundServiceDidNotStartInTimeException|did not then call Service\.startForeground'),
      'startForeground() must run within ~5 s of startForegroundService(), on every code path.'),
  (RegExp(r'RemoteServiceException.*notification|Bad notification', caseSensitive: false),
      'The foreground notification is invalid (missing small icon or channel).'),
  (RegExp(r'ClassNotFoundException|NoClassDefFoundError'),
      'A class is missing at runtime: R8/ProGuard stripped it, or the manifest names a class that does not exist.'),
  (RegExp(r'Unable to instantiate (service|activity|receiver)'),
      'The component class in the manifest cannot be created: wrong name/package or a constructor that throws.'),
  (RegExp(r'NullPointerException|Null check operator used on a null value'),
      'A value was null when used; find where it is assigned and why it was not set yet (init order, lifecycle).'),
  (RegExp(r'LateInitializationError|UninitializedPropertyAccessException'),
      'A late/lateinit field was read before it was assigned.'),
  (RegExp(r'Permission Denial|SecurityException'), 'A permission is missing or not granted at runtime.'),
  (RegExp(r'Input dispatching timed out|ANR in'), 'ANR: the main thread was blocked; move work off the main thread.'),
  (RegExp(r'RenderFlex overflowed'), 'A Flutter layout overflows its parent; wrap in Expanded/Flexible/scroll view.'),
  (RegExp(r'Unresolved reference|cannot find symbol|Undefined name|isn.t defined'),
      'Compile error: a symbol is misspelled, not imported, or was removed.'),
  (RegExp(r'Could not resolve|Could not find .*:.*:'),
      'Dependency resolution failed: wrong coordinates/version or a missing repository.'),
  (RegExp(r'Execution failed for task'),
      'A Gradle task failed; the real error is in the lines right after this one.'),
  (RegExp(r'gradle-wrapper\.jar|GradleWrapperMain'),
      'The Gradle wrapper jar is missing or invalid.'),
];

/// Returns null when the text holds no exception or recognisable failure.
CrashDigest? digestCrash(String log) {
  final lines = log.split('\n').map((l) => l.replaceFirst(RegExp(r'^\d{2}-\d{2} [\d:.]+\s+\d+\s+\d+\s+[A-Z]\s+\S*:\s*'), '')).toList();
  String? process;
  for (final l in lines) {
    final m = RegExp(r'Process:\s*([\w.]+)').firstMatch(l);
    if (m != null) {
      process = m.group(1);
      break;
    }
  }
  String? first;
  String? root;
  final frames = <String>[];
  var inFirstTrace = true;
  for (final raw in lines) {
    final l = raw.trimRight();
    final causedBy = RegExp(r'^\s*Caused by:\s*(.+)$').firstMatch(l);
    if (causedBy != null) {
      root = causedBy.group(1)!.trim();
      inFirstTrace = false;
      continue;
    }
    if (first == null) {
      final m = _exceptionLine.firstMatch(l.trim());
      if (m != null && !l.trim().startsWith('at ')) first = l.trim();
      continue;
    }
    final f = _frame.firstMatch(l);
    if (f != null && frames.length < 5) {
      final sym = f.group(1)!;
      if (!_platformPrefixes.any(sym.startsWith) && (inFirstTrace || root != null)) {
        if (!frames.contains(sym)) frames.add(sym);
      }
    }
  }
  if (first == null && root == null) {
    // Build failures without exceptions: still give hints.
    final hints = _hints(log);
    if (hints.isEmpty) return null;
    return CrashDigest(exception: 'No stack trace found', rootCause: 'No stack trace found', appFrames: const [], hints: hints, process: process);
  }
  first ??= root!;
  return CrashDigest(
    exception: first,
    rootCause: root ?? first,
    appFrames: frames,
    hints: _hints(log),
    process: process,
  );
}

List<String> _hints(String log) => [
  for (final r in _hintRules)
    if (r.$1.hasMatch(log)) r.$2,
];

/// A bug-fix PR must say WHY the bug happened, not only what changed.
bool hasRootCause(String body) => RegExp(
  r'root[\s-]*cause|السبب\s*الجذري|سبب\s*(المشكلة|الخطأ|الكراش)',
  caseSensitive: false,
).hasMatch(body);

const rootCauseMessage =
    'This task is a bug fix, but the PR description has no "Root cause" section. '
    'Before opening the PR: state, from evidence you actually read (stack trace, '
    'logs from analyze_crash, the code), WHY the bug happened - the mechanism, not '
    'the symptom. Add a "## Root cause" section (what failed, why, how you know) '
    'and a "## Fix" section to the body, then call open_pull_request again. If you '
    'could not find the cause, say so in the section instead of guessing.';

final _stop = {
  'fix', 'the', 'a', 'an', 'in', 'on', 'of', 'for', 'to', 'and', 'with', 'crash', 'bug',
  'fixes', 'fixed', 'add', 'update', 'ai',
};

Set<String> _tokens(String s) => s
    .toLowerCase()
    .split(RegExp(r'[^a-z0-9\u0600-\u06FF]+'))
    .where((w) => w.length > 2 && !_stop.contains(w))
    .toSet();

/// True when two PR titles are about the same thing (share at least half of the
/// shorter title's meaningful words, minimum two).
bool similarTitles(String a, String b) {
  final x = _tokens(a), y = _tokens(b);
  if (x.isEmpty || y.isEmpty) return false;
  final common = x.intersection(y).length;
  final shorter = x.length < y.length ? x.length : y.length;
  return common >= 2 && common * 2 >= shorter;
}

class PrBrief {
  const PrBrief(this.number, this.title, this.headRef, this.isOpen, this.merged);
  final int number;
  final String title;
  final String headRef;
  final bool isOpen;
  final bool merged;
}

/// Open PRs that a newer PR with a similar title probably replaces:
/// open PR number -> the newer PR number.
Map<int, int> supersededPrs(List<PrBrief> prs) {
  final out = <int, int>{};
  for (final old in prs.where((p) => p.isOpen)) {
    PrBrief? newer;
    for (final p in prs) {
      if (p.number > old.number && similarTitles(old.title, p.title)) {
        if (newer == null || p.number > newer.number) newer = p;
      }
    }
    if (newer != null) out[old.number] = newer.number;
  }
  return out;
}

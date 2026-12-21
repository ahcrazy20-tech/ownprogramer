import '../test_first.dart';

enum AuditSeverity { high, medium, low }

class AuditFinding {
  const AuditFinding(this.id, this.severity, this.title, this.evidence, this.fix);
  final String id;
  final AuditSeverity severity;
  final String title;
  final String evidence;
  final String fix;
}

/// What the audit looks at: the repo's file list (with sizes where known) and
/// the text of the files worth scanning (manifests, workflows, Gradle, sources).
class AuditInput {
  const AuditInput({required this.paths, this.sizes = const {}, this.files = const {}});
  final List<String> paths;
  final Map<String, int> sizes;
  final Map<String, String> files;
}

/// Files the audit wants to read: config first, then a few sources.
bool auditWantsFile(String path) {
  final p = path.replaceAll('\\', '/');
  if (p.endsWith('AndroidManifest.xml')) return true;
  if (p.startsWith('.github/workflows/') && (p.endsWith('.yml') || p.endsWith('.yaml'))) return true;
  if (p.endsWith('build.gradle') || p.endsWith('build.gradle.kts')) return true;
  if (p.endsWith('gradle-wrapper.properties')) return true;
  if (p == 'pubspec.yaml') return true;
  return false;
}

bool auditIsSource(String path) =>
    RegExp(r'\.(kt|java|dart)$').hasMatch(path) && !isTestPath(path);

/// Deterministic scan for the issue classes that showed up when RepoPilot
/// built Android apps: no tests, CI that only builds, insecure manifest flags,
/// Android 14 foreground-service rules, a stub Gradle wrapper, polling instead
/// of an AccessibilityService, biometric prompts without a PIN fallback.
List<AuditFinding> auditRepo(AuditInput input) {
  final out = <AuditFinding>[];
  final paths = input.paths.map((p) => p.replaceAll('\\', '/')).toList();
  final manifests = {
    for (final e in input.files.entries)
      if (e.key.endsWith('AndroidManifest.xml')) e.key: e.value,
  };
  final workflows = {
    for (final e in input.files.entries)
      if (e.key.startsWith('.github/workflows/')) e.key: e.value,
  };
  final gradle = {
    for (final e in input.files.entries)
      if (e.key.contains('build.gradle')) e.key: e.value,
  };
  final sources = {
    for (final e in input.files.entries)
      if (auditIsSource(e.key)) e.key: e.value,
  };
  final allSource = sources.values.join('\n');
  final isAndroid = manifests.isNotEmpty || paths.any((p) => p.endsWith('AndroidManifest.xml'));

  // --- Tests and CI
  if (!treeHasTests(paths.join('\n'))) {
    out.add(const AuditFinding(
      'no-tests',
      AuditSeverity.high,
      'The repo has no automated tests',
      'No file under test/, tests/, src/test or named *_test.* was found.',
      'Add unit tests for the core logic first (they also pin down bugs before fixing), and run them in CI.',
    ));
  }
  final ci = workflows.values.join('\n');
  if (workflows.isEmpty) {
    out.add(const AuditFinding(
      'no-ci',
      AuditSeverity.high,
      'No CI workflow',
      'No file in .github/workflows/.',
      'Use add_checks_workflow to add analyze/lint + tests, and a build workflow.',
    ));
  } else {
    final runsTests = RegExp(
      r'flutter test|gradlew?\s[^\n]*(test|check)|testDebugUnitTest|pytest|npm (run )?test|go test|cargo test',
    ).hasMatch(ci);
    if (!runsTests) {
      out.add(AuditFinding(
        'ci-no-tests',
        AuditSeverity.high,
        'CI never runs tests',
        'Workflows (${workflows.keys.join(', ')}) only build; a green CI proves it compiles, not that it works.',
        'Use add_checks_workflow so every push runs the unit tests.',
      ));
    }
    final runsLint = RegExp(r'flutter analyze|lint(Debug|Release)?\b|detekt|ktlint|eslint|ruff|flake8').hasMatch(ci);
    if (!runsLint) {
      out.add(const AuditFinding(
        'ci-no-lint',
        AuditSeverity.medium,
        'CI does not run lint / static analysis',
        'No flutter analyze / Android lint / linter step in any workflow.',
        'Run lint in CI (add_checks_workflow) and read its report with get_run_logs.',
      ));
    }
  }

  // --- Gradle wrapper
  final hasGradlew = paths.contains('gradlew');
  if (hasGradlew || paths.any((p) => p.endsWith('gradle/wrapper/gradle-wrapper.properties'))) {
    final jar = paths.where((p) => p.endsWith('gradle/wrapper/gradle-wrapper.jar')).toList();
    if (jar.isEmpty) {
      out.add(const AuditFinding(
        'gradle-wrapper-missing',
        AuditSeverity.high,
        'Gradle wrapper JAR is missing',
        'gradlew exists but gradle/wrapper/gradle-wrapper.jar does not, so ./gradlew cannot run.',
        'Generate the wrapper in CI (`gradle wrapper`) or commit the real jar; do not leave a stub.',
      ));
    } else if ((input.sizes[jar.first] ?? 100000) < 20000) {
      out.add(AuditFinding(
        'gradle-wrapper-stub',
        AuditSeverity.high,
        'Gradle wrapper JAR looks like a stub',
        '${jar.first} is only ${input.sizes[jar.first]} bytes (a real one is ~40-60 KB).',
        'Replace it with the real wrapper jar or regenerate it with `gradle wrapper`.',
      ));
    }
  }

  // --- Manifest
  for (final e in manifests.entries) {
    final m = e.value;
    final app = RegExp(r'<application\b[^>]*>', dotAll: true).firstMatch(m)?.group(0) ?? '';
    if (app.isNotEmpty && !RegExp(r'android:allowBackup\s*=\s*"false"').hasMatch(app)) {
      out.add(AuditFinding(
        'allow-backup',
        AuditSeverity.medium,
        'allowBackup is on (or unset, which defaults to true)',
        '${e.key}: app data (PIN hashes, tokens, settings) can be pulled out with adb backup.',
        'Set android:allowBackup="false" (or define dataExtractionRules / fullBackupContent).',
      ));
    }
    if (RegExp(r'android:debuggable\s*=\s*"true"').hasMatch(m)) {
      out.add(AuditFinding('debuggable', AuditSeverity.high, 'android:debuggable="true" in the manifest', e.key,
          'Remove it; Gradle sets debuggable per build type.'));
    }
    if (RegExp(r'usesCleartextTraffic\s*=\s*"true"').hasMatch(m)) {
      out.add(AuditFinding('cleartext', AuditSeverity.medium, 'Cleartext HTTP traffic is allowed', e.key,
          'Use HTTPS and remove usesCleartextTraffic, or limit it with a network security config.'));
    }
    for (final t in RegExp(r'<(service|receiver|activity|provider)\b[^>]*>', dotAll: true).allMatches(m)) {
      final tag = t.group(0)!;
      if (RegExp(r'android:exported\s*=\s*"true"').hasMatch(tag) &&
          !tag.contains('android:permission') &&
          !tag.contains('MAIN') &&
          t.group(1) != 'activity') {
        final name = RegExp(r'android:name\s*=\s*"([^"]+)"').firstMatch(tag)?.group(1) ?? '?';
        out.add(AuditFinding('exported-$name', AuditSeverity.medium,
            'Exported ${t.group(1)} without a permission', '${e.key}: $name',
            'Set exported="false" unless other apps must call it, or protect it with android:permission.'));
      }
    }
    // Android 14 foreground service rules.
    if (RegExp(r'startForeground|ForegroundService|foregroundServiceType').hasMatch(allSource) ||
        m.contains('FOREGROUND_SERVICE')) {
      final usesStart = RegExp(r'startForeground\(').hasMatch(allSource);
      final types = RegExp(r'foregroundServiceType\s*=\s*"([^"]+)"').allMatches(m).expand((x) => x.group(1)!.split('|')).toSet();
      if (usesStart && types.isEmpty) {
        out.add(AuditFinding(
          'fgs-type-missing',
          AuditSeverity.high,
          'Foreground service without foregroundServiceType (crashes on Android 14+)',
          '${e.key}: sources call startForeground() but no <service> declares android:foregroundServiceType.',
          'Declare the type on the <service> (e.g. specialUse or dataSync) AND add the matching '
              'android.permission.FOREGROUND_SERVICE_<TYPE> permission; pass the type to startForeground().',
        ));
      }
      for (final t in types) {
        final perm = 'FOREGROUND_SERVICE_${_permSuffix(t)}';
        if (!m.contains(perm)) {
          out.add(AuditFinding(
            'fgs-permission-$t',
            AuditSeverity.high,
            'Foreground service type "$t" without its permission',
            '${e.key}: missing android.permission.$perm.',
            'Add <uses-permission android:name="android.permission.$perm"/> (Android 14 throws SecurityException otherwise).',
          ));
        }
      }
      if (!m.contains('android.permission.FOREGROUND_SERVICE"') && usesStart) {
        out.add(AuditFinding('fgs-permission', AuditSeverity.high, 'Missing FOREGROUND_SERVICE permission', e.key,
            'Add <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>.'));
      }
    }
  }

  // --- Source heuristics
  if (isAndroid || allSource.isNotEmpty) {
    final pollsUsage = RegExp(r'queryEvents|queryUsageStats|getRunningTasks|getRunningAppProcesses').hasMatch(allSource);
    final loops = RegExp(r'postDelayed|Timer\.periodic|scheduleAtFixedRate|Thread\.sleep|while\s*\(\s*(true|isActive)').hasMatch(allSource);
    if (pollsUsage && loops && !allSource.contains('AccessibilityService')) {
      out.add(const AuditFinding(
        'polling-foreground-app',
        AuditSeverity.medium,
        'Foreground app is detected by polling',
        'UsageStats/running-task queries inside a timer or loop: there is a visible gap before the lock appears, and it costs battery.',
        'Use an AccessibilityService (TYPE_WINDOW_STATE_CHANGED) to get window changes instantly.',
      ));
    }
    final biometric = RegExp(r'BiometricPrompt|local_auth|LocalAuthentication').hasMatch(allSource);
    if (biometric &&
        (RegExp(r'biometricOnly\s*:\s*true').hasMatch(allSource) ||
            (allSource.contains('BiometricPrompt') && !RegExp(r'DEVICE_CREDENTIAL|setDeviceCredentialAllowed|PinEntry|pinHash|checkPin', caseSensitive: false).hasMatch(allSource)))) {
      out.add(const AuditFinding(
        'no-pin-fallback',
        AuditSeverity.medium,
        'Biometric prompt without a PIN / device-credential fallback',
        'If the fingerprint fails or is not enrolled the user is locked out.',
        'Allow DEVICE_CREDENTIAL (or an app PIN) as a fallback.',
      ));
    }
    if (RegExp(r'\b(var|static)\s+(var\s+)?last\w*(Package|App)\w*\s*[:=]').hasMatch(allSource) &&
        !RegExp(r'@Volatile|AtomicReference|synchronized|Mutex|StateFlow').hasMatch(allSource)) {
      out.add(const AuditFinding(
        'shared-state-race',
        AuditSeverity.low,
        'Mutable "last package/app" state shared without synchronisation',
        'A plain var that a service/timer writes and another thread reads can be stale or race.',
        'Use @Volatile / AtomicReference / a StateFlow, or confine it to one thread.',
      ));
    }
  }
  for (final e in gradle.entries) {
    final m = isAndroid ? RegExp(r'targetSdk(Version)?\s*[= ]\s*(\d+)').firstMatch(e.value) : null;
    if (m != null) {
      final v = int.tryParse(m.group(2)!) ?? 99;
      if (v < 34) {
        out.add(AuditFinding('target-sdk', AuditSeverity.low, 'targetSdk $v is old', e.key,
            'Raise targetSdk to the current level and re-test background/foreground-service behaviour.'));
      }
    }
  }

  const order = {AuditSeverity.high: 0, AuditSeverity.medium: 1, AuditSeverity.low: 2};
  out.sort((a, b) => order[a.severity]!.compareTo(order[b.severity]!));
  return out;
}

String _permSuffix(String type) => type
    .replaceAllMapped(RegExp(r'[A-Z]'), (m) => '_${m[0]}')
    .toUpperCase();

String renderAudit(List<AuditFinding> findings, {int scannedFiles = 0}) {
  if (findings.isEmpty) {
    return 'Audit: no known issue patterns found in $scannedFiles scanned files. '
        'This is a pattern scan, not proof the app is correct: still read the core logic.';
  }
  final b = StringBuffer('Audit: ${findings.length} finding(s) from $scannedFiles scanned files '
      '(pattern scan; verify each by reading the code before fixing):\n');
  var i = 1;
  for (final f in findings) {
    b.writeln('\n$i. [${f.severity.name.toUpperCase()}] ${f.title}  (${f.id})');
    b.writeln('   Evidence: ${f.evidence}');
    b.writeln('   Fix: ${f.fix}');
    i++;
  }
  return b.toString().trimRight();
}

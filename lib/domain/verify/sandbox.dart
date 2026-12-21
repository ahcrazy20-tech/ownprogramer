import 'dart:convert';

/// A run of a GitHub Actions workflow, as the tools see it.
class WorkflowOutcome {
  const WorkflowOutcome({
    required this.conclusion,
    required this.url,
    required this.log,
  });
  final String? conclusion;
  final String url;
  final String log;
}

/// Dispatches a workflow, waits for it and returns its log (implemented over
/// the GitHub API; faked in tests).
abstract class WorkflowRunner {
  Future<WorkflowOutcome> run(
    String workflowFile,
    String ref,
    Map<String, dynamic> inputs, {
    required String nameContains,
    Duration timeout = const Duration(minutes: 12),
  });
}

enum SandboxMode { test, script, analyze, simulate, attack }

/// The sandbox: a workflow that runs one small thing on a real checkout in
/// seconds-to-minutes (a test, a script, the analyzer, an edit preview)
/// without committing anything. It has read-only repo permission and no
/// secrets.
class SandboxWorkflow {
  static const path = '.github/workflows/repopilot-sandbox.yml';
  static const fileName = 'repopilot-sandbox.yml';
  static const runName = 'RepoPilot sandbox';

  /// Stack kinds the sandbox knows.
  static String? kindFor(Iterable<String> rootNames) {
    final n = rootNames.toSet();
    if (n.contains('pubspec.yaml')) return 'flutter';
    if (n.any((e) => e.startsWith('build.gradle') || e.startsWith('settings.gradle')) ||
        n.contains('gradlew')) {
      return 'gradle';
    }
    if (n.contains('package.json')) return 'node';
    if (n.contains('pyproject.toml') || n.contains('requirements.txt')) return 'python';
    return null;
  }

  static String yamlFor(String kind) {
    final setup = switch (kind) {
      'flutter' => '''      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true
      - run: flutter pub get''',
      'gradle' => '''      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'
      - uses: gradle/actions/setup-gradle@v4''',
      'node' => '''      - uses: actions/setup-node@v4
        with:
          node-version: '20'
      - run: npm ci || npm install''',
      _ => '''      - uses: actions/setup-python@v5
        with:
          python-version: '3.12'
      - run: |
          pip install pytest || true
          if [ -f requirements.txt ]; then pip install -r requirements.txt || true; fi''',
    };
    final (test, analyze) = switch (kind) {
      'flutter' => (
          r'''flutter test $SELECTOR ${NAME:+--plain-name "$NAME"} --reporter expanded''',
          'flutter analyze --no-pub',
        ),
      'gradle' => (
          r'''chmod +x ./gradlew 2>/dev/null; ./gradlew testDebugUnitTest ${SELECTOR:+--tests "$SELECTOR"} --no-daemon''',
          r'''chmod +x ./gradlew 2>/dev/null; ./gradlew compileDebugKotlin compileDebugJavaWithJavac --no-daemon -q''',
        ),
      'node' => (
          r'''npx --yes jest $SELECTOR ${NAME:+-t "$NAME"} 2>&1 || npm test --if-present''',
          r'''if [ -f tsconfig.json ]; then npx tsc --noEmit; else npm run lint --if-present; fi''',
        ),
      _ => (
          r'''python -m pytest $SELECTOR ${NAME:+-k "$NAME"} -q''',
          r'''python -m compileall -q . && (python -m pyflakes . 2>/dev/null || true)''',
        ),
    };
    return _template
        .replaceFirst('@@SETUP@@', setup)
        .replaceAll('@@TEST@@', test)
        .replaceFirst('@@ANALYZE@@', analyze);
  }

  static const _template = r'''name: RepoPilot sandbox
# Runs one small experiment (test, script, analyzer, edit preview) on a real
# checkout. Nothing is committed. Read-only token, no secrets.
on:
  workflow_dispatch:
    inputs:
      mode:
        description: test | script | analyze | simulate | attack
        required: true
      code_ref:
        description: Branch or sha to check out (default = the dispatched ref)
        required: false
        default: ''
      overlay_ref:
        description: Take overlay_paths from this branch on top of code_ref
        required: false
        default: ''
      overlay_paths:
        description: Space separated files for the overlay
        required: false
        default: ''
      selector:
        description: Test file / class to run
        required: false
        default: ''
      name_filter:
        description: Test name filter
        required: false
        default: ''
      lang:
        description: bash | dart | python | node (script mode)
        required: false
        default: bash
      payload:
        description: base64 of the script (script), the JSON edits (simulate) or the JSON test file (attack)
        required: false
        default: ''
permissions:
  contents: read
jobs:
  sandbox:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - uses: actions/checkout@v4
        with:
          ref: ${{ inputs.code_ref || github.sha }}
          fetch-depth: 0
      - name: Overlay files from another branch
        if: ${{ inputs.overlay_ref != '' }}
        env:
          OVERLAY_REF: ${{ inputs.overlay_ref }}
          OVERLAY_PATHS: ${{ inputs.overlay_paths }}
        run: |
          git fetch origin "$OVERLAY_REF"
          git checkout FETCH_HEAD -- $OVERLAY_PATHS
@@SETUP@@
      - name: Run
        env:
          MODE: ${{ inputs.mode }}
          SELECTOR: ${{ inputs.selector }}
          NAME: ${{ inputs.name_filter }}
          LANG_KIND: ${{ inputs.lang }}
          PAYLOAD: ${{ inputs.payload }}
        run: |
          set +e
          analyze() { @@ANALYZE@@; }
          case "$MODE" in
            test)
              timeout 900 bash -c '@@TEST@@' 2>&1
              echo "REPOPILOT_EXIT=$?"
              ;;
            analyze)
              echo "REPOPILOT_BEGIN:analysis"
              timeout 900 bash -c "$(declare -f analyze); analyze" 2>&1
              echo "REPOPILOT_EXIT=$?"
              echo "REPOPILOT_END:analysis"
              ;;
            script)
              mkdir -p /tmp/rp && echo "$PAYLOAD" | base64 -d > /tmp/rp/script
              case "$LANG_KIND" in
                dart) cp /tmp/rp/script ./_repopilot_probe.dart; timeout 300 dart run ./_repopilot_probe.dart 2>&1 ;;
                python) timeout 300 python3 /tmp/rp/script 2>&1 ;;
                node) timeout 300 node /tmp/rp/script 2>&1 ;;
                *) timeout 300 bash /tmp/rp/script 2>&1 ;;
              esac
              echo "REPOPILOT_EXIT=$?"
              ;;
            attack)
              mkdir -p /tmp/rp && echo "$PAYLOAD" | base64 -d > /tmp/rp/attack.json
              python3 - <<'PY'
          import json, os
          a = json.load(open('/tmp/rp/attack.json'))
          os.makedirs(os.path.dirname(a['path']) or '.', exist_ok=True)
          open(a['path'], 'w', encoding='utf-8').write(a['content'])
          PY
              timeout 900 bash -c '@@TEST@@' 2>&1
              echo "REPOPILOT_EXIT=$?"
              ;;
            simulate)
              mkdir -p /tmp/rp && echo "$PAYLOAD" | base64 -d > /tmp/rp/edits.json
              echo "REPOPILOT_BEGIN:baseline"
              timeout 600 bash -c "$(declare -f analyze); analyze" 2>&1
              echo "REPOPILOT_END:baseline"
              python3 - <<'PY'
          import json, sys
          for e in json.load(open('/tmp/rp/edits.json')):
              s = open(e['path'], encoding='utf-8').read()
              if s.count(e['old_text']) != 1:
                  print('REPOPILOT_EDIT_FAILED ' + e['path'] + ': old_text occurs %d times' % s.count(e['old_text']))
                  sys.exit(3)
              open(e['path'], 'w', encoding='utf-8').write(s.replace(e['old_text'], e['new_text'], 1))
          print('REPOPILOT_EDITS_APPLIED')
          PY
              if [ $? -eq 0 ]; then
                echo "REPOPILOT_BEGIN:after"
                timeout 600 bash -c "$(declare -f analyze); analyze" 2>&1
                echo "REPOPILOT_END:after"
              fi
              ;;
          esac
''';

  /// Workflow inputs for a run, with the script base64-encoded.
  static Map<String, dynamic> inputs({
    required SandboxMode mode,
    String codeRef = '',
    String overlayRef = '',
    List<String> overlayPaths = const [],
    String selector = '',
    String nameFilter = '',
    String lang = 'bash',
    String payload = '',
  }) => {
        'mode': mode.name,
        if (codeRef.isNotEmpty) 'code_ref': codeRef,
        if (overlayRef.isNotEmpty) 'overlay_ref': overlayRef,
        if (overlayPaths.isNotEmpty) 'overlay_paths': overlayPaths.join(' '),
        if (selector.isNotEmpty) 'selector': selector,
        if (nameFilter.isNotEmpty) 'name_filter': nameFilter,
        'lang': lang,
        if (payload.isNotEmpty) 'payload': base64.encode(utf8.encode(payload)),
      };
}

final _safeSelector = RegExp(r'^[\w./\-:#\[\]]+$');

/// Test selectors and file paths go into a shell: only plain characters.
bool isSafeSelector(String s) => s.isNotEmpty && s.length < 200 && _safeSelector.hasMatch(s);

final _ts = RegExp(r'^\d{4}-\d\d-\d\dT[\d:.]+Z ', multiLine: true);

/// Text between `REPOPILOT_BEGIN:name` and `REPOPILOT_END:name`, or null.
String? logSection(String log, String name) {
  final clean = log.replaceAll(_ts, '');
  final a = clean.indexOf('REPOPILOT_BEGIN:$name');
  if (a < 0) return null;
  final start = clean.indexOf('\n', a);
  final b = clean.indexOf('REPOPILOT_END:$name', start < 0 ? a : start);
  if (start < 0) return '';
  return clean.substring(start + 1, b < 0 ? clean.length : b).trimRight();
}

int? exitCodeOf(String log) {
  final m = RegExp(r'REPOPILOT_EXIT=(\d+)').allMatches(log);
  return m.isEmpty ? null : int.tryParse(m.last.group(1)!);
}

/// Analyzer / compiler diagnostics: lines that report an error or warning.
List<String> diagnosticLines(String analysis) {
  final out = <String>[];
  for (final l in analysis.split('\n')) {
    final t = l.trim();
    if (t.isEmpty) continue;
    if (RegExp(r'^(error|warning|info)\b.*•|\berror:|\bwarning:|^e: |^w: |error TS\d+|: error\b|^E\s+|Error:', caseSensitive: false)
        .hasMatch(t)) {
      out.add(t);
    }
  }
  return out;
}

/// Diagnostics present after the edit and not before (line numbers are
/// ignored so an edit that only shifts lines does not look like new errors).
List<String> newDiagnostics(String before, String after) {
  String norm(String l) => l
      .replaceAll(RegExp(r':\d+(:\d+)?'), '')
      .replaceAll(RegExp(r'\s+•\s+\d+:\d+\s+•'), ' • ')
      .replaceAll(RegExp(r'\s+'), ' ');
  final seen = <String, int>{};
  for (final l in diagnosticLines(before)) {
    seen.update(norm(l), (v) => v + 1, ifAbsent: () => 1);
  }
  final out = <String>[];
  for (final l in diagnosticLines(after)) {
    final k = norm(l);
    final n = seen[k] ?? 0;
    if (n > 0) {
      seen[k] = n - 1;
    } else {
      out.add(l);
    }
  }
  return out;
}

/// Last [maxChars] of [log] without timestamps (what the model reads).
String tailOf(String log, {int maxChars = 6000}) {
  final clean = log.replaceAll(_ts, '').trimRight();
  return clean.length <= maxChars ? clean : '…${clean.substring(clean.length - maxChars)}';
}

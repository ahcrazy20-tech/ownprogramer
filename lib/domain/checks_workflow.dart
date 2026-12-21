import 'screenshots.dart';

/// CI workflow that runs static analysis / Android lint and the unit tests
/// (not only a build) and prints the reports into the job log, so
/// get_run_logs can read them.
class ChecksWorkflow {
  static const path = '.github/workflows/repopilot-checks.yml';

  static String? kindFor(Iterable<String> rootNames) =>
      ScreenshotWorkflow.kindFor(rootNames);

  static String yamlFor(String kind) => kind == 'flutter' ? _flutter : _gradle;

  static const _flutter = '''
name: RepoPilot checks
on:
  push:
    branches: ['ai/**']
  pull_request:
  workflow_dispatch:
jobs:
  checks:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true
      - run: flutter pub get
      - name: Analyze
        run: flutter analyze
      - name: Unit tests
        run: flutter test --reporter expanded
''';

  static const _gradle = '''
name: RepoPilot checks
on:
  push:
    branches: ['ai/**']
  pull_request:
  workflow_dispatch:
jobs:
  checks:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'
      - uses: gradle/actions/setup-gradle@v4
      - name: Unit tests and Android lint
        run: |
          if [ -s gradle/wrapper/gradle-wrapper.jar ]; then
            chmod +x ./gradlew
            ./gradlew testDebugUnitTest lintDebug --continue --no-daemon
          else
            echo "gradle-wrapper.jar missing or empty: using the installed gradle"
            gradle testDebugUnitTest lintDebug --continue --no-daemon
          fi
      - name: Print lint and test reports
        if: always()
        run: |
          for f in \$(find . -name 'lint-results-debug.txt' -o -name 'lint-results.txt' | head -n 5); do
            echo "=== LINT REPORT \$f ==="; head -n 200 "\$f"
          done
          for f in \$(find . -path '*test-results*' -name '*.xml' | head -n 30); do
            if grep -q '<failure' "\$f"; then echo "=== FAILED TEST REPORT \$f ==="; grep -A8 '<failure' "\$f" | head -n 40; fi
          done
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: repopilot-check-reports
          path: |
            **/build/reports/lint-results-*.html
            **/build/reports/tests/
          if-no-files-found: ignore
''';
}

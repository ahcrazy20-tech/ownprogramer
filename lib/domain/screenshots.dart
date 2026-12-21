/// Screenshot workflow for Android apps: CI builds a debug APK, boots an
/// emulator, launches the app and uploads PNGs, so the user can see the real
/// screen from a phone before merging.
class ScreenshotWorkflow {
  static const path = '.github/workflows/repopilot-screenshots.yml';
  static const artifactName = 'repopilot-screenshots';

  /// Present in workflows that also crawl the app with random taps and print
  /// the crash log between REPOPILOT_BEGIN:crash / REPOPILOT_END:crash.
  static const crawlMarker = 'repopilot-crawl-v1';

  /// Which template fits the repo, from its root file names (null = not an
  /// Android-buildable project we know).
  static String? kindFor(Iterable<String> rootNames) {
    final n = rootNames.toSet();
    if (n.contains('pubspec.yaml')) return 'flutter';
    if (n.contains('gradlew') ||
        n.contains('build.gradle') ||
        n.contains('build.gradle.kts') ||
        n.contains('settings.gradle') ||
        n.contains('settings.gradle.kts')) {
      return 'gradle';
    }
    return null;
  }

  static String yamlFor(String kind) {
    final setup = kind == 'flutter'
        ? '''      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true
      - name: Build debug APK
        run: |
          flutter pub get
          flutter build apk --debug --target-platform android-x64
          cp build/app/outputs/flutter-apk/app-debug.apk app-under-test.apk'''
        : '''      - name: Build debug APK
        run: |
          chmod +x ./gradlew
          ./gradlew assembleDebug --no-daemon
          APK=\$(find . -path '*build/outputs/apk/debug/*.apk' | head -n 1)
          cp "\$APK" app-under-test.apk''';
    return _template.replaceFirst('@@BUILD@@', setup);
  }

  static const _template = r'''name: RepoPilot screenshots
# repopilot-crawl-v1
# Boots an Android emulator, opens the app and uploads screenshots.
on:
  pull_request:
  workflow_dispatch:
permissions:
  contents: read
concurrency:
  group: repopilot-shots-${{ github.ref }}
  cancel-in-progress: true
jobs:
  screenshots:
    runs-on: ubuntu-latest
    timeout-minutes: 40
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'
@@BUILD@@
      - name: Enable KVM
        run: |
          echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules
          sudo udevadm control --reload-rules
          sudo udevadm trigger --name-match=kvm
      - name: Find the app id
        run: |
          AAPT=$(find "$ANDROID_HOME/build-tools" -name aapt | sort | tail -n 1)
          "$AAPT" dump badging app-under-test.apk | sed -n "s/^package: name='\([^']*\)'.*/\1/p" > app-id.txt
          cat app-id.txt
      - name: Take screenshots in an emulator
        uses: reactivecircus/android-emulator-runner@v2
        with:
          api-level: 34
          arch: x86_64
          target: google_apis
          disable-animations: true
          script: |
            mkdir -p shots
            adb install -r app-under-test.apk
            APP=$(cat app-id.txt)
            adb shell monkey -p "$APP" -c android.intent.category.LAUNCHER 1
            sleep 20
            adb exec-out screencap -p > shots/1-launch.png
            sleep 10
            adb exec-out screencap -p > shots/2-after-10s.png
            adb logcat -d -s AndroidRuntime:E > shots/crash-log.txt || true
            adb logcat -c || true
            adb shell monkey -p "$APP" -s 7 --throttle 250 --pct-syskeys 0 --pct-appswitch 0 --ignore-timeouts 600 > shots/monkey.txt 2>&1 || true
            adb exec-out screencap -p > shots/3-after-crawl.png
            adb logcat -d -b crash,main -s AndroidRuntime:E ActivityManager:E flutter:E > shots/crawl-crash.txt || true
            echo REPOPILOT_BEGIN:crash
            if grep -q "FATAL EXCEPTION\|Unhandled Exception\|ANR in" shots/crawl-crash.txt shots/crash-log.txt; then tail -n 80 shots/crawl-crash.txt; tail -n 60 shots/crash-log.txt; else echo REPOPILOT_NO_CRASH; fi
            echo REPOPILOT_END:crash
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: repopilot-screenshots
          path: shots
          retention-days: 14
''';

  /// Picks the screenshots artifact from a `GET /actions/runs/{id}/artifacts`
  /// list: (name, size) or null.
  static (String, int)? pick(List<dynamic> artifacts) {
    for (final a in artifacts) {
      if (a is! Map) continue;
      if (a['name'] != artifactName || a['expired'] == true) continue;
      return (artifactName, (a['size_in_bytes'] as int?) ?? 0);
    }
    return null;
  }
}

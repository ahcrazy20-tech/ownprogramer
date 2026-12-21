enum PreflightSeverity { error, warning }

class PreflightIssue {
  const PreflightIssue({
    required this.severity,
    required this.path,
    required this.line,
    required this.code,
    required this.messageAr,
    required this.messageEn,
  });

  final PreflightSeverity severity;
  final String path;
  final int line;
  final String code;
  final String messageAr;
  final String messageEn;

  String message({required bool arabic}) => arabic ? messageAr : messageEn;
}

class PreflightReport {
  const PreflightReport(this.issues);
  final List<PreflightIssue> issues;

  bool get passed => issues.every((i) => i.severity != PreflightSeverity.error);
  int get errorCount =>
      issues.where((i) => i.severity == PreflightSeverity.error).length;
  int get warningCount =>
      issues.where((i) => i.severity == PreflightSeverity.warning).length;
}

/// Fast, pure-Dart static guard that catches common CI, Analyze, AND Android
/// runtime crash bugs before committing or pushing to GitHub Actions.
class PreflightGuard {
  static final _secretRe = RegExp(
    r'(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9]{20,}|AIza[0-9A-Za-z\-_]{20,}|AKIA[0-9A-Z]{16})',
  );
  static final _flutterMaterialRe = RegExp(
    r"""import\s+['"]package:flutter/material\.dart['"]""",
  );
  static final _mountedCheckRe = RegExp(r'if\s*\(\s*!mounted\s*\)');
  static final _missingAndroidIdRe = RegExp(
    r'(?<!:)\bid\s*=\s*"@\+?id/',
  );
  static final _startForegroundTwoArgsRe = RegExp(
    r'startForeground\s*\(\s*[^,()]+\s*,\s*[^,()]+\s*\)',
  );

  static PreflightReport scan(Map<String, String> files) {
    final issues = <PreflightIssue>[];
    for (final entry in files.entries) {
      issues.addAll(scanFile(entry.key, entry.value));
    }
    return PreflightReport(issues);
  }

  static List<PreflightIssue> scanFile(String path, String content) {
    final issues = <PreflightIssue>[];
    final lines = content.split('\n');
    final lowerPath = path.toLowerCase();
    final isDart = lowerPath.endsWith('.dart');
    final isXml = lowerPath.endsWith('.xml');
    final isManifest = lowerPath.endsWith('androidmanifest.xml');
    final isJvm = lowerPath.endsWith('.java') || lowerPath.endsWith('.kt');

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final lineNo = i + 1;

      if (_secretRe.hasMatch(line)) {
        issues.add(
          PreflightIssue(
            severity: PreflightSeverity.error,
            path: path,
            line: lineNo,
            code: 'hardcoded_secret',
            messageAr: 'تم اكتشاف مفتاح API أو Token مكتوب داخل الكود.',
            messageEn: 'Possible hardcoded API key or token detected.',
          ),
        );
      }

      if (isDart && _flutterMaterialRe.hasMatch(line)) {
        issues.add(
          PreflightIssue(
            severity: PreflightSeverity.error,
            path: path,
            line: lineNo,
            code: 'wrong_material_import',
            messageAr:
                'استخدم package:material_ui/material_ui.dart بدل flutter/material.dart.',
            messageEn:
                'Use package:material_ui/material_ui.dart instead of flutter/material.dart.',
          ),
        );
      }

      if (isDart && _mountedCheckRe.hasMatch(line)) {
        final nextWindow = lines.skip(i + 1).take(5).join('\n');
        if (nextWindow.contains('context')) {
          issues.add(
            PreflightIssue(
              severity: PreflightSeverity.warning,
              path: path,
              line: lineNo,
              code: 'use_context_mounted',
              messageAr:
                  'تحقق من استخدام context.mounted بدل mounted قبل استخدام context بعد await.',
              messageEn:
                  'Prefer context.mounted over mounted before using BuildContext after await.',
            ),
          );
        }
      }

      // Android XML crash guard: `id="@+id/..."` missing `android:` prefix
      // causes findViewById() to return null and crash with NullPointerException!
      if (isXml && _missingAndroidIdRe.hasMatch(line)) {
        issues.add(
          PreflightIssue(
            severity: PreflightSeverity.error,
            path: path,
            line: lineNo,
            code: 'missing_android_id_prefix',
            messageAr:
                'ينقص android: قبل id="@+id/..." — هيسبب NullPointerException في findViewById عند فتح التطبيق.',
            messageEn:
                'Missing "android:" prefix before id="@+id/..." — findViewById will return null and crash on launch.',
          ),
        );
      }

      // Android 14+ ForegroundService guard: 2-arg startForeground() can throw
      // MissingForegroundServiceTypeException on API 34+.
      if (isJvm && _startForegroundTwoArgsRe.hasMatch(line)) {
        issues.add(
          PreflightIssue(
            severity: PreflightSeverity.warning,
            path: path,
            line: lineNo,
            code: 'start_foreground_missing_type',
            messageAr:
                'startForeground بدون تمرير foregroundServiceType قد يسبب كراش على Android 14+.',
            messageEn:
                'startForeground without a service type flag can crash on Android 14+ (API 34+).',
          ),
        );
      }
    }

    // AndroidManifest.xml guard: specialUse requires PROPERTY_SPECIAL_USE_FGS_SUBTYPE.
    if (isManifest &&
        content.contains('foregroundServiceType="specialUse"') &&
        !content.contains('PROPERTY_SPECIAL_USE_FGS_SUBTYPE')) {
      issues.add(
        PreflightIssue(
          severity: PreflightSeverity.error,
          path: path,
          line: 1,
          code: 'missing_special_use_property',
          messageAr:
              'الخدمة تستخدم foregroundServiceType="specialUse" بدون <property android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE" /> — هيسبب كراش على Android 14+.',
          messageEn:
              'Service uses foregroundServiceType="specialUse" without PROPERTY_SPECIAL_USE_FGS_SUBTYPE — will crash on Android 14+.',
        ),
      );
    }

    if (isDart) {
      final balanceErr = _checkBracketBalance(path, content);
      if (balanceErr != null) issues.add(balanceErr);
    }

    return issues;
  }

  static PreflightIssue? _checkBracketBalance(String path, String content) {
    final stack = <String>[];
    final pairs = {')': '(', '}': '{', ']': '['};
    var inSingle = false;
    var inDouble = false;
    var inLineComment = false;
    var lineNo = 1;

    for (var i = 0; i < content.length; i++) {
      final ch = content[i];
      final next = i + 1 < content.length ? content[i + 1] : '';
      if (ch == '\n') {
        inLineComment = false;
        lineNo++;
        continue;
      }
      if (inLineComment) continue;
      if (!inSingle && !inDouble && ch == '/' && next == '/') {
        inLineComment = true;
        i++;
        continue;
      }
      if ((inSingle || inDouble) && ch == r'\') {
        i++;
        continue;
      }
      if (!inDouble && ch == "'") {
        inSingle = !inSingle;
        continue;
      }
      if (!inSingle && ch == '"') {
        inDouble = !inDouble;
        continue;
      }
      if (inSingle || inDouble) continue;

      if (ch == '(' || ch == '{' || ch == '[') {
        stack.add(ch);
      } else if (pairs.containsKey(ch)) {
        if (stack.isEmpty || stack.removeLast() != pairs[ch]) {
          return PreflightIssue(
            severity: PreflightSeverity.error,
            path: path,
            line: lineNo,
            code: 'unbalanced_bracket',
            messageAr: 'قوس غير متوازن ($ch) في السطر $lineNo.',
            messageEn: 'Unbalanced bracket ($ch) at line $lineNo.',
          );
        }
      }
    }

    if (stack.isNotEmpty) {
      return PreflightIssue(
        severity: PreflightSeverity.error,
        path: path,
        line: lineNo,
        code: 'unclosed_bracket',
        messageAr: 'يوجد قوس مفتوح غير مغلق (${stack.last}).',
        messageEn: 'Unclosed bracket (${stack.last}) at end of file.',
      );
    }
    return null;
  }
}

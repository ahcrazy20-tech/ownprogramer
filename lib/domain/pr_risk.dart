import 'entities.dart';

enum PrRiskLevel { low, medium, high }

class PrRiskReport {
  const PrRiskReport({
    required this.level,
    required this.score,
    required this.warningsAr,
    required this.warningsEn,
    required this.totalAdditions,
    required this.totalDeletions,
  });

  final PrRiskLevel level;
  final int score; // 0..100
  final List<String> warningsAr;
  final List<String> warningsEn;
  final int totalAdditions;
  final int totalDeletions;

  List<String> warnings({required bool arabic}) =>
      arabic ? warningsAr : warningsEn;

  String label({required bool arabic}) => switch (level) {
    PrRiskLevel.low => arabic ? 'خطورة منخفضة' : 'Low Risk',
    PrRiskLevel.medium => arabic ? 'خطورة متوسطة' : 'Medium Risk',
    PrRiskLevel.high => arabic ? 'خطورة عالية' : 'High Risk',
  };
}

/// Scans a pull request's changed files to surface risk badges and warnings
/// before the user taps Merge.
class PrRiskAnalyzer {
  static final _workflowRe = RegExp(r'^\.github/workflows/', caseSensitive: false);
  static final _secretPathRe = RegExp(
    r'(\.env|secret|credential|auth|token|security|firestore\.rules)',
    caseSensitive: false,
  );
  static final _schemaRe = RegExp(
    r'(migration|schema|\.sql$)',
    caseSensitive: false,
  );
  static final _depRe = RegExp(
    r'(pubspec\.(yaml|lock)|package(-lock)?\.json|gradle|Podfile)',
    caseSensitive: false,
  );
  static final _secretDiffRe = RegExp(
    r'(AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9]{20,}|AIza[0-9A-Za-z\-_]{20,})',
  );

  static PrRiskReport analyze(List<FileDiff> files) {
    var score = 0;
    var additions = 0;
    var deletions = 0;
    var touchesWorkflow = false;
    var touchesAuthOrSecurity = false;
    var touchesSchema = false;
    var touchesDeps = false;
    var possibleSecret = false;
    var removedFiles = 0;

    for (final f in files) {
      additions += f.additions;
      deletions += f.deletions;
      if (f.status == 'removed') removedFiles++;
      if (_workflowRe.hasMatch(f.path)) touchesWorkflow = true;
      if (_secretPathRe.hasMatch(f.path)) touchesAuthOrSecurity = true;
      if (_schemaRe.hasMatch(f.path)) touchesSchema = true;
      if (_depRe.hasMatch(f.path)) touchesDeps = true;
      if (f.patch != null && _secretDiffRe.hasMatch(f.patch!)) {
        possibleSecret = true;
      }
    }

    final wa = <String>[];
    final we = <String>[];

    if (possibleSecret) {
      score += 55;
      wa.add('احتمال وجود مفتاح API أو Token داخل التعديل.');
      we.add('Possible hardcoded API key or token detected in diff.');
    }
    if (touchesWorkflow) {
      score += 25;
      wa.add('التعديل يلمس ملفات GitHub Actions CI/CD.');
      we.add('Modifies GitHub Actions CI/CD workflow files.');
    }
    if (touchesAuthOrSecurity) {
      score += 22;
      wa.add('التعديل يلمس ملفات حساسة (أمان/مصادقة/توكنز).');
      we.add('Touches security, auth, or credential-related files.');
    }
    if (touchesSchema) {
      score += 22;
      wa.add('التعديل يلمس قواعد بيانات أو Migrations.');
      we.add('Touches database schema or migration files.');
    }
    if (touchesDeps) {
      score += 12;
      wa.add('تغيير في الاعتماديات (dependencies).');
      we.add('Changes project dependency manifests or lockfiles.');
    }
    if (deletions >= 200 || removedFiles >= 3) {
      score += 20;
      wa.add('حذف كبير ($deletions سطر / $removedFiles ملف).');
      we.add('Large deletion ($deletions lines / $removedFiles files removed).');
    } else if (deletions >= 80) {
      score += 8;
    }
    if (files.length >= 12) {
      score += 10;
      wa.add('تعديل واسع (${files.length} ملف).');
      we.add('Wide blast radius (${files.length} files changed).');
    }

    final clamped = score.clamp(0, 100);
    final level = clamped >= 45
        ? PrRiskLevel.high
        : clamped >= 20
        ? PrRiskLevel.medium
        : PrRiskLevel.low;

    return PrRiskReport(
      level: level,
      score: clamped,
      warningsAr: wa,
      warningsEn: we,
      totalAdditions: additions,
      totalDeletions: deletions,
    );
  }
}

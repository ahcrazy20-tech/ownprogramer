import 'entities.dart';
import 'pr_risk.dart';

class PrMatrixRow {
  const PrMatrixRow({
    required this.pr,
    required this.ci,
    required this.risk,
  });

  final PullRequestInfo pr;
  final CiState ci;
  final PrRiskReport risk;

  bool get hasConflict => pr.isOpen && pr.mergeable == false;

  /// Safe Merge Train eligibility: open, non-draft, green CI, no conflicts,
  /// and not high risk.
  bool get isMergeTrainEligible =>
      pr.isOpen &&
      !pr.draft &&
      !hasConflict &&
      ci == CiState.success &&
      risk.level != PrRiskLevel.high;
}

class PrMatrix {
  /// Returns PRs eligible for sequential Safe Merge Train, ordered safest-first.
  static List<PrMatrixRow> mergeTrainOrder(List<PrMatrixRow> rows) {
    final eligible = rows.where((r) => r.isMergeTrainEligible).toList();
    eligible.sort((a, b) {
      final scoreCmp = a.risk.score.compareTo(b.risk.score);
      if (scoreCmp != 0) return scoreCmp;
      return a.pr.number.compareTo(b.pr.number);
    });
    return eligible;
  }
}

/// Builds clean Arabic or English release notes from merged PRs.
class ChangelogBuilder {
  static String build(
    List<PullRequestInfo> mergedPrs, {
    String version = '',
    bool arabic = true,
  }) {
    final list = mergedPrs.where((p) => p.merged).toList();
    final buf = StringBuffer();
    if (arabic) {
      buf.writeln(
        version.isEmpty ? '## ملاحظات الإصدار' : '## ملاحظات الإصدار $version',
      );
      if (list.isEmpty) {
        buf.writeln('لا توجد PRs مدموجة بعد.');
        return buf.toString().trim();
      }
      for (final p in list) {
        buf.writeln('- ${p.title} (#${p.number})');
      }
      return buf.toString().trim();
    }

    buf.writeln(
      version.isEmpty ? '## Release Notes' : '## Release Notes $version',
    );
    if (list.isEmpty) {
      buf.writeln('No merged PRs yet.');
      return buf.toString().trim();
    }
    for (final p in list) {
      buf.writeln('- ${p.title} (#${p.number})');
    }
    return buf.toString().trim();
  }
}

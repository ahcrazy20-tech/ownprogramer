import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/release_downloader.dart';
import 'package:repopilot/domain/blast_radius.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/model_leaderboard.dart';
import 'package:repopilot/domain/pr_matrix.dart';
import 'package:repopilot/domain/pr_risk.dart';
import 'package:repopilot/domain/preflight_guard.dart';

void main() {
  group('PreflightGuard', () {
    test('detects forbidden material import, secret, and unbalanced bracket', () {
      const badCode = '''
import 'package:flutter/material.dart';
final key = 'ghp_1234567890abcdefghij1234';
void f() {
  final x = (1 + 2;
''';
      final report = PreflightGuard.scan({'lib/a.dart': badCode});
      expect(report.passed, isFalse);
      final codes = report.issues.map((i) => i.code).toSet();
      expect(codes, contains('wrong_material_import'));
      expect(codes, contains('hardcoded_secret'));
      expect(codes, contains('unclosed_bracket'));
    });

    test('passes clean Dart code', () {
      const good = '''
import 'package:material_ui/material_ui.dart';
int add(int a, int b) => a + b;
''';
      final report = PreflightGuard.scan({'lib/good.dart': good});
      expect(report.passed, isTrue);
      expect(report.issues, isEmpty);
    });
  });

  group('BlastRadius', () {
    test('computes direct, transitive dependents, tests, and orphans', () {
      const files = {
        'lib/core.dart': 'int core() => 1;',
        'lib/service.dart': "import 'core.dart';\nint svc() => core();",
        'lib/screen.dart': "import 'service.dart';\nint ui() => svc();",
        'lib/orphan.dart': 'int unused() => 0;',
        'test/screen_test.dart': "import '../lib/screen.dart';",
      };
      final impact = BlastRadius.impactOf(files, 'lib/core.dart');
      expect(impact.directDependents, ['lib/service.dart']);
      expect(
        impact.transitiveDependents,
        containsAll(['lib/service.dart', 'lib/screen.dart', 'test/screen_test.dart']),
      );
      expect(impact.relatedTests, ['test/screen_test.dart']);
      expect(BlastRadius.findOrphans(files), contains('lib/orphan.dart'));
    });
  });

  group('ModelLeaderboard', () {
    test('detects Arabic/English categories and ranks models per category', () {
      expect(TaskCategoryDetector.detect('إصلاح فشل CI analyze'), TaskCategory.ciFix);
      expect(TaskCategoryDetector.detect('add unit test for parser'), TaskCategory.tests);
      expect(TaskCategoryDetector.detect('تصميم شاشة جديدة RTL'), TaskCategory.ui);

      final ranked = ModelLeaderboard.rankFor(
        category: TaskCategory.ciFix,
        fallbackChain: const ['m1', 'm2'],
        records: const [
          ModelCategoryScore(modelId: 'm1', category: TaskCategory.ciFix, successes: 1, failures: 4),
          ModelCategoryScore(modelId: 'm2', category: TaskCategory.ciFix, successes: 5, failures: 0),
        ],
      );
      expect(ranked.first.modelId, 'm2');
    });
  });

  group('PrMatrix & ChangelogBuilder', () {
    PullRequestInfo makePr(int n, {bool open = true, bool merged = false, bool? mergeable = true}) =>
        PullRequestInfo(
          number: n,
          title: 'PR $n',
          body: '',
          state: open ? 'open' : 'closed',
          merged: merged,
          draft: false,
          headRef: 'ai/pr-$n',
          headSha: 'sha$n',
          baseRef: 'main',
          url: 'https://example.com/$n',
          mergeable: mergeable,
        );

    test('Safe Merge Train includes only green, conflict-free, non-high-risk PRs', () {
      final low = PrRiskAnalyzer.analyze(const []);
      final high = PrRiskAnalyzer.analyze(const [
        FileDiff(
          path: '.github/workflows/ci.yml',
          status: 'modified',
          additions: 1,
          deletions: 1,
          patch: '+ghp_1234567890abcdefghij1234',
        ),
      ]);
      final train = PrMatrix.mergeTrainOrder([
        PrMatrixRow(pr: makePr(1), ci: CiState.success, risk: low),
        PrMatrixRow(pr: makePr(2), ci: CiState.failure, risk: low),
        PrMatrixRow(pr: makePr(3, mergeable: false), ci: CiState.success, risk: low),
        PrMatrixRow(pr: makePr(4), ci: CiState.success, risk: high),
      ]);
      expect(train.map((r) => r.pr.number).toList(), [1]);
    });

    test('ChangelogBuilder lists merged PRs only', () {
      final notes = ChangelogBuilder.build(
        [makePr(10, open: false, merged: true), makePr(11, open: true)],
        version: 'v1.0.220',
        arabic: true,
      );
      expect(notes, contains('v1.0.220'));
      expect(notes, contains('#10'));
      expect(notes, isNot(contains('#11')));
    });
  });

  group('ReleaseDownloader models', () {
    test('parses release assets and formats file sizes', () {
      final rel = ReleaseInfo.fromJson({
        'id': 1,
        'tag_name': 'v1.0.210',
        'name': 'RepoPilot 1.0.210',
        'html_url': 'https://github.com/a/b/releases/tag/v1.0.210',
        'published_at': '2026-12-21T11:11:35Z',
        'assets': [
          {
            'id': 99,
            'name': 'repopilot.apk',
            'size': 25 * 1024 * 1024,
            'browser_download_url': 'https://example.com/repopilot.apk',
            'content_type': 'application/vnd.android.package-archive',
          },
        ],
      });
      expect(rel.assets.first.isApk, isTrue);
      expect(rel.assets.first.sizeLabel, '25.0 MB');
      expect(formatFileSize(1536), '1.5 KB');
    });
  });
}

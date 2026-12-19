import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/apk_preview.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/pr_lessons.dart';

import 'support/fakes.dart';

PullRequestInfo pr(
  int n,
  String ref, {
  String state = 'closed',
  bool merged = false,
}) => PullRequestInfo(
  number: n,
  title: 'Title $n',
  body: '',
  state: state,
  merged: merged,
  draft: false,
  headRef: ref,
  headSha: 's$n',
  baseRef: 'main',
  url: 'u',
);

void main() {
  test('only closed, unmerged app PRs become lessons, once', () {
    final prs = [
      pr(1, 'ai/a'),
      pr(2, 'ai/b', merged: true),
      pr(3, 'feature/x'),
      pr(4, 'ai/c', state: 'open'),
      pr(5, 'ai/revert-pr-2'),
      pr(6, 'ai/d'),
    ];
    final lessons = rejectedPrLessons(prs, '');
    expect(lessons, hasLength(2));
    expect(lessons.first, contains('Rejected PR #1 ("Title 1")'));
    expect(rejectedPrLessons(prs, lessons.join('\n')), isEmpty);
    expect(rejectedPrLessons(prs, '', max: 1), hasLength(1));
  });

  test('apk artifact is picked and expired ones are skipped', () {
    expect(
      ApkPreview.pick([
        {'name': 'logs', 'size_in_bytes': 1},
        {'name': 'repopilot-apk', 'expired': true, 'size_in_bytes': 5},
        {'name': 'app-apk', 'size_in_bytes': 3 * 1024 * 1024},
      ]),
      ('app-apk', 3 * 1024 * 1024),
    );
    expect(ApkPreview.pick(const []), isNull);
    expect(
      const ApkPreview(
        runUrl: 'u',
        artifactName: 'a',
        sizeBytes: 2 * 1024 * 1024,
      ).sizeLabel,
      '2.0 MB',
    );
  });

  test('apkPreview finds the successful run of the head commit', () async {
    final a = FakeAdapter((o) {
      if (o.path.endsWith('/artifacts')) {
        return jsonBody({
          'artifacts': [
            {'name': 'repopilot-apk', 'size_in_bytes': 1048576},
          ],
        });
      }
      return jsonBody({
        'workflow_runs': [
          {
            'id': 1,
            'name': 'CI',
            'status': 'completed',
            'conclusion': 'failure',
            'head_sha': 'h',
            'html_url': 'bad',
          },
          {
            'id': 2,
            'name': 'CI',
            'status': 'completed',
            'conclusion': 'success',
            'head_sha': 'h',
            'html_url': 'good',
          },
          {
            'id': 3,
            'name': 'CI',
            'status': 'completed',
            'conclusion': 'success',
            'head_sha': 'other',
            'html_url': 'x',
          },
        ],
      });
    });
    final p = await GitHubService(dioWith(a))
        .apkPreview(const RepoRef('me', 'app', 'main'), 'h');
    expect(p!.runUrl, 'good');
    expect(p.artifactName, 'repopilot-apk');
    final none = FakeAdapter((o) => jsonBody({'workflow_runs': []}));
    expect(
      await GitHubService(dioWith(none))
          .apkPreview(const RepoRef('me', 'app', 'main'), 'h'),
      isNull,
    );
  });
}

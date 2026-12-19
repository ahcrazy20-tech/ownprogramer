import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/issue_task.dart';

import 'support/fakes.dart';

void main() {
  test('issues list skips pull requests and keeps labels', () async {
    final a = FakeAdapter(
      (o) => jsonBody([
        {
          'number': 3,
          'title': 'Crash on start',
          'body': 'It crashes',
          'labels': [
            {'name': 'bug'},
          ],
          'html_url': 'u',
          'comments': 2,
        },
        {
          'number': 4,
          'title': 'a PR',
          'pull_request': {'url': 'x'},
        },
      ]),
    );
    final issues = await GitHubService(dioWith(a))
        .listIssues(const RepoRef('me', 'app', 'main'));
    expect(issues.map((i) => i.number), [3]);
    expect(issues.single.labels, ['bug']);
    expect(a.requests.single.path, contains('/repos/me/app/issues'));
  });

  test('review notes combine line comments and non-empty reviews', () async {
    final a = FakeAdapter((o) {
      if (o.path.endsWith('/comments')) {
        return jsonBody([
          {
            'user': {'login': 'bob'},
            'body': 'rename this',
            'path': 'lib/a.dart',
            'line': 12,
          },
          {
            'user': {'login': 'bob'},
            'body': '  ',
          },
        ]);
      }
      return jsonBody([
        {
          'user': {'login': 'amy'},
          'body': 'add a test',
          'state': 'COMMENTED',
        },
        {
          'user': {'login': 'amy'},
          'body': '',
          'state': 'APPROVED',
        },
        {
          'user': {'login': 'amy'},
          'body': 'draft',
          'state': 'PENDING',
        },
      ]);
    });
    final notes = await GitHubService(dioWith(a))
        .listReviewNotes(const RepoRef('me', 'app', 'main'), 9);
    expect(notes.map((n) => n.text), ['rename this', 'add a test']);
    expect(notes.first.path, 'lib/a.dart');
    expect(notes.first.line, 12);
  });

  test(
    'prompts carry the issue number, the closing keyword and the comments',
    () {
      const i = IssueInfo(
        number: 3,
        title: 'Crash',
        body: 'details',
        labels: ['bug'],
        url: 'u',
      );
      final en = issueTaskPrompt(
        i,
        arabic: false,
        comments: ['also on Android 9'],
      );
      expect(en, contains('Closes #3'));
      expect(en, contains('[bug]'));
      expect(en, contains('also on Android 9'));
      expect(issueTaskPrompt(i, arabic: true), contains('#3'));
      final r = reviewTaskPrompt(9, 'ai/x', const [
        ReviewNote(author: 'bob', text: 'rename', path: 'lib/a.dart', line: 12),
      ], arabic: false);
      expect(r, contains('SAME branch'));
      expect(r, contains('lib/a.dart:12: rename (bob)'));
    },
  );
}

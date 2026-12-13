import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/core/errors.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/entities.dart';

import 'support/fakes.dart';

const repo = RepoRef('me', 'app', 'main');

void main() {
  test(
    'commitFiles runs blobs -> tree -> commit -> ref in one commit',
    () async {
      final adapter = FakeAdapter((o) {
        final p = o.path;
        if (p.endsWith('/git/ref/heads/ai/x')) {
          return jsonBody({
            'object': {'sha': 'head1'},
          });
        }
        if (p.endsWith('/git/commits/head1')) {
          return jsonBody({
            'tree': {'sha': 'tree0'},
          });
        }
        if (p.endsWith('/git/blobs')) {
          return jsonBody({'sha': 'blob${o.data['content']}'});
        }
        if (p.endsWith('/git/trees')) return jsonBody({'sha': 'tree1'});
        if (p.endsWith('/git/commits')) return jsonBody({'sha': 'commit1'});
        if (p.endsWith('/git/refs/heads/ai/x')) return jsonBody({});
        return jsonBody({'message': 'unexpected ${o.method} $p'}, status: 500);
      });
      final gh = GitHubService(dioWith(adapter));
      final sha = await gh.commitFiles(repo, 'ai/x', [
        const FileWrite('a.txt', 'A'),
        const FileWrite('old.txt', null),
      ], 'msg');
      expect(sha, 'commit1');
      expect(
        adapter.calls
            .where((c) => c.startsWith('POST') || c.startsWith('PATCH'))
            .toList(),
        [
          'POST /repos/me/app/git/blobs',
          'POST /repos/me/app/git/trees',
          'POST /repos/me/app/git/commits',
          'PATCH /repos/me/app/git/refs/heads/ai/x',
        ],
      );
      final tree =
          adapter.requests.firstWhere((r) => r.path.endsWith('/git/trees')).data
              as Map;
      expect(tree['base_tree'], 'tree0');
      final entries = tree['tree'] as List;
      expect(entries[1]['sha'], isNull); // deletion
    },
  );

  test('commitFiles refuses the default branch before any request', () async {
    final adapter = FakeAdapter((o) => jsonBody({}));
    final gh = GitHubService(dioWith(adapter));
    expect(
      () => gh.commitFiles(repo, 'main', [const FileWrite('a', 'b')], 'm'),
      throwsA(isA<ProtectedBranchException>()),
    );
    expect(adapter.requests, isEmpty);
  });

  test('rate limit with long reset raises RateLimitException', () async {
    final reset =
        DateTime.now()
            .add(const Duration(minutes: 30))
            .millisecondsSinceEpoch ~/
        1000;
    final adapter = FakeAdapter(
      (o) => jsonBody(
        {'message': 'API rate limit exceeded'},
        status: 403,
        headers: {
          'x-ratelimit-remaining': ['0'],
          'x-ratelimit-reset': ['$reset'],
        },
      ),
    );
    final gh = GitHubService(dioWith(adapter));
    await expectLater(
      gh.listWorkflows(repo),
      throwsA(isA<RateLimitException>()),
    );
    expect(adapter.requests.length, 1);
  });

  test('short rate limit (retry-after) is retried once', () async {
    var n = 0;
    final adapter = FakeAdapter((o) {
      if (n++ == 0) {
        return jsonBody(
          {'message': 'slow down'},
          status: 429,
          headers: {
            'retry-after': ['0'],
          },
        );
      }
      return jsonBody({'workflows': []});
    });
    final gh = GitHubService(dioWith(adapter));
    expect(await gh.listWorkflows(repo), isEmpty);
    expect(adapter.requests.length, 2);
  });

  test('401 maps to auth error, 404 to not found', () async {
    final a401 = FakeAdapter(
      (o) => jsonBody({'message': 'Bad credentials'}, status: 401),
    );
    await expectLater(
      GitHubService(dioWith(a401)).currentUserLogin(),
      throwsA(isA<GitHubAuthException>()),
    );
    final a404 = FakeAdapter(
      (o) => jsonBody({'message': 'Not Found'}, status: 404),
    );
    expect(
      await GitHubService(dioWith(a404)).readFileOrNull(repo, 'x'),
      isNull,
    );
  });

  test('readFile decodes base64 and truncates', () async {
    final adapter = FakeAdapter(
      (o) => jsonBody({
        'sha': 's',
        'content': 'aGVsbG8gd29ybGQ=\n', // "hello world"
      }),
    );
    final f = await GitHubService(dioWith(adapter))
        .readFile(repo, 'a.txt', maxChars: 5);
    expect(f.text, 'hello');
    expect(f.truncated, isTrue);
  });

  test('tailOfLog strips timestamps and centres on the first error', () {
    final log = [
      for (var i = 0; i < 200; i++) '2024-01-01T00:00:00.0000000Z line $i',
      '2024-01-01T00:00:00.0000000Z ##[error]Boom',
      for (var i = 0; i < 50; i++) '2024-01-01T00:00:00.0000000Z after $i',
    ].join('\n');
    final tail = GitHubService.tailOfLog(log);
    expect(tail, contains('##[error]Boom'));
    expect(tail, isNot(contains('2024-01-01')));
    expect(tail, isNot(contains('after 40')));
    expect(tail, isNot(contains('line 5\n')));
  });

  test('undo of an open PR closes it and deletes the branch', () async {
    final adapter = FakeAdapter((o) => jsonBody({}));
    final gh = GitHubService(dioWith(adapter));
    const pr = PullRequestInfo(
      number: 7,
      title: 't',
      body: '',
      state: 'open',
      merged: false,
      draft: false,
      headRef: 'ai/x',
      headSha: 's',
      baseRef: 'main',
      url: 'u',
    );
    final revert = await gh.undoPullRequest(repo, pr);
    expect(revert, isNull);
    expect(adapter.calls, [
      'PATCH /repos/me/app/pulls/7',
      'DELETE /repos/me/app/git/refs/heads/ai/x',
    ]);
  });

  test('network failure becomes GitHubException', () async {
    final adapter = FakeAdapter(
      (o) => throw DioException(
        requestOptions: o,
        type: DioExceptionType.connectionError,
        message: 'offline',
      ),
    );
    await expectLater(
      GitHubService(dioWith(adapter)).listWorkflows(repo),
      throwsA(isA<GitHubException>()),
    );
  });
}

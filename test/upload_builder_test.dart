import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/data/github/upload_builder.dart';
import 'package:repopilot/domain/entities.dart';

import 'support/fakes.dart';

void main() {
  test('text files stay utf-8, binary and non-utf8 become base64', () {
    final plan = buildUploadPlan('docs', {
      'a.txt': utf8.encode('hello'),
      'img.png': [137, 80, 78, 71, 0, 1, 2],
      'latin.txt': [0xE9, 0x41],
    });
    expect(plan.findings, isEmpty);
    expect(plan.writes[0].path, 'docs/a.txt');
    expect(plan.writes[0].encoding, 'utf-8');
    expect(plan.writes[0].content, 'hello');
    expect(plan.writes[1].encoding, 'base64');
    expect(plan.writes[1].content, base64Encode([137, 80, 78, 71, 0, 1, 2]));
    expect(plan.writes[2].encoding, 'base64');
  });

  test('empty dir uploads to the repo root', () {
    final plan = buildUploadPlan('', {'a.txt': utf8.encode('x')});
    expect(plan.writes.single.path, 'a.txt');
  });

  test('credentials in a text file are reported', () {
    final plan = buildUploadPlan('', {
      'env.txt': utf8.encode('token = "ghp_${'a' * 30}"'),
    });
    expect(plan.findings, hasLength(greaterThanOrEqualTo(1)));
    expect(plan.findings.first.path, 'env.txt');
  });

  test('commitFiles sends the base64 encoding for binary blobs', () async {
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
      if (p.endsWith('/git/blobs')) return jsonBody({'sha': 'b1'});
      if (p.endsWith('/git/trees')) return jsonBody({'sha': 'tree1'});
      if (p.endsWith('/git/commits')) return jsonBody({'sha': 'commit1'});
      if (p.endsWith('/git/refs/heads/ai/x')) return jsonBody({});
      return jsonBody({'message': 'unexpected'}, status: 500);
    });
    final gh = GitHubService(dioWith(adapter));
    await gh.commitFiles(
      const RepoRef('me', 'app', 'main'),
      'ai/x',
      [const FileWrite('a.bin', 'AAE=', encoding: 'base64')],
      'm',
    );
    final blob = adapter.requests.firstWhere((r) => r.path.endsWith('/git/blobs'));
    expect((blob.data as Map)['encoding'], 'base64');
  });
}

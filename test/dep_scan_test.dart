import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/data/security/osv_service.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/security/dep_scan.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show MemNotes, call, yes;

const _lock = '''
packages:
  dio:
    dependency: "direct main"
    description:
      name: dio
      url: "https://pub.dev"
    source: hosted
    version: "5.11.1"
  flutter:
    dependency: "direct main"
    description: flutter
    source: sdk
    version: "0.0.0"
  highlight:
    dependency: transitive
    description:
      name: highlight
    source: hosted
    version: "0.7.0"
''';

void main() {
  group('parsers', () {
    test('pubspec.lock keeps hosted packages only', () {
      expect(DepScan.parsePubspecLock(_lock), const [
        Dep('Pub', 'dio', '5.11.1'),
        Dep('Pub', 'highlight', '0.7.0'),
      ]);
    });

    test('package-lock v3, requirements and gradle', () {
      final npm = jsonEncode({
        'packages': {
          '': {'name': 'app'},
          'node_modules/lodash': {'version': '4.17.20'},
          'node_modules/a/node_modules/@s/b': {'version': '1.0.0'},
        },
      });
      expect(DepScan.parsePackageLock(npm), const [
        Dep('npm', 'lodash', '4.17.20'),
        Dep('npm', '@s/b', '1.0.0'),
      ]);
      expect(DepScan.parsePackageLock('not json'), isEmpty);
      expect(
        DepScan.parseRequirements(
          'requests==2.19.0\nflask>=2\n# c\nnumpy[x]==1.0',
        ),
        const [Dep('PyPI', 'requests', '2.19.0'), Dep('PyPI', 'numpy', '1.0')],
      );
      expect(
        DepScan.parseGradle(
          'implementation("com.squareup.okhttp3:okhttp:3.4.1")\napi \'a.b:c:1.0\'',
        ),
        const [
          Dep('Maven', 'com.squareup.okhttp3:okhttp', '3.4.1'),
          Dep('Maven', 'a.b:c', '1.0'),
        ],
      );
      expect(
        DepScan.parseVersionCatalog('x = { module = "g:a", version = "2.0" }'),
        const [Dep('Maven', 'g:a', '2.0')],
      );
    });

    test('batch response maps back to dependencies', () {
      const deps = [Dep('npm', 'a', '1'), Dep('npm', 'b', '2')];
      final found = DepScan.parseBatch(deps, {
        'results': [
          {},
          {
            'vulns': [
              {'id': 'GHSA-1'},
              {'id': 'CVE-2'},
            ],
          },
        ],
      });
      expect(found.single.dep.name, 'b');
      expect(found.single.ids, ['GHSA-1', 'CVE-2']);
      expect(DepScan.render(found, 2), contains('b 2 (npm)'));
      expect(DepScan.render(const [], 2), contains('No known'));
    });
  });

  test('OsvService posts the batch and returns null when offline', () async {
    final a = FakeAdapter(
      (o) => jsonBody({
        'results': [
          {
            'vulns': [
              {'id': 'GHSA-x'},
            ],
          },
        ],
      }),
    );
    final r = await OsvService(dioWith(a))
        .scan(const [Dep('Pub', 'dio', '1.0.0')]);
    expect(r!.single.ids, ['GHSA-x']);
    expect(a.requests.single.data['queries'], hasLength(1));
    final bad = FakeAdapter((o) => jsonBody({}, status: 400));
    expect(
      await OsvService(dioWith(bad)).scan(const [Dep('Pub', 'dio', '1')]),
      isNull,
    );
  });

  test('check_dependencies tool scans lockfiles from the repo', () async {
    final adapter = FakeAdapter((o) {
      final p = o.path;
      if (p.contains('/git/trees/')) {
        return jsonBody({
          'tree': [
            {'path': 'pubspec.lock', 'type': 'blob', 'size': 100},
            {'path': 'lib/a.dart', 'type': 'blob', 'size': 10},
          ],
        });
      }
      if (p.contains('/contents/pubspec.lock')) {
        return jsonBody({
          'content': base64.encode(utf8.encode(_lock)),
          'sha': 's',
          'size': 10,
        });
      }
      return jsonBody({'message': 'nf'}, status: 404);
    });
    List<Dep>? asked;
    final ex = ToolExecutor(
      github: GitHubService(dioWith(adapter)),
      repo: const RepoRef('me', 'app', 'main'),
      state: SessionState(),
      notes: MemNotes(),
      pollInterval: Duration.zero,
      vulnScan: (d) async {
        asked = d;
        return [
          VulnFinding(d.first, const ['GHSA-1']),
        ];
      },
    );
    final r = await ex.execute(call(ToolNames.checkDependencies, {}), yes);
    expect(asked, hasLength(2));
    expect(r.content, contains('1 of 2 dependencies'));
    expect(r.content, contains('GHSA-1'));

    final offline = ToolExecutor(
      github: GitHubService(dioWith(adapter)),
      repo: const RepoRef('me', 'app', 'main'),
      state: SessionState(),
      notes: MemNotes(),
      vulnScan: (d) async => null,
    );
    final o = await offline.execute(call(ToolNames.checkDependencies, {}), yes);
    expect(o.isError, isTrue);
    expect(o.content, contains('NOT checked'));
  });
}

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/repomap/code_nav.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show MemNotes, call, yes;

const _files = {
  'lib/a.dart': '''
class Foo {
  final int count;
  Foo(this.count);
  Future<void> run() async {}
}
// Foo in a comment must not count
''',
  'lib/b.dart': '''
import 'a.dart';
void main() {
  final f = Foo(1);
  f.run();
  print(FooBar());
}
class FooBar {}
''',
  'app/Main.kt': '''
fun compute(x: Int): Int = x
class Runner { fun go() = compute(3) }
''',
  'web/app.ts': '''
export function render(el: string) {}
render('x');
''',
  'tool/x.py': '''
def helper(a):
    return a
x = helper(2)
''',
};

void main() {
  group('CodeNav', () {
    test('finds class, method and function declarations', () {
      expect(
        CodeNav.definitions('Foo', _files).single,
        startsWith('lib/a.dart:1'),
      );
      expect(
        CodeNav.definitions('run', _files).single,
        contains('lib/a.dart:4'),
      );
      expect(
        CodeNav.definitions('compute', _files).single,
        contains('app/Main.kt:1'),
      );
      expect(
        CodeNav.definitions('render', _files).single,
        contains('web/app.ts:1'),
      );
      expect(
        CodeNav.definitions('helper', _files).single,
        contains('tool/x.py:1'),
      );
      expect(CodeNav.definitions('Nope', _files), isEmpty);
    });

    test('references use word boundaries, skip comments and declarations', () {
      final refs = CodeNav.references('Foo', _files);
      expect(refs.any((r) => r.contains('lib/b.dart:3')), isTrue);
      expect(refs.any((r) => r.contains('FooBar')), isFalse);
      expect(refs.any((r) => r.contains('comment')), isFalse);
      expect(refs.any((r) => r.contains('lib/a.dart:1:')), isFalse);
      expect(
        CodeNav.references('compute', _files).single,
        contains('app/Main.kt:2'),
      );
    });

    test('rejects non identifiers', () {
      expect(CodeNav.definitions('a b', _files), isEmpty);
      expect(CodeNav.references('x.y', _files), isEmpty);
    });
  });

  group('find_references / go_to_definition tools', () {
    ResponseBody handle(dynamic o) {
      final p = o.path as String;
      if (p.contains('/git/trees/')) {
        return jsonBody({
          'tree': [
            for (final k in _files.keys)
              {'path': k, 'type': 'blob', 'size': 100},
          ],
        });
      }
      if (p.contains('/contents/')) {
        final path = p.split('/contents/').last;
        final text = _files[path];
        if (text == null) {
          return jsonBody({'message': 'Not Found'}, status: 404);
        }
        return jsonBody({
          'content': base64.encode(utf8.encode(text)),
          'sha': 's',
          'size': text.length,
        });
      }
      return jsonBody({'message': 'unexpected $p'}, status: 500);
    }

    ToolExecutor ex(FakeAdapter a) => ToolExecutor(
      github: GitHubService(dioWith(a)),
      repo: const RepoRef('me', 'app', 'main'),
      state: SessionState(),
      notes: MemNotes(),
      pollInterval: Duration.zero,
    );

    test(
      'go_to_definition and find_references work and cache the repo',
      () async {
        final adapter = FakeAdapter(handle);
        final e = ex(adapter);
        final d = await e.execute(
          call(ToolNames.goToDefinition, {'symbol': 'Foo'}),
          yes,
        );
        expect(d.isError, isFalse);
        expect(d.content, contains('lib/a.dart:1'));
        final before = adapter.requests.length;
        final r = await e.execute(
          call(ToolNames.findReferences, {'symbol': 'Foo'}),
          yes,
        );
        expect(r.content, contains('Declared at:'));
        expect(r.content, contains('lib/b.dart:3'));
        expect(adapter.requests.length, before, reason: 'sources are cached');
      },
    );

    test('bad symbol is a bad-arguments error', () async {
      final e = ex(FakeAdapter(handle));
      final r = await e.execute(
        call(ToolNames.findReferences, {'symbol': 'a b'}),
        yes,
      );
      expect(r.isError, isTrue);
    });
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/core/line_diff.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/tools/edit_guards.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';

const repo = RepoRef('me', 'app', 'main');

class _Notes implements NotesStore {
  @override
  Future<void> append(String r, String n) async {}
  @override
  Future<String> read(String r) async => '';
}

const _dart = '''
import 'a.dart';

class Greeter {
  Greeter(this.name);
  final String name;

  String greet() {
    return 'hi \$name';
  }
}

Future<void> main() async {}
''';

ToolExecutor _executor({int? pr}) {
  final adapter = FakeAdapter((o) {
    final p = o.path;
    if (p.contains('/contents/')) {
      return jsonBody({
        'sha': 's',
        'encoding': 'base64',
        'content': base64Encode(utf8.encode(_dart)),
      });
    }
    if (p.endsWith('/pulls/7/files')) {
      return jsonBody([
        {
          'filename': 'lib/a.dart',
          'status': 'modified',
          'additions': 2,
          'deletions': 1,
          'patch': '@@ -1 +1,2 @@\n-a\n+b\n+c',
        },
      ]);
    }
    if (p.endsWith('/pulls/7/comments')) {
      return jsonBody([
        {
          'user': {'login': 'rev'},
          'body': 'rename this',
          'path': 'lib/a.dart',
          'line': 3,
        },
      ]);
    }
    if (p.endsWith('/pulls/7/reviews')) return jsonBody([]);
    if (p.endsWith('/issues/7/comments')) {
      return jsonBody([
        {
          'user': {'login': 'bot'},
          'body': 'CI green',
        },
      ]);
    }
    if (p.endsWith('/commits')) {
      return jsonBody([
        {
          'sha': 'abcdef1234',
          'commit': {
            'message': 'Fix greeter\n\nlong body',
            'author': {'name': 'Me', 'date': '2026-12-01T10:00:00Z'},
          },
        },
      ]);
    }
    return jsonBody({'message': 'Not Found'}, status: 404);
  });
  return ToolExecutor(
    github: GitHubService(dioWith(adapter)),
    repo: repo,
    state: SessionState()..openPrNumber = pr,
    notes: _Notes(),
  );
}

Future<ToolResult> _call(
  ToolExecutor e,
  String name,
  Map<String, dynamic> args,
) => e.execute(
  ToolCall(id: 'c', name: name, args: args),
  (_) async => true,
);

void main() {
  test('read_files returns several files with headers', () async {
    final r = await _call(_executor(), ToolNames.readFiles, {
      'paths': ['lib/a.dart', 'lib/b.dart'],
    });
    expect(r.isError, isFalse);
    expect(r.content, contains('=== lib/a.dart ==='));
    expect(r.content, contains('=== lib/b.dart ==='));
    expect(r.content, contains('class Greeter'));
  });

  test('read_files rejects an empty list', () async {
    final r = await _call(_executor(), ToolNames.readFiles, {'paths': []});
    expect(r.isError, isTrue);
  });

  test('file_outline lists declarations with line numbers', () async {
    final r = await _call(_executor(), ToolNames.fileOutline, {
      'path': 'lib/a.dart',
    });
    expect(r.content, contains('3: class Greeter'));
    expect(r.content, contains('greet()'));
    expect(r.content, contains('main()'));
  });

  test('get_pr_diff and list_pr_comments default to the open PR', () async {
    final e = _executor(pr: 7);
    final d = await _call(e, ToolNames.getPrDiff, {});
    expect(d.content, contains('lib/a.dart (modified, +2 -1)'));
    expect(d.content, contains('+b'));
    final c = await _call(e, ToolNames.listPrComments, {});
    expect(c.content, contains('review rev [lib/a.dart:3]: rename this'));
    expect(c.content, contains('comment bot: CI green'));
  });

  test('get_pr_diff without a PR is a clear error', () async {
    final r = await _call(_executor(), ToolNames.getPrDiff, {});
    expect(r.isError, isTrue);
  });

  test('git_log prints short sha, date, author and subject', () async {
    final r = await _call(_executor(), ToolNames.gitLog, {'path': 'lib/a.dart'});
    expect(r.content, 'abcdef1 2026-12-01 Me: Fix greeter');
  });

  test('think records the thought and changes nothing', () async {
    final e = _executor();
    final r = await _call(e, ToolNames.think, {'thought': 'cause is X'});
    expect(r.isError, isFalse);
    expect(e.state.trace.any((l) => l.contains('think: cause is X')), isTrue);
    final empty = await _call(e, ToolNames.think, {'thought': ' '});
    expect(empty.isError, isTrue);
  });

  test('creating a new build file is never blocked by the dependency guard', () {
    final diff = lineDiff(
      '',
      'pluginManagement {\n    plugins {\n        id("com.android.application") version "8.5.2"\n    }\n}\n',
    );
    expect(
      dependencyChangeProblem(
        path: 'android/settings.gradle.kts',
        diff: diff,
        ciErrors: '',
        plan: '',
        userAsked: false,
        isNewFile: true,
      ),
      isNull,
    );
    expect(
      dependencyChangeProblem(
        path: 'android/settings.gradle.kts',
        diff: diff,
        ciErrors: '',
        plan: '',
        userAsked: false,
      ),
      isNotNull,
    );
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/agent/approval.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/screenshots.dart';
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

void main() {
  test('kindFor detects Flutter and Gradle projects', () {
    expect(ScreenshotWorkflow.kindFor(['pubspec.yaml', 'lib']), 'flutter');
    expect(ScreenshotWorkflow.kindFor(['gradlew', 'app']), 'gradle');
    expect(ScreenshotWorkflow.kindFor(['package.json']), isNull);
  });

  test('templates build the right APK and upload the artifact', () {
    final f = ScreenshotWorkflow.yamlFor('flutter');
    expect(f, contains('flutter build apk --debug'));
    expect(f, isNot(contains('@@BUILD@@')));
    expect(f, contains('name: repopilot-screenshots'));
    expect(f, contains(r'${{ github.ref }}'));
    final g = ScreenshotWorkflow.yamlFor('gradle');
    expect(g, contains('assembleDebug'));
    expect(g, contains(r'APK=$(find'));
    expect(g, isNot(contains('flutter build')));
  });

  test('pick finds the screenshots artifact and skips expired ones', () {
    expect(
      ScreenshotWorkflow.pick([
        {'name': 'repopilot-apk', 'size_in_bytes': 5},
        {'name': 'repopilot-screenshots', 'expired': true},
        {'name': 'repopilot-screenshots', 'size_in_bytes': 99},
      ]),
      ('repopilot-screenshots', 99),
    );
    expect(ScreenshotWorkflow.pick([]), isNull);
  });

  group('add_screenshot_workflow', () {
    Future<(ToolResult, FakeAdapter, ApprovalRequest?)> run(
      List<Map<String, dynamic>> root,
    ) async {
      final adapter = FakeAdapter((o) {
        final p = o.path;
        if (p.endsWith('/contents/') || p.endsWith('/contents')) {
          return jsonBody(root);
        }
        if (p.contains('/contents/.github/workflows/repopilot-screenshots.yml')) {
          return jsonBody({'message': 'Not Found'}, status: 404);
        }
        if (p.endsWith('/git/ref/heads/ai/shots')) {
          return jsonBody({
            'object': {'sha': 'h1'},
          });
        }
        if (p.endsWith('/git/commits/h1')) {
          return jsonBody({
            'tree': {'sha': 't1'},
          });
        }
        if (p.endsWith('/git/blobs')) return jsonBody({'sha': 'b1'});
        if (p.endsWith('/git/trees')) return jsonBody({'sha': 't2'});
        if (p.endsWith('/git/commits')) return jsonBody({'sha': 'c2'});
        return jsonBody({});
      });
      ApprovalRequest? seen;
      final e = ToolExecutor(
        github: GitHubService(dioWith(adapter)),
        repo: repo,
        state: SessionState()..workingBranch = 'ai/shots',
        notes: _Notes(),
      );
      final r = await e.execute(
        ToolCall(id: 'c', name: ToolNames.addScreenshotWorkflow, args: {}),
        (req) async {
          seen = req;
          return true;
        },
      );
      return (r, adapter, seen);
    }

    test('writes the workflow for a Flutter repo after approval', () async {
      final (r, adapter, seen) = await run([
        {'name': 'pubspec.yaml', 'path': 'pubspec.yaml', 'type': 'file'},
      ]);
      expect(r.isError, isFalse, reason: r.content);
      expect(seen!.changes.single.path, ScreenshotWorkflow.path);
      expect(seen!.riskReasons, contains('touchesWorkflows'));
      expect(adapter.calls, contains(endsWith('/git/blobs')));
    });

    test('refuses a repo that is not Android-buildable', () async {
      final (r, adapter, _) = await run([
        {'name': 'package.json', 'path': 'package.json', 'type': 'file'},
      ]);
      expect(r.isError, isTrue);
      expect(adapter.calls.where((c) => c.endsWith('/git/blobs')), isEmpty);
    });
  });
}

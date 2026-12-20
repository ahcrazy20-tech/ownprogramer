import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/data/llm/gemini_provider.dart';
import 'package:repopilot/data/llm/openai_compatible_provider.dart';
import 'package:repopilot/domain/agent/approval.dart';
import 'package:repopilot/domain/agent/history_compactor.dart';
import 'package:repopilot/domain/agent/leader.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/repomap/repo_map.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show MemNotes, Scenario, call, repo, yes;

String _b64(String s) => base64.encode(utf8.encode(s));

void main() {
  diffGuardRegressionTests();
  group('repo map', () {
    test('extracts symbols and who uses them', () {
      const a = 'class UserRepo {}\nFuture<void> loadUsers() async {}\n';
      const b = "import 'a.dart';\nclass Screen { final UserRepo r = UserRepo(); }\n";
      final out = RepoMap.render({'lib/a.dart': a, 'lib/b.dart': b});
      expect(out, contains('lib/a.dart: UserRepo'));
      expect(out, contains('<- lib/b.dart'));
    });

    test('only source files outside ignored folders', () {
      expect(RepoMap.isSource(const TreeEntry('lib/a.dart', false, size: 10)), isTrue);
      expect(RepoMap.isSource(const TreeEntry('build/a.dart', false, size: 10)), isFalse);
      expect(RepoMap.isSource(const TreeEntry('README.md', false, size: 10)), isFalse);
    });
  });

  group('diff guard', () {
    test('unrelated edits are flagged, read or planned files are not', () async {
      final seen = <ApprovalRequest>[];
      final st = SessionState()..workingBranch = 'ai/task';
      final s = Scenario();
      final ex = ToolExecutor(
        github: GitHubService(dioWith(FakeAdapter((o) {
          final String p = o.path;
          if (o.method == 'GET' && p.contains('/contents/lib/')) {
            return jsonBody({'content': _b64('old'), 'sha': 's', 'size': 3});
          }
          return s.handle(o);
        }))),
        repo: repo,
        state: st,
        notes: MemNotes(),
        pollInterval: Duration.zero,
      );
      Future<bool> capture(ApprovalRequest r) async {
        seen.add(r);
        return false;
      }

      Map<String, dynamic> write(String path) => {
            'files': [
              {'path': path, 'content': 'new'},
            ],
            'commit_message': 'm',
          };
      await ex.execute(call(ToolNames.createOrUpdateFiles, write('lib/x.dart')), capture);
      expect(seen.last.outOfScope, ['lib/x.dart']);
      expect(seen.last.riskReasons, contains('unrelatedFiles'));

      st.plan = 'Change lib/y.dart';
      await ex.execute(call(ToolNames.createOrUpdateFiles, write('lib/y.dart')), capture);
      expect(seen.last.outOfScope, isEmpty);

      await ex.execute(call(ToolNames.readFile, {'path': 'lib/z.dart'}), yes);
      await ex.execute(call(ToolNames.createOrUpdateFiles, write('lib/z.dart')), capture);
      expect(seen.last.outOfScope, isEmpty);
    });

    test('rewriting most of a big file is risky', () {
      final old = List.generate(60, (i) => 'line $i').join('\n');
      final c = FileChange(path: 'a.dart', oldText: old, newText: 'only one line');
      expect(c.rewritesMost, isTrue);
      final r = ApprovalRequest(branch: 'ai/x', commitMessage: 'm', changes: [c]);
      expect(r.riskReasons, contains('rewritesFile'));
    });
  });

  group('test-first', () {
    ToolExecutor make(String conclusion, SessionState st) {
      final s = Scenario();
      return ToolExecutor(
        github: GitHubService(dioWith(FakeAdapter((o) {
          final String p = o.path;
          if (p.contains('/compare/')) return jsonBody({'ahead_by': 1});
          if (p.contains('/check-runs')) {
            return jsonBody({
              'check_runs': conclusion == 'none'
                  ? []
                  : [
                      {'status': 'completed', 'conclusion': conclusion},
                    ],
            });
          }
          if (o.method == 'POST' && p.endsWith('/pulls')) {
            return jsonBody({
              'number': 7,
              'title': 't',
              'body': '',
              'state': 'open',
              'merged': false,
              'draft': false,
              'head': {'ref': 'ai/task', 'sha': 'h'},
              'base': {'ref': 'main'},
              'html_url': 'u',
            });
          }
          return s.handle(o);
        }))),
        repo: repo,
        state: st,
        notes: MemNotes(),
        pollInterval: Duration.zero,
      );
    }

    final open = call(ToolNames.openPullRequest, {'title': 't', 'body': 'b'});

    test('failing CI blocks the PR, passing CI allows it', () async {
      final st = SessionState()
        ..workingBranch = 'ai/task'
        ..testFirst = true;
      final bad = await make('failure', st).execute(open, yes);
      expect(bad.isError, isTrue);
      expect(bad.content, contains('failing'));
      final good = await make('success', st).execute(open, yes);
      expect(good.isError, isFalse);
      expect(st.openPrNumber, 7);
    });

    test('no CI at all: hint once, then proceed', () async {
      final st = SessionState()
        ..workingBranch = 'ai/task'
        ..testFirst = true;
      final ex = make('none', st);
      expect((await ex.execute(open, yes)).isError, isTrue);
      expect((await ex.execute(open, yes)).isError, isFalse);
    });

    test('check_branch_ci reports the state', () async {
      final st = SessionState()..workingBranch = 'ai/task';
      final r = await make('success', st)
          .execute(call(ToolNames.checkBranchCi, {}), yes);
      expect(r.content, contains('passed'));
    });
  });

  group('images', () {
    final msgs = [ChatMessage.user('what is wrong?', images: ['QUJD'])];

    test('Gemini sends inlineData', () {
      final body = GeminiProvider(apiKey: 'k', model: 'm', label: 'G', id: 'g')
          .buildBody('s', msgs, workerTools);
      final parts = (body['contents'] as List).first['parts'] as List;
      expect(parts[1]['inlineData']['data'], 'QUJD');
    });

    test('OpenAI-compatible sends image_url data URLs', () {
      final body = OpenAICompatibleProvider(
              baseUrl: 'https://x/v1', apiKey: 'k', model: 'm', label: 'O', id: 'o')
          .buildBody('s', msgs, workerTools);
      final content = (body['messages'] as List)[1]['content'] as List;
      expect(content[1]['image_url']['url'], startsWith('data:image/jpeg;base64,'));
    });

    test('images are not persisted and old ones are not resent', () {
      final m = ChatMessage.user('x', images: ['QUJD']);
      final back = ChatMessage.fromJson(m.toJson());
      expect(back.images, isEmpty);
      expect(back.imageCount, 1);
      final h = [
        m,
        ChatMessage(role: ChatRole.assistant, text: 'ok'),
        ChatMessage.user('next'),
      ];
      expect(HistoryCompactor().compact(h).first.images, isEmpty);
    });
  });

  test('leader picks between two plans', () async {
    final lead = Leader([
      FakeLlm([
        [const TextChunk('final plan')],
      ]),
    ]);
    final r = await lead.choosePlan(
        languageName: 'English', request: 'r', planA: 'a', planB: 'b');
    expect(r.text, 'final plan');
  });
}

void diffGuardRegressionTests() {
  group('diff guard false positives', () {
    test('paths are compared after normalisation', () {
      expect(normalizePath('/app/src/A.kt'), 'app/src/A.kt');
      expect(normalizePath('./app/A.kt'), 'app/A.kt');
      expect(normalizePath('app\\src\\A.kt'), 'app/src/A.kt');
    });

    test('reads restored from a saved chat count as seen', () {
      final st = SessionState();
      st.seedFromHistory([
        ChatMessage(role: ChatRole.assistant, toolCalls: [
          ToolCall(id: '1', name: 'read_file', args: {'path': '/app/A.kt'}),
          ToolCall(id: '2', name: 'create_or_update_files', args: {
            'files': [
              {'path': 'app/B.kt', 'content': 'x'},
            ],
          }),
        ]),
      ]);
      expect(st.seenPaths, containsAll(['app/A.kt', 'app/B.kt']));
    });

    test('a read with a leading slash still scopes the later write', () async {
      final seen = <ApprovalRequest>[];
      final st = SessionState()..workingBranch = 'ai/task';
      final s = Scenario();
      final ex = ToolExecutor(
        github: GitHubService(dioWith(FakeAdapter((o) {
          final String p = o.path;
          if (o.method == 'GET' && p.contains('/contents/app/')) {
            return jsonBody({'content': _b64('old'), 'sha': 's', 'size': 3});
          }
          return s.handle(o);
        }))),
        repo: repo,
        state: st,
        notes: MemNotes(),
        pollInterval: Duration.zero,
      );
      await ex.execute(call(ToolNames.readFile, {'path': '/app/A.kt'}), yes);
      await ex.execute(
        call(ToolNames.createOrUpdateFiles, {
          'files': [
            {'path': 'app/A.kt', 'content': 'new'},
          ],
          'commit_message': 'm',
        }),
        (r) async {
          seen.add(r);
          return false;
        },
      );
      expect(seen.single.outOfScope, isEmpty);
    });
  });
}

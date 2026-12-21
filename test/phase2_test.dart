import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/cloud_agent_service.dart';
import 'package:repopilot/data/github/cloud_swarm.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/agent/agent_loop.dart';
import 'package:repopilot/domain/agent/leader.dart';
import 'package:repopilot/domain/agent/orchestrator.dart';
import 'package:repopilot/domain/agent/skeptic.dart';
import 'package:repopilot/domain/agent/task_tree.dart';
import 'package:repopilot/domain/arena.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/cloud/cloud_agent.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';
import 'package:repopilot/domain/verify/sandbox.dart';
import 'package:repopilot/domain/verify/test_report.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show MemNotes, call, repo, yes;

String attackJson(List<Map<String, String>> a) => jsonEncode({'attacks': a});

void main() {
  group('skeptic', () {
    test('parseAttacks keeps only safe test files', () {
      final out = parseAttacks(
        attackJson([
          {
            'title': 'empty',
            'test_path': 'test/skeptic_1_test.dart',
            'test_code': 'void main(){}',
          },
          {'title': 'escape', 'test_path': '../x_test.dart', 'test_code': 'x'},
          {'title': 'not a test', 'test_path': 'lib/a.dart', 'test_code': 'x'},
          {
            'title': 'shell',
            'test_path': 'test/a; rm -rf _test.dart',
            'test_code': 'x',
          },
          {
            'title': 'no code',
            'test_path': 'test/b_test.dart',
            'test_code': ' ',
          },
        ]),
      );
      expect(out.map((a) => a.title), ['empty']);
      expect(parseAttacks('no json here'), isEmpty);
    });

    test('only attacks with a failing test count as defects', () async {
      final model = Leader([
        FakeLlm([
          [
            TextChunk(
              attackJson([
                for (var i = 1; i <= 3; i++)
                  {
                    'title': 'attack $i',
                    'test_path': 'test/skeptic_${i}_test.dart',
                    'test_code': 'code $i',
                  },
              ]),
            ),
          ],
        ]),
      ]);
      final runner = _ByPathRunner({
        'test/skeptic_1_test.dart': '00:01 +0 -1: boom [E]\n00:01 +0 -1: Some tests failed.\nREPOPILOT_EXIT=1',
        'test/skeptic_2_test.dart':
            '00:01 +1: All tests passed!\nREPOPILOT_EXIT=0',
        'test/skeptic_3_test.dart':
            'Failed to load "x": Compilation failed\nREPOPILOT_EXIT=1',
      });
      final rep = await Skeptic(model, runner).challenge(
        languageName: 'English',
        request: 'fix',
        workerSummary: 's',
        diff: '+x',
        branch: 'ai/t',
        testFramework: 'flutter_test',
        testDir: 'test',
      );
      expect(rep.confirmed.map((c) => c.attack.title), ['attack 1']);
      expect(rep.refuted, 1);
      expect(rep.invalid, 1);
      expect(rep.clean, isFalse);
      final fb = rep.feedbackForWorker();
      expect(fb, contains('attack 1'));
      expect(fb, contains('code 1'));
      expect(fb, isNot(contains('attack 2')));
      expect(runner.modes, everyElement('attack'));
    });

    test('a clean report sends the worker nothing', () {
      expect(const SkepticReport([]).clean, isTrue);
    });

    test(
      'orchestrator sends the worker back once when a defect is reproduced',
      () async {
        final worker = FakeLlm([
          [const TextChunk('first try')],
          [const TextChunk('fixed')],
        ]);
        var asked = 0;
        final history = [ChatMessage.user('fix the bug')];
        final orch = TurnOrchestrator(
          worker: AgentLoop(
            providers: [worker],
            executor: ToolExecutor(
              github: GitHubService(dioWith(FakeAdapter((o) => jsonBody({})))),
              repo: repo,
              state: SessionState(),
              notes: MemNotes(),
            ),
            tools: workerTools,
            retryDelay: Duration.zero,
          ),
          languageName: 'English',
          repoName: 'me/app',
          tree: '',
          notes: '',
          commitsThisTurn: () => 1,
          fetchDiff: () async => '+x',
          skeptic: (req, sum, diff) async {
            asked++;
            return SkepticReport([
              AttackResult(
                const Attack(
                  title: 'empty list',
                  testPath: 'test/s_test.dart',
                  testCode: 'code',
                ),
                AttackOutcome.confirmed,
                const TestReport(
                  ran: true,
                  passed: 0,
                  failed: 1,
                  failedNames: ['boom'],
                ),
              ),
            ]);
          },
        );
        await orch.run(
          history: history,
          systemPrompt: (p) => p,
          approve: (_) async => true,
          onEvent: (_) {},
        );
        expect(worker.calls, 2);
        expect(asked, 1, reason: 'one skeptic round by default');
        expect(history.any((m) => m.text.startsWith('SKEPTIC')), isTrue);
      },
    );
  });

  group('task tree', () {
    TaskTree build() => TaskTree()
      ..set([
        {
          'title': 'Backend',
          'children': [
            {'title': 'Model', 'done_when': 'unit test passes'},
            {'title': 'API', 'done_when': 'endpoint returns 200'},
          ],
        },
        {'title': 'UI', 'done_when': 'screen builds'},
      ]);

    test('assigns ids, rolls parents up and points to the next leaf', () {
      final t = build();
      expect(t.find('1.2')?.title, 'API');
      expect(t.next?.id, '1.1');
      t.mark('1.1', NodeStatus.done);
      t.mark('1.2', NodeStatus.done);
      expect(t.find('1')?.status, NodeStatus.done);
      expect(t.next?.id, '2');
      t.mark('2', NodeStatus.done);
      expect(t.allDone, isTrue);
    });

    test('a leaf without a success condition is rejected', () {
      expect(
        () => TaskTree().set([
          {'title': 'vague'},
        ]),
        throwsFormatException,
      );
    });

    test('replan changes only the failed node and keeps finished work', () {
      final t = build();
      t.mark('1.1', NodeStatus.done);
      final hint = t.mark('1.2', NodeStatus.failed, note: 'route clash');
      expect(hint, contains('replan'));
      t.replan('1.2', [
        {'title': 'Rename route', 'done_when': 'no clash'},
        {'title': 'Add handler', 'done_when': 'endpoint returns 200'},
      ]);
      expect(t.find('1.1')?.status, NodeStatus.done);
      expect(t.find('1.2.2')?.title, 'Add handler');
      expect(t.find('2')?.status, NodeStatus.todo);
      expect(t.next?.id, '1.2.1');
      expect(t.render(), contains('NEXT: 1.2.1'));
    });

    test('repeated failure tells the model to stop repeating itself', () {
      final t = build();
      t.mark('2', NodeStatus.failed);
      t.mark('2', NodeStatus.failed);
      expect(
        t.mark('2', NodeStatus.failed),
        contains('different smaller steps'),
      );
    });

    test('a parent cannot be marked done with open children', () {
      expect(() => build().mark('1', NodeStatus.done), throwsFormatException);
    });

    test('plan_tree tool: set, mark, replan and errors', () async {
      final ex = ToolExecutor(
        github: GitHubService(dioWith(FakeAdapter((o) => jsonBody({})))),
        repo: repo,
        state: SessionState(),
        notes: MemNotes(),
      );
      final set = await ex.execute(
        call(ToolNames.planTree, {
          'action': 'set',
          'nodes': [
            {'title': 'A', 'done_when': 'a works'},
          ],
        }),
        yes,
      );
      expect(set.isError, isFalse);
      expect(ex.state.taskTree.next?.id, '1');
      final bad = await ex.execute(
        call(ToolNames.planTree, {
          'action': 'mark',
          'id': '9',
          'status': 'done',
        }),
        yes,
      );
      expect(bad.isError, isTrue);
      final fail = await ex.execute(
        call(ToolNames.planTree, {
          'action': 'mark',
          'id': '1',
          'status': 'failed',
          'note': 'x',
        }),
        yes,
      );
      expect(fail.content, contains('replan'));
    });
  });

  group('contest', () {
    test('built tests dominate the ranking', () {
      final ranked = ArenaScorer.rank([
        const ArenaCandidate(
          label: 'A',
          branch: 'a',
          built: false,
          filesChanged: 1,
        ),
        const ArenaCandidate(
          label: 'B',
          branch: 'b',
          built: true,
          filesChanged: 4,
        ),
        const ArenaCandidate(label: 'C', branch: 'c', filesChanged: 1),
      ]);
      expect(ranked.map((r) => r.candidate.label), ['B', 'C', 'A']);
      expect(ranked.first.summary, contains('Tests ✅'));
    });

    test('models are distinct and capped at three', () {
      expect(SolutionContest.pickModels(['m1', 'm1', 'm2', '', 'm3', 'm4']), [
        'm1',
        'm2',
        'm3',
      ]);
      final ms = SolutionContest.members('task', 'slug', ['m1', 'm2']);
      expect(ms.map((m) => m.branch), [
        'ai/contest-slug-a',
        'ai/contest-slug-b',
      ]);
    });

    test('runs only count when they pushed', () {
      const m = SwarmMember(label: 'A', branch: 'ai/a', model: 'm', task: 't');
      final ranked = SolutionContest.rank([
        const SwarmResult(
          m,
          CloudRunResult(conclusion: 'success', runUrl: 'u', pushed: false),
        ),
        const SwarmResult(m, null, error: 'boom'),
      ]);
      expect(ranked, isEmpty);
    });

    test('parallel runs are matched by branch in the run title', () async {
      final dispatched = <String>[];
      final a = FakeAdapter((o) {
        final p = o.path;
        if (o.method == 'POST' && p.endsWith('/dispatches')) {
          dispatched.add((o.data as Map)['inputs']['branch'] as String);
          return jsonBody({});
        }
        if (p.endsWith('/actions/runs')) {
          return jsonBody({
            'workflow_runs': [
              for (final b in ['ai/x-a', 'ai/x-b'])
                {
                  'id': b == 'ai/x-a' ? 11 : 12,
                  'name': 'RepoPilot cloud agent',
                  'display_title': 'RepoPilot cloud agent · $b',
                  'status': 'completed',
                  'conclusion': 'success',
                  'head_branch': 'main',
                  'event': 'workflow_dispatch',
                  'html_url': 'u$b',
                  'created_at': DateTime.now().toUtc().toIso8601String(),
                },
            ],
          });
        }
        if (p.contains('/actions/runs/11/jobs') ||
            p.contains('/actions/runs/12/jobs')) {
          return jsonBody({
            'jobs': [
              {
                'id': p.contains('/11/') ? 111 : 112,
                'name': 'agent',
                'conclusion': 'success',
                'steps': [],
              },
            ],
          });
        }
        if (p.contains('/actions/jobs/')) {
          final b = p.contains('/111/') ? 'a' : 'b';
          return ResponseBody.fromString(
            'REPOPILOT_RESULT={"built": ${b == 'a'}, "pushed": true, "summary": "s$b", "changed": ["f$b"]}',
            200,
          );
        }
        if (p.contains('/actions/runs/')) {
          final id = p.contains('/11') ? 11 : 12;
          return jsonBody({
            'id': id,
            'name': 'RepoPilot cloud agent',
            'display_title':
                'RepoPilot cloud agent · ai/x-${id == 11 ? 'a' : 'b'}',
            'status': 'completed',
            'conclusion': 'success',
            'head_branch': 'main',
            'event': 'workflow_dispatch',
            'html_url': 'u$id',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          });
        }
        return jsonBody({'message': 'unexpected ${o.method} $p'}, status: 500);
      });
      final swarm = CloudSwarm(CloudAgentService(GitHubService(dioWith(a))));
      final res = await swarm.run(
        repo,
        const [
          SwarmMember(label: 'A', branch: 'ai/x-a', model: 'm1', task: 't'),
          SwarmMember(label: 'B', branch: 'ai/x-b', model: 'm2', task: 't'),
        ],
        baseUrl: 'https://x',
        buildCmd: 'test',
        poll: Duration.zero,
      );
      expect(dispatched.toSet(), {'ai/x-a', 'ai/x-b'});
      expect(res.map((r) => r.run?.runUrl), ['u11', 'u12']);
      expect(res[0].run?.built, isTrue);
      expect(res[1].run?.built, isFalse);
      final ranked = SolutionContest.rank(res);
      expect(ranked.first.candidate.branch, 'ai/x-a');
    });

    test(
      'the cloud workflow names runs after their branch and queues per branch',
      () {
        expect(CloudAgent.workflowYaml, contains(CloudAgent.parallelMarker));
        expect(
          CloudAgent.workflowYaml,
          contains(r'inputs.branch || github.ref'),
        );
      },
    );
  });
}

class _ByPathRunner implements WorkflowRunner {
  _ByPathRunner(this.logs);
  final Map<String, String> logs;
  final List<String> modes = [];
  @override
  Future<WorkflowOutcome> run(
    String workflowFile,
    String ref,
    Map<String, dynamic> inputs, {
    required String nameContains,
    Duration timeout = const Duration(minutes: 12),
  }) async {
    modes.add('${inputs['mode']}');
    return WorkflowOutcome(
      conclusion: 'success',
      url: 'u',
      log: logs[inputs['selector']] ?? '',
    );
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/github/cloud_agent_service.dart';
import 'package:repopilot/data/github/cloud_swarm.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/domain/cloud/cloud_agent.dart';
import 'package:repopilot/domain/cloud/team_plan.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/self_improve/analysis.dart';

import 'support/fakes.dart';
import 'tool_executor_test.dart' show repo;

String planJson(List<Map<String, dynamic>> t) => jsonEncode({'tasks': t});

class FakeSwarm extends CloudSwarm {
  FakeSwarm(this.pushed) : super(CloudAgentService(GitHubService(dioWith(FakeAdapter((o) => jsonBody({}))))));
  final Set<String> pushed;
  List<SwarmMember> seen = [];
  List<bool> sawOpenPr = [];
  @override
  Future<List<SwarmResult>> run(
    RepoRef repo,
    List<SwarmMember> members, {
    required String baseUrl,
    required String buildCmd,
    String fallbackModels = '',
    void Function(SwarmMember m, String status)? onStatus,
    bool Function()? isCancelled,
    Duration poll = const Duration(seconds: 15),
    Duration timeout = const Duration(minutes: 58),
  }) async {
    seen = members;
    return [
      for (final m in members)
        SwarmResult(
          m,
          CloudRunResult(
            conclusion: 'success',
            runUrl: 'u',
            pushed: pushed.contains(m.label),
            built: true,
            changed: const ['f.dart'],
          ),
        ),
    ];
  }
}

void main() {
  group('team plan', () {
    test('parses a safe split and rejects unsafe paths', () {
      final p = parseTeamPlan(planJson([
        {'title': 'API', 'task': 'add endpoint', 'files': ['lib/data/']},
        {'title': 'UI', 'task': 'add screen', 'files': ['lib/presentation/', '../etc']},
        {'title': 'bad', 'task': 'x', 'files': ['/abs']},
      ]));
      expect(p?.tasks.map((t) => t.title), ['API', 'UI'], reason: '"bad" has no safe file and is dropped');
      expect(p?.tasks[1].files, ['lib/presentation/'], reason: '../etc is removed');
    });

    test('needs at least two tasks with files', () {
      expect(parseTeamPlan(planJson([])), isNull);
      expect(parseTeamPlan('no json'), isNull);
      final ok = parseTeamPlan(planJson([
        {'title': 'API', 'task': 'a', 'files': ['lib/data/']},
        {'title': 'UI', 'task': 'b', 'files': ['lib/ui/']},
      ]));
      expect(ok?.tasks, hasLength(2));
    });

    test('overlapping ownership is a conflict', () {
      const t = TeamPlan([
        TeamTask(title: 'A', task: 'a', files: ['lib/data/']),
        TeamTask(title: 'B', task: 'b', files: ['lib/data/github/x.dart']),
        TeamTask(title: 'C', task: 'c', files: ['lib/ui/']),
      ]);
      expect(t.conflicts(), hasLength(1));
      expect(t.conflicts().single, contains('"A" and "B"'));
    });

    test('instructions name the owned files and the teammates', () {
      const t = TeamPlan([
        TeamTask(title: 'A', task: 'do a', files: ['lib/a/']),
        TeamTask(title: 'B', task: 'do b', files: ['lib/b/']),
      ]);
      final i = t.instructionsFor(0, 'ship it');
      expect(i, contains('do a'));
      expect(i, contains('ONLY these paths: lib/a/'));
      expect(i, contains('B: lib/b/'));
      expect(i, isNot(contains('do b')));
    });
  });

  group('cloud team', () {
    test('merges the pushed branches and opens one PR; conflicts are left out', () async {
      final calls = <String>[];
      final a = FakeAdapter((o) {
        final p = o.path;
        calls.add('${o.method} $p');
        if (o.method == 'GET' && p.contains('/git/ref/heads/')) {
          return jsonBody({
            'object': {'sha': 'abc'},
          });
        }
        if (o.method == 'POST' && p.endsWith('/git/refs')) return jsonBody({});
        if (o.method == 'POST' && p.endsWith('/merges')) {
          final head = (o.data as Map)['head'] as String;
          return head.endsWith('-2') ? jsonBody({'message': 'Merge conflict'}, status: 409) : jsonBody({'sha': 'm'}, status: 201);
        }
        if (o.method == 'POST' && p.endsWith('/pulls')) {
          return jsonBody({
            'number': 9,
            'title': 't',
            'body': (o.data as Map)['body'],
            'state': 'open',
            'head': {'ref': (o.data as Map)['head'], 'sha': 's'},
            'base': {'ref': 'main'},
            'html_url': 'https://x/9',
          });
        }
        return jsonBody({'message': 'unexpected ${o.method} $p'}, status: 500);
      });
      final gh = GitHubService(dioWith(a));
      const plan = TeamPlan([
        TeamTask(title: 'A', task: 'a', files: ['lib/a/']),
        TeamTask(title: 'B', task: 'b', files: ['lib/b/']),
        TeamTask(title: 'C', task: 'c', files: ['lib/c/']),
      ]);
      final swarm = FakeSwarm({'A', 'B'});
      final out = await CloudTeam(swarm, gh).run(repo, plan, 'big task', 'slug', ['m1', 'm2'],
          baseUrl: 'https://x', buildCmd: 'test');
      expect(swarm.seen.map((m) => m.branch), ['ai/team-slug-1', 'ai/team-slug-2', 'ai/team-slug-3']);
      expect(swarm.seen.map((m) => m.model), ['m1', 'm2', 'm1']);
      expect(out.merged, ['A']);
      expect(out.conflicted, ['B']);
      expect(out.failed, ['C']);
      expect(out.pr?.number, 9);
      expect(out.integrationBranch, 'ai/team-slug');
      final body = jsonDecode(jsonEncode(out.pr?.body)) as String;
      expect(body, contains('merge conflict, left out'));
      expect(body, contains('nothing pushed'));
    });

    test('no PR when nothing was pushed', () async {
      final gh = GitHubService(dioWith(FakeAdapter((o) => jsonBody({'message': 'no'}, status: 500))));
      const plan = TeamPlan([
        TeamTask(title: 'A', task: 'a', files: ['lib/a/']),
        TeamTask(title: 'B', task: 'b', files: ['lib/b/']),
      ]);
      final out = await CloudTeam(FakeSwarm({}), gh).run(repo, plan, 't', 's', ['m'], baseUrl: 'u', buildCmd: '');
      expect(out.pr, isNull);
      expect(out.failed, ['A', 'B']);
    });

    test('mergeBranch tells conflict from success', () async {
      final ok = GitHubService(dioWith(FakeAdapter((o) => jsonBody({'sha': 'x'}, status: 201))));
      final bad = GitHubService(dioWith(FakeAdapter((o) => jsonBody({'message': 'conflict'}, status: 409))));
      expect(await ok.mergeBranch(repo, 'a', 'b'), isTrue);
      expect(await bad.mergeBranch(repo, 'a', 'b'), isFalse);
    });
  });

  group('fully cloud run', () {
    test('the agent opens the PR itself and the app reads it from the result', () {
      const log = 'REPOPILOT_RESULT={"built": true, "pushed": true, "pr_number": 12, "pr_url": "https://x/12"}';
      final r = CloudAgent.parseResult(log)!;
      expect(r['pr_number'], 12);
      expect(CloudAgent.workflowYaml, contains('pull-requests: write'));
      expect(CloudAgent.workflowYaml, contains(CloudAgent.selfPrMarker));
      expect(CloudAgent.workflowYaml, contains('OPEN_PR: \${{ inputs.open_pr }}'));
      final py = File('tool/cloud_agent/agent.py').readAsStringSync();
      expect(py, contains('def open_pull_request'));
      expect(py, contains('requested_reviewers'));
      expect(py, contains('assignees'));
    });

    test('the python agent still compiles', () async {
      final r = await Process.run('python3', ['-m', 'py_compile', 'tool/cloud_agent/agent.py']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    });
  });

  group('self improvement', () {
    PrSample pr(int n, {bool merged = false, String fail = '', String model = ''}) =>
        PrSample(number: n, headRef: 'ai/t$n', merged: merged, failureText: fail, model: model);

    test('classifies failures', () {
      expect(classifyFailure("The getter 'x' isn't defined for the class"), FailureCategory.undefinedName);
      expect(classifyFailure("A value of type 'int?' can't be assigned to 'int'"), FailureCategory.nullSafety);
      expect(classifyFailure('Version solving failed'), FailureCategory.importOrDependency);
      expect(classifyFailure('00:03 +1 -1: Some tests failed.'), FailureCategory.testFailure);
      expect(classifyFailure('hello'), FailureCategory.unknown);
    });

    test('a rule needs a repeated pattern; one-off noise is ignored', () {
      final r = analyze([
        pr(1, fail: "isn't defined"),
        pr(2, fail: 'Undefined name x'),
        pr(3, fail: "can't be assigned to"),
        pr(4, merged: true),
      ], generatedAt: '2026-12-21');
      expect(r.rules, hasLength(1));
      expect(r.rules.single, contains('Undefined names'));
      expect(r.categories['nullSafety'], 1);
      expect(r.mergeRate, 0.25);
    });

    test('per-model stats come from the PR body and sort by success', () {
      final r = analyze([
        PrSample(number: 1, headRef: 'ai/a', merged: true, body: 'x\n\nModel: glm-5\n'),
        PrSample(number: 2, headRef: 'ai/b', merged: false, body: 'Model: glm-5'),
        PrSample(number: 3, headRef: 'ai/c', merged: true, body: 'Model: deepseek-v4'),
        const PrSample(number: 4, headRef: 'feature/x', merged: true, body: 'Model: other'),
      ], generatedAt: 'd');
      expect(r.models.map((m) => m.model), ['deepseek-v4', 'glm-5']);
      expect(r.models.last.merged, 1);
      expect(r.report(), contains('glm-5: 1 / 1 (50%)'));
    });

    test('the shipped JSON round-trips and bad input yields no rules', () {
      final r = analyze([pr(1, fail: 'undefined name'), pr(2, fail: 'undefined name')], generatedAt: 'd');
      expect(rulesFromJson(r.toJsonString()), r.rules);
      expect(rulesFromJson('not json'), isEmpty);
      expect(rulesFromJson(File('assets/learned_rules.json').readAsStringSync()), isEmpty);
    });
  });
}

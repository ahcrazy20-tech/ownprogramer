import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/docs/package_docs_service.dart';
import 'package:repopilot/data/github/github_service.dart';
import 'package:repopilot/data/storage/repo_index_store.dart';
import 'package:repopilot/domain/agent/agent_loop.dart';
import 'package:repopilot/domain/agent/leader.dart';
import 'package:repopilot/domain/agent/orchestrator.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/cloud/cloud_agent.dart';
import 'package:repopilot/domain/entities.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';
import 'package:repopilot/domain/model_config.dart';
import 'package:repopilot/domain/routing/router.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';
import 'package:repopilot/domain/tools/tool_executor.dart';

import 'support/fakes.dart';

const _repo = RepoRef('me', 'app', 'main');

class _Notes implements NotesStore {
  @override
  Future<void> append(String r, String n) async {}
  @override
  Future<String> read(String r) async => '';
}

class _Snap implements RouterSnapshot {
  _Snap(this.records);
  final Map<TaskTier, (int, int)> records;
  @override
  (int, int) record(String id, TaskTier t) => records[t] ?? (0, 0);
  @override
  DateTime? cooldownUntil(String id) => null;
  @override
  int usedToday(String id) => 0;
}

class _CapturingLlm implements LlmProvider {
  _CapturingLlm(this.reply);
  final String reply;
  final List<String> systems = [];
  final List<String> users = [];
  @override
  String get id => 'cap';
  @override
  String get label => 'Cap';

  @override
  Stream<LlmChunk> stream({
    required String systemPrompt,
    required List<ChatMessage> messages,
    required List<ToolSpec> tools,
  }) async* {
    systems.add(systemPrompt);
    users.add(messages.map((m) => m.text).join('\n'));
    yield TextChunk(reply);
  }
}

void main() {
  group('PackageDocsService', () {
    test('formats pub, npm, pypi and github responses', () async {
      final adapter = FakeAdapter((o) {
        final p = o.uri.toString();
        if (p.contains('pub.dev/api/packages/dio')) {
          return jsonBody({
            'latest': {
              'version': '5.9.0',
              'pubspec': {
                'description': 'Powerful HTTP client',
                'environment': {'sdk': '^3.5.0'},
                'dependencies': {'http_parser': '^4.0.0'},
              },
            },
            'versions': [
              {'version': '5.8.0'},
              {'version': '5.9.0'},
            ],
          });
        }
        if (p.contains('registry.npmjs.org/zod')) {
          return jsonBody({
            'dist-tags': {'latest': '3.25.0'},
            'description': 'Schema validation',
            'readme': '# Zod docs',
          });
        }
        if (p.contains('pypi.org/pypi/httpx/json')) {
          return jsonBody({
            'info': {
              'version': '0.28.1',
              'summary': 'Next generation HTTP client',
              'requires_python': '>=3.8',
              'description': '# HTTPX',
            },
          });
        }
        if (p.contains('api.github.com/repos/me/lib/readme')) {
          return jsonBody({'content': base64Encode(utf8.encode('# My Lib'))});
        }
        return jsonBody({'message': 'not found'}, status: 404);
      });
      final svc = PackageDocsService(dio: dioWith(adapter));
      expect(await svc.lookup('pub', 'dio'), contains('dio @ 5.9.0'));
      expect(await svc.lookup('npm', 'zod'), contains('zod @ 3.25.0'));
      expect(await svc.lookup('pypi', 'httpx'), contains('httpx @ 0.28.1'));
      expect(await svc.lookup('github', 'me/lib'), contains('# My Lib'));
      expect(await svc.lookup('pub', 'missing'), contains('not found'));
    });
  });

  test('ToolExecutor executes lookup_package_docs and validates args', () async {
    final ex = ToolExecutor(
      github: GitHubService(dioWith(FakeAdapter((o) => jsonBody({})))),
      repo: _repo,
      state: SessionState(),
      notes: _Notes(),
      lookupDocs: (eco, name) async => 'docs:$eco:$name',
    );
    final ok = await ex.execute(
      ToolCall(
        id: '1',
        name: ToolNames.lookupPackageDocs,
        args: {'ecosystem': 'pub', 'name': 'riverpod'},
      ),
      (_) async => true,
    );
    expect(ok.isError, isFalse);
    expect(ok.content, 'docs:pub:riverpod');

    final bad = await ex.execute(
      ToolCall(
        id: '2',
        name: ToolNames.lookupPackageDocs,
        args: {'ecosystem': 'pub'},
      ),
      (_) async => true,
    );
    expect(bad.isError, isTrue);
  });

  test('Leader.plan and TurnOrchestrator include repoMap and projectContext', () async {
    final leadLlm = _CapturingLlm('SIZE: small\n1. edit a.dart');
    final leader = Leader([leadLlm]);
    final worker = FakeLlm([
      [const TextChunk('done')],
    ]);
    final orch = TurnOrchestrator(
      worker: AgentLoop(
        providers: [worker],
        executor: ToolExecutor(
          github: GitHubService(dioWith(FakeAdapter((o) => jsonBody({})))),
          repo: _repo,
          state: SessionState(),
          notes: _Notes(),
        ),
        tools: workerTools,
        retryDelay: Duration.zero,
      ),
      leader: leader,
      languageName: 'English',
      repoName: 'me/app',
      tree: 'lib/a.dart',
      notes: '',
      repoMap: 'lib/a.dart: Foo <- lib/b.dart',
      projectContext: '### pubspec.yaml\nname: app',
      commitsThisTurn: () => 0,
      fetchDiff: () async => '',
    );
    await orch.run(
      history: [ChatMessage.user('fix Foo')],
      systemPrompt: (p) => p,
      approve: (_) async => true,
      onEvent: (_) {},
    );
    expect(leadLlm.users.single, contains('lib/a.dart: Foo <- lib/b.dart'));
    expect(leadLlm.users.single, contains('name: app'));
  });

  test('RepoIndexStore persists by SHA and clears cleanly', () async {
    final dir = Directory.systemTemp.createTempSync('repopilot_idx_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = RepoIndexStore(() async => dir);
    await store.write('me/app', 'sha1', {'lib/a.dart': 'class A {}'});
    final hit = await store.read('me/app', 'sha1');
    expect(hit, {'lib/a.dart': 'class A {}'});
    expect(await store.read('me/app', 'sha2'), isNull);
    await store.clear('me/app');
    expect(await store.read('me/app', 'sha1'), isNull);
  });

  test('CloudAgent supports Python, Go, Rust and new agent tools', () {
    expect(CloudAgent.buildCommandFor(['pyproject.toml']), 'pytest');
    expect(CloudAgent.buildCommandFor(['go.mod']), 'go test ./...');
    expect(CloudAgent.buildCommandFor(['Cargo.toml']), 'cargo test');
    expect(CloudAgent.workflowYaml, contains('FALLBACK_MODELS'));
    expect(CloudAgent.workflowYaml, contains('fallback_models'));
    expect(CloudAgent.script, contains('t_lookup_docs'));
    expect(CloudAgent.script, contains('t_file_outline'));
    expect(CloudAgent.script, contains('t_git_diff'));
    expect(CloudAgent.script, contains('t_delete_file'));
    expect(CloudAgent.script, File('tool/cloud_agent/agent.py').readAsStringSync());
  });

  test('GitHubService.createRepository posts to /user/repos and parses RepoInfo', () async {
    final adapter = FakeAdapter((o) {
      expect(o.method, 'POST');
      expect(o.path, '/user/repos');
      final body = o.data as Map;
      expect(body['name'], 'new-app');
      expect(body['description'], 'desc');
      expect(body['private'], isTrue);
      expect(body['auto_init'], isTrue);
      return jsonBody({
        'name': 'new-app',
        'full_name': 'me/new-app',
        'owner': {'login': 'me'},
        'default_branch': 'main',
        'private': true,
        'description': 'desc',
      });
    });
    final repo = await GitHubService(dioWith(adapter)).createRepository(
      name: ' new-app ',
      description: ' desc ',
      isPrivate: true,
    );
    expect(repo.fullName, 'me/new-app');
    expect(repo.isPrivate, isTrue);
    expect(repo.defaultBranch, 'main');
  });

  test('ModelConfig.defaults.first is gemini-helium', () {
    expect(ModelConfig.defaults.first.id, 'gemini-helium');
  });

  test('TaskClassifier.shouldSuggestCloud and ModelRouter.statsLabel', () {
    expect(
      TaskClassifier.shouldSuggestCloud('refactor the entire app architecture'),
      isTrue,
    );
    expect(TaskClassifier.shouldSuggestCloud('fix typo in README'), isFalse);
    final snap = _Snap({
      TaskTier.standard: (6, 1),
      TaskTier.hard: (6, 1),
    });
    expect(ModelRouter.statsLabel('m', snap), '86% (12/14)');
    expect(ModelRouter.statsLabel('m', _Snap({})), '');
  });
}

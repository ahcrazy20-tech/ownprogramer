import 'dart:convert';

import 'package:pinenacl/x25519.dart';

import '../../core/errors.dart';
import '../../domain/cloud/cloud_agent.dart';
import '../../domain/cloud/scheduled_task.dart';
import '../../domain/entities.dart';
import 'github_service.dart';

/// Libsodium "sealed box" of [value] for a GitHub Actions public key
/// (base64 in, base64 out), as the secrets API requires.
String sealSecret(String publicKeyBase64, String value) {
  final pk = PublicKey(Uint8List.fromList(base64.decode(publicKeyBase64)));
  final sealed = SealedBox(pk).encrypt(Uint8List.fromList(utf8.encode(value)));
  return base64.encode(sealed);
}

class CloudRunResult {
  const CloudRunResult({
    required this.conclusion,
    required this.runUrl,
    this.built,
    this.pushed = false,
    this.summary = '',
    this.changed = const [],
    this.log = '',
    this.prNumber,
    this.prUrl = '',
    this.prError = '',
  });
  final String? conclusion;
  final String runUrl;
  final bool? built;
  final bool pushed;
  final String summary;
  final List<String> changed;
  final String log;

  /// PR the agent opened itself from inside the run (and assigned to you).
  final int? prNumber;
  final String prUrl;
  final String prError;
}

/// Installs the cloud agent, uploads the model key as an Actions secret
/// (never logged, never committed) and runs / monitors tasks.
class CloudAgentService {
  CloudAgentService(this.gh);
  final GitHubService gh;

  Future<bool> isInstalled(RepoRef repo) async =>
      await gh.readFileOrNull(repo, CloudAgent.workflowPath, maxChars: 100) !=
      null;

  /// The installed workflow can run several agents at once (run-name per branch).
  Future<bool> supportsParallel(RepoRef repo) async {
    final f = await gh.readFileOrNull(repo, CloudAgent.workflowPath, maxChars: 4000);
    return f != null &&
        f.text.contains(CloudAgent.parallelMarker) &&
        f.text.contains(CloudAgent.selfPrMarker);
  }

  /// Opens a PR adding the workflow + script. Returns it, or null when
  /// already installed (and up to date when [upgrade] is set).
  Future<PullRequestInfo?> install(RepoRef repo, {bool upgrade = false}) async {
    if (await isInstalled(repo) && !(upgrade && !await supportsParallel(repo))) {
      return null;
    }
    var branch = 'ai/install-repopilot-agent';
    var i = 2;
    while (await gh.branchExists(repo, branch)) {
      branch = 'ai/install-repopilot-agent-${i++}';
    }
    await gh.createBranch(repo, branch);
    await gh.commitFiles(repo, branch, [
      FileWrite(CloudAgent.workflowPath, CloudAgent.workflowYaml),
      FileWrite(CloudAgent.scriptPath, CloudAgent.script),
    ], 'Add RepoPilot cloud agent workflow');
    final pr = await gh.openPullRequest(
      repo,
      title: 'Add RepoPilot cloud agent',
      body: 'Lets RepoPilot run tasks inside GitHub Actions with a real checkout '
          '(build and tests run for real). Needs the `${CloudAgent.keySecret}` '
          'repository secret, which the app uploads encrypted.',
      head: branch,
    );
    return pr;
  }

  /// Opens a PR adding a scheduled-task workflow (it only runs once merged
  /// into the default branch).
  Future<PullRequestInfo> installSchedule(
    RepoRef repo,
    ScheduledTask t, {
    required String model,
    required String baseUrl,
    required String buildCmd,
  }) async {
    var branch = 'ai/schedule-${DateTime.now().millisecondsSinceEpoch % 100000}';
    while (await gh.branchExists(repo, branch)) {
      branch = '$branch-x';
    }
    await gh.createBranch(repo, branch);
    await gh.commitFiles(repo, branch, [
      FileWrite(
        t.path,
        t.workflowYaml(model: model, baseUrl: baseUrl, buildCmd: buildCmd),
      ),
    ], 'Add RepoPilot scheduled task');
    return gh.openPullRequest(
      repo,
      title: 'Schedule: ${t.task.length > 60 ? t.task.substring(0, 60) : t.task}',
      body: 'Runs the RepoPilot cloud agent ${t.describe(arabic: false)} and opens a PR with the result.\n\n'
          '**Task:** ${t.task}\n\nMerge to activate; delete the workflow file to stop it.',
      head: branch,
    );
  }

  /// Uploads the model key as the repo secret (sealed with the repo key).
  Future<void> uploadKey(RepoRef repo, String apiKey) async {
    final k = await gh.actionsPublicKey(repo);
    await gh.putActionsSecret(
      repo,
      CloudAgent.keySecret,
      sealSecret(k.key, apiKey),
      k.keyId,
    );
  }

  /// Dispatches the agent and waits for the run to finish.
  Future<CloudRunResult> run(
    RepoRef repo, {
    required String task,
    required String branch,
    required String model,
    required String baseUrl,
    required String buildCmd,
    String fallbackModels = '',
    void Function(String status)? onStatus,
    bool Function()? isCancelled,
    bool parallel = false,
    bool openPr = true,
    Duration poll = const Duration(seconds: 15),
    Duration timeout = const Duration(minutes: 58),
  }) async {
    final started = DateTime.now().toUtc().subtract(const Duration(seconds: 5));
    await gh.dispatchWorkflow(
      repo,
      'repopilot-agent.yml',
      repo.defaultBranch,
      {
        'task': task,
        'branch': branch,
        'model': model,
        'base_url': baseUrl,
        'build_cmd': buildCmd,
        if (fallbackModels.isNotEmpty) 'fallback_models': fallbackModels,
        if (!openPr) 'open_pr': 'false',
      },
    );
    onStatus?.call('queued');
    WorkflowRunInfo? run;
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (isCancelled?.call() ?? false) {
        throw GitHubException('Cancelled.');
      }
      await Future<void>.delayed(poll);
      if (run == null) {
        final runs = await gh.listRuns(
          repo,
          branch: repo.defaultBranch,
          event: 'workflow_dispatch',
          perPage: 10,
        );
        for (final r in runs) {
          final at = r.createdAt;
          if (r.name.contains('RepoPilot cloud agent') &&
              at != null &&
              at.isAfter(started) &&
              (!parallel || r.title.contains(branch))) {
            run = r;
            break;
          }
        }
        if (run == null) continue;
      }
      run = await gh.getRun(repo, run.id);
      onStatus?.call(run.status);
      if (run.isCompleted) break;
    }
    if (run == null || !run.isCompleted) {
      return CloudRunResult(conclusion: 'timed_out', runUrl: run?.url ?? '');
    }
    var log = '';
    try {
      final jobs = await gh.listJobs(repo, run.id);
      if (jobs.isNotEmpty) log = await gh.jobLogs(repo, jobs.first.id);
    } catch (_) {}
    final parsed = CloudAgent.parseResult(log);
    return CloudRunResult(
      conclusion: run.conclusion,
      runUrl: run.url,
      built: parsed?['built'] as bool?,
      pushed: parsed?['pushed'] == true,
      summary: (parsed?['summary'] as String?) ?? '',
      changed: [
        for (final c in (parsed?['changed'] as List?) ?? const []) '$c',
      ],
      log: log,
      prNumber: parsed?['pr_number'] as int?,
      prUrl: (parsed?['pr_url'] as String?) ?? '',
      prError: (parsed?['pr_error'] as String?) ?? '',
    );
  }
}

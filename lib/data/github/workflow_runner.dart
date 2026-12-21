import '../../domain/entities.dart';
import '../../domain/verify/sandbox.dart';
import 'github_service.dart';

/// [WorkflowRunner] over the GitHub Actions API: dispatch, find the new run,
/// wait for it, and return the log of its first job.
class ActionsWorkflowRunner implements WorkflowRunner {
  ActionsWorkflowRunner(
    this.gh,
    this.repo, {
    this.poll = const Duration(seconds: 8),
  });

  final GitHubService gh;
  final RepoRef repo;
  final Duration poll;

  @override
  Future<WorkflowOutcome> run(
    String workflowFile,
    String ref,
    Map<String, dynamic> inputs, {
    required String nameContains,
    Duration timeout = const Duration(minutes: 12),
  }) async {
    final started = DateTime.now().toUtc().subtract(const Duration(seconds: 10));
    await gh.dispatchWorkflow(repo, workflowFile, ref, inputs);
    WorkflowRunInfo? run;
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(poll);
      if (run == null) {
        final runs = await gh.listRuns(
          repo,
          branch: ref,
          event: 'workflow_dispatch',
          perPage: 10,
        );
        for (final r in runs) {
          final at = r.createdAt;
          if (r.name.contains(nameContains) && at != null && at.isAfter(started)) {
            run = r;
            break;
          }
        }
        if (run == null) continue;
      }
      run = await gh.getRun(repo, run.id);
      if (run.isCompleted) break;
    }
    if (run == null || !run.isCompleted) {
      return WorkflowOutcome(conclusion: 'timed_out', url: run?.url ?? '', log: '');
    }
    var log = '';
    try {
      final jobs = await gh.listJobs(repo, run.id);
      if (jobs.isNotEmpty) log = await gh.jobLogs(repo, jobs.first.id);
    } catch (_) {
      // The conclusion alone is still useful.
    }
    return WorkflowOutcome(conclusion: run.conclusion, url: run.url, log: log);
  }
}

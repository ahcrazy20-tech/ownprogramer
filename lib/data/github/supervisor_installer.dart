import '../../domain/entities.dart';
import '../../domain/supervisor/supervisor.dart';
import 'github_service.dart';

/// Adds the `@claude` workflow to a repo through a normal PR (never a direct
/// commit to the default branch).
class SupervisorInstaller {
  SupervisorInstaller(this.gh);
  final GitHubService gh;

  /// Returns the PR URL, or null when the workflow already exists.
  Future<String?> install(RepoRef repo) async {
    final existing = await gh.readFileOrNull(repo, Supervisor.workflowPath,
        maxChars: 20000);
    if (existing != null) return null;
    var branch = 'ai/install-claude-supervisor';
    var i = 2;
    while (await gh.branchExists(repo, branch)) {
      branch = 'ai/install-claude-supervisor-${i++}';
    }
    await gh.createBranch(repo, branch);
    await gh.commitFiles(
      repo,
      branch,
      [FileWrite(Supervisor.workflowPath, Supervisor.workflowYaml)],
      'Add Claude supervisor workflow',
    );
    final pr = await gh.openPullRequest(
      repo,
      title: 'Add Claude supervisor workflow',
      body: 'Lets `@claude` comments run Claude Code on this repo (RepoPilot supervisor). '
          'Needs the `CLAUDE_CODE_OAUTH_TOKEN` repository secret and the Claude GitHub App.',
      head: branch,
    );
    return pr.url;
  }
}

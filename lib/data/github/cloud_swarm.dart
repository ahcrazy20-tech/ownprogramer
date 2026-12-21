import 'dart:async';

import '../../domain/arena.dart';
import '../../domain/entities.dart';
import '../../domain/agent/leader.dart';
import '../../domain/cloud/team_plan.dart';
import 'cloud_agent_service.dart';
import 'github_service.dart';

/// One agent of a parallel cloud run: its own branch, model and task.
class SwarmMember {
  const SwarmMember({
    required this.label,
    required this.branch,
    required this.model,
    required this.task,
  });
  final String label;
  final String branch;
  final String model;
  final String task;
}

class SwarmResult {
  const SwarmResult(this.member, this.run, {this.error});
  final SwarmMember member;
  final CloudRunResult? run;
  final String? error;
  bool get pushed => run?.pushed == true;
}

/// Runs several cloud agents at once on separate branches (needs the cloud
/// workflow with per-branch run names, see [CloudAgentService.supportsParallel]).
class CloudSwarm {
  CloudSwarm(this.svc);
  final CloudAgentService svc;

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
  }) {
    Future<SwarmResult> one(SwarmMember m) async {
      try {
        final r = await svc.run(
          repo,
          task: m.task,
          branch: m.branch,
          model: m.model,
          baseUrl: baseUrl,
          buildCmd: buildCmd,
          fallbackModels: fallbackModels,
          parallel: true,
          openPr: false,
          poll: poll,
          timeout: timeout,
          isCancelled: isCancelled,
          onStatus: (s) => onStatus?.call(m, s),
        );
        return SwarmResult(m, r);
      } on Object catch (e) {
        return SwarmResult(m, null, error: '$e');
      }
    }

    return Future.wait(members.map(one));
  }
}

/// Best-of-N on the same hard task with different models: the candidate whose
/// own build and tests pass (and has the smallest diff) wins.
class SolutionContest {
  SolutionContest(this.swarm, this.gh);
  final CloudSwarm swarm;
  final GitHubService gh;

  static const labels = ['A', 'B', 'C'];

  /// Distinct models, at most three, in the order given.
  static List<String> pickModels(Iterable<String> candidates, {int max = 3}) {
    final seen = <String>{};
    return [
      for (final m in candidates)
        if (m.trim().isNotEmpty && seen.add(m)) m,
    ].take(max).toList();
  }

  static List<SwarmMember> members(String task, String slug, List<String> models) => [
        for (var i = 0; i < models.length; i++)
          SwarmMember(
            label: '${labels[i]} (${models[i]})',
            branch: 'ai/contest-$slug-${labels[i].toLowerCase()}',
            model: models[i],
            task: task,
          ),
      ];

  /// Ranks finished runs. A run that pushed nothing is not a candidate.
  static List<ArenaScored> rank(List<SwarmResult> results) => ArenaScorer.rank([
        for (final r in results)
          if (r.pushed)
            ArenaCandidate(
              label: r.member.label,
              branch: r.member.branch,
              built: r.run!.built,
              filesChanged: r.run!.changed.length,
              linesChanged: 0,
            ),
      ]);

  Future<ContestOutcome> run(
    RepoRef repo,
    String task,
    String slug,
    List<String> models, {
    required String baseUrl,
    required String buildCmd,
    void Function(SwarmMember m, String status)? onStatus,
    bool Function()? isCancelled,
    Duration poll = const Duration(seconds: 15),
  }) async {
    final ms = members(task, slug, models);
    final results = await swarm.run(
      repo,
      ms,
      baseUrl: baseUrl,
      buildCmd: buildCmd,
      onStatus: onStatus,
      isCancelled: isCancelled,
      poll: poll,
    );
    final ranked = rank(results);
    if (ranked.isEmpty) return ContestOutcome(results, ranked, null);
    final best = ranked.first.candidate;
    final win = results.firstWhere((r) => r.member.branch == best.branch);
    final run = win.run!;
    final others = ranked.skip(1).map((s) => '${s.candidate.label}: ${s.summary}').join('; ');
    final pr = await gh.openPullRequest(
      repo,
      title: task.length > 70 ? '${task.substring(0, 70)}…' : task,
      body: '${run.summary.isEmpty ? task : run.summary}\n\n'
          '**Contest:** best of ${results.length} solutions by different models; this one won '
          '(${ranked.first.summary}).${others.isEmpty ? '' : ' Others: $others.'}\n\n'
          'Files: ${run.changed.join(', ')}\n\nCloud run: ${run.runUrl}',
      head: best.branch,
    );
    return ContestOutcome(results, ranked, pr);
  }
}

class ContestOutcome {
  const ContestOutcome(this.results, this.ranked, this.pr);
  final List<SwarmResult> results;
  final List<ArenaScored> ranked;
  final PullRequestInfo? pr;
}

/// Branch-safe slug for contest/team branches.
String swarmSlug(String task, {int max = 20}) {
  final s = task
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final cut = s.length > max ? s.substring(0, max).replaceAll(RegExp(r'-+$'), '') : s;
  return '${cut.isEmpty ? 'task' : cut}-${DateTime.now().millisecondsSinceEpoch % 100000}';
}

class TeamOutcome {
  const TeamOutcome({
    required this.plan,
    required this.results,
    required this.merged,
    required this.conflicted,
    required this.failed,
    this.pr,
    this.integrationBranch,
  });
  final TeamPlan plan;
  final List<SwarmResult> results;
  final List<String> merged;
  final List<String> conflicted;
  final List<String> failed;
  final PullRequestInfo? pr;
  final String? integrationBranch;
}

/// A team of cloud agents: the lead splits the task by file ownership, each
/// teammate works on its own branch in parallel, and the lead merges the
/// branches into one integration branch and opens a single PR.
class CloudTeam {
  CloudTeam(this.swarm, this.gh);
  final CloudSwarm swarm;
  final GitHubService gh;

  /// Asks [lead] for the split; null when the task cannot be split safely.
  static Future<TeamPlan?> plan(Leader lead, String languageName, String tree, String task) async {
    final r = await lead.ask(teamLeadPrompt(languageName, tree), 'Task:\n$task');
    final p = parseTeamPlan(r.text);
    if (p == null || p.conflicts().isNotEmpty) return null;
    return p;
  }

  Future<TeamOutcome> run(
    RepoRef repo,
    TeamPlan plan,
    String task,
    String slug,
    List<String> models, {
    required String baseUrl,
    required String buildCmd,
    void Function(SwarmMember m, String status)? onStatus,
    bool Function()? isCancelled,
    Duration poll = const Duration(seconds: 15),
  }) async {
    final members = [
      for (var i = 0; i < plan.tasks.length; i++)
        SwarmMember(
          label: plan.tasks[i].title,
          branch: 'ai/team-$slug-${i + 1}',
          model: models[i % models.length],
          task: plan.instructionsFor(i, task),
        ),
    ];
    final results = await swarm.run(
      repo,
      members,
      baseUrl: baseUrl,
      buildCmd: buildCmd,
      onStatus: onStatus,
      isCancelled: isCancelled,
      poll: poll,
    );
    final pushed = results.where((r) => r.pushed).toList();
    final failed = [for (final r in results) if (!r.pushed) r.member.label];
    if (pushed.isEmpty) {
      return TeamOutcome(plan: plan, results: results, merged: const [], conflicted: const [], failed: failed);
    }
    final integration = 'ai/team-$slug';
    await gh.createBranch(repo, integration);
    final merged = <String>[];
    final conflicted = <String>[];
    for (final r in pushed) {
      final ok = await gh.mergeBranch(repo, integration, r.member.branch);
      (ok ? merged : conflicted).add(r.member.label);
    }
    if (merged.isEmpty) {
      return TeamOutcome(
        plan: plan,
        results: results,
        merged: merged,
        conflicted: conflicted,
        failed: failed,
        integrationBranch: integration,
      );
    }
    final rows = [
      for (final r in results)
        '- **${r.member.label}** (${r.member.model}): '
            '${!r.pushed ? 'nothing pushed' : conflicted.contains(r.member.label) ? 'merge conflict, left out' : r.run!.built == true ? 'build + tests passed' : r.run!.built == false ? 'build FAILED' : 'not verified'}',
    ].join('\n');
    final pr = await gh.openPullRequest(
      repo,
      title: task.length > 70 ? '${task.substring(0, 70)}…' : task,
      body: 'A team of ${results.length} cloud agents worked on separate branches and the lead merged them.\n\n$rows\n\n'
          'CI on this branch checks the combined result.',
      head: integration,
    );
    return TeamOutcome(
      plan: plan,
      results: results,
      merged: merged,
      conflicted: conflicted,
      failed: failed,
      pr: pr,
      integrationBranch: integration,
    );
  }
}

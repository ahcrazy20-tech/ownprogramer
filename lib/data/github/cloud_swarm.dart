import 'dart:async';

import '../../domain/arena.dart';
import '../../domain/entities.dart';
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

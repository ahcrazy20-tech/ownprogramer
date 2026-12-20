import '../../core/errors.dart';
import '../../data/github/github_service.dart';
import '../../data/storage/local_stores.dart';
import '../../domain/entities.dart';
import '../../domain/repomap/project_context.dart';
import '../../domain/repomap/repo_map.dart';
import '../../domain/tools/edit_guards.dart';
import '../../domain/tools/tool_executor.dart';

/// Repo-level lookups the chat controller needs. They take their
/// dependencies as arguments so they can be tested without Riverpod.

/// Code map, cached per default-branch commit. Built from up to 60 files.
Future<String> loadRepoMap(
  GitHubService gh,
  RepoRef repo,
  RepoMapStore store,
) async {
  try {
    final sha = await gh.branchSha(repo, repo.defaultBranch);
    final cached = store.read(repo.fullName, sha);
    if (cached != null) return cached;
    final tree = await gh.getTree(repo);
    final files = tree.where(RepoMap.isSource).take(60).toList();
    final texts = <String, String>{};
    for (var i = 0; i < files.length; i += 8) {
      final batch = files.skip(i).take(8);
      final got = await Future.wait(
        batch.map((f) async {
          try {
            return MapEntry(
              f.path,
              (await gh.readFile(repo, f.path, maxChars: 40000)).text,
            );
          } on AppException {
            return null;
          }
        }),
      );
      for (final e in got) {
        if (e != null) texts[e.key] = e.value;
      }
    }
    final map = RepoMap.render(texts);
    await store.write(repo.fullName, sha, map);
    return map;
  } on AppException {
    return '';
  }
}

/// README / project instructions / build manifests, rendered for the system
/// prompt. Empty when nothing can be read (never blocks a task).
Future<String> loadProjectContext(GitHubService gh, RepoRef repo) async {
  try {
    final tree = await gh.getTree(repo);
    final paths = ProjectContext.pick([
      for (final e in tree)
        if (!e.isDir) e.path,
    ]);
    final texts = <String, String>{};
    for (final p in paths) {
      try {
        texts[p] = (await gh.readFile(repo, p, maxChars: 6000)).text;
      } on AppException {
        // skip unreadable file
      }
    }
    return ProjectContext.render(texts);
  } on AppException {
    return '';
  }
}

/// Reads the files the plan names and hands them to the worker up front,
/// saving the read_file round trips (each is a request on a free quota).
Future<String> preloadPlanFiles(
  GitHubService gh,
  RepoRef repo,
  SessionState session,
  String plan,
  String tree,
) async {
  final paths = planFiles(plan, tree);
  if (paths.isEmpty) return '';
  final b = StringBuffer(
    '\n\nFILES PRE-READ BY THE APP (do not read_file them again; copy old_text '
    'verbatim from here):\n',
  );
  var any = false;
  for (final p in paths) {
    try {
      final ref = session.workingBranch;
      final f = await gh.readFileOrNull(repo, p, ref: ref, maxChars: 6000);
      if (f == null) continue;
      session.markSeen(p);
      any = true;
      b.writeln(
        '### $p${f.truncated ? ' (TRUNCATED: use read_file with start_line for the rest)' : ''}',
      );
      b.writeln('```');
      b.writeln(f.text);
      b.writeln('```');
    } catch (_) {
      // Pre-reading is best effort.
    }
  }
  session.log('preloaded ${paths.length} plan file(s)');
  return any ? b.toString() : '';
}

/// Searches the default branch for users of declarations removed by the
/// branch (the worker may have deleted something other files still call).
Future<List<String>> findRemovedUsages(
  GitHubService gh,
  RepoRef repo,
  Map<String, List<String>> removed,
) async {
  final out = <String>[];
  var n = 0;
  for (final e in removed.entries) {
    for (final name in e.value) {
      if (n++ >= 8) return out;
      final hits = await gh.searchCode(repo, name);
      final users = {
        for (final h in hits)
          if (h['path'] != e.key &&
              (h['snippet'] == null ||
                  h['snippet']!.isEmpty ||
                  mentionsWord(h['snippet']!, name)))
            h['path']!,
      };
      if (users.isNotEmpty) {
        out.add(
          '"$name" was removed from ${e.key} but is still used in: '
          '${users.take(5).join(', ')}. Restore it or update the users.',
        );
      }
    }
  }
  return out;
}

Future<String?> ciMergeBlock(
  GitHubService gh,
  RepoRef repo,
  SessionState session,
  int n,
) async {
  try {
    final pr = await gh.getPullRequest(repo, n);
    final runs = await gh.listRuns(repo, branch: pr.headRef, perPage: 5);
    final done = runs.where((r) => r.isCompleted).toList();
    if (done.isEmpty) return null;
    final latest = done.first;
    if (!latest.isFailure) return null;
    final jobs = await gh.listJobs(repo, latest.id);
    if (jobsNeverBuilt(jobs)) {
      return 'Merge blocked: CI failed before the code was built or tested '
          '("${latest.name}" stopped early), so nobody has verified this change. '
          'Fix the CI setup first, or ask the worker to fix it.';
    }
    if (session.baselineBroken == null) {
      return 'Merge blocked: CI is failing on this PR. Ask the worker to fix '
          'the build first (the app does not merge red builds).';
    }
  } catch (_) {}
  return null;
}

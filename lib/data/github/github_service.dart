import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/errors.dart';
import '../../core/log_errors.dart';
import '../../domain/apk_preview.dart';
import '../../domain/screenshots.dart';
import '../../domain/entities.dart';
import '../../domain/issue_task.dart';
import '../../domain/platform_scope.dart';

/// Pending change for [GitHubService.commitFiles]. `content == null` deletes.
/// Set [encoding] to `'base64'` when uploading binary files.
class FileWrite {
  const FileWrite(this.path, this.content, {this.encoding = 'utf-8'});
  final String path;
  final String? content;
  final String encoding;
}

/// Thin REST client over the GitHub API with rate-limit handling.
class GitHubService {
  GitHubService(
    this._dio, {
    this.maxRateLimitWait = const Duration(seconds: 10),
  });

  /// Builds a service with the standard headers and a token.
  factory GitHubService.withToken(String token, {Dio? dio}) {
    final d = dio ?? Dio();
    d.options
      ..baseUrl = 'https://api.github.com'
      ..connectTimeout = const Duration(seconds: 20)
      ..receiveTimeout = const Duration(seconds: 60)
      ..headers = {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      };
    return GitHubService(d);
  }

  final Dio _dio;
  final Duration maxRateLimitWait;

  /// Last seen `x-ratelimit-remaining` value (null until first response).
  int? rateLimitRemaining;

  // ---------------------------------------------------------------- core

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
    Map<String, String>? headers,
    bool retried = false,
  }) async {
    try {
      final res = await _dio.request<dynamic>(
        path,
        queryParameters: query,
        data: body,
        options: Options(method: method, headers: headers),
      );
      _trackRate(res.headers);
      return res.data;
    } on DioException catch (e) {
      final res = e.response;
      if (res == null) {
        throw GitHubException('Network error: ${e.message ?? e.type.name}');
      }
      _trackRate(res.headers);
      final msg = _messageOf(res.data) ?? 'HTTP ${res.statusCode}';
      final code = res.statusCode ?? 0;
      final remaining = res.headers.value('x-ratelimit-remaining');
      final retryAfterRaw = res.headers.value('retry-after');
      final isRate =
          code == 429 ||
          (code == 403 &&
              (remaining == '0' ||
                  retryAfterRaw != null ||
                  msg.toLowerCase().contains('rate limit')));
      if (isRate) {
        final reset = int.tryParse(
          res.headers.value('x-ratelimit-reset') ?? '',
        );
        final resetAt = reset == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(reset * 1000, isUtc: true);
        final retryAfter = retryAfterRaw != null
            ? Duration(seconds: int.tryParse(retryAfterRaw) ?? 1)
            : resetAt?.difference(DateTime.now().toUtc());
        if (!retried && retryAfter != null && retryAfter <= maxRateLimitWait) {
          await Future<void>.delayed(
            retryAfter.isNegative ? Duration.zero : retryAfter,
          );
          return _request(
            method,
            path,
            query: query,
            body: body,
            headers: headers,
            retried: true,
          );
        }
        throw RateLimitException(
          'GitHub rate limit reached. $msg',
          resetAt: resetAt,
          retryAfter: retryAfter,
        );
      }
      if (code == 401) {
        throw GitHubAuthException('Invalid or expired GitHub token.');
      }
      if (code == 404) throw GitHubNotFoundException('Not found: $path');
      throw GitHubException(msg, statusCode: code);
    }
  }

  void _trackRate(Headers h) {
    final r = int.tryParse(h.value('x-ratelimit-remaining') ?? '');
    if (r != null) rateLimitRemaining = r;
  }

  String? _messageOf(dynamic data) {
    if (data is Map && data['message'] is String) {
      final errors = data['errors'];
      return errors == null
          ? data['message'] as String
          : '${data['message']} ${jsonEncode(errors)}';
    }
    if (data is String && data.isNotEmpty) return data;
    return null;
  }

  String _r(RepoRef r) => '/repos/${r.owner}/${r.name}';

  // --------------------------------------------------------------- user/repos

  Future<String> currentUserLogin() async {
    final j = await _request('GET', '/user') as Map;
    return j['login'] as String;
  }

  Future<List<RepoInfo>> listRepos({int maxPages = 3}) async {
    final out = <RepoInfo>[];
    for (var page = 1; page <= maxPages; page++) {
      final j = await _request(
        'GET',
        '/user/repos',
        query: {
          'per_page': 100,
          'page': page,
          'sort': 'updated',
          'affiliation': 'owner,collaborator,organization_member',
        },
      ) as List;
      out.addAll(
        j.map((e) => RepoInfo.fromJson(Map<String, dynamic>.from(e as Map))),
      );
      if (j.length < 100) break;
    }
    return out;
  }

  Future<RepoInfo> getRepo(String owner, String name) async {
    final j = await _request('GET', '/repos/$owner/$name') as Map;
    return RepoInfo.fromJson(Map<String, dynamic>.from(j));
  }

  Future<RepoInfo> createRepository({
    required String name,
    String description = '',
    bool isPrivate = true,
    bool autoInit = true,
  }) async {
    final j = await _request(
      'POST',
      '/user/repos',
      body: {
        'name': name.trim(),
        'description': description.trim(),
        'private': isPrivate,
        'auto_init': autoInit,
      },
    ) as Map;
    return RepoInfo.fromJson(Map<String, dynamic>.from(j));
  }

  // -------------------------------------------------------------------- files

  Future<List<TreeEntry>> listDirectory(
    RepoRef repo,
    String path, {
    String? ref,
  }) async {
    final clean = _encPath(path);
    final j = await _request(
      'GET',
      '${_r(repo)}/contents/$clean',
      query: {'ref': ref ?? repo.defaultBranch},
    );
    if (j is! List) {
      throw GitHubException('"$path" is a file, not a directory.');
    }
    final entries = j
        .map((e) => e as Map)
        .map(
          (e) => TreeEntry(
            e['path'] as String,
            e['type'] == 'dir',
            size: e['size'] as int?,
            sha: e['sha'] as String?,
          ),
        )
        .toList();
    entries.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  /// Whole recursive tree (paths only); may be truncated by GitHub for huge repos.
  Future<List<TreeEntry>> getTree(RepoRef repo, {String? ref}) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/git/trees/${Uri.encodeComponent(ref ?? repo.defaultBranch)}',
      query: {'recursive': 1},
    ) as Map;
    return ((j['tree'] as List?) ?? [])
        .map((e) => e as Map)
        .map(
          (e) => TreeEntry(
            e['path'] as String,
            e['type'] == 'tree',
            size: e['size'] as int?,
            sha: e['sha'] as String?,
          ),
        )
        .toList();
  }

  Future<FileContent> readFile(
    RepoRef repo,
    String path, {
    String? ref,
    int maxChars = 20000,
  }) async {
    final clean = _encPath(path);
    final j = await _request(
      'GET',
      '${_r(repo)}/contents/$clean',
      query: {'ref': ref ?? repo.defaultBranch},
    );
    if (j is List) throw GitHubException('"$path" is a directory.');
    final m = j as Map;
    var b64 = (m['content'] as String?) ?? '';
    final sha = m['sha'] as String;
    if (b64.isEmpty && (m['size'] as int? ?? 0) > 0) {
      final blob = await _request('GET', '${_r(repo)}/git/blobs/$sha') as Map;
      b64 = blob['content'] as String;
    }
    String text;
    try {
      text = utf8.decode(base64.decode(b64.replaceAll('\n', '')));
    } on FormatException {
      throw GitHubException('"$path" looks like a binary file.');
    }
    final truncated = text.length > maxChars;
    return FileContent(
      path,
      truncated ? text.substring(0, maxChars) : text,
      sha,
      truncated: truncated,
    );
  }

  Future<FileContent?> readFileOrNull(
    RepoRef repo,
    String path, {
    String? ref,
    int maxChars = 1000000,
  }) async {
    try {
      return await readFile(repo, path, ref: ref, maxChars: maxChars);
    } on GitHubNotFoundException {
      return null;
    }
  }

  Future<List<Map<String, String>>> searchCode(
    RepoRef repo,
    String query,
  ) async {
    final j = await _request(
      'GET',
      '/search/code',
      query: {'q': '$query repo:${repo.fullName}', 'per_page': 20},
      headers: {'Accept': 'application/vnd.github.text-match+json'},
    ) as Map;
    return ((j['items'] as List?) ?? []).map((e) {
      final m = e as Map;
      final frag = ((m['text_matches'] as List?) ?? [])
          .map((t) => (t as Map)['fragment'] as String? ?? '')
          .join('\n---\n');
      return {'path': m['path'] as String, 'snippet': frag};
    }).toList();
  }

  // ----------------------------------------------------------- branches/commits

  Future<String> branchSha(RepoRef repo, String branch) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/git/ref/heads/${_encodeRef(branch)}',
    ) as Map;
    return (j['object'] as Map)['sha'] as String;
  }

  Future<bool> branchExists(RepoRef repo, String branch) async {
    try {
      await branchSha(repo, branch);
      return true;
    } on GitHubNotFoundException {
      return false;
    }
  }

  Future<void> createBranch(
    RepoRef repo,
    String name, {
    String? fromBranch,
  }) async {
    final sha = await branchSha(repo, fromBranch ?? repo.defaultBranch);
    await _request(
      'POST',
      '${_r(repo)}/git/refs',
      body: {'ref': 'refs/heads/$name', 'sha': sha},
    );
  }

  Future<void> deleteBranch(RepoRef repo, String name) async {
    if (name == repo.defaultBranch) throw ProtectedBranchException(name);
    await _request('DELETE', '${_r(repo)}/git/refs/heads/${_encodeRef(name)}');
  }

  /// Single commit through the Git Data API: blobs -> tree -> commit -> ref.
  /// Never touches the default branch.
  Future<String> commitFiles(
    RepoRef repo,
    String branch,
    List<FileWrite> writes,
    String message,
  ) async {
    if (branch == repo.defaultBranch) throw ProtectedBranchException(branch);
    if (writes.isEmpty) throw GitHubException('Nothing to commit.');

    final headSha = await branchSha(repo, branch);
    final headCommit =
        await _request('GET', '${_r(repo)}/git/commits/$headSha') as Map;
    final baseTree = (headCommit['tree'] as Map)['sha'] as String;

    final entries = <Map<String, dynamic>>[];
    for (final w in writes) {
      final path = _cleanPath(w.path);
      if (w.content == null) {
        entries.add({
          'path': path,
          'mode': '100644',
          'type': 'blob',
          'sha': null,
        });
      } else {
        final blob = await _request(
          'POST',
          '${_r(repo)}/git/blobs',
          body: {'content': w.content, 'encoding': w.encoding},
        ) as Map;
        entries.add({
          'path': path,
          'mode': '100644',
          'type': 'blob',
          'sha': blob['sha'],
        });
      }
    }
    final tree = await _request(
      'POST',
      '${_r(repo)}/git/trees',
      body: {'base_tree': baseTree, 'tree': entries},
    ) as Map;
    final commit = await _request(
      'POST',
      '${_r(repo)}/git/commits',
      body: {
        'message': message,
        'tree': tree['sha'],
        'parents': [headSha],
      },
    ) as Map;
    await _request(
      'PATCH',
      '${_r(repo)}/git/refs/heads/${_encodeRef(branch)}',
      body: {'sha': commit['sha']},
    );
    return commit['sha'] as String;
  }

  /// The newest commit of [branch]: message, files it touched, and whether it
  /// is just the commit the branch was cut from (nothing of its own).
  Future<HeadCommitInfo> headCommitInfo(RepoRef repo, String branch) async {
    final sha = await branchSha(repo, branch);
    final c = await _request('GET', '${_r(repo)}/commits/$sha') as Map;
    final files = [
      for (final f in (c['files'] as List? ?? const []))
        (f as Map)['filename'] as String,
    ];
    var base = true;
    try {
      final cmp = await _request(
        'GET',
        '${_r(repo)}/compare/${_encodeRef(repo.defaultBranch)}...${_encodeRef(branch)}',
      ) as Map;
      base = ((cmp['ahead_by'] as int?) ?? 0) == 0;
    } on GitHubException {
      base = false;
    }
    return HeadCommitInfo(
      sha: sha,
      message: ((c['commit'] as Map)['message'] as String).split('\n').first,
      files: files,
      isBaseCommit: base,
    );
  }

  /// Adds a commit on [branch] whose tree equals its parent's (an undo that
  /// keeps history). Never touches the default branch.
  Future<String> revertHeadCommit(
    RepoRef repo,
    String branch,
    String message,
  ) async {
    if (branch == repo.defaultBranch) throw ProtectedBranchException(branch);
    final headSha = await branchSha(repo, branch);
    final head = await _request('GET', '${_r(repo)}/git/commits/$headSha') as Map;
    final parents = head['parents'] as List? ?? const [];
    if (parents.isEmpty) throw GitHubException('Nothing to revert.');
    final parent = await _request(
      'GET',
      '${_r(repo)}/git/commits/${(parents.first as Map)['sha']}',
    ) as Map;
    final commit = await _request(
      'POST',
      '${_r(repo)}/git/commits',
      body: {
        'message': message,
        'tree': (parent['tree'] as Map)['sha'],
        'parents': [headSha],
      },
    ) as Map;
    await _request(
      'PATCH',
      '${_r(repo)}/git/refs/heads/${_encodeRef(branch)}',
      body: {'sha': commit['sha']},
    );
    return commit['sha'] as String;
  }

  /// Changed files (with patches) of [branch] against the default branch,
  /// as one text block capped for model input.
  Future<String> diffAgainstDefault(
    RepoRef repo,
    String branch, {
    int perFile = 5000,
    int total = 24000,
  }) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/compare/${_encodeRef(repo.defaultBranch)}...${_encodeRef(branch)}',
    ) as Map;
    final buf = StringBuffer();
    final all = ((j['files'] as List?) ?? []);
    if (all.isNotEmpty) {
      buf.writeln('FILES CHANGED (${all.length}):');
      for (final f in all.take(80)) {
        final m = f as Map;
        buf.writeln(
          'FILE: ${m['filename']} (${m['status']} +${m['additions']} -${m['deletions']})',
        );
      }
      buf.writeln();
    }
    for (final f in all) {
      final m = f as Map;
      var patch = (m['patch'] as String?) ?? '(no textual patch)';
      if (patch.length > perFile) {
        patch = '${patch.substring(0, perFile)}\n[patch truncated]';
      }
      buf.writeln(
        '### ${m['filename']} (${m['status']} +${m['additions']} -${m['deletions']})',
      );
      buf.writeln(patch);
      buf.writeln();
      if (buf.length > total) {
        buf.writeln('[diff truncated]');
        break;
      }
    }
    return buf.isEmpty ? '(empty diff)' : buf.toString();
  }

  /// Number of commits [branch] is ahead of the default branch.
  Future<int> aheadBy(RepoRef repo, String branch) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/compare/${_encodeRef(repo.defaultBranch)}...${_encodeRef(branch)}',
    ) as Map;
    return (j['ahead_by'] as int?) ?? 0;
  }

  // ------------------------------------------------------------ pull requests

  Future<List<PullRequestInfo>> listPullRequests(
    RepoRef repo, {
    String state = 'all',
  }) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/pulls',
      query: {
        'state': state,
        'per_page': 30,
        'sort': 'updated',
        'direction': 'desc',
      },
    ) as List;
    return j
        .map(
          (e) => PullRequestInfo.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList();
  }

  Future<PullRequestInfo> getPullRequest(RepoRef repo, int number) async {
    final j = await _request('GET', '${_r(repo)}/pulls/$number') as Map;
    return PullRequestInfo.fromJson(Map<String, dynamic>.from(j));
  }

  Future<PullRequestInfo> openPullRequest(
    RepoRef repo, {
    required String title,
    required String body,
    required String head,
  }) async {
    final j = await _request(
      'POST',
      '${_r(repo)}/pulls',
      body: {
        'title': title,
        'body': body,
        'head': head,
        'base': repo.defaultBranch,
      },
    ) as Map;
    return PullRequestInfo.fromJson(Map<String, dynamic>.from(j));
  }

  /// Recent commits (newest first) touching [path] (or the whole branch):
  /// "shortsha date author: subject" lines.
  Future<List<String>> listCommits(
    RepoRef repo, {
    String? path,
    String? ref,
    int perPage = 15,
  }) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/commits',
      query: {
        'per_page': perPage,
        if (path != null && path.isNotEmpty) 'path': path,
        'sha': ?ref,
      },
    ) as List;
    return [
      for (final c in j)
        if (c is Map)
          () {
            final commit = (c['commit'] as Map?) ?? const {};
            final author = (commit['author'] as Map?) ?? const {};
            final msg = ((commit['message'] as String?) ?? '').split('\n').first;
            final date = ((author['date'] as String?) ?? '').split('T').first;
            final sha = ((c['sha'] as String?) ?? '').padRight(7).substring(0, 7);
            return '$sha $date ${author['name'] ?? ''}: $msg';
          }(),
    ];
  }

  Future<List<FileDiff>> pullRequestFiles(RepoRef repo, int number) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/pulls/$number/files',
      query: {'per_page': 100},
    ) as List;
    return j.map((e) {
      final m = e as Map;
      return FileDiff(
        path: m['filename'] as String,
        status: m['status'] as String,
        additions: (m['additions'] as int?) ?? 0,
        deletions: (m['deletions'] as int?) ?? 0,
        patch: m['patch'] as String?,
      );
    }).toList();
  }

  Future<void> mergePullRequest(
    RepoRef repo,
    int number, {
    String method = 'squash',
  }) async {
    await _request(
      'PUT',
      '${_r(repo)}/pulls/$number/merge',
      body: {'merge_method': method},
    );
  }

  /// Merges branch [head] into branch [base] (GitHub merge API). Returns false
  /// on a merge conflict, true when merged or already up to date.
  Future<bool> mergeBranch(RepoRef repo, String base, String head) async {
    try {
      await _request(
        'POST',
        '${_r(repo)}/merges',
        body: {'base': base, 'head': head, 'commit_message': 'Merge $head into $base'},
      );
      return true;
    } on GitHubException catch (e) {
      if (e.statusCode == 409) return false;
      rethrow;
    }
  }

  Future<void> closePullRequest(RepoRef repo, int number) async {
    await _request(
      'PATCH',
      '${_r(repo)}/pulls/$number',
      body: {'state': 'closed'},
    );
  }

  /// Comments of an issue or PR, oldest first: (author login, body).
  Future<List<(String, String)>> listIssueComments(RepoRef repo, int number) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/issues/$number/comments',
      query: {'per_page': 50},
    ) as List;
    return [
      for (final c in j)
        (
          ((c as Map)['user'] as Map?)?['login'] as String? ?? '',
          c['body'] as String? ?? '',
        ),
    ];
  }

  /// Open issues (pull requests are filtered out).
  Future<List<IssueInfo>> listIssues(RepoRef repo, {int perPage = 30}) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/issues',
      query: {'state': 'open', 'per_page': perPage},
    ) as List;
    return [
      for (final e in j)
        if (e is Map) ?IssueInfo.fromJson(e),
    ];
  }

  /// Line comments and review summaries of a PR (empty reviews are skipped).
  Future<List<ReviewNote>> listReviewNotes(RepoRef repo, int number) async {
    final line = await _request(
      'GET',
      '${_r(repo)}/pulls/$number/comments',
      query: {'per_page': 50},
    ) as List;
    final reviews = await _request(
      'GET',
      '${_r(repo)}/pulls/$number/reviews',
      query: {'per_page': 30},
    ) as List;
    String login(Map m) => (m['user'] as Map?)?['login'] as String? ?? '';
    return [
      for (final c in line)
        if (c is Map && (c['body'] as String? ?? '').trim().isNotEmpty)
          ReviewNote(
            author: login(c),
            text: c['body'] as String,
            path: c['path'] as String?,
            line: (c['line'] ?? c['original_line']) as int?,
          ),
      for (final r in reviews)
        if (r is Map &&
            (r['body'] as String? ?? '').trim().isNotEmpty &&
            r['state'] != 'PENDING')
          ReviewNote(author: login(r), text: r['body'] as String),
    ];
  }

  Future<String> createIssue(RepoRef repo, String title, String body) async {
    final j = await _request(
      'POST',
      '${_r(repo)}/issues',
      body: {'title': title, 'body': body},
    ) as Map;
    return j['html_url'] as String;
  }

  Future<void> commentOnIssue(RepoRef repo, int number, String body) async {
    await _request(
      'POST',
      '${_r(repo)}/issues/$number/comments',
      body: {'body': body},
    );
  }

  /// Summarised CI state for a commit, from its check runs.
  Future<CiState> ciState(RepoRef repo, String sha) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/commits/$sha/check-runs',
      query: {'per_page': 50},
    ) as Map;
    final runs = (j['check_runs'] as List?) ?? [];
    if (runs.isEmpty) return CiState.none;
    var pending = false;
    for (final r in runs) {
      final m = r as Map;
      if (m['status'] != 'completed') {
        pending = true;
        continue;
      }
      final c = m['conclusion'];
      if (c == 'failure' ||
          c == 'timed_out' ||
          c == 'cancelled' ||
          c == 'action_required') {
        return CiState.failure;
      }
    }
    return pending ? CiState.pending : CiState.success;
  }

  /// Undo for a PR: closes an open PR (and deletes its branch), or opens a
  /// revert PR for a merged one. Returns the revert PR when one was created.
  Future<PullRequestInfo?> undoPullRequest(
    RepoRef repo,
    PullRequestInfo pr,
  ) async {
    if (!pr.merged) {
      if (pr.isOpen) await closePullRequest(repo, pr.number);
      if (pr.headRef != repo.defaultBranch) {
        try {
          await deleteBranch(repo, pr.headRef);
        } on GitHubException {
          // Branch may already be gone.
        }
      }
      return null;
    }
    final mergeSha = pr.mergeCommitSha;
    if (mergeSha == null) throw GitHubException('Merge commit unknown.');
    final mergeCommit =
        await _request('GET', '${_r(repo)}/git/commits/$mergeSha') as Map;
    final parents = (mergeCommit['parents'] as List).cast<Map>();
    if (parents.isEmpty) throw GitHubException('Cannot revert a root commit.');
    final parentSha = parents.first['sha'] as String;

    final files = await pullRequestFiles(repo, pr.number);
    final branch = 'ai/revert-pr-${pr.number}';
    if (await branchExists(repo, branch)) {
      throw GitHubException('Branch $branch already exists.');
    }
    await createBranch(repo, branch);
    final writes = <FileWrite>[];
    for (final f in files) {
      if (f.status == 'added') {
        writes.add(FileWrite(f.path, null));
      } else {
        final old = await readFileOrNull(
          repo,
          f.path,
          ref: parentSha,
          maxChars: 5000000,
        );
        if (old != null) writes.add(FileWrite(f.path, old.text));
      }
    }
    if (writes.isEmpty) throw GitHubException('Nothing to revert.');
    await commitFiles(
      repo,
      branch,
      writes,
      'Revert "${pr.title}" (#${pr.number})',
    );
    return openPullRequest(
      repo,
      title: 'Revert: ${pr.title}',
      body: 'Reverts #${pr.number}.',
      head: branch,
    );
  }

  // ------------------------------------------------------------------ actions

  Future<List<WorkflowInfo>> listWorkflows(RepoRef repo) async {
    final j = await _request('GET', '${_r(repo)}/actions/workflows') as Map;
    return ((j['workflows'] as List?) ?? []).map((e) {
      final m = e as Map;
      return WorkflowInfo(
        m['id'] as int,
        m['name'] as String,
        m['path'] as String,
        m['state'] as String,
      );
    }).toList();
  }

  /// The successful CI run of [headSha] that uploaded an APK artifact (null
  /// when there is none yet).
  Future<ApkPreview?> apkPreview(RepoRef repo, String headSha) async {
    final runs = (await listRuns(repo, perPage: 50)).where(
      (r) => r.headSha == headSha && r.isCompleted && r.conclusion == 'success',
    );
    for (final r in runs) {
      final j = await _request('GET', '${_r(repo)}/actions/runs/${r.id}/artifacts')
          as Map;
      final hit = ApkPreview.pick((j['artifacts'] as List?) ?? const []);
      if (hit != null) {
        return ApkPreview(runUrl: r.url, artifactName: hit.$1, sizeBytes: hit.$2);
      }
    }
    return null;
  }

  /// The completed run of [headSha] that uploaded the screenshots artifact
  /// (failed runs count: the screenshots show what crashed).
  Future<ApkPreview?> screenshotPreview(RepoRef repo, String headSha) async {
    final runs = (await listRuns(repo, perPage: 50)).where(
      (r) => r.headSha == headSha && r.isCompleted,
    );
    for (final r in runs) {
      final j = await _request('GET', '${_r(repo)}/actions/runs/${r.id}/artifacts')
          as Map;
      final hit = ScreenshotWorkflow.pick((j['artifacts'] as List?) ?? const []);
      if (hit != null) {
        return ApkPreview(runUrl: r.url, artifactName: hit.$1, sizeBytes: hit.$2);
      }
    }
    return null;
  }

  /// Repo public key used to encrypt Actions secrets (needs admin access).
  Future<({String keyId, String key})> actionsPublicKey(RepoRef repo) async {
    final j = await _request('GET', '${_r(repo)}/actions/secrets/public-key') as Map;
    return (keyId: j['key_id'] as String, key: j['key'] as String);
  }

  /// Creates/updates an Actions secret from an already sealed (base64) value.
  Future<void> putActionsSecret(
    RepoRef repo,
    String name,
    String encryptedValue,
    String keyId,
  ) async {
    await _request(
      'PUT',
      '${_r(repo)}/actions/secrets/${Uri.encodeComponent(name)}',
      body: {'encrypted_value': encryptedValue, 'key_id': keyId},
    );
  }

  Future<void> dispatchWorkflow(
    RepoRef repo,
    String workflow,
    String ref,
    Map<String, dynamic> inputs,
  ) async {
    await _request(
      'POST',
      '${_r(repo)}/actions/workflows/${Uri.encodeComponent(workflow)}/dispatches',
      body: {'ref': ref, if (inputs.isNotEmpty) 'inputs': inputs},
    );
  }

  Future<List<WorkflowRunInfo>> listRuns(
    RepoRef repo, {
    String? branch,
    String? event,
    int perPage = 30,
  }) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/actions/runs',
      query: {'per_page': perPage, 'branch': ?branch, 'event': ?event},
    ) as Map;
    return ((j['workflow_runs'] as List?) ?? [])
        .map(
          (e) => WorkflowRunInfo.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList();
  }

  /// CI state of [sha] counting only workflows of [scope] (and neutral ones),
  /// so an iOS-only failure cannot block an Android-only task. Falls back to
  /// [ciState] when there is no scope or no workflow run for the commit.
  Future<CiState> ciStateScoped(
    RepoRef repo,
    String sha,
    PlatformScope scope,
  ) async {
    if (scope == PlatformScope.any) return ciState(repo, sha);
    final runs = (await listRuns(repo, perPage: 50))
        .where((r) => r.headSha == sha)
        .where(
          (r) => workflowMatchesScope(
            scope,
            classifyWorkflow(r.name, r.path),
          ),
        );
    final latest = <String, WorkflowRunInfo>{};
    for (final r in runs) {
      latest.putIfAbsent(r.name, () => r);
    }
    if (latest.isEmpty) return CiState.none;
    if (latest.values.any((r) => r.isFailure || r.conclusion == 'cancelled')) {
      return CiState.failure;
    }
    if (latest.values.any((r) => !r.isCompleted)) return CiState.pending;
    return CiState.success;
  }

  Future<WorkflowRunInfo> getRun(RepoRef repo, int runId) async {
    final j = await _request('GET', '${_r(repo)}/actions/runs/$runId') as Map;
    return WorkflowRunInfo.fromJson(Map<String, dynamic>.from(j));
  }

  Future<List<JobInfo>> listJobs(RepoRef repo, int runId) async {
    final j = await _request(
      'GET',
      '${_r(repo)}/actions/runs/$runId/jobs',
      query: {'per_page': 50},
    ) as Map;
    return ((j['jobs'] as List?) ?? []).map((e) {
      final m = e as Map;
      return JobInfo(
        m['id'] as int,
        m['name'] as String,
        m['conclusion'] as String?,
        ((m['steps'] as List?) ?? [])
            .map(
              (s) => JobStep(
                (s as Map)['name'] as String,
                s['conclusion'] as String?,
              ),
            )
            .toList(),
      );
    }).toList();
  }

  Future<void> rerunFailedJobs(RepoRef repo, int runId) async {
    await _request('POST', '${_r(repo)}/actions/runs/$runId/rerun-failed-jobs');
  }

  Future<void> rerunAll(RepoRef repo, int runId) async {
    await _request('POST', '${_r(repo)}/actions/runs/$runId/rerun');
  }

  /// Raw log text of one job. GitHub answers with a redirect to a signed URL
  /// which must be fetched WITHOUT the Authorization header.
  Future<String> jobLogs(RepoRef repo, int jobId) async {
    final res = await _dio.get<dynamic>(
      '${_r(repo)}/actions/jobs/$jobId/logs',
      options: Options(
        followRedirects: false,
        validateStatus: (s) => s != null && s < 400,
      ),
    );
    final loc = res.headers.value('location');
    if (loc == null) {
      return res.data is String ? res.data as String : '';
    }
    final plain = Dio(BaseOptions(responseType: ResponseType.plain));
    final r = await plain.get<String>(loc);
    return r.data ?? '';
  }

  /// First real errors (compiler, Gradle, tests) of a failed run.
  Future<List<String>> failingErrors(RepoRef repo, int runId) async {
    final out = <String>[];
    try {
      final jobs = await listJobs(repo, runId);
      for (final job in jobs.where((j) => j.conclusion == 'failure')) {
        final logs = await jobLogs(repo, job.id);
        out.addAll(extractFirstErrors(logs));
      }
    } on DioException {
      // Logs unavailable: caller falls back to the tail.
    }
    return out.take(6).toList();
  }

  /// Returns only the tail of the failing step(s) of a run, to save tokens.
  Future<String> failingLogTail(
    RepoRef repo,
    int runId, {
    int maxChars = 6000,
  }) async {
    final jobs = await listJobs(repo, runId);
    final failed = jobs.where((j) => j.conclusion == 'failure').toList();
    if (failed.isEmpty) return 'No failed jobs in run $runId.';
    final buf = StringBuffer();
    for (final job in failed) {
      final step = job.steps.where((s) => s.conclusion == 'failure').toList();
      final stepName = step.isEmpty ? 'unknown step' : step.first.name;
      String logs;
      try {
        logs = await jobLogs(repo, job.id);
      } on DioException catch (e) {
        logs = '(could not download logs: ${e.message})';
      }
      buf
        ..writeln('### Job "${job.name}" - failed step: $stepName')
        ..writeln(_firstErrorsBlock(logs))
        ..writeln(tailOfLog(logs, maxChars: maxChars ~/ failed.length))
        ..writeln();
    }
    return buf.toString().trim();
  }

  // ------------------------------------------------------------------ helpers

  static String _firstErrorsBlock(String logs) {
    final e = extractFirstErrors(logs);
    if (e.isEmpty) return '';
    return 'FIRST ERRORS (fix the first one first; do not guess):\n'
        '${e.map((x) => '- $x').join('\n')}\n--- log tail ---';
  }

  static final _ts = RegExp(r'^\d{4}-\d{2}-\d{2}T[\d:.]+Z ');

  /// Keeps the last lines around the first `##[error]` marker, timestamps removed.
  static String tailOfLog(String raw, {int maxChars = 6000}) {
    final lines = raw
        .split('\n')
        .map((l) => l.replaceFirst(_ts, '').trimRight())
        .toList();
    var end = lines.length;
    final firstErr = lines.indexWhere((l) => l.contains('##[error]'));
    if (firstErr >= 0) {
      end = (firstErr + 15).clamp(0, lines.length);
    }
    var start = (end - 80).clamp(0, end);
    var text = lines.sublist(start, end).join('\n');
    if (text.length > maxChars) {
      text = '...${text.substring(text.length - maxChars)}';
    }
    return text;
  }

  String _cleanPath(String p) {
    final c = p.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    if (c.split('/').contains('..')) {
      throw GitHubException('Invalid path: $p');
    }
    return c;
  }

  String _encPath(String p) =>
      _cleanPath(p).split('/').map(Uri.encodeComponent).join('/');

  String _encodeRef(String ref) =>
      ref.split('/').map(Uri.encodeComponent).join('/');
}

class HeadCommitInfo {
  const HeadCommitInfo({
    required this.sha,
    required this.message,
    required this.files,
    required this.isBaseCommit,
  });
  final String sha;
  final String message;
  final List<String> files;
  final bool isBaseCommit;
}

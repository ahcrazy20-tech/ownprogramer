/// Identifies a repository and its default branch.
class RepoRef {
  const RepoRef(this.owner, this.name, this.defaultBranch);
  final String owner;
  final String name;
  final String defaultBranch;
  String get fullName => '$owner/$name';

  @override
  bool operator ==(Object other) =>
      other is RepoRef && other.owner == owner && other.name == name;
  @override
  int get hashCode => Object.hash(owner, name);
}

class RepoInfo {
  const RepoInfo({
    required this.owner,
    required this.name,
    required this.defaultBranch,
    this.description,
    this.isPrivate = false,
    this.language,
    this.updatedAt,
  });
  final String owner;
  final String name;
  final String defaultBranch;
  final String? description;
  final bool isPrivate;
  final String? language;
  final DateTime? updatedAt;

  String get fullName => '$owner/$name';
  RepoRef get ref => RepoRef(owner, name, defaultBranch);

  factory RepoInfo.fromJson(Map<String, dynamic> j) => RepoInfo(
    owner: (j['owner'] as Map)['login'] as String,
    name: j['name'] as String,
    defaultBranch: (j['default_branch'] as String?) ?? 'main',
    description: j['description'] as String?,
    isPrivate: (j['private'] as bool?) ?? false,
    language: j['language'] as String?,
    updatedAt: DateTime.tryParse((j['updated_at'] as String?) ?? ''),
  );
}

class TreeEntry {
  const TreeEntry(this.path, this.isDir, {this.size, this.sha});
  final String path;
  final bool isDir;
  final int? size;
  final String? sha;
  String get name => path.split('/').last;
}

class FileContent {
  const FileContent(this.path, this.text, this.sha, {this.truncated = false});
  final String path;
  final String text;
  final String sha;
  final bool truncated;
}

class FileDiff {
  const FileDiff({
    required this.path,
    required this.status,
    required this.additions,
    required this.deletions,
    this.patch,
  });
  final String path;
  final String status;
  final int additions;
  final int deletions;
  final String? patch;
}

enum CiState { none, pending, success, failure }

class PullRequestInfo {
  const PullRequestInfo({
    required this.number,
    required this.title,
    required this.body,
    required this.state,
    required this.merged,
    required this.draft,
    required this.headRef,
    required this.headSha,
    required this.baseRef,
    required this.url,
    this.mergeCommitSha,
    this.mergeable,
    this.author,
  });
  final int number;
  final String title;
  final String body;
  final String state; // open | closed
  final bool merged;
  final bool draft;
  final String headRef;
  final String headSha;
  final String baseRef;
  final String url;
  final String? mergeCommitSha;
  final bool? mergeable;
  final String? author;

  bool get isOpen => state == 'open';

  factory PullRequestInfo.fromJson(Map<String, dynamic> j) => PullRequestInfo(
    number: j['number'] as int,
    title: (j['title'] as String?) ?? '',
    body: (j['body'] as String?) ?? '',
    state: j['state'] as String,
    merged: (j['merged'] as bool?) ?? (j['merged_at'] != null),
    draft: (j['draft'] as bool?) ?? false,
    headRef: (j['head'] as Map)['ref'] as String,
    headSha: (j['head'] as Map)['sha'] as String,
    baseRef: (j['base'] as Map)['ref'] as String,
    url: j['html_url'] as String,
    mergeCommitSha: j['merge_commit_sha'] as String?,
    mergeable: j['mergeable'] as bool?,
    author: (j['user'] as Map?)?['login'] as String?,
  );
}

class WorkflowInfo {
  const WorkflowInfo(this.id, this.name, this.path, this.state);
  final int id;
  final String name;
  final String path;
  final String state;
  String get fileName => path.split('/').last;
}

class WorkflowRunInfo {
  const WorkflowRunInfo({
    required this.id,
    required this.name,
    required this.status,
    required this.conclusion,
    required this.branch,
    required this.event,
    required this.url,
    required this.createdAt,
    this.runNumber,
    this.path = '',
    this.headSha = '',
    this.title = '',
  });
  final int id;
  final String name;

  /// The run's display title (the `run-name` of the workflow).
  final String title;
  final String headSha;
  final String path; // .github/workflows/<file>.yml
  final String status; // queued | in_progress | completed
  final String? conclusion; // success | failure | cancelled | ...
  final String branch;
  final String event;
  final String url;
  final DateTime? createdAt;
  final int? runNumber;

  bool get isCompleted => status == 'completed';
  bool get isFailure =>
      isCompleted && (conclusion == 'failure' || conclusion == 'timed_out');

  factory WorkflowRunInfo.fromJson(Map<String, dynamic> j) => WorkflowRunInfo(
    id: j['id'] as int,
    name: (j['name'] as String?) ?? (j['display_title'] as String?) ?? 'run',
    status: (j['status'] as String?) ?? 'queued',
    conclusion: j['conclusion'] as String?,
    branch: (j['head_branch'] as String?) ?? '',
    event: (j['event'] as String?) ?? '',
    url: (j['html_url'] as String?) ?? '',
    createdAt: DateTime.tryParse((j['created_at'] as String?) ?? ''),
    runNumber: j['run_number'] as int?,
    path: (j['path'] as String?) ?? '',
    headSha: (j['head_sha'] as String?) ?? '',
    title: (j['display_title'] as String?) ?? '',
  );
}

class JobStep {
  const JobStep(this.name, this.conclusion);
  final String name;
  final String? conclusion;
}

class JobInfo {
  const JobInfo(this.id, this.name, this.conclusion, this.steps);
  final int id;
  final String name;
  final String? conclusion;
  final List<JobStep> steps;
}

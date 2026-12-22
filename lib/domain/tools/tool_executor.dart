import 'dart:convert';
import 'dart:async';

import '../../core/errors.dart';
import '../../core/log_errors.dart';
import '../../core/secret_scanner.dart';
import '../../data/github/github_service.dart';
import '../agent/approval.dart';
import '../agent/task_plan.dart';
import '../agent/task_tree.dart';
import '../audit/repo_audit.dart';
import '../checks_workflow.dart';
import '../chat.dart';
import '../crash_digest.dart';
import '../entities.dart';
import '../platform_scope.dart';
import '../repomap/code_nav.dart';
import '../screenshots.dart';
import '../verify/repro_evidence.dart';
import '../verify/sandbox.dart';
import '../verify/test_report.dart';
import '../test_first.dart';
import '../repomap/repo_map.dart';
import '../security/dep_scan.dart';
import '../pr_claims.dart';
import '../supervisor/supervisor.dart';
import 'edit_guards.dart';
import 'tool_defs.dart';

/// Mutable per-conversation state shared by tool calls.
class SessionState {
  String? workingBranch;
  int? openPrNumber;
  int failedRunObservations = 0;

  /// Incremented for every user message; reads are only de-duplicated within
  /// one turn (older results get shortened in later turns).
  int turn = 0;

  /// Commits made by the worker in the current turn (drives leader review).
  int commitsThisTurn = 0;

  /// Paths the agent has looked at or written (diff-guard scope).
  final Set<String> seenPaths = {};

  /// Marks files already read or written (e.g. restored from a saved chat).
  void markSeen(String path) {
    final p = normalizePath(path);
    seenPaths.add(p);
    readPaths.add(p);
  }

  /// Paths whose content the agent actually saw or wrote (test-file guard).
  final Set<String> readPaths = {};

  /// The user explicitly asked to remove or shrink tests.
  bool allowTestRemoval = false;

  /// A change that removed/shrank tests was committed this run, so a green CI
  /// proves little.
  bool testsShrunk = false;

  /// Rebuilds the diff-guard scope from a saved transcript, so files the agent
  /// read or wrote before an app restart are not reported as "never read".
  void seedFromHistory(List<ChatMessage> history) {
    for (final m in history) {
      for (final c in m.toolCalls) {
        final p = c.args['path'];
        if (p is String) markSeen(p);
        final files = c.args['files'];
        if (files is List) {
          for (final f in files) {
            if (f is Map && f['path'] is String) markSeen(f['path'] as String);
          }
        }
      }
    }
  }

  /// The leader's plan for this turn (paths it mentions are in scope).
  String plan = '';

  /// Log of what the agent did (for the Claude supervisor): tool calls,
  /// approvals, guard warnings, model switches.
  final List<String> trace = [];

  /// A risky approval (guard warning) was shown this turn.
  bool riskyThisTurn = false;

  /// Put a collapsed trace section into the PR body when opening a PR.
  bool attachTrace = true;

  void log(String event) {
    trace.add('[t$turn] $event');
    if (trace.length > 400) trace.removeRange(0, trace.length - 400);
  }

  /// The turn is read-only (light tier): mutating tools are refused and
  /// [writeAttempted] is set so the app can ask the user and restart the turn
  /// on the strong tier.
  bool writeLocked = false;
  bool writeAttempted = false;

  /// The task is a new app, a big feature or an explicit rewrite: large
  /// changes to existing files are expected (new files are never limited).
  bool allowLargeChange = false;

  /// Platform the user limited the task to ("Android only"). CI of other
  /// platforms is ignored by the build gate, the checks and the reports.
  PlatformScope platformScope = PlatformScope.any;

  /// Times the gate refused a PR because no CI exists for [platformScope].
  int scopeGateRefusals = 0;

  /// Workflow files outside `.github/workflows/` (never run by GitHub).
  List<String> misplacedWorkflows = const [];

  /// The PR text was already checked against the diff once.
  bool claimsChecked = false;

  /// edit_file calls that failed (old_text not found / ambiguous), by path.
  /// Cleared when a later edit of the same file succeeds.
  final Map<String, String> failedEdits = {};

  /// Text of files committed in this task (so new identifiers they define
  /// are known to the undefined-identifier check).
  final Map<String, String> writtenTexts = {};

  /// First real errors of the latest failing CI run seen (log facts).
  String ciErrors = '';

  /// The user's request is about dependencies / versions.
  bool allowDependencyChange = false;

  /// Files that already hit a soft safety limit once (`path|soft`). The first hit rejects
  /// the change so the model retries smaller; a repeat goes to the user.
  final Set<String> guardStrikes = {};

  /// Every path committed in this task (to report edits that were undone).
  final Set<String> committedPaths = {};

  /// Verification line for the PR body / final report, set by the build gate.
  String verification = '';

  /// Latest verify_fix result (test failed before, passes after).
  ReproEvidence? repro;

  /// Set when the default branch already fails CI (text: what fails). A
  /// failing branch with the same failure is not blamed on the change.
  String? baselineBroken;

  /// Times the build gate refused a PR because CI failed on the branch.
  int gateFailures = 0;

  /// Bug fix in a repo with tests: the PR needs a test file in its commits.
  bool requireTest = false;
  bool testGateShown = false;

  /// Bug fix: the PR description must explain the root cause.
  bool requireRootCause = false;
  bool rootCauseGateShown = false;

  /// Require CI to pass before open_pull_request.
  bool testFirst = false;
  bool ciHintGiven = false;

  /// Source texts for find_references / go_to_definition, per ref.
  Map<String, String>? sourceCache;
  String? sourceCacheRef;

  /// The worker's own checklist (update_plan), repeated in every request.
  final TaskPlan taskPlan = TaskPlan();

  /// Tree plan for big tasks (plan_tree), repeated in every request.
  final TaskTree taskTree = TaskTree();

  /// Keys of files already read in this turn, cleared on every commit.
  final Set<String> readThisTurn = {};
}

/// Same path form the executor uses for writes (no leading slash, forward slashes).
String normalizePath(String path) =>
    path.trim().replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '').replaceFirst(RegExp(r'^\./'), '');

abstract class NotesStore {
  Future<String> read(String repoFullName);
  Future<void> append(String repoFullName, String note);
}

class ToolResult {
  const ToolResult(this.content, {this.isError = false});
  final String content;
  final bool isError;
}

/// Executes worker tool calls against GitHub, enforcing the safety rules:
/// writes only to ai/* branches, user approval, secret scanning.
class ToolExecutor {
  ToolExecutor({
    required this.github,
    required this.repo,
    required this.state,
    required this.notes,
    this.maxAutoFixAttempts = 3,
    this.maxFileChars = 15000,
    this.maxListEntries = 150,
    this.pollInterval = const Duration(seconds: 4),
    this.versionExists,
    this.vulnScan,
    this.lookupDocs,
    this.loadSourceIndex,
    this.saveSourceIndex,
    this.askUser,
    this.explore,
    this.mcpCall,
    this.sandbox,
    this.readOnly = false,
  });

  /// Runs Actions workflows and returns their logs (sandbox, verify_fix, crash probe).
  final WorkflowRunner? sandbox;

  /// Runs a read-only investigation in a fresh context and returns its
  /// findings (see the `explore` tool).
  final Future<String> Function(String question, List<String> paths)? explore;

  /// Runs a tool of an external MCP server (`mcp__server__tool`). Its result
  /// is already wrapped as untrusted data.
  final Future<ToolResult> Function(ToolCall call)? mcpCall;

  /// Only [ToolNames.readOnly] tools run (explorer sub-agent).
  final bool readOnly;

  /// Shows a question with options to the user; returns the answer (null =
  /// the user dismissed it or stopped the task).
  final Future<String?> Function(String question, List<String> options)?
  askUser;

  /// Looks up vulnerabilities (null result = offline).
  final Future<List<VulnFinding>?> Function(List<Dep> deps)? vulnScan;

  /// Checks a dependency version in public registries (null = offline).
  final Future<bool?> Function(DepRef dep)? versionExists;

  /// Fetches live docs / latest version from pub.dev, npm, PyPI, or GitHub.
  final Future<String> Function(String ecosystem, String name)? lookupDocs;

  /// Persistent disk cache callbacks for the source navigation index.
  final Future<Map<String, String>?> Function(String sha)? loadSourceIndex;
  final Future<void> Function(String sha, Map<String, String> files)?
  saveSourceIndex;

  final GitHubService github;
  final RepoRef repo;
  final SessionState state;
  final NotesStore notes;
  final int maxAutoFixAttempts;
  final int maxFileChars;
  final int maxListEntries;
  final Duration pollInterval;

  static final _branchSlug = RegExp(r'[^a-z0-9\-]+');

  Future<ToolResult> execute(ToolCall call, ApprovalHandler approve) async {
    final r = await _run(call, approve);
    state.log(
      '${call.name}(${_argSummary(call.args)}) -> '
      '${r.isError ? 'ERROR: ${_oneLine(r.content, 160)}' : 'ok'}',
    );
    return r;
  }

  static String _oneLine(String s, int max) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > max ? '${t.substring(0, max)}…' : t;
  }

  static String _argSummary(Map<String, dynamic> a) {
    final files = a['files'];
    if (files is List) {
      return files
          .map((f) => f is Map ? '${f['path']}' : '?')
          .take(8)
          .join(', ');
    }
    for (final k in ['path', 'query', 'name', 'title', 'workflow', 'run_id']) {
      if (a[k] != null) return _oneLine('${a[k]}', 80);
    }
    return '';
  }

  Future<ToolResult> _run(ToolCall call, ApprovalHandler approve) async {
    if (call.args.containsKey('_parse_error')) {
      return const ToolResult(
        'Tool arguments were not valid JSON. Retry with a valid JSON object.',
        isError: true,
      );
    }
    if (state.writeLocked && ToolNames.mutating.contains(call.name)) {
      state.writeAttempted = true;
      state.log('write blocked in a read-only turn: ${call.name}');
      return ToolResult(
        'Tool "${call.name}" is not available in this read-only turn. Stop and '
        'tell the user this needs the full (strong model) mode.',
        isError: true,
      );
    }
    if (readOnly && !ToolNames.readOnly.contains(call.name)) {
      return ToolResult(
        'Tool "${call.name}" is not available here: this helper is read-only.',
        isError: true,
      );
    }
    try {
      switch (call.name) {
        case ToolNames.explore:
          return await _explore(call.args);
        case ToolNames.addScreenshotWorkflow:
          return await _addScreenshotWorkflow(approve);
        case ToolNames.listFiles:
          return await _listFiles(call.args);
        case ToolNames.readFile:
          return await _readFile(call.args);
        case ToolNames.searchCode:
          return await _search(call.args);
        case ToolNames.findReferences:
          return await _navigate(call.args, references: true);
        case ToolNames.goToDefinition:
          return await _navigate(call.args, references: false);
        case ToolNames.checkDependencies:
          return await _checkDependencies();
        case ToolNames.lookupPackageDocs:
          return await _lookupDocs(call.args);
        case ToolNames.createOrUpdateFiles:
          return await _writeFiles(call.args, approve);
        case ToolNames.editFile:
          return await _editFile(call.args, approve);
        case ToolNames.deleteFile:
          return await _deleteFile(call.args, approve);
        case ToolNames.createBranch:
          return await _createBranch(call.args);
        case ToolNames.openPullRequest:
          return await _openPr(call.args);
        case ToolNames.listWorkflows:
          return await _listWorkflows();
        case ToolNames.runWorkflow:
          return await _runWorkflow(call.args);
        case ToolNames.getRunStatus:
          return await _runStatus(call.args);
        case ToolNames.getRunLogs:
          return await _runLogs(call.args);
        case ToolNames.remember:
          return await _remember(call.args);
        case ToolNames.checkBranchCi:
          return await _checkCi(call.args);
        case ToolNames.readFiles:
          return await _readFiles(call.args);
        case ToolNames.fileOutline:
          return await _fileOutline(call.args);
        case ToolNames.getPrDiff:
          return await _prDiff(call.args);
        case ToolNames.listPrComments:
          return await _prComments(call.args);
        case ToolNames.gitLog:
          return await _gitLog(call.args);
        case ToolNames.think:
          return _think(call.args);
        case ToolNames.updatePlan:
          return _updatePlan(call.args);
        case ToolNames.planTree:
          return _planTree(call.args);
        case ToolNames.askUser:
          return await _askUser(call.args);
        case ToolNames.revertLastCommit:
          return await _revertLastCommit(call.args, approve);
        case ToolNames.auditRepo:
          return await _auditRepo();
        case ToolNames.analyzeCrash:
          return await _analyzeCrash(call.args);
        case ToolNames.listOpenPrs:
          return await _listOpenPrs();
        case ToolNames.closePullRequest:
          return await _closePr(call.args, approve);
        case ToolNames.addChecksWorkflow:
          return await _addChecksWorkflow(approve);
        case ToolNames.addSandboxWorkflow:
          return await _addSandboxWorkflow(approve);
        case ToolNames.runSandbox:
          return await _runSandbox(call.args);
        case ToolNames.simulateEdit:
          return await _simulateEdit(call.args);
        case ToolNames.verifyFix:
          return await _verifyFix(call.args);
        case ToolNames.probeAppCrash:
          return await _probeAppCrash();
        default:
          final mcp = mcpCall;
          if (mcp != null && call.name.startsWith('mcp__')) return await mcp(call);
          return ToolResult('Unknown tool "${call.name}".', isError: true);
      }
    } on _BadArgs catch (e) {
      return ToolResult('Bad arguments: ${e.message}', isError: true);
    } on AppException catch (e) {
      return ToolResult(e.message, isError: true);
    }
  }

  // ------------------------------------------------------------- arg helpers

  String _reqStr(Map<String, dynamic> a, String key) {
    final v = a[key];
    if (v is String && v.trim().isNotEmpty) return v;
    throw _BadArgs('"$key" is required and must be a non-empty string.');
  }

  int _reqInt(Map<String, dynamic> a, String key) {
    final v = a[key];
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String && int.tryParse(v) != null) return int.parse(v);
    throw _BadArgs('"$key" is required and must be an integer.');
  }

  String get _ref => state.workingBranch ?? repo.defaultBranch;

  // -------------------------------------------------------------------- read

  Future<ToolResult> _listFiles(Map<String, dynamic> a) async {
    final path = (a['path'] as String?) ?? '';
    final entries = await github.listDirectory(repo, path, ref: _ref);
    final shown = entries
        .take(maxListEntries)
        .map((e) => e.isDir ? '${e.path}/' : e.path);
    final extra = entries.length > maxListEntries
        ? '\n... ${entries.length - maxListEntries} more entries'
        : '';
    return ToolResult(
      entries.isEmpty ? '(empty directory)' : shown.join('\n') + extra,
    );
  }

  Future<ToolResult> _readFile(Map<String, dynamic> a) async {
    final path = _reqStr(a, 'path');
    final start = _optInt(a, 'start_line');
    final end = _optInt(a, 'end_line');
    state.markSeen(path);
    final key = '${state.turn}|$_ref|$path|${start ?? ''}-${end ?? ''}';
    if (!state.readThisTurn.add(key)) {
      return ToolResult(
        'You already read "$path"${start != null || end != null ? ' (same range)' : ''} '
        'earlier in this turn and it has not changed. Use the earlier result '
        'instead of reading it again.',
      );
    }
    final ranged = start != null || end != null;
    final f = await github.readFile(
      repo,
      path,
      ref: _ref,
      maxChars: ranged ? 2000000 : maxFileChars,
    );
    if (!ranged) {
      return ToolResult(
        f.truncated
            ? '${f.text}\n\n[truncated at $maxFileChars characters; use start_line/end_line to read other parts]'
            : f.text,
      );
    }
    final lines = f.text.split('\n');
    final from = ((start ?? 1) - 1).clamp(0, lines.length);
    final to = (end ?? lines.length).clamp(from, lines.length);
    var out = lines.sublist(from, to).join('\n');
    if (out.length > maxFileChars) {
      out = '${out.substring(0, maxFileChars)}\n[range truncated]';
    }
    return ToolResult('[lines ${from + 1}-$to of ${lines.length}]\n$out');
  }

  static const _perFileChars = 6000;

  Future<ToolResult> _readFiles(Map<String, dynamic> a) async {
    final raw = a['paths'];
    final paths = raw is List
        ? [for (final p in raw) if (p is String && p.trim().isNotEmpty) p.trim()]
        : <String>[];
    if (paths.isEmpty) throw _BadArgs('paths must be a non-empty list');
    final out = StringBuffer();
    for (final p in paths.take(6)) {
      out.writeln('=== $p ===');
      try {
        state.markSeen(p);
        final f = await github.readFile(repo, p, ref: _ref, maxChars: 200000);
        out.writeln(
          f.text.length > _perFileChars
              ? '${f.text.substring(0, _perFileChars)}\n[cut at $_perFileChars chars; use read_file with start_line/end_line]'
              : f.text,
        );
      } on AppException catch (e) {
        out.writeln('(error: ${e.message})');
      }
    }
    if (paths.length > 6) {
      out.writeln('(only the first 6 of ${paths.length} files were read)');
    }
    return ToolResult(out.toString());
  }

  static final _declaration = RegExp(
    r'^\s*(?:(?:export|public|private|protected|internal|abstract|sealed|final|static|async|override|data|open|suspend|pub)\s+)*'
    r'(?:class|enum|mixin|extension|interface|struct|object|trait|fun|def|function|func|fn|type)\s+\w+',
  );
  static final _notDecl = RegExp(r'^(else|return|new|throw|await|yield)\b');
  static final _method = RegExp(
    r'^ {0,4}(?:static\s+)?[A-Za-z_][\w<>?,\[\]\s]*\s+\w+\s*\([^;]*\)\s*(?:async\s*)?(?:\{|=>)\s*',
  );

  Future<ToolResult> _fileOutline(Map<String, dynamic> a) async {
    final path = _reqStr(a, 'path');
    state.markSeen(path);
    final f = await github.readFile(repo, path, ref: _ref, maxChars: 2000000);
    final lines = f.text.split('\n');
    final out = <String>[];
    for (var i = 0; i < lines.length && out.length < 150; i++) {
      final l = lines[i];
      final t = l.trim();
      if (t.startsWith('//') || t.startsWith('*') || _notDecl.hasMatch(t)) continue;
      if (_declaration.hasMatch(l) || _method.hasMatch(l)) {
        out.add('${i + 1}: ${_oneLine(l.trim(), 110)}');
      }
    }
    if (out.isEmpty) {
      return ToolResult('No declarations found in $path (${lines.length} lines).');
    }
    return ToolResult('$path (${lines.length} lines)\n${out.join('\n')}');
  }

  int _prNumber(Map<String, dynamic> a) {
    final n = _optInt(a, 'number') ?? state.openPrNumber;
    if (n == null) throw _BadArgs('no pull request number (none opened in this chat yet)');
    return n;
  }

  Future<ToolResult> _prDiff(Map<String, dynamic> a) async {
    final n = _prNumber(a);
    final files = await github.pullRequestFiles(repo, n);
    if (files.isEmpty) return ToolResult('PR #$n has no changed files.');
    final out = StringBuffer('PR #$n: ${files.length} files\n');
    for (final f in files) {
      out.writeln('--- ${f.path} (${f.status}, +${f.additions} -${f.deletions})');
      final p = f.patch ?? '(no patch: binary or too large)';
      out.writeln(p.length > 3000 ? '${p.substring(0, 3000)}\n[patch cut]' : p);
      if (out.length > 20000) {
        out.writeln('[output cut; remaining files not shown]');
        break;
      }
    }
    return ToolResult(out.toString());
  }

  Future<ToolResult> _prComments(Map<String, dynamic> a) async {
    final n = _prNumber(a);
    final notes = await github.listReviewNotes(repo, n);
    final talk = await github.listIssueComments(repo, n);
    final out = StringBuffer();
    for (final c in notes) {
      final where = c.path == null ? '' : ' [${c.path}${c.line == null ? '' : ':${c.line}'}]';
      out.writeln('review ${c.author}$where: ${_oneLine(c.text, 400)}');
    }
    for (final c in talk) {
      out.writeln('comment ${c.$1}: ${_oneLine(c.$2, 400)}');
    }
    return ToolResult(out.isEmpty ? 'No comments on PR #$n.' : out.toString());
  }

  /// Scratchpad: lets the model reason before acting. Nothing is changed; the
  /// thought is kept in the run trace so the user can review it.
  ToolResult _think(Map<String, dynamic> a) {
    final t = (a['thought'] as String?)?.trim() ?? '';
    if (t.isEmpty) throw _BadArgs('"thought" is required.');
    state.log('think: ${_oneLine(t, 300)}');
    return const ToolResult('Noted. Continue with the next tool call.');
  }

  Future<ToolResult> _addChecksWorkflow(ApprovalHandler approve) async {
    final branch = _checkedBranch();
    final root = await github.listDirectory(repo, '', ref: branch);
    final kind = ChecksWorkflow.kindFor(root.map((e) => e.name));
    if (kind == null) {
      return const ToolResult(
        'This does not look like a Flutter or Gradle project (no pubspec.yaml or Gradle files in the root), so no checks workflow was added.',
        isError: true,
      );
    }
    return _writeFiles({
      'commit_message': 'Add CI checks: analysis/lint and unit tests',
      'files': [
        {'path': ChecksWorkflow.path, 'content': ChecksWorkflow.yamlFor(kind)},
      ],
    }, approve);
  }

  // ---------------------------------------------------------------- sandbox

  Future<ToolResult> _addSandboxWorkflow(ApprovalHandler approve) async {
    final branch = _checkedBranch();
    final root = await github.listDirectory(repo, '', ref: branch);
    final kind = SandboxWorkflow.kindFor(root.map((e) => e.name));
    if (kind == null) {
      return const ToolResult(
        'No Flutter, Gradle, Node or Python project found in the repo root, so no sandbox workflow was added.',
        isError: true,
      );
    }
    return _writeFiles({
      'commit_message': 'Add RepoPilot sandbox workflow',
      'files': [
        {'path': SandboxWorkflow.path, 'content': SandboxWorkflow.yamlFor(kind)},
      ],
    }, approve);
  }

  /// The runner, or an error result when the sandbox cannot be used here.
  Future<(WorkflowRunner?, ToolResult?)> _sandboxReady(String ref) async {
    final r = sandbox;
    if (r == null) {
      return (null, const ToolResult('The sandbox is not available in this session.', isError: true));
    }
    final f = await github.readFileOrNull(repo, SandboxWorkflow.path, ref: ref, maxChars: 50);
    if (f == null) {
      return (
        null,
        const ToolResult(
          'The sandbox workflow is not on this branch yet. Call add_sandbox_workflow (needs approval), then retry.',
          isError: true,
        ),
      );
    }
    return (r, null);
  }

  Future<ToolResult> _runSandbox(Map<String, dynamic> a) async {
    final ref = _ref;
    final (runner, err) = await _sandboxReady(ref);
    if (err != null) return err;
    final mode = switch (a['mode']) {
      'test' => SandboxMode.test,
      'analyze' => SandboxMode.analyze,
      'script' => SandboxMode.script,
      _ => throw _BadArgs('"mode" must be test, analyze or script.'),
    };
    final selector = (a['selector'] as String?)?.trim() ?? '';
    final name = (a['name_filter'] as String?)?.trim() ?? '';
    if (selector.isNotEmpty && !isSafeSelector(selector)) {
      throw _BadArgs('"selector" may only contain letters, digits and ./-_:#.');
    }
    if (name.isNotEmpty && (name.contains('"') || name.contains(r'$') || name.contains('`') || name.length > 120)) {
      throw _BadArgs('"name_filter" must be plain text.');
    }
    var script = '';
    if (mode == SandboxMode.script) {
      script = _reqStr(a, 'script');
      if (script.length > 20000) throw _BadArgs('"script" is over 20000 characters.');
    }
    if (mode == SandboxMode.test && selector.isEmpty) {
      throw _BadArgs('mode "test" needs a "selector" (test file).');
    }
    final lang = {'bash', 'dart', 'python', 'node'}.contains(a['lang']) ? a['lang'] as String : 'bash';
    final o = await runner!.run(
      SandboxWorkflow.fileName,
      ref,
      SandboxWorkflow.inputs(
        mode: mode,
        selector: selector,
        nameFilter: name,
        lang: lang,
        payload: script,
      ),
      nameContains: SandboxWorkflow.runName,
    );
    state.log('run_sandbox ${mode.name}: ${o.conclusion}');
    if (o.conclusion == 'timed_out') {
      return const ToolResult('The sandbox run did not finish in time. Try a smaller experiment.', isError: true);
    }
    final code = exitCodeOf(o.log);
    final report = mode == SandboxMode.test ? parseTestOutput(o.log, exitCode: code) : null;
    final head = report == null ? '' : 'Tests: ${report.summary()}\n';
    return ToolResult(
      'Sandbox ${mode.name} finished (${o.conclusion}, exit ${code ?? '?'}).\n$head${tailOf(o.log, maxChars: 5000)}',
      isError: o.conclusion != 'success' && code == null,
    );
  }

  Future<ToolResult> _simulateEdit(Map<String, dynamic> a) async {
    final raw = a['edits'];
    if (raw is! List || raw.isEmpty || raw.length > 10) {
      throw _BadArgs('"edits" must be a list of 1 to 10 edits.');
    }
    final edits = <Map<String, String>>[];
    for (final e in raw) {
      if (e is! Map) throw _BadArgs('each edit needs path, old_text, new_text.');
      final path = normalizePath('${e['path'] ?? ''}');
      final oldT = e['old_text'];
      final newT = e['new_text'];
      if (path.isEmpty || path.contains('..') || oldT is! String || oldT.isEmpty || newT is! String) {
        throw _BadArgs('each edit needs a repo path, a non-empty old_text and new_text.');
      }
      edits.add({'path': path, 'old_text': oldT, 'new_text': newT});
    }
    final ref = _ref;
    final (runner, err) = await _sandboxReady(ref);
    if (err != null) return err;
    final o = await runner!.run(
      SandboxWorkflow.fileName,
      ref,
      SandboxWorkflow.inputs(mode: SandboxMode.simulate, payload: jsonEncode(edits)),
      nameContains: SandboxWorkflow.runName,
    );
    state.log('simulate_edit: ${edits.length} edits -> ${o.conclusion}');
    if (o.conclusion == 'timed_out') {
      return const ToolResult('The sandbox run did not finish in time.', isError: true);
    }
    final failed = RegExp(r'REPOPILOT_EDIT_FAILED (.*)').firstMatch(o.log);
    if (failed != null) {
      return ToolResult(
        'The edit could not be applied: ${failed.group(1)}. Re-read the file and give an old_text that occurs exactly once.',
        isError: true,
      );
    }
    final before = logSection(o.log, 'baseline');
    final after = logSection(o.log, 'after');
    if (before == null || after == null) {
      return ToolResult('The sandbox gave no analysis.\n${tailOf(o.log, maxChars: 3000)}', isError: true);
    }
    final fresh = newDiagnostics(before, after);
    if (fresh.isEmpty) {
      return const ToolResult(
        'The analyzer reports NO new errors or warnings with these edits applied. Nothing else calls the changed code in a way that breaks. Commit the edits.',
      );
    }
    final shown = fresh.take(40).join('\n');
    return ToolResult(
      'These edits would introduce ${fresh.length} NEW diagnostics (each is a place you must also change):\n$shown'
      '${fresh.length > 40 ? '\n… and ${fresh.length - 40} more' : ''}',
    );
  }

  Future<ToolResult> _verifyFix(Map<String, dynamic> a) async {
    final branch = _checkedBranch();
    final test = normalizePath(_reqStr(a, 'test_path'));
    if (!isSafeSelector(test) || test.contains('..')) {
      throw _BadArgs('"test_path" must be a plain repo path.');
    }
    final name = (a['test_name'] as String?)?.trim() ?? '';
    if (name.contains('"') || name.contains(r'$') || name.contains('`') || name.length > 120) {
      throw _BadArgs('"test_name" must be plain text.');
    }
    final (runner, err) = await _sandboxReady(branch);
    if (err != null) return err;
    final exists = await github.readFileOrNull(repo, test, ref: branch, maxChars: 50);
    if (exists == null) {
      return ToolResult(
        '`$test` is not on branch $branch. Commit the test first, then call verify_fix.',
        isError: true,
      );
    }
    Map<String, dynamic> inputs({String codeRef = '', bool overlay = false}) => SandboxWorkflow.inputs(
          mode: SandboxMode.test,
          codeRef: codeRef,
          overlayRef: overlay ? branch : '',
          overlayPaths: overlay ? [test] : const [],
          selector: test,
          nameFilter: name,
        );
    final runs = await Future.wait([
      runner!.run(SandboxWorkflow.fileName, branch, inputs(codeRef: repo.defaultBranch, overlay: true),
          nameContains: SandboxWorkflow.runName),
      runner.run(SandboxWorkflow.fileName, branch, inputs(), nameContains: SandboxWorkflow.runName),
    ]);
    if (runs.any((r) => r.conclusion == 'timed_out')) {
      return const ToolResult('verify_fix timed out in the sandbox. Try again.', isError: true);
    }
    final ev = ReproEvidence(
      testPath: test,
      before: parseTestOutput(runs[0].log, exitCode: exitCodeOf(runs[0].log)),
      after: parseTestOutput(runs[1].log, exitCode: exitCodeOf(runs[1].log)),
    );
    state.repro = ev;
    state.log('verify_fix: ${ev.verdict.name} ($test)');
    return ToolResult(ev.advice(), isError: ev.verdict != ReproVerdict.proven);
  }

  Future<ToolResult> _probeAppCrash() async {
    final branch = _checkedBranch();
    final runner = sandbox;
    if (runner == null) {
      return const ToolResult('The emulator probe is not available in this session.', isError: true);
    }
    final f = await github.readFileOrNull(repo, ScreenshotWorkflow.path, ref: branch, maxChars: 4000);
    if (f == null || !f.text.contains(ScreenshotWorkflow.crawlMarker)) {
      return const ToolResult(
        'The emulator workflow with the crash crawl is not on this branch. Call add_screenshot_workflow (it replaces an old copy), then retry.',
        isError: true,
      );
    }
    final o = await runner.run(
      'repopilot-screenshots.yml',
      branch,
      const {},
      nameContains: 'RepoPilot screenshots',
      timeout: const Duration(minutes: 30),
    );
    state.log('probe_app_crash: ${o.conclusion}');
    if (o.conclusion == 'timed_out') {
      return const ToolResult('The emulator run did not finish in time.', isError: true);
    }
    final crash = logSection(o.log, 'crash')?.trim() ?? '';
    final hasCrash = crash.isNotEmpty && !crash.contains('REPOPILOT_NO_CRASH');
    if (!hasCrash) {
      if (o.conclusion != 'success') {
        return ToolResult(
          'The emulator run ended with "${o.conclusion}" before the crawl (probably the build failed). Read it with get_run_logs; run: ${o.url}',
          isError: true,
        );
      }
      return const ToolResult('No crash: the app launched and survived the random-tap crawl.');
    }
    final d = digestCrash(crash);
    return ToolResult(
      d == null
          ? 'The app CRASHED. Log:\n${tailOf(crash, maxChars: 3000)}'
          : 'The app CRASHED during the crawl.\n${d.render()}\nFix the root cause, commit, then call probe_app_crash again until it is clean.',
    );
  }

  Future<ToolResult> _auditRepo() async {
    final tree = await github.getTree(repo, ref: _ref);
    final paths = [for (final e in tree) if (!e.isDir) e.path];
    final sizes = {for (final e in tree) if (!e.isDir && e.size != null) e.path: e.size!};
    final files = <String, String>{};
    final wanted = paths.where(auditWantsFile).take(25).toList();
    final sources = paths
        .where((p) => auditIsSource(p) && (sizes[p] ?? 0) < 60000 && !p.contains('/build/'))
        .take(40)
        .toList();
    for (final p in [...wanted, ...sources]) {
      final f = await github
          .readFileOrNull(repo, p, ref: _ref, maxChars: 60000)
          .catchError((_) => null);
      if (f != null) files[p] = f.text;
    }
    final findings = auditRepo(AuditInput(paths: paths, sizes: sizes, files: files));
    state.log('audit_repo: ${findings.length} findings in ${files.length} files');
    return ToolResult(renderAudit(findings, scannedFiles: files.length));
  }

  Future<ToolResult> _analyzeCrash(Map<String, dynamic> a) async {
    var log = (a['log'] as String?) ?? '';
    final id = _optInt(a, 'run_id');
    if (log.trim().isEmpty && id != null) {
      log = await github.failingLogTail(repo, id, maxChars: 20000);
    }
    if (log.trim().isEmpty) {
      throw _BadArgs('give "run_id" or "log".');
    }
    final d = digestCrash(log);
    if (d == null) {
      return const ToolResult(
        'No exception or known failure pattern found in that log. Read the raw log (get_run_logs) and look for the first error.',
      );
    }
    return ToolResult(d.render());
  }

  Future<ToolResult> _listOpenPrs() async {
    final prs = await github.listPullRequests(repo, state: 'all');
    final briefs = [
      for (final p in prs) PrBrief(p.number, p.title, p.headRef, p.isOpen, p.merged),
    ];
    final sup = supersededPrs(briefs);
    final open = prs.where((p) => p.isOpen).toList();
    if (open.isEmpty) return const ToolResult('No open pull requests.');
    return ToolResult(
      open
          .map((p) =>
              '#${p.number} ${p.title} (${p.headRef})${sup.containsKey(p.number) ? '  ⚠ probably superseded by #${sup[p.number]}' : ''}')
          .join('\n'),
    );
  }

  Future<ToolResult> _closePr(Map<String, dynamic> a, ApprovalHandler approve) async {
    final n = _reqInt(a, 'number');
    final reason = _reqStr(a, 'reason');
    final pr = await github.getPullRequest(repo, n);
    if (!pr.isOpen) {
      return ToolResult('PR #$n is already ${pr.merged ? 'merged' : 'closed'}.', isError: true);
    }
    if (!pr.headRef.startsWith('ai/')) {
      return ToolResult(
        'PR #$n comes from branch "${pr.headRef}", not an ai/ branch. Only ai/ PRs can be closed here; tell the user.',
        isError: true,
      );
    }
    final ok = await approve(
      ApprovalRequest(
        branch: pr.headRef,
        commitMessage: 'Close PR #$n "${_oneLine(pr.title, 60)}": $reason',
        changes: const [],
      ),
    );
    if (!ok) {
      return const ToolResult('The user rejected closing it. Do not retry.', isError: true);
    }
    await github.closePullRequest(repo, n);
    try {
      await github.deleteBranch(repo, pr.headRef);
    } on GitHubException {
      // Branch may already be gone.
    }
    state.log('close_pull_request: #$n ($reason)');
    return ToolResult('Closed PR #$n and deleted ${pr.headRef}.');
  }

  /// Earlier PRs about the same thing: a repeat attempt must explain why the
  /// previous ones did not work.
  Future<String> _repeatFixNote(String title) async {
    try {
      final prs = await github.listPullRequests(repo, state: 'all');
      final same = prs.where((p) => similarTitles(p.title, title)).toList();
      if (same.length >= 2) {
        return 'WARNING: ${same.length} earlier PRs are about the same problem '
            '(${same.take(6).map((p) => '#${p.number}').join(', ')}). Read them with '
            'get_pr_diff and explain in the root cause why they did not solve it; do not '
            'repeat a fix that already failed. ';
      }
    } on GitHubException {
      // Optional hint only.
    }
    return '';
  }

  Future<ToolResult> _addScreenshotWorkflow(ApprovalHandler approve) async {
    final branch = _checkedBranch();
    final root = await github.listDirectory(repo, '', ref: branch);
    final kind = ScreenshotWorkflow.kindFor(root.map((e) => e.name));
    if (kind == null) {
      return const ToolResult(
        'This does not look like a Flutter or Gradle Android project (no pubspec.yaml or Gradle files in the root), so no screenshot workflow was added.',
        isError: true,
      );
    }
    return _writeFiles({
      'commit_message': 'Add emulator screenshot workflow',
      'files': [
        {
          'path': ScreenshotWorkflow.path,
          'content': ScreenshotWorkflow.yamlFor(kind),
        },
      ],
    }, approve);
  }

  Future<ToolResult> _explore(Map<String, dynamic> a) async {
    final q = _reqStr(a, 'question').trim();
    final paths = <String>[
      if (a['paths'] is List)
        for (final p in a['paths'] as List)
          if ('$p'.trim().isNotEmpty) '$p'.trim(),
    ].take(8).toList();
    final run = explore;
    if (run == null) {
      return const ToolResult(
        'explore is not available here. Read the files yourself.',
        isError: true,
      );
    }
    final answer = (await run(q, paths)).trim();
    state.log('explore: ${_oneLine(q, 100)} -> ${answer.length} chars');
    return ToolResult(
      answer.isEmpty
          ? 'The helper found nothing conclusive. Read the files yourself.'
          : answer.length > 4000
          ? '${answer.substring(0, 4000)}\n… (cut)'
          : answer,
    );
  }

  ToolResult _updatePlan(Map<String, dynamic> a) {
    try {
      state.taskPlan.update(a['items']);
    } on FormatException catch (e) {
      throw _BadArgs(e.message);
    }
    return ToolResult('Plan saved:\n${state.taskPlan.render()}');
  }

  ToolResult _planTree(Map<String, dynamic> a) {
    final t = state.taskTree;
    try {
      switch (a['action']) {
        case 'set':
          t.set(a['nodes']);
        case 'mark':
          final status = switch (a['status']) {
            'todo' => NodeStatus.todo,
            'doing' => NodeStatus.doing,
            'done' => NodeStatus.done,
            'failed' => NodeStatus.failed,
            _ => throw _BadArgs('"status" must be todo, doing, done or failed.'),
          };
          final hint = t.mark(_reqStr(a, 'id'), status, note: (a['note'] as String?) ?? '');
          return ToolResult('${t.render()}${hint.isEmpty ? '' : '\n$hint'}');
        case 'replan':
          t.replan(_reqStr(a, 'id'), a['children']);
        default:
          throw _BadArgs('"action" must be set, mark or replan.');
      }
    } on FormatException catch (e) {
      throw _BadArgs(e.message);
    }
    return ToolResult('Tree saved:\n${t.render()}');
  }

  Future<ToolResult> _askUser(Map<String, dynamic> a) async {
    final q = _reqStr(a, 'question').trim();
    final raw = a['options'];
    final options = <String>[
      if (raw is List)
        for (final o in raw)
          if ('$o'.trim().isNotEmpty) '$o'.trim(),
    ].take(4).toList();
    if (options.length < 2) {
      throw _BadArgs('"options" needs 2-4 non-empty strings.');
    }
    final ask = askUser;
    if (ask == null) {
      return const ToolResult(
        'The user cannot be asked here. Pick the most likely option, say which one you chose, and continue.',
        isError: true,
      );
    }
    final answer = await ask(q, options);
    if (answer == null || answer.trim().isEmpty) {
      state.log('ask_user: no answer');
      return const ToolResult(
        'The user did not answer. Pick the safest option, say which one, and continue.',
      );
    }
    state.log('ask_user: ${_oneLine(q, 120)} -> ${_oneLine(answer, 80)}');
    return ToolResult('User answered: ${answer.trim()}');
  }

  /// Adds a commit that restores the parent's tree on the working ai/ branch.
  Future<ToolResult> _revertLastCommit(
    Map<String, dynamic> a,
    ApprovalHandler approve,
  ) async {
    final reason = _reqStr(a, 'reason');
    final branch = state.workingBranch;
    if (branch == null || !branch.startsWith('ai/')) {
      return const ToolResult(
        'There is no ai/ working branch in this chat to revert.',
        isError: true,
      );
    }
    final info = await github.headCommitInfo(repo, branch);
    if (info.isBaseCommit) {
      return const ToolResult(
        'The branch has no commit of its own to revert.',
        isError: true,
      );
    }
    final message = 'Revert "${_oneLine(info.message, 70)}"';
    final ok = await approve(
      ApprovalRequest(
        branch: branch,
        commitMessage: '$message ($reason)',
        changes: [
          for (final f in info.files) FileChange(path: f, oldText: '', newText: ''),
        ],
      ),
    );
    if (!ok) {
      return const ToolResult(
        'The user rejected the revert. Do not retry it.',
        isError: true,
      );
    }
    final sha = await github.revertHeadCommit(repo, branch, message);
    state.commitsThisTurn++;
    state.readThisTurn.clear();
    state.log('revert_last_commit: ${info.sha.substring(0, 7)} -> ${sha.substring(0, 7)} ($reason)');
    return ToolResult(
      'Reverted ${info.sha.substring(0, 7)} with commit ${sha.substring(0, 7)} on $branch. Files restored: ${info.files.join(', ')}. Re-read them before editing again.',
    );
  }

  Future<ToolResult> _gitLog(Map<String, dynamic> a) async {
    final path = (a['path'] as String?)?.trim();
    final lines = await github.listCommits(repo, path: path, ref: _ref);
    return ToolResult(lines.isEmpty ? '(no commits)' : lines.join('\n'));
  }

  int? _optInt(Map<String, dynamic> a, String key) {
    final v = a[key];
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  Future<ToolResult> _search(Map<String, dynamic> a) async {
    final q = _reqStr(a, 'query');
    var results = <Map<String, String>>[];
    try {
      results = await github.searchCode(repo, q);
    } on RateLimitException {
      rethrow;
    } on GitHubException {
      // Fall through to the local scan below.
    }
    if (results.isNotEmpty) {
      for (final r in results) {
        if (r['path'] != null) state.markSeen(r['path']!);
      }
      return ToolResult(
        results
            .map((r) => '${r['path']}\n${(r['snippet'] ?? '').trim()}')
            .join('\n\n'),
      );
    }
    // Code search only indexes the default branch and may lag: scan a few files.
    final tree = await github.getTree(repo, ref: _ref);
    final candidates = tree
        .where(
          (e) => !e.isDir && (e.size ?? 0) < 100000 && _looksTextual(e.path),
        )
        .take(60)
        .toList();
    final hits = <String>[];
    final needle = q.toLowerCase();
    for (final c in candidates) {
      if (hits.length >= 15) break;
      final f = await github
          .readFileOrNull(repo, c.path, ref: _ref, maxChars: 100000)
          .catchError((_) => null);
      if (f == null) continue;
      final lines = f.text.split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].toLowerCase().contains(needle)) {
          hits.add('${c.path}:${i + 1}: ${lines[i].trim()}');
          if (hits.length >= 15) break;
        }
      }
    }
    return ToolResult(hits.isEmpty ? 'No matches for "$q".' : hits.join('\n'));
  }

  static bool _looksTextual(String p) => !RegExp(
    r'\.(png|jpe?g|gif|webp|ico|pdf|zip|jar|apk|aab|keystore|jks|ttf|otf|woff2?|mp[34]|lock)$',
    caseSensitive: false,
  ).hasMatch(p);

  // ------------------------------------------------------------- navigation

  /// Source texts of the repo (for symbol navigation), cached in memory and on disk by SHA.
  Future<Map<String, String>> _sourceTexts() async {
    final key = _ref;
    final cached = state.sourceCache;
    if (cached != null && state.sourceCacheRef == key) return cached;
    String? sha;
    try {
      sha = await github.branchSha(repo, key);
      final disk = await loadSourceIndex?.call(sha);
      if (disk != null && disk.isNotEmpty) {
        state.sourceCache = disk;
        state.sourceCacheRef = key;
        return disk;
      }
    } catch (_) {}
    final tree = await github.getTree(repo, ref: key);
    final files = tree
        .where((e) => RepoMap.isSource(e, includeTests: true))
        .take(150);
    final out = <String, String>{};
    for (final f in files) {
      final c = await github
          .readFileOrNull(repo, f.path, ref: key, maxChars: 80000)
          .catchError((_) => null);
      if (c != null) out[f.path] = c.text;
    }
    state.sourceCache = out;
    state.sourceCacheRef = key;
    if (sha != null) {
      try {
        await saveSourceIndex?.call(sha, out);
      } catch (_) {}
    }
    return out;
  }

  Future<ToolResult> _lookupDocs(Map<String, dynamic> a) async {
    final fn = lookupDocs;
    if (fn == null) {
      return const ToolResult(
        'Package docs lookup is not available.',
        isError: true,
      );
    }
    final ecosystem = _reqStr(a, 'ecosystem');
    final name = _reqStr(a, 'name');
    final result = await fn(ecosystem, name);
    return ToolResult(result, isError: result.startsWith('ERROR:'));
  }

  Future<ToolResult> _navigate(
    Map<String, dynamic> a, {
    required bool references,
  }) async {
    final sym = _reqStr(a, 'symbol').trim();
    if (!CodeNav.isIdentifier(sym)) {
      throw _BadArgs('"symbol" must be a single identifier like "AgentLoop".');
    }
    final texts = await _sourceTexts();
    // Files written in this task shadow the repo copy.
    final all = {...texts, ...state.writtenTexts};
    final defs = CodeNav.definitions(sym, all);
    if (!references) {
      return ToolResult(
        defs.isEmpty
            ? 'No declaration of "$sym" found in ${all.length} source files. '
                  'Try search_code.'
            : defs.join('\n'),
      );
    }
    final refs = CodeNav.references(sym, all);
    if (defs.isEmpty && refs.isEmpty) {
      return ToolResult('No uses of "$sym" in ${all.length} source files.');
    }
    return ToolResult(
      'Declared at:\n${defs.isEmpty ? '(not found)' : defs.join('\n')}\n\n'
      'Used at (${refs.length}):\n${refs.isEmpty ? '(none)' : refs.join('\n')}',
    );
  }

  Future<ToolResult> _checkDependencies() async {
    final scan = vulnScan;
    if (scan == null) {
      return const ToolResult('Dependency scan is not available.', isError: true);
    }
    final tree = await github.getTree(repo, ref: _ref);
    final files = tree
        .where((e) => !e.isDir && DepScan.isDepFile(e.path) && (e.size ?? 0) < 1500000)
        .take(12)
        .toList();
    if (files.isEmpty) {
      return const ToolResult('No lockfile or Gradle/requirements file found to scan.');
    }
    final deps = <Dep>{};
    for (final f in files) {
      final c = await github
          .readFileOrNull(repo, f.path, ref: _ref, maxChars: 2000000)
          .catchError((_) => null);
      if (c != null) deps.addAll(DepScan.parse(f.path, c.text));
    }
    if (deps.isEmpty) {
      return ToolResult('Found ${files.map((f) => f.path).join(', ')} but no pinned versions to check.');
    }
    final list = deps.toList();
    final found = await scan(list);
    if (found == null) {
      return const ToolResult(
        'Could not reach the OSV database (offline?). The dependencies were NOT checked; say so in your report.',
        isError: true,
      );
    }
    return ToolResult(DepScan.render(found, list.length));
  }

  // ------------------------------------------------------------------- write

  Future<ToolResult> _createBranch(Map<String, dynamic> a) async {
    var slug = _reqStr(a, 'name')
        .toLowerCase()
        .replaceFirst(RegExp(r'^ai/'), '')
        .replaceAll(' ', '-')
        .replaceAll(_branchSlug, '-')
        .replaceAll(RegExp(r'-{2,}'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    if (slug.isEmpty) slug = 'task';
    if (slug.length > 40) slug = slug.substring(0, 40);
    var name = 'ai/$slug';
    var i = 2;
    while (await github.branchExists(repo, name)) {
      name = 'ai/$slug-${i++}';
    }
    await github.createBranch(repo, name);
    state.workingBranch = name;
    return ToolResult(
      'Created branch "$name" from ${repo.defaultBranch}. '
      'All writes now go to this branch.',
    );
  }

  String _checkedBranch() {
    final b = state.workingBranch;
    if (b == null) {
      throw GitHubException('No working branch yet. Call create_branch first.');
    }
    if (b == repo.defaultBranch) throw ProtectedBranchException(b);
    return b;
  }

  Future<ToolResult> _writeFiles(
    Map<String, dynamic> a,
    ApprovalHandler approve,
  ) async {
    final branch = _checkedBranch();
    final raw = a['files'];
    if (raw is! List || raw.isEmpty) {
      throw _BadArgs('"files" must be a non-empty array of {path, content}.');
    }
    final message = (a['commit_message'] as String?)?.trim().isNotEmpty == true
        ? (a['commit_message'] as String).trim()
        : 'Update files';
    final changes = <FileChange>[];
    final overwriteWarnings = <String>[];
    for (final item in raw) {
      if (item is! Map ||
          item['path'] is! String ||
          item['content'] is! String) {
        throw _BadArgs('Each file needs string "path" and "content".');
      }
      final path = _normalize(item['path'] as String);
      final content = item['content'] as String;
      final old = await github.readFileOrNull(
        repo,
        path,
        ref: branch,
        maxChars: 2000000,
      );
      if (old != null &&
          old.text != content &&
          !state.allowLargeChange &&
          lineCount(old.text) > maxRewriteLines) {
        final rejected = _softGuard(
          '$path|soft',
          'Rejected: "$path" already exists (${lineCount(old.text)} lines) and '
          'create_or_update_files would overwrite all of it. Use edit_file with '
          'small old_text/new_text patches instead. Only new files or tiny files '
          'may be written whole.',
          overwriteWarnings,
        );
        if (rejected != null) return ToolResult(rejected, isError: true);
      }
      changes.add(FileChange(path: path, oldText: old?.text, newText: content));
    }
    return _commitChanges(
      branch,
      changes,
      message,
      approve,
      warnings: overwriteWarnings,
    );
  }

  /// Lines above which an existing file may not be overwritten whole.
  static const maxRewriteLines = 60;

  /// Share of an existing file a small task may remove.
  static const maxRemovedRatio = 0.3;

  /// Some models send a single edit as top-level old_text/new_text, an
  /// `edit` object, or `edits` as a JSON string. Normalise to `edits: [..]`.
  static Map<String, dynamic> _coerceEditArgs(Map<String, dynamic> a) {
    Map<String, dynamic> fix(Map<String, dynamic> m) {
      final raw = m['edits'];
      if (raw is List && raw.isNotEmpty) return m;
      final out = Map<String, dynamic>.of(m);
      if (raw is String) {
        try {
          final j = jsonDecode(raw);
          if (j is List && j.isNotEmpty) {
            out['edits'] = j;
            return out;
          }
        } catch (_) {}
      }
      if (raw is Map) {
        out['edits'] = [raw];
        return out;
      }
      final single = m['edit'] ?? m['change'];
      if (single is Map) {
        out['edits'] = [single];
        return out;
      }
      final o = m['old_text'] ?? m['old'] ?? m['search'];
      final n = m['new_text'] ?? m['new'] ?? m['replace'];
      if (o is String && n is String) {
        out['edits'] = [
          {'old_text': o, 'new_text': n},
        ];
      }
      return out;
    }

    final out = fix(a);
    final files = out['files'];
    if (files is List) {
      out['files'] = [
        for (final f in files)
          if (f is Map) fix(Map<String, dynamic>.from(f)) else f,
      ];
    }
    return out;
  }

  Future<ToolResult> _editFile(
    Map<String, dynamic> a,
    ApprovalHandler approve,
  ) async {
    final branch = _checkedBranch();
    // One call may patch several files (fewer model requests per task).
    a = _coerceEditArgs(a);
    final targets = <({String path, Object? edits})>[];
    if (a['files'] is List && (a['files'] as List).isNotEmpty) {
      for (final f in a['files'] as List) {
        if (f is! Map || f['path'] is! String) {
          throw _BadArgs('Each item of "files" needs "path" and "edits".');
        }
        targets.add((path: f['path'] as String, edits: f['edits']));
      }
    } else {
      targets.add((path: _reqStr(a, 'path'), edits: a['edits']));
    }
    final message = (a['commit_message'] as String?)?.trim().isNotEmpty == true
        ? (a['commit_message'] as String).trim()
        : 'Update ${targets.map((t) => t.path).join(', ')}';
    final changes = <FileChange>[];
    final errors = <String>[];
    for (final t in targets) {
      final path = _normalize(t.path);
      final raw = t.edits;
      if (raw is! List || raw.isEmpty) {
        throw _BadArgs('"edits" must be a non-empty array of {old_text, new_text}.');
      }
      final edits = <Map<String, String>>[];
      for (final e in raw) {
        if (e is! Map || e['old_text'] is! String || e['new_text'] is! String) {
          throw _BadArgs('Each edit needs string "old_text" and "new_text".');
        }
        edits.add({
          'old_text': e['old_text'] as String,
          'new_text': e['new_text'] as String,
        });
      }
      final old = await github.readFileOrNull(
        repo,
        path,
        ref: branch,
        maxChars: 2000000,
      );
      if (old == null) {
        errors.add('File "$path" does not exist on $branch. Use create_or_update_files for new files.');
        continue;
      }
      try {
        final updated = applyEdits(old.text, edits);
        changes.add(FileChange(path: path, oldText: old.text, newText: updated));
      } on EditFailure catch (e) {
        state.failedEdits[path] = e.message;
        errors.add('${e.message} ($path) The PR cannot be opened until this edit is fixed.');
      }
    }
    if (errors.isNotEmpty) {
      // All-or-nothing: nothing is committed when any patch failed.
      return ToolResult(
        '${errors.join('\n')}${changes.isEmpty ? '' : '\nNothing was committed (all-or-nothing); fix and resend every edit.'}',
        isError: true,
      );
    }
    return _commitChanges(branch, changes, message, approve);
  }

  /// First time a soft limit fires it returns [message] (reject, the model
  /// usually fixes it). A repeat for the same file adds it to [warnings] so the
  /// user can allow it once on the approval card.
  String? _softGuard(String key, String message, List<String> warnings) {
    if (state.guardStrikes.add(key)) return message;
    warnings.add(message);
    return null;
  }

  /// Shared pipeline: secret scan, no-op check, size / deletion / removed
  /// symbol guards, approval, commit.
  Future<ToolResult> _commitChanges(
    String branch,
    List<FileChange> changes,
    String message,
    ApprovalHandler approve, {
    List<String> warnings = const [],
  }) async {
    final guardWarnings = [...warnings];
    final findings = <SecretFinding>[];
    for (final c in changes) {
      if (c.newText != null) findings.addAll(SecretScanner.scan(c.path, c.newText!));
    }
    if (findings.isNotEmpty) {
      return ToolResult(
        'Blocked: possible secrets detected (${findings.join(', ')}). '
        'Remove the credentials (use env vars or GitHub secrets) and try again.',
        isError: true,
      );
    }
    final unchanged = changes.where((c) => c.oldText == c.newText).length;
    if (unchanged == changes.length) {
      return const ToolResult('No changes: files already have this content.');
    }
    if (!state.allowLargeChange) {
      for (final c in changes) {
        final o = c.oldText;
        if (o == null || c.newText == null || o == c.newText) continue;
        if (lineCount(o) >= 40 && removedRatio(o, c.diff) > maxRemovedRatio) {
          final msg =
              'Rejected: this change removes ${c.diff.removed} of ${lineCount(o)} '
              'lines of "${c.path}" (over ${(maxRemovedRatio * 100).round()}%). '
              'That is too much for a small task. Make a smaller patch with edit_file '
              'that keeps the existing code.';
          final rejected = _softGuard('${c.path}|soft', msg, guardWarnings);
          if (rejected != null) return ToolResult(rejected, isError: true);
        }
      }
    }
    for (final c in changes) {
      final problem = testFileProblem(
        path: c.path,
        oldText: c.oldText,
        newText: c.newText,
        wasRead: state.readPaths.contains(normalizePath(c.path)),
        allowRemoval: state.allowTestRemoval,
      );
      if (problem != null) {
        state.log('guard: $problem');
        return ToolResult(problem, isError: true);
      }
      final o = c.oldText;
      final n = c.newText;
      if (o != null && looksLikeTestFile(c.path) && (n == null || testCount(n) < testCount(o))) {
        state.testsShrunk = true;
      }
    }
    final broken = await _removedSymbolsStillUsed(changes);
    if (broken.isNotEmpty) {
      return ToolResult(
        'Rejected: you removed or renamed declarations that are still used '
        '(this would break the build):\n${broken.join('\n')}\n'
        'Keep them, or update every user in the same commit.',
        isError: true,
      );
    }
    for (final c in changes) {
      final n = c.newText;
      if (n == null || c.oldText == n) continue;
      final problem = syntaxProblem(c.path, c.oldText, n);
      if (problem != null) {
        return ToolResult(
          'Rejected: $problem Fix the edit so the file stays valid.',
          isError: true,
        );
      }
    }
    for (final c in changes) {
      final n = c.newText;
      if (n == null || c.oldText == n || !isBuildFile(c.path)) continue;
      final dep = dependencyChangeProblem(
        path: c.path,
        diff: c.diff,
        ciErrors: state.ciErrors,
        plan: state.plan,
        userAsked: state.allowDependencyChange || state.allowLargeChange,
        isNewFile: c.oldText == null,
      );
      if (dep != null) {
        final rejected = _softGuard('${c.path}|soft', dep, guardWarnings);
        if (rejected != null) return ToolResult(rejected, isError: true);
      }
      final check = versionExists;
      if (check != null) {
        final oldDeps = c.oldText == null
            ? <String>{}
            : extractDeps(c.path, c.oldText!).map((d) => d.toString()).toSet();
        for (final d in extractDeps(c.path, n)) {
          if (oldDeps.contains(d.toString())) continue;
          if (await check(d) == false) {
            return ToolResult(
              'Rejected: version ${d.version} of ${d.name} does not exist in the '
              'public registries (Maven Central / Google / Gradle Plugin Portal / '
              'pub.dev). Do not guess versions: keep the current one or use a '
              'version you can see in the repo.',
              isError: true,
            );
          }
        }
      }
    }
    final undefined = await _undefinedIdentifiers(changes);
    if (undefined.isNotEmpty) {
      return ToolResult(
        'Rejected: the new code uses names that are not defined or imported '
        'anywhere (it will not compile):\n${undefined.join('\n')}\n'
        'Define them (in the same commit), or use names that exist.',
        isError: true,
      );
    }
    final outOfScope = [
      for (final c in changes)
        if (c.oldText != null && c.oldText != c.newText && !_inScope(c.path))
          c.path,
    ];
    final request = ApprovalRequest(
      branch: branch,
      commitMessage: message,
      changes: changes,
      outOfScope: outOfScope,
      guardWarnings: guardWarnings,
    );
    final approved = await approve(request);
    _logApproval(request, approved);
    if (!approved) {
      return const ToolResult(
        'The user rejected this change. Do not retry the same change; ask what to adjust.',
        isError: true,
      );
    }
    state.readThisTurn.clear();
    for (final c in changes) {
      state.markSeen(c.path);
    }
    final sha = await github.commitFiles(
      repo,
      branch,
      changes.map((c) => FileWrite(c.path, c.newText)).toList(),
      message,
    );
    state.commitsThisTurn++;
    for (final c in changes) {
      state.committedPaths.add(c.path);
      state.failedEdits.remove(c.path);
      final t = c.newText;
      if (t != null) {
        state.writtenTexts[c.path] = t;
        if (state.writtenTexts.length > 80) {
          state.writtenTexts.remove(state.writtenTexts.keys.first);
        }
      }
    }
    return ToolResult(
      'Committed ${changes.length} file(s) to $branch (${sha.substring(0, 7)}). '
      'Not verified yet: this does not prove the code compiles; use check_branch_ci.',
    );
  }

  /// New names used by edits of existing files that are defined nowhere.
  Future<List<String>> _undefinedIdentifiers(List<FileChange> changes) async {
    final out = <String>[];
    var searches = 0;
    for (final c in changes) {
      final o = c.oldText, n = c.newText;
      if (o == null || n == null || o == n) continue;
      final elsewhere = [
        for (final e in state.writtenTexts.entries)
          if (e.key != c.path) e.value,
        for (final other in changes)
          if (other.path != c.path && other.newText != null) other.newText!,
      ];
      for (final name in undeclaredNewIdentifiers(o, n, elsewhere: elsewhere)) {
        var known = false;
        if (searches++ < 6) {
          try {
            final hits = await github.searchCode(repo, name);
            known = hits.any(
              (h) => (h['snippet'] ?? '').isEmpty || mentionsWord(h['snippet']!, name),
            );
          } catch (_) {
            known = true; // search unavailable: do not block on a guess
          }
        } else {
          known = true;
        }
        if (!known) out.add('- "$name" in ${c.path}');
      }
    }
    return out;
  }

  /// Declarations removed by [changes] that other code still refers to.
  Future<List<String>> _removedSymbolsStillUsed(List<FileChange> changes) async {
    final inCommit = {for (final c in changes) c.path};
    final out = <String>[];
    var checked = 0;
    for (final c in changes) {
      final o = c.oldText;
      if (o == null || o == c.newText) continue;
      for (final name in removedSymbols(o, c.newText)) {
        if (checked++ >= 6) return out;
        final users = <String>{};
        for (final other in changes) {
          final t = other.newText;
          if (t != null && mentionsWord(t, name)) users.add(other.path);
        }
        try {
          final hits = await github.searchCode(repo, name);
          for (final h in hits) {
            final path = h['path'] ?? '';
            if (inCommit.contains(path)) continue;
            final snip = h['snippet'] ?? '';
            if (snip.isEmpty || mentionsWord(snip, name)) users.add(path);
          }
        } catch (_) {
          // Search is best effort (rate limits, indexing delay).
        }
        if (users.isNotEmpty) {
          out.add('- "$name" (from ${c.path}) is still used in: ${users.take(5).join(', ')}');
        }
      }
    }
    return out;
  }

  Future<ToolResult> _deleteFile(
    Map<String, dynamic> a,
    ApprovalHandler approve,
  ) async {
    final branch = _checkedBranch();
    final path = _normalize(_reqStr(a, 'path'));
    final old = await github.readFileOrNull(
      repo,
      path,
      ref: branch,
      maxChars: 2000000,
    );
    if (old == null) {
      return ToolResult('File "$path" does not exist.', isError: true);
    }
    final message = (a['commit_message'] as String?)?.trim().isNotEmpty == true
        ? (a['commit_message'] as String).trim()
        : 'Delete $path';
    final delChange = FileChange(path: path, oldText: old.text, newText: null);
    final broken = await _removedSymbolsStillUsed([delChange]);
    if (broken.isNotEmpty) {
      return ToolResult(
        'Rejected: deleting "$path" removes declarations that are still used '
        '(this would break the build):\n${broken.join('\n')}',
        isError: true,
      );
    }
    final request = ApprovalRequest(
      branch: branch,
      commitMessage: message,
      changes: [delChange],
    );
    final approved = await approve(request);
    _logApproval(request, approved);
    if (!approved) {
      return const ToolResult('The user rejected the deletion.', isError: true);
    }
    state.readThisTurn.clear();
    final sha = await github.commitFiles(repo, branch, [
      FileWrite(path, null),
    ], message);
    state.commitsThisTurn++;
    return ToolResult('Deleted $path on $branch (${sha.substring(0, 7)}).');
  }

  void _logApproval(ApprovalRequest r, bool approved) {
    if (r.isRisky) state.riskyThisTurn = true;
    state.log(
      'approval ${approved ? 'GRANTED' : 'REJECTED'}: ${r.changes.length} file(s) '
      '+${r.totalAdded}/-${r.totalRemoved}'
      '${r.riskReasons.isEmpty ? '' : ', guard warnings: ${r.riskReasons.join(', ')}'}'
      '${r.outOfScope.isEmpty ? '' : ', unread files: ${r.outOfScope.join(', ')}'}',
    );
  }

  bool _inScope(String path) {
    final p = normalizePath(path);
    if (state.seenPaths.contains(p)) return true;
    final plan = state.plan;
    if (plan.isEmpty) return false;
    return plan.contains(p) || plan.contains(p.split('/').last);
  }

  Future<ToolResult> _checkCi(Map<String, dynamic> a) async {
    final branch = _checkedBranch();
    final wait = ((a['wait_seconds'] as num?)?.toInt() ?? 0).clamp(0, 60);
    final deadline = DateTime.now().add(Duration(seconds: wait));
    var ci = await _branchCi(branch);
    while (ci == CiState.pending && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(pollInterval);
      ci = await _branchCi(branch);
    }
    return ToolResult(switch (ci) {
      CiState.success => state.testsShrunk
          ? 'CI passed on $branch, BUT this run removed or reduced tests, so a '
              'green CI is NOT proof the change works. Restore the tests and say '
              'so plainly in your report.'
          : 'CI passed on $branch.',
      CiState.failure =>
        'CI FAILED on $branch. Use list_workflows/get_run_status/get_run_logs to find the failing step, fix it, then check again.',
      CiState.pending =>
        'CI is still running on $branch. Call check_branch_ci again with wait_seconds.',
      CiState.none => state.platformScope == PlatformScope.any
          ? 'No CI checks exist for $branch yet (the workflows may only run on pull requests).'
          : 'No ${platformLabel(state.platformScope)} CI ran for $branch (workflows of other platforms are ignored for this task). '
              'Add ${_scopeWorkflowHint()} or run an existing one with run_workflow.',
    });
  }

  /// Does a workflow run count as evidence for the task's platform?
  bool _runInScope(WorkflowRunInfo r) => workflowMatchesScope(
    state.platformScope,
    classifyWorkflow(r.name, r.path),
  );

  /// CI state of [branch]. With a platform scope only that platform's (and
  /// platform-neutral) workflow runs count; other platforms' CI is ignored.
  Future<CiState> _branchCi(String branch) async {
    if (state.platformScope == PlatformScope.any) {
      return github.ciState(repo, await github.branchSha(repo, branch));
    }
    final runs = await github.listRuns(repo, branch: branch, perPage: 30);
    final latest = <String, WorkflowRunInfo>{};
    for (final r in runs.where(_runInScope)) {
      latest.putIfAbsent(r.name, () => r); // newest first
    }
    if (latest.isEmpty) return CiState.none;
    if (latest.values.any((r) => r.isFailure || r.conclusion == 'cancelled')) {
      return CiState.failure;
    }
    if (latest.values.any((r) => !r.isCompleted)) return CiState.pending;
    return CiState.success;
  }

  String _misplacedHint() => state.misplacedWorkflows.isEmpty
      ? ''
      : 'NOTE: the repo already has workflow file(s) in the WRONG place: '
          '${state.misplacedWorkflows.join(', ')}. GitHub only runs files under .github/workflows/, so '
          'they never ran. read_file it, then create the same workflow under .github/workflows/ '
          'with a workflow_dispatch trigger and push/pull_request triggers, instead of writing a new one from scratch. ';

  String _scopeWorkflowHint() => _misplacedHint() + (state.platformScope == PlatformScope.android
      ? 'a workflow $androidWorkflowPath (triggers: push on ai/** and workflow_dispatch) '
          'that runs `gradle assembleDebug` and `assembleRelease`. Template:\n$androidWorkflowTemplate'
      : 'a CI workflow for ${platformLabel(state.platformScope)} with push and workflow_dispatch triggers');

  Future<ToolResult> _openPr(Map<String, dynamic> a) async {
    final branch = _checkedBranch();
    final title = _reqStr(a, 'title');
    final body = (a['body'] as String?) ?? '';
    if (state.failedEdits.isNotEmpty) {
      return ToolResult(
        'Cannot open the PR: these edits FAILED and are missing from the branch: '
        '${state.failedEdits.keys.join(', ')}. Re-read each file and redo the edit '
        'with edit_file. If you cannot, tell the user the work is incomplete '
        'instead of opening a PR that claims it is done. The PR description '
        'must only describe changes that are really in the diff.',
        isError: true,
      );
    }
    if (await github.aheadBy(repo, branch) == 0) {
      return const ToolResult(
        'The branch has no commits yet; commit changes first.',
        isError: true,
      );
    }
    final claimed = filesClaimedButNotChanged('$title\n$body', state.committedPaths);
    if (claimed.isNotEmpty && !state.claimsChecked) {
      state.claimsChecked = true;
      return ToolResult(
        'The PR title/description names files that are NOT in this branch\'s changes: '
        '${claimed.join(', ')}. Files really changed: ${state.committedPaths.join(', ')}. '
        'Either make those changes (edit_file) or rewrite the description so it only '
        'describes what was actually committed, then call open_pull_request again.',
        isError: true,
      );
    }
    if (state.requireRootCause &&
        !state.rootCauseGateShown &&
        !hasRootCause(body)) {
      state.rootCauseGateShown = true;
      return ToolResult('${await _repeatFixNote(title)}$rootCauseMessage', isError: true);
    }
    if (state.requireTest &&
        !state.testGateShown &&
        !touchesTests(state.committedPaths)) {
      state.testGateShown = true;
      return const ToolResult(testFirstMessage, isError: true);
    }
    final gate = await _buildGate(branch);
    if (gate != null) return gate;
    final changedList = state.committedPaths.isEmpty
        ? ''
        : '\n\n**Files changed:** ${state.committedPaths.map((p) => '`$p`').join(', ')}'
            '${claimed.isEmpty ? '' : '\n\n⚠️ The description above mentions files that are not part of this PR: ${claimed.join(', ')}.'}';
    final withFiles = '$body$changedList';
    final repro = state.repro;
    final withRepro = repro == null ? withFiles : '$withFiles\n\n**Fix evidence:** ${repro.prLine()}';
    final verified = state.verification.isEmpty
        ? withRepro
        : '$withRepro\n\n**Verification:** ${state.verification}';
    final fullBody = state.attachTrace && state.trace.isNotEmpty
        ? '$verified\n\n<details><summary>RepoPilot run trace</summary>\n\n```\n'
            '${Supervisor.renderTrace(state.trace, maxChars: 5000)}\n```\n\n</details>'
        : verified;
    final pr = await github.openPullRequest(
      repo,
      title: title,
      body: fullBody,
      head: branch,
    );
    state.openPrNumber = pr.number;
    return ToolResult('Opened PR #${pr.number}: ${pr.url}');
  }

  /// Mandatory build gate: a PR is only opened after CI built the branch,
  /// unless CI is absent (then the PR says it is unverified) or the default
  /// branch fails the same way (not this change's fault).
  Future<ToolResult?> _buildGate(String branch) async {
    CiState ci;
    try {
      ci = await _branchCi(branch);
      final deadline = DateTime.now().add(const Duration(seconds: 55));
      while (ci == CiState.pending && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(pollInterval);
        ci = await _branchCi(branch);
      }
    } on GitHubException {
      state.verification = 'Not verified: CI status could not be read.';
      return null;
    }
    switch (ci) {
      case CiState.success:
        state.verification = state.platformScope == PlatformScope.any
            ? '✅ CI built and tested this branch and passed.'
            : '✅ ${platformLabel(state.platformScope)} CI built and tested this branch and passed '
                '(other platforms are out of scope for this task).';
        return null;
      case CiState.pending:
        return const ToolResult(
          'Build gate: CI is still running on the branch. Call check_branch_ci '
          'with wait_seconds, then open the PR when it passes.',
          isError: true,
        );
      case CiState.failure:
        final ctx = await _failureContext(branch);
        if (ctx.errors.isNotEmpty) state.ciErrors = ctx.errors.join('\n');
        final errBlock = ctx.errors.isEmpty
            ? ''
            : '\nFIRST ERRORS on the branch (fix the first one; never guess):\n'
                '${ctx.errors.map((e) => '- $e').join('\n')}';
        if (ctx.regression != null) {
          state.gateFailures++;
          return ToolResult(
            'Build gate: your change made the build WORSE. ${ctx.regression}$errBlock\n'
            'Undo the dependency/plugin/version/setup changes (restore the original '
            'text with edit_file) and fix only the source error.',
            isError: true,
          );
        }
        if (ctx.baseline != null) {
          state.baselineBroken = ctx.baseline;
          state.verification =
              '⚠️ CI fails on this branch, but it was already failing on '
              '${repo.defaultBranch} before this change: ${ctx.baseline}. This change is NOT verified by a build.';
          return null;
        }
        state.gateFailures++;
        if (state.gateFailures > maxAutoFixAttempts) {
          return ToolResult(
            'Build gate: CI keeps failing after several fix attempts. Do NOT open '
            'the PR. Tell the user exactly which step fails and stop.$errBlock',
            isError: true,
          );
        }
        return ToolResult(
          'Build gate: CI is failing on the branch (attempt ${state.gateFailures}/$maxAutoFixAttempts). '
          'Fix the FIRST error below with edit_file (no dependency or version '
          'changes unless the error names them), wait for CI (check_branch_ci) and only then open the PR.$errBlock',
          isError: true,
        );
      case CiState.none:
        if (state.platformScope != PlatformScope.any) {
          state.scopeGateRefusals++;
          if (state.scopeGateRefusals <= 4) {
            return ToolResult(
              'Build gate: no ${platformLabel(state.platformScope)} CI ran for this branch, '
              'and this task is limited to ${platformLabel(state.platformScope)} (CI of other '
              'platforms is ignored, do NOT touch it). Do not open a PR without a build: '
              'if a ${platformLabel(state.platformScope)} workflow exists, run it with run_workflow '
              'on this branch; otherwise add ${_scopeWorkflowHint()}'
              'Commit it to this branch, then call check_branch_ci with wait_seconds and fix the '
              'FIRST error before opening the PR.',
              isError: true,
            );
          }
          state.verification =
              '⚠️ No ${platformLabel(state.platformScope)} CI could be run on this branch: the change is NOT verified by a build.';
          return null;
        }
        if (!state.ciHintGiven) {
          state.ciHintGiven = true;
          return ToolResult(
            'Build gate: no CI ran for this branch. ${_misplacedHint()}If the repo has a workflow with '
            'workflow_dispatch, run it with run_workflow on this branch and wait with '
            'get_run_status; otherwise call open_pull_request again to proceed (the PR '
            'will be marked as NOT verified).',
            isError: true,
          );
        }
        state.verification =
            '⚠️ No CI ran on this branch: the change is NOT verified by a build.';
        return null;
    }
  }

  /// Compares the failing branch run with the default branch's: same errors
  /// (baseline, not this change's fault), or an EARLIER failing stage
  /// (regression: e.g. plugin resolution fails where main reached compile).
  Future<({List<String> errors, String? baseline, String? regression})>
  _failureContext(String branch) async {
    List<String> mineErrors = const [];
    try {
      final mine = (await github.listRuns(repo, branch: branch, perPage: 10))
          .where((r) => r.isCompleted && _runInScope(r))
          .toList();
      if (mine.isEmpty || !mine.first.isFailure) {
        return (errors: mineErrors, baseline: null, regression: null);
      }
      mineErrors = await github.failingErrors(repo, mine.first.id);
      final main = (await github.listRuns(
        repo,
        branch: repo.defaultBranch,
        perPage: 10,
      )).where((r) => r.isCompleted && _runInScope(r)).toList();
      if (main.isEmpty || !main.first.isFailure || main.first.name != mine.first.name) {
        return (errors: mineErrors, baseline: null, regression: null);
      }
      final mainErrors = await github.failingErrors(repo, main.first.id);
      if (mineErrors.isEmpty || mainErrors.isEmpty) {
        return (errors: mineErrors, baseline: null, regression: null);
      }
      final sm = buildStage(mineErrors), sd = buildStage(mainErrors);
      if (sm < sd) {
        return (
          errors: mineErrors,
          baseline: null,
          regression:
              '${repo.defaultBranch} fails at stage ${_stageName(sd)} '
              '(${mainErrors.first}) but this branch dies EARLIER at ${_stageName(sm)}.',
        );
      }
      final mainSet = mainErrors.map(normalizeError).toSet();
      final fresh = mineErrors
          .where((e) => !mainSet.contains(normalizeError(e)))
          .toList();
      if (fresh.isEmpty) {
        return (
          errors: mineErrors,
          baseline: 'same errors as ${repo.defaultBranch}: ${mainErrors.first}',
          regression: null,
        );
      }
      return (errors: fresh, baseline: null, regression: null);
    } catch (_) {
      return (errors: mineErrors, baseline: null, regression: null);
    }
  }

  static String _stageName(int s) => switch (s) {
    1 => 'setup / dependency or plugin resolution',
    2 => 'compile',
    _ => 'tests / packaging',
  };

  String _normalize(String path) {
    final p = path.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    if (p.isEmpty || p.split('/').contains('..') || p.startsWith('.git/')) {
      throw _BadArgs('Invalid path "$path".');
    }
    return p;
  }

  // ----------------------------------------------------------------- actions

  Future<ToolResult> _listWorkflows() async {
    final wfs = await github.listWorkflows(repo);
    if (wfs.isEmpty) return const ToolResult('No workflows found.');
    return ToolResult(
      wfs.map((w) => '${w.fileName} - ${w.name} (${w.state})').join('\n'),
    );
  }

  Future<ToolResult> _runWorkflow(Map<String, dynamic> a) async {
    final wf = _reqStr(a, 'workflow');
    final ref = (a['ref'] as String?)?.trim().isNotEmpty == true
        ? a['ref'] as String
        : _ref;
    final inputs = a['inputs'] is Map
        ? Map<String, dynamic>.from(a['inputs'] as Map)
        : <String, dynamic>{};
    final started = DateTime.now().toUtc().subtract(const Duration(seconds: 5));
    await github.dispatchWorkflow(repo, wf, ref, inputs);
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(pollInterval);
      final runs = await github.listRuns(
        repo,
        branch: ref,
        event: 'workflow_dispatch',
        perPage: 5,
      );
      final fresh = runs.where(
        (r) => r.createdAt != null && r.createdAt!.isAfter(started),
      );
      if (fresh.isNotEmpty) {
        final r = fresh.first;
        return ToolResult(
          'Triggered "$wf" on $ref. run_id=${r.id} status=${r.status}',
        );
      }
    }
    return ToolResult(
      'Triggered "$wf" on $ref, but the run id is not visible yet. '
      'Use list runs later.',
    );
  }

  Future<ToolResult> _runStatus(Map<String, dynamic> a) async {
    final id = _reqInt(a, 'run_id');
    final wait = ((a['wait_seconds'] as num?)?.toInt() ?? 0).clamp(0, 60);
    final deadline = DateTime.now().add(Duration(seconds: wait));
    var run = await github.getRun(repo, id);
    while (!run.isCompleted && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(pollInterval);
      run = await github.getRun(repo, id);
    }
    var note = '';
    if (run.isFailure) {
      state.failedRunObservations++;
      if (state.failedRunObservations > maxAutoFixAttempts) {
        note =
            '\nAUTO-FIX LIMIT REACHED ($maxAutoFixAttempts attempts). '
            'Stop retrying and report what is failing to the user.';
      } else {
        note =
            '\nAuto-fix attempt ${state.failedRunObservations}/$maxAutoFixAttempts: '
            'read the logs with get_run_logs, fix, commit, and re-run.';
      }
    }
    var analysis = '';
    if (run.isCompleted && run.conclusion != 'success') {
      analysis = '\n${await _ciAnalysis(run)}';
    }
    return ToolResult(
      'run ${run.id} "${run.name}": status=${run.status} '
      'conclusion=${run.conclusion ?? '-'} branch=${run.branch}$note$analysis',
    );
  }

  Future<ToolResult> _runLogs(Map<String, dynamic> a) async {
    final id = _reqInt(a, 'run_id');
    String head = '';
    try {
      head = '${await _ciAnalysis(await github.getRun(repo, id))}\n\n';
      final errs = await github.failingErrors(repo, id);
      if (errs.isNotEmpty) state.ciErrors = errs.join('\n');
    } catch (_) {}
    return ToolResult('$head${await github.failingLogTail(repo, id)}');
  }

  /// Failed step, steps that never ran, and whether the default branch fails
  /// the same workflow too (then the branch is not to blame).
  Future<String> _ciAnalysis(WorkflowRunInfo run) async {
    final out = <String>[];
    try {
      final a = analyzeJobs(await github.listJobs(repo, run.id));
      if (a.isNotEmpty) out.add(a);
    } catch (_) {}
    if (run.branch != repo.defaultBranch) {
      try {
        final main = (await github.listRuns(
          repo,
          branch: repo.defaultBranch,
          perPage: 10,
        )).where((r) => r.name == run.name && r.isCompleted).toList();
        if (main.isNotEmpty) {
          final m = main.first;
          out.add(
            '${repo.defaultBranch} latest "${run.name}" run: ${m.conclusion}'
            '${m.isFailure ? ' - ${repo.defaultBranch} ALSO FAILS, so this failure may be pre-existing and not caused by this branch.' : ''}',
          );
        }
      } catch (_) {}
    }
    return out.join('\n');
  }

  Future<ToolResult> _remember(Map<String, dynamic> a) async {
    final note = _reqStr(a, 'note');
    await notes.append(repo.fullName, note);
    return const ToolResult('Saved to repo notes.');
  }
}

class _BadArgs implements Exception {
  _BadArgs(this.message);
  final String message;
}

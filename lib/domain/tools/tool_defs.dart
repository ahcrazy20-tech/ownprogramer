import '../llm/llm_provider.dart';

Map<String, dynamic> _obj(
  Map<String, dynamic> props, [
  List<String> required = const [],
]) => {
  'type': 'object',
  'properties': props,
  if (required.isNotEmpty) 'required': required,
};

Map<String, dynamic> _str(String d) => {'type': 'string', 'description': d};

/// Tool names, shared between definitions, executor and UI.
class ToolNames {
  static const listFiles = 'list_files';
  static const readFile = 'read_file';
  static const searchCode = 'search_code';
  static const findReferences = 'find_references';
  static const goToDefinition = 'go_to_definition';
  static const checkDependencies = 'check_dependencies';
  static const lookupPackageDocs = 'lookup_package_docs';
  static const createOrUpdateFiles = 'create_or_update_files';
  static const editFile = 'edit_file';
  static const deleteFile = 'delete_file';
  static const createBranch = 'create_branch';
  static const openPullRequest = 'open_pull_request';
  static const listWorkflows = 'list_workflows';
  static const runWorkflow = 'run_workflow';
  static const getRunStatus = 'get_run_status';
  static const getRunLogs = 'get_run_logs';
  static const remember = 'remember';
  static const checkBranchCi = 'check_branch_ci';
  static const readFiles = 'read_files';
  static const fileOutline = 'file_outline';
  static const getPrDiff = 'get_pr_diff';
  static const listPrComments = 'list_pr_comments';
  static const gitLog = 'git_log';
  static const think = 'think';
  static const explore = 'explore';
  static const addScreenshotWorkflow = 'add_screenshot_workflow';
  static const updatePlan = 'update_plan';
  static const askUser = 'ask_user';
  static const revertLastCommit = 'revert_last_commit';

  static const writes = {createOrUpdateFiles, editFile, deleteFile};

  /// Tools the read-only explorer sub-agent may use.
  static const readOnly = {
    listFiles,
    readFile,
    readFiles,
    searchCode,
    findReferences,
    goToDefinition,
    fileOutline,
    gitLog,
    think,
  };
}

/// All worker tools, defined once. Providers adapt this list to their format.
final List<ToolSpec> workerTools = [
  ToolSpec(
    ToolNames.listFiles,
    'List files and folders in a directory of the repo.',
    _obj({'path': _str('Directory path, "" or "/" for the root.')}),
  ),
  ToolSpec(
    ToolNames.readFile,
    'Read a text file. Large files are truncated: pass start_line/end_line (1-based) '
    'to read only the part you need. Do not re-read a file you already read this turn.',
    _obj(
      {
        'path': _str('File path'),
        'start_line': {
          'type': 'integer',
          'description': 'First line to return (optional)',
        },
        'end_line': {
          'type': 'integer',
          'description': 'Last line to return (optional)',
        },
      },
      ['path'],
    ),
  ),
  ToolSpec(
    ToolNames.searchCode,
    'Search code in the repository for a text query.',
    _obj({'query': _str('Text to search for')}, ['query']),
  ),
  ToolSpec(
    ToolNames.findReferences,
    'List every place a symbol (class, function, field) is used in the repo, '
    'with file:line. Use it BEFORE renaming, removing or changing the signature '
    'of anything, to see what else breaks.',
    _obj({'symbol': _str('Exact identifier, e.g. "AgentLoop"')}, ['symbol']),
  ),
  ToolSpec(
    ToolNames.goToDefinition,
    'Find where a symbol (class, function, field) is declared, with file:line. '
    'Cheaper and more exact than search_code for "where is X defined".',
    _obj({'symbol': _str('Exact identifier')}, ['symbol']),
  ),
  ToolSpec(
    ToolNames.checkDependencies,
    'Check the repo\'s pinned dependencies (pubspec.lock, package-lock.json, '
    'requirements.txt, Gradle files) against the OSV vulnerability database. '
    'Call it when you add or upgrade a dependency, or when asked for a security check.',
    _obj({}),
  ),
  ToolSpec(
    ToolNames.lookupPackageDocs,
    'Fetch live latest version, SDK constraints, dependencies and README excerpt '
    'for a package from pub.dev, npm, PyPI, or a GitHub repo README. Call it '
    'before adding, upgrading or using an unfamiliar package API.',
    _obj(
      {
        'ecosystem': _str('Registry: "pub", "npm", "pypi", or "github"'),
        'name': _str('Package name (or "owner/repo" for github)'),
      },
      ['ecosystem', 'name'],
    ),
  ),
  ToolSpec(
    ToolNames.createOrUpdateFiles,
    'Create NEW files (full content) in ONE commit on the working branch. '
    'To change an EXISTING file use edit_file instead: overwriting a big existing '
    'file is rejected. The user must approve.',
    _obj(
      {
        'files': {
          'type': 'array',
          'description': 'Files to write.',
          'items': _obj(
            {
              'path': _str('File path'),
              'content': _str('Complete file content'),
            },
            ['path', 'content'],
          ),
        },
        'commit_message': _str('Short commit message'),
      },
      ['files', 'commit_message'],
    ),
  ),
  ToolSpec(
    ToolNames.editFile,
    'Patch an EXISTING file with search/replace edits (default way to change code). '
    'Each old_text must match the file exactly once (copy it verbatim from read_file, '
    'with enough surrounding lines to be unique); it is replaced by new_text. '
    'Edits apply in order. The user must approve.',
    _obj(
      {
        'path': _str('File path (single-file form)'),
        'files': {
          'type': 'array',
          'description':
              'Optional: patch SEVERAL files in one call instead of path/edits: '
              '[{path, edits:[{old_text,new_text}]}]. All-or-nothing, one commit.',
          'items': _obj(
            {
              'path': _str('File path'),
              'edits': {
                'type': 'array',
                'description': 'Search/replace edits for this file.',
                'items': _obj(
                  {
                    'old_text': _str('Exact existing text to replace'),
                    'new_text': _str('Replacement text'),
                  },
                  ['old_text', 'new_text'],
                ),
              },
            },
            ['path', 'edits'],
          ),
        },
        'edits': {
          'type': 'array',
          'description': 'Search/replace edits.',
          'items': _obj(
            {
              'old_text': _str('Exact existing text to replace'),
              'new_text': _str('Replacement text'),
            },
            ['old_text', 'new_text'],
          ),
        },
        'commit_message': _str('Short commit message'),
      },
      ['commit_message'],
    ),
  ),
  ToolSpec(
    ToolNames.deleteFile,
    'Delete a file on the working branch. The user must approve.',
    _obj(
      {
        'path': _str('File path'),
        'commit_message': _str('Short commit message'),
      },
      ['path'],
    ),
  ),
  ToolSpec(
    ToolNames.createBranch,
    'Create the working branch ai/<short-task-name> from the default branch. '
    'Must be called before any write.',
    _obj({'name': _str('Short task name, e.g. fix-login-bug')}, ['name']),
  ),
  ToolSpec(
    ToolNames.openPullRequest,
    'Open a pull request from the working branch into the default branch.',
    _obj(
      {'title': _str('PR title'), 'body': _str('PR description in Markdown')},
      ['title', 'body'],
    ),
  ),
  ToolSpec(
    ToolNames.listWorkflows,
    'List GitHub Actions workflows of the repo.',
    _obj({}),
  ),
  ToolSpec(
    ToolNames.runWorkflow,
    'Trigger a workflow via workflow_dispatch. Returns the new run id when found.',
    _obj(
      {
        'workflow': _str('Workflow file name (e.g. build-apk.yml) or id'),
        'ref': _str('Branch to run on; defaults to the working branch'),
        'inputs': {
          'type': 'object',
          'description': 'Workflow inputs (optional)',
        },
      },
      ['workflow'],
    ),
  ),
  ToolSpec(
    ToolNames.getRunStatus,
    'Get the status of a workflow run. Use wait_seconds (max 60) to wait for completion.',
    _obj(
      {
        'run_id': {'type': 'integer', 'description': 'Run id'},
        'wait_seconds': {
          'type': 'integer',
          'description': 'Seconds to wait (0-60)',
        },
      },
      ['run_id'],
    ),
  ),
  ToolSpec(
    ToolNames.getRunLogs,
    'Get only the failing step tail of a run\'s logs.',
    _obj(
      {
        'run_id': {'type': 'integer', 'description': 'Run id'},
      },
      ['run_id'],
    ),
  ),
  ToolSpec(
    ToolNames.checkBranchCi,
    'Check the CI (checks) state of the working branch\'s latest commit. '
    'Use wait_seconds (max 60) to wait while it is running.',
    _obj({
      'wait_seconds': {
        'type': 'integer',
        'description': 'Seconds to wait (0-60)',
      },
    }),
  ),
  ToolSpec(
    ToolNames.readFiles,
    'Read several files in ONE call (max 6, each cut to about 6000 characters). '
    'Use this instead of many read_file calls when you need several small files.',
    _obj({
      'paths': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'File paths',
      },
    }, ['paths']),
  ),
  ToolSpec(
    ToolNames.fileOutline,
    'List the classes, functions and methods of a source file with line numbers, '
    'without reading its body. Then use read_file with start_line/end_line.',
    _obj({'path': _str('File path')}, ['path']),
  ),
  ToolSpec(
    ToolNames.getPrDiff,
    'Show the changed files and patches of a pull request (defaults to the PR '
    'opened in this chat). Use it to review your own work.',
    _obj({
      'number': {'type': 'integer', 'description': 'PR number (optional)'},
    }),
  ),
  ToolSpec(
    ToolNames.listPrComments,
    'List review comments and discussion of a pull request (defaults to the PR '
    'opened in this chat).',
    _obj({
      'number': {'type': 'integer', 'description': 'PR number (optional)'},
    }),
  ),
  ToolSpec(
    ToolNames.think,
    'Scratchpad, changes nothing. Before a risky or multi-file change, write down: '
    'what the root cause is, which files and callers are affected, and how you will '
    'check the result. Use it instead of guessing.',
    _obj({'thought': _str('Your reasoning, a few sentences')}, ['thought']),
  ),
  ToolSpec(
    ToolNames.gitLog,
    'Recent commits of the repo or of one file (why it changed and when).',
    _obj({'path': _str('File path (optional)')}),
  ),
  ToolSpec(
    ToolNames.explore,
    'Delegate a read-only investigation to a helper with a fresh context. It reads '
    'and searches the repo (up to 8 steps) and returns a short answer with file '
    'paths and line numbers. Use it for "where is X handled / how does Y work / '
    'which files must change" instead of reading many files yourself: it keeps '
    'your context small. It cannot edit anything.',
    _obj(
      {
        'question': _str('A specific question about the code'),
        'paths': {
          'type': 'array',
          'description': 'Optional files or folders to start from',
          'items': {'type': 'string'},
        },
      },
      ['question'],
    ),
  ),
  ToolSpec(
    ToolNames.addScreenshotWorkflow,
    'Add a CI workflow to the working branch that builds the Android debug APK, '
    'runs it in an emulator and uploads screenshots of the running app to the PR '
    'run (the user sees them from the PR screen). Works for Flutter and Gradle '
    'Android projects. Needs the user\'s approval like any write.',
    _obj({}),
  ),
  ToolSpec(
    ToolNames.updatePlan,
    'Keep a short checklist (max 12 steps) for a task that needs 3+ steps. Send the '
    'WHOLE list each time with status todo|doing|done. The app shows it to the user '
    'and repeats it in every request, so you never lose track after long outputs.',
    _obj(
      {
        'items': {
          'type': 'array',
          'description': 'Ordered steps',
          'items': _obj(
            {
              'text': _str('The step, one short line'),
              'status': _str('todo, doing or done'),
            },
            ['text', 'status'],
          ),
        },
      },
      ['items'],
    ),
  ),
  ToolSpec(
    ToolNames.askUser,
    'Ask the user ONE question with 2-4 short options when a wrong guess would be '
    'costly (which approach, which file, destructive choice). The user can also '
    'type another answer. Do not use it for things you can find out by reading.',
    _obj(
      {
        'question': _str('The question, one sentence'),
        'options': {
          'type': 'array',
          'description': '2-4 short answer options',
          'items': {'type': 'string'},
        },
      },
      ['question', 'options'],
    ),
  ),
  ToolSpec(
    ToolNames.revertLastCommit,
    'Undo your most recent commit on the working ai/ branch by adding a new revert '
    'commit (history is kept). Needs the user\'s approval. Use it when your last '
    'change was wrong and a fix would be bigger than undoing it.',
    _obj({'reason': _str('Why the commit is being undone')}, ['reason']),
  ),
  ToolSpec(
    ToolNames.remember,
    'Save a short, durable note about this repo (stack, build commands, conventions).',
    _obj({'note': _str('One or two sentences')}, ['note']),
  ),
];

/// The explorer sub-agent's tools: read-only, and no further delegation.
final List<ToolSpec> exploreTools = [
  for (final t in workerTools)
    if (ToolNames.readOnly.contains(t.name)) t,
];

import '../../core/errors.dart';
import '../chat.dart';
import '../llm/llm_provider.dart';
import '../tools/tool_defs.dart' show ToolNames;
import 'bench_tasks.dart';

class BenchResult {
  const BenchResult({
    required this.taskId,
    required this.passed,
    required this.steps,
    required this.tokens,
    required this.millis,
    this.error,
  });
  final String taskId;
  final bool passed;
  final int steps;
  final int tokens;
  final int millis;

  /// Why the run ended without an answer (quota, network, ...). Null = the
  /// model finished and the check decided.
  final String? error;
}

final List<ToolSpec> _benchTools = [
  const ToolSpec(ToolNames.listFiles, 'List all files of the repo.', {
    'type': 'object',
    'properties': <String, dynamic>{},
  }),
  const ToolSpec(ToolNames.readFile, 'Read a file.', {
    'type': 'object',
    'properties': {
      'path': {'type': 'string', 'description': 'File path'},
    },
    'required': ['path'],
  }),
  const ToolSpec(
    ToolNames.editFile,
    'Replace exact text in an existing file. old_text must match once.',
    {
      'type': 'object',
      'properties': {
        'path': {'type': 'string', 'description': 'File path'},
        'old_text': {'type': 'string', 'description': 'Exact text to find'},
        'new_text': {'type': 'string', 'description': 'Replacement'},
      },
      'required': ['path', 'old_text', 'new_text'],
    },
  ),
  const ToolSpec(
    ToolNames.createOrUpdateFiles,
    'Create new files (or fully replace a small file).',
    {
      'type': 'object',
      'properties': {
        'files': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'path': {'type': 'string', 'description': 'File path'},
              'content': {'type': 'string', 'description': 'Full content'},
            },
            'required': ['path', 'content'],
          },
        },
      },
      'required': ['files'],
    },
  ),
];

const _system =
    'You are a coding agent working on a tiny repository. Use the tools to '
    'inspect and change the files, make only the change requested, and stop '
    'with a short summary when done. There is no build or git; just edit files.';

/// Runs one benchmark task against one model with an in-memory repo.
/// Never touches the network except the model call itself.
Future<BenchResult> runBenchTask(
  LlmProvider provider,
  BenchTask task, {
  int maxSteps = 12,
  Duration timeout = const Duration(minutes: 4),
}) async {
  final files = Map<String, String>.of(task.files);
  final history = <ChatMessage>[ChatMessage.user(task.prompt)];
  final sw = Stopwatch()..start();
  var steps = 0;
  var tokens = 0;
  String? error;

  String exec(ToolCall c) {
    switch (c.name) {
      case ToolNames.listFiles:
        return (files.keys.toList()..sort()).join('\n');
      case ToolNames.readFile:
        final f = files['${c.args['path']}'];
        return f ?? 'ERROR: no such file ${c.args['path']}';
      case ToolNames.editFile:
        final p = '${c.args['path']}';
        final cur = files[p];
        if (cur == null) return 'ERROR: no such file $p';
        final old = '${c.args['old_text'] ?? ''}';
        if (old.isEmpty) return 'ERROR: old_text is empty';
        final n = old.allMatches(cur).length;
        if (n != 1) return 'ERROR: old_text matched $n times, need exactly 1';
        files[p] = cur.replaceFirst(old, '${c.args['new_text'] ?? ''}');
        return 'OK';
      case ToolNames.createOrUpdateFiles:
        final list = c.args['files'];
        if (list is! List) return 'ERROR: files must be a list';
        for (final e in list) {
          if (e is Map && e['path'] != null && e['content'] != null) {
            files['${e['path']}'] = '${e['content']}';
          }
        }
        return 'OK';
      default:
        return 'ERROR: unknown tool ${c.name}';
    }
  }

  try {
    while (steps < maxSteps) {
      if (sw.elapsed > timeout) {
        error = 'timeout';
        break;
      }
      steps++;
      final text = StringBuffer();
      final calls = <ToolCall>[];
      await for (final chunk in provider.stream(
        systemPrompt: _system,
        messages: history,
        tools: _benchTools,
      )) {
        switch (chunk) {
          case TextChunk(text: final t):
            text.write(t);
          case ToolCallChunk(:final call):
            calls.add(call);
          case UsageChunk(:final usage):
            tokens += usage.total;
          case StopChunk():
            break;
        }
      }
      history.add(
        ChatMessage(
          role: ChatRole.assistant,
          text: text.toString(),
          toolCalls: calls,
        ),
      );
      if (calls.isEmpty) break;
      for (final c in calls) {
        history.add(ChatMessage.toolResult(c, exec(c)));
      }
    }
  } on QuotaException catch (e) {
    error = 'quota: ${e.message}';
  } catch (e) {
    error = '$e';
  }
  var passed = false;
  try {
    passed = error == null && task.check(files);
  } catch (_) {}
  return BenchResult(
    taskId: task.id,
    passed: passed,
    steps: steps,
    tokens: tokens,
    millis: sw.elapsedMilliseconds,
    error: error,
  );
}

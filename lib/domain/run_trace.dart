/// Reads the session trace (`SessionState.trace`) into numbers the "Run steps"
/// screen shows: how many model requests, tool calls, errors and tokens.
///
/// Line formats written by the app:
/// - `[t3] request #5 [gemini]`
/// - `[t3] tokens in=1200 out=80 [gemini]`
/// - `[t3] read_file(lib/a.dart) -> ok` / `... -> ERROR: ...`
class TraceSummary {
  const TraceSummary({
    required this.requests,
    required this.toolCalls,
    required this.errors,
    required this.inputTokens,
    required this.outputTokens,
    required this.stops,
  });

  final int requests;
  final int toolCalls;
  final int errors;
  final int inputTokens;
  final int outputTokens;

  /// Turns that ended without a usable answer ("turn stopped: ...").
  final int stops;

  int get totalTokens => inputTokens + outputTokens;

  static final _tokens = RegExp(r'tokens in=(\d+) out=(\d+)');
  static final _tool = RegExp(r'\) -> (ok|ERROR)');

  static TraceSummary of(List<String> lines) {
    var requests = 0, toolCalls = 0, errors = 0, input = 0, output = 0, stops = 0;
    for (final l in lines) {
      if (l.contains('] request #')) {
        requests++;
        continue;
      }
      final t = _tokens.firstMatch(l);
      if (t != null) {
        input += int.parse(t.group(1)!);
        output += int.parse(t.group(2)!);
        continue;
      }
      final c = _tool.firstMatch(l);
      if (c != null) {
        toolCalls++;
        if (c.group(1) == 'ERROR') errors++;
        continue;
      }
      if (l.contains('] turn stopped:')) stops++;
    }
    return TraceSummary(
      requests: requests,
      toolCalls: toolCalls,
      errors: errors,
      inputTokens: input,
      outputTokens: output,
      stops: stops,
    );
  }

  /// Kind of a trace line, for colouring.
  static TraceKind kindOf(String line) {
    if (line.contains('-> ERROR') || line.contains('] turn stopped:')) {
      return TraceKind.problem;
    }
    if (line.contains('] request #') || line.contains('] tokens in=')) {
      return TraceKind.model;
    }
    if (_tool.hasMatch(line)) return TraceKind.tool;
    return TraceKind.other;
  }
}

enum TraceKind { model, tool, problem, other }

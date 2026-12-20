import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/run_trace.dart';

void main() {
  const lines = [
    '[t1] request #1 [gemini]',
    '[t1] tokens in=1200 out=80 [gemini]',
    '[t1] read_file(lib/a.dart) -> ok',
    '[t1] request #2 [gemini]',
    '[t1] tokens in=1500 out=20 [gemini]',
    '[t1] edit_file(lib/a.dart) -> ERROR: no match',
    '[t1] turn stopped: length',
    '[t1] model switch: A -> B (quota)',
  ];

  test('summarises requests, tools, errors, tokens and stops', () {
    final s = TraceSummary.of(lines);
    expect(s.requests, 2);
    expect(s.toolCalls, 2);
    expect(s.errors, 1);
    expect(s.inputTokens, 2700);
    expect(s.outputTokens, 100);
    expect(s.totalTokens, 2800);
    expect(s.stops, 1);
  });

  test('empty trace is all zeros', () {
    final s = TraceSummary.of(const []);
    expect(s.requests + s.toolCalls + s.errors + s.totalTokens + s.stops, 0);
  });

  test('classifies lines for colouring', () {
    expect(TraceSummary.kindOf(lines[0]), TraceKind.model);
    expect(TraceSummary.kindOf(lines[2]), TraceKind.tool);
    expect(TraceSummary.kindOf(lines[5]), TraceKind.problem);
    expect(TraceSummary.kindOf(lines[6]), TraceKind.problem);
    expect(TraceSummary.kindOf(lines[7]), TraceKind.other);
  });
}

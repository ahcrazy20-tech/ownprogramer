import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/l10n.dart';
import '../../domain/run_trace.dart';

/// "Run steps": every model request, tool call, token count and stop reason
/// of this chat, so the user can review what the agent did and improve it.
class TraceScreen extends StatelessWidget {
  const TraceScreen({super.key, required this.lines});
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final sum = TraceSummary.of(lines);
    Color colorOf(TraceKind k) => switch (k) {
      TraceKind.problem => scheme.error,
      TraceKind.model => scheme.primary,
      TraceKind.tool => scheme.onSurface,
      TraceKind.other => scheme.onSurfaceVariant,
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(s.runSteps),
        actions: [
          IconButton(
            tooltip: s.copyTrace,
            icon: const Icon(Icons.copy),
            onPressed: lines.isEmpty
                ? null
                : () {
                    Clipboard.setData(ClipboardData(text: lines.join('\n')));
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text(s.traceCopied)));
                  },
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(label: Text(s.traceRequests(sum.requests))),
                Chip(label: Text(s.traceTools(sum.toolCalls))),
                Chip(label: Text(s.traceTokens(sum.totalTokens))),
                if (sum.errors > 0) Chip(label: Text(s.traceErrors(sum.errors))),
                if (sum.stops > 0) Chip(label: Text(s.traceStops(sum.stops))),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: lines.isEmpty
                ? Center(child: Text(s.traceEmpty))
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: lines.length,
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        lines[i],
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          color: colorOf(TraceSummary.kindOf(lines[i])),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

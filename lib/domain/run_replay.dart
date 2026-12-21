enum ReplayKind { model, tokens, tool, error, stop, note }

class ReplayStep {
  const ReplayStep({
    required this.index,
    required this.kind,
    required this.raw,
    required this.label,
    this.providerId,
    this.inTokens = 0,
    this.outTokens = 0,
  });

  final int index;
  final ReplayKind kind;
  final String raw;
  final String label;
  final String? providerId;
  final int inTokens;
  final int outTokens;
}

/// Parses session trace lines into navigable time-travel replay frames and
/// builds a fork prompt so users can resume from any step with another model.
class RunReplay {
  static final _tokensRe = RegExp(r'tokens in=(\d+) out=(\d+)(?: \[([^\]]+)\])?');
  static final _reqRe = RegExp(r'request #(\d+)(?: \[([^\]]+)\])?');
  static final _toolRe = RegExp(r'\]\s+([a-zA-Z0-9_.-]+\([^)]*\))\s+->\s+(ok|ERROR.*)');
  static final _turnPrefixRe = RegExp(r'^\[[^\]]+\]\s*');

  static List<ReplayStep> parse(List<String> lines) {
    final out = <ReplayStep>[];
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      if (raw.isEmpty) continue;
      final clean = raw.replaceFirst(_turnPrefixRe, '');

      final tok = _tokensRe.firstMatch(raw);
      if (tok != null) {
        final inTok = int.parse(tok.group(1)!);
        final outTok = int.parse(tok.group(2)!);
        out.add(
          ReplayStep(
            index: i,
            kind: ReplayKind.tokens,
            raw: raw,
            label: 'Tokens: $inTok in / $outTok out',
            providerId: tok.group(3),
            inTokens: inTok,
            outTokens: outTok,
          ),
        );
        continue;
      }

      final req = _reqRe.firstMatch(raw);
      if (req != null) {
        out.add(
          ReplayStep(
            index: i,
            kind: ReplayKind.model,
            raw: raw,
            label: 'Model request #${req.group(1)}',
            providerId: req.group(2),
          ),
        );
        continue;
      }

      final tool = _toolRe.firstMatch(raw);
      if (tool != null) {
        final isErr = tool.group(2)!.startsWith('ERROR');
        out.add(
          ReplayStep(
            index: i,
            kind: isErr ? ReplayKind.error : ReplayKind.tool,
            raw: raw,
            label: '${tool.group(1)} → ${isErr ? 'ERROR' : 'ok'}',
          ),
        );
        continue;
      }

      if (raw.contains('] turn stopped:')) {
        out.add(
          ReplayStep(
            index: i,
            kind: ReplayKind.stop,
            raw: raw,
            label: clean,
          ),
        );
        continue;
      }

      out.add(
        ReplayStep(
          index: i,
          kind: ReplayKind.note,
          raw: raw,
          label: clean,
        ),
      );
    }
    return out;
  }

  /// Builds a concise prompt summarizing the run up to [upToIndex] so the user
  /// can fork execution from that exact checkpoint with a different model.
  static String forkPrompt(
    List<ReplayStep> steps,
    int upToIndex, {
    bool arabic = true,
  }) {
    if (steps.isEmpty) return '';
    final clamped = upToIndex.clamp(0, steps.length - 1);
    final slice = steps.sublist(0, clamped + 1).take(12).toList();
    final buf = StringBuffer();
    if (arabic) {
      buf.writeln('استكمل التنفيذ من النقطة رقم ${clamped + 1} (Fork Replay):');
    } else {
      buf.writeln('Continue execution from step #${clamped + 1} (Fork Replay):');
    }
    for (final s in slice) {
      buf.writeln('- ${s.label}');
    }
    if (arabic) {
      buf.writeln(
        'راجع الحالة الحالية للفرع وتجنب تكرار أي خطأ سابق، ثم أكمل المهمة.',
      );
    } else {
      buf.writeln(
        'Check the current branch state, avoid repeating any prior error, and finish the task.',
      );
    }
    return buf.toString().trim();
  }
}

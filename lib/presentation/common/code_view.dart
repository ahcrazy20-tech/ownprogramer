import 'package:material_ui/material_ui.dart';
import 'package:highlight/highlight.dart' as hl;

import '../../core/line_diff.dart';

const _extToLang = {
  'dart': 'dart',
  'kt': 'kotlin',
  'kts': 'kotlin',
  'java': 'java',
  'js': 'javascript',
  'ts': 'typescript',
  'json': 'json',
  'yaml': 'yaml',
  'yml': 'yaml',
  'md': 'markdown',
  'py': 'python',
  'html': 'xml',
  'xml': 'xml',
  'css': 'css',
  'sh': 'bash',
  'gradle': 'gradle',
  'swift': 'swift',
  'go': 'go',
  'rs': 'rust',
  'c': 'cpp',
  'cpp': 'cpp',
  'h': 'cpp',
  'sql': 'sql',
  'properties': 'properties',
  'toml': 'ini',
};

String? languageFor(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0) return null;
  return _extToLang[path.substring(dot + 1).toLowerCase()];
}

class _Theme {
  const _Theme(this.dark);
  final bool dark;
  Color? colorFor(String? cls) {
    if (cls == null) return null;
    if (cls.contains('comment') || cls.contains('quote')) {
      return dark ? const Color(0xFF8B949E) : const Color(0xFF6A737D);
    }
    if (cls.contains('keyword') ||
        cls.contains('selector-tag') ||
        cls.contains('built_in')) {
      return dark ? const Color(0xFFFF7B72) : const Color(0xFFD73A49);
    }
    if (cls.contains('string') || cls.contains('regexp')) {
      return dark ? const Color(0xFFA5D6FF) : const Color(0xFF032F62);
    }
    if (cls.contains('number') || cls.contains('literal')) {
      return dark ? const Color(0xFF79C0FF) : const Color(0xFF005CC5);
    }
    if (cls.contains('title') ||
        cls.contains('function') ||
        cls.contains('class')) {
      return dark ? const Color(0xFFD2A8FF) : const Color(0xFF6F42C1);
    }
    if (cls.contains('attr') ||
        cls.contains('attribute') ||
        cls.contains('variable')) {
      return dark ? const Color(0xFF7EE787) : const Color(0xFF22863A);
    }
    return null;
  }
}

List<TextSpan> _toSpans(
  List<hl.Node>? nodes,
  _Theme theme, [
  String? inherited,
]) {
  final out = <TextSpan>[];
  for (final n in nodes ?? const <hl.Node>[]) {
    final cls = n.className ?? inherited;
    if (n.value != null) {
      out.add(
        TextSpan(
          text: n.value,
          style: TextStyle(color: theme.colorFor(cls)),
        ),
      );
    } else {
      out.addAll(_toSpans(n.children, theme, cls));
    }
  }
  return out;
}

/// Syntax-highlighted text for a (small) piece of code. Falls back to plain text.
TextSpan highlightSpan(
  String code,
  String? lang, {
  required bool dark,
  TextStyle? style,
}) {
  final theme = _Theme(dark);
  try {
    final r = hl.highlight.parse(code, language: lang, autoDetection: false);
    if (lang != null) {
      return TextSpan(style: style, children: _toSpans(r.nodes, theme));
    }
  } catch (_) {}
  return TextSpan(text: code, style: style);
}

const _mono = TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.35);

class CodeView extends StatelessWidget {
  const CodeView({
    super.key,
    required this.code,
    this.language,
    this.maxLines = 600,
  });
  final String code;
  final String? language;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    var lines = code.split('\n');
    var more = 0;
    if (lines.length > maxLines) {
      more = lines.length - maxLines;
      lines = lines.sublist(0, maxLines);
    }
    final text = lines.join('\n');
    final color = Theme.of(context).colorScheme.onSurface;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF0D1117) : const Color(0xFFF6F8FA),
          borderRadius: BorderRadius.circular(8),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SelectableText.rich(
            TextSpan(
              children: [
                highlightSpan(
                  text,
                  language,
                  dark: dark,
                  style: _mono.copyWith(color: color),
                ),
                if (more > 0) TextSpan(text: '\n… $more more lines'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Renders a computed diff with colored +/- lines and syntax highlighting.
class DiffView extends StatelessWidget {
  const DiffView({
    super.key,
    required this.diff,
    this.language,
    this.maxLines = 400,
  });
  final DiffResult diff;
  final String? language;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = _mono.copyWith(color: Theme.of(context).colorScheme.onSurface);
    // Collapse long unchanged runs to keep approval cards short.
    final shown = <DiffLine>[];
    var i = 0;
    final lines = diff.lines;
    while (i < lines.length) {
      if (lines[i].kind != DiffKind.same) {
        shown.add(lines[i++]);
        continue;
      }
      var j = i;
      while (j < lines.length && lines[j].kind == DiffKind.same) {
        j++;
      }
      final run = j - i;
      if (run > 8) {
        shown.addAll(lines.sublist(i, i + 3));
        shown.add(DiffLine(DiffKind.same, '⋯ ${run - 6} unchanged lines ⋯'));
        shown.addAll(lines.sublist(j - 3, j));
      } else {
        shown.addAll(lines.sublist(i, j));
      }
      i = j;
    }
    final capped = shown.length > maxLines ? shown.sublist(0, maxLines) : shown;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final l in capped)
                Container(
                  color: switch (l.kind) {
                    DiffKind.added => const Color(
                      0xFF2EA043,
                    ).withValues(alpha: dark ? 0.25 : 0.18),
                    DiffKind.removed => const Color(
                      0xFFF85149,
                    ).withValues(alpha: dark ? 0.25 : 0.18),
                    DiffKind.same => null,
                  },
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: switch (l.kind) {
                            DiffKind.added => '+ ',
                            DiffKind.removed => '- ',
                            DiffKind.same => '  ',
                          },
                          style: base,
                        ),
                        highlightSpan(
                          l.text,
                          language,
                          dark: dark,
                          style: base,
                        ),
                      ],
                    ),
                  ),
                ),
              if (shown.length > maxLines)
                Text('… ${shown.length - maxLines} more lines', style: base),
            ],
          ),
        ),
      ),
    );
  }
}

/// Renders a unified-diff `patch` string from the GitHub API.
class PatchView extends StatelessWidget {
  const PatchView({super.key, required this.patch, this.language});
  final String patch;
  final String? language;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = _mono.copyWith(color: Theme.of(context).colorScheme.onSurface);
    final lines = patch.split('\n');
    final capped = lines.length > 500 ? lines.sublist(0, 500) : lines;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final l in capped)
                Container(
                  color: l.startsWith('+')
                      ? const Color(0xFF2EA043)
                            .withValues(alpha: dark ? 0.25 : 0.18)
                      : l.startsWith('-')
                      ? const Color(0xFFF85149)
                            .withValues(alpha: dark ? 0.25 : 0.18)
                      : l.startsWith('@@')
                      ? Theme.of(context).colorScheme.primary
                            .withValues(alpha: 0.12)
                      : null,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: l.startsWith('@@')
                      ? Text(l, style: base)
                      : Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: l.isEmpty ? ' ' : l.substring(0, 1),
                                style: base,
                              ),
                              highlightSpan(
                                l.isEmpty ? '' : l.substring(1),
                                language,
                                dark: dark,
                                style: base,
                              ),
                            ],
                          ),
                        ),
                ),
              if (lines.length > 500)
                Text('… ${lines.length - 500} more lines', style: base),
            ],
          ),
        ),
      ),
    );
  }
}

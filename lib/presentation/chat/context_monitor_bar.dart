import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../domain/agent/context_monitor.dart';

/// Live Context Monitor & one-tap Compressor bar pinned above the chat list.
/// Watches estimated token usage against the active model/budget limit and
/// lets the user compress old tool outputs & images with one tap.
class ContextMonitorBar extends StatefulWidget {
  const ContextMonitorBar({
    super.key,
    required this.stats,
    required this.onCompress,
    this.disabled = false,
  });

  final ContextStats stats;
  final VoidCallback onCompress;
  final bool disabled;

  @override
  State<ContextMonitorBar> createState() => _ContextMonitorBarState();
}

class _ContextMonitorBarState extends State<ContextMonitorBar> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final st = widget.stats;
    if (st.messageCount == 0) return const SizedBox.shrink();

    final color = switch (st.level) {
      ContextLevel.healthy => const Color(0xFF2EA043),
      ContextLevel.watch => const Color(0xFFD29922),
      ContextLevel.critical => const Color(0xFFF85149),
    };

    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  Icon(Icons.memory_outlined, size: 15, color: color),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${s.isAr ? 'السياق' : 'Context'}: '
                      '${ContextStats.formatTokens(st.totalTokens)} / '
                      '${ContextStats.formatTokens(st.budgetTokens)} '
                      '(${st.percent}%)',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.compress, size: 15),
                    label: Text(
                      s.isAr ? 'ضغط' : 'Compress',
                      style: const TextStyle(fontSize: 12),
                    ),
                    onPressed: widget.disabled ? null : widget.onCompress,
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 16,
                  ),
                ],
              ),
            ),
          ),
          LinearProgressIndicator(
            minHeight: 2,
            value: st.ratio,
            color: color,
            backgroundColor: color.withValues(alpha: 0.15),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  _chip(s.isAr ? 'المستخدم' : 'User', st.userTokens),
                  _chip(s.isAr ? 'الوكيل' : 'Assistant', st.assistantTokens),
                  _chip(s.isAr ? 'الأدوات' : 'Tools', st.toolTokens),
                  if (st.imageTokens > 0)
                    _chip(s.isAr ? 'الصور' : 'Images', st.imageTokens),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _chip(String label, int tokens) => Text(
    '$label: ${ContextStats.formatTokens(tokens)}',
    style: Theme.of(context).textTheme.labelSmall,
  );
}

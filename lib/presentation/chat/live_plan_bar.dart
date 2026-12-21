import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../domain/agent/task_plan.dart';

/// Sticky collapsible checklist pinned above the chat list showing live
/// progress from the agent's `update_plan` tool.
class LivePlanBar extends StatefulWidget {
  const LivePlanBar({super.key, required this.items});
  final List<PlanItem> items;

  @override
  State<LivePlanBar> createState() => _LivePlanBarState();
}

class _LivePlanBarState extends State<LivePlanBar> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final done = widget.items.where((i) => i.status == PlanStatus.done).length;
    final total = widget.items.length;
    final active = widget.items
        .where((i) => i.status == PlanStatus.doing)
        .firstOrNull;

    return Material(
      color: scheme.surfaceContainerHigh,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Icon(
                    done == total
                        ? Icons.check_circle
                        : Icons.checklist_outlined,
                    size: 18,
                    color: done == total ? Colors.green : scheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${s.isAr ? 'الخطة' : 'Plan'} ($done/$total)',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (!_expanded && active != null) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        active.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ] else
                    const Spacer(),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
          LinearProgressIndicator(
            minHeight: 2,
            value: total == 0 ? 0 : done / total,
          ),
          if (_expanded)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                children: [
                  for (final item in widget.items)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            switch (item.status) {
                              PlanStatus.done => Icons.check_circle,
                              PlanStatus.doing => Icons.timelapse,
                              PlanStatus.todo => Icons.radio_button_unchecked,
                            },
                            size: 16,
                            color: switch (item.status) {
                              PlanStatus.done => Colors.green,
                              PlanStatus.doing => scheme.primary,
                              PlanStatus.todo => Theme.of(context).hintColor,
                            },
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              item.text,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    decoration: item.status == PlanStatus.done
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

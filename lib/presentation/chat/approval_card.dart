import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../domain/agent/approval.dart';
import '../common/code_view.dart';

/// "Approve & commit": shows every file diff before anything is written.
class ApprovalCard extends StatefulWidget {
  const ApprovalCard({
    super.key,
    required this.request,
    required this.onDecision,
  });
  final ApprovalRequest request;
  final void Function(bool approved) onDecision;
  @override
  State<ApprovalCard> createState() => _ApprovalCardState();
}

class _ApprovalCardState extends State<ApprovalCard> {
  bool _understood = false;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final r = widget.request;
    final scheme = Theme.of(context).colorScheme;
    final canApprove = !r.isRisky || _understood;
    return Card(
      color: scheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: r.isRisky ? scheme.error : scheme.primary,
          width: 1.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.rate_review_outlined, color: scheme.primary),
                const SizedBox(width: 8),
                Text(
                  s.approvalTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(s.commitTo(r.branch)),
            Text(
              '“${r.commitMessage}”',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              '${s.filesCount(r.changes.length)}  +${r.totalAdded}  −${r.totalRemoved}',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            if (r.isRisky) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.riskyTitle,
                      style: TextStyle(
                        color: scheme.onErrorContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    for (final k in r.riskReasons)
                      Text(
                        '• ${s.reason(k)}',
                        style: TextStyle(color: scheme.onErrorContainer),
                      ),
                    for (final w in r.guardWarnings)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          w,
                          style: TextStyle(
                            color: scheme.onErrorContainer,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    if (r.outOfScope.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        s.unreadFilesHelp,
                        style: TextStyle(
                          color: scheme.onErrorContainer,
                          fontSize: 12,
                        ),
                      ),
                      for (final f in r.outOfScope.take(6))
                        Text(
                          '  $f',
                          style: TextStyle(
                            color: scheme.onErrorContainer,
                            fontSize: 12,
                          ),
                        ),
                    ],
                    // Transparent Material: the tile paints its ink on the
                    // nearest Material, which the tinted box above would hide.
                    Material(
                      type: MaterialType.transparency,
                      child: CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _understood,
                        onChanged: (v) =>
                            setState(() => _understood = v ?? false),
                        title: Text(
                          s.understand,
                          style: TextStyle(color: scheme.onErrorContainer),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 6),
            for (final c in r.changes)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                dense: true,
                initiallyExpanded: r.changes.length == 1,
                leading: Icon(
                  c.isDelete
                      ? Icons.delete_outline
                      : c.isCreate
                      ? Icons.add_circle_outline
                      : Icons.edit_outlined,
                  size: 20,
                  color: c.isDelete ? scheme.error : null,
                ),
                title: Text(c.path, style: const TextStyle(fontSize: 13)),
                subtitle: Text(
                  '${c.isCreate
                      ? '${s.newFile} · '
                      : c.isDelete
                      ? '${s.deletedFile} · '
                      : ''}+${c.diff.added} −${c.diff.removed}',
                  style: const TextStyle(fontSize: 11),
                ),
                childrenPadding: const EdgeInsets.only(bottom: 8),
                children: [
                  DiffView(diff: c.diff, language: languageFor(c.path)),
                ],
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => widget.onDecision(false),
                    child: Text(s.reject),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: canApprove
                        ? () => widget.onDecision(true)
                        : null,
                    icon: const Icon(Icons.check),
                    label: Text(s.approveCommit),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

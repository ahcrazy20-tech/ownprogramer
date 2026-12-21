import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../domain/entities.dart';
import '../../domain/issue_task.dart';
import '../../domain/pr_risk.dart';
import '../../domain/screenshots_viewer.dart';

/// Compact risk summary card rendered inside [PrDetailScreen].
class PrRiskCard extends StatelessWidget {
  const PrRiskCard({super.key, required this.files});
  final List<FileDiff> files;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final report = PrRiskAnalyzer.analyze(files);
    final color = switch (report.level) {
      PrRiskLevel.low => const Color(0xFF2EA043),
      PrRiskLevel.medium => const Color(0xFFD29922),
      PrRiskLevel.high => const Color(0xFFF85149),
    };
    final warnings = report.warnings(arabic: s.isAr);

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                report.level == PrRiskLevel.high
                    ? Icons.shield_outlined
                    : report.level == PrRiskLevel.medium
                    ? Icons.warning_amber_rounded
                    : Icons.verified_user_outlined,
                size: 16,
                color: color,
              ),
              const SizedBox(width: 6),
              Text(
                '${report.label(arabic: s.isAr)} (${report.score}/100)',
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
              const Spacer(),
              Text(
                '+${report.totalAdditions} / -${report.totalDeletions}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          for (final w in warnings) ...[
            const SizedBox(height: 4),
            Text('• $w', style: Theme.of(context).textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}

/// Interactive sheet listing each review comment with a one-tap Apply button.
Future<void> showReviewCommentsSheet({
  required BuildContext context,
  required int prNumber,
  required String headRef,
  required List<ReviewNote> notes,
  required void Function(String prompt) onApply,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) {
      final s = S.of(ctx);
      return SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.72,
          child: Column(
            children: [
              ListTile(
                title: Text(
                  s.isAr
                      ? 'تعليقات المراجعة (${notes.length})'
                      : 'Review Comments (${notes.length})',
                ),
                trailing: TextButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    onApply(
                      reviewTaskPrompt(prNumber, headRef, notes, arabic: s.isAr),
                    );
                  },
                  child: Text(s.isAr ? 'تطبيق الكل' : 'Apply All'),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: notes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final n = notes[i];
                    final loc = n.path == null
                        ? ''
                        : '${n.path}${n.line == null ? '' : ':${n.line}'}';
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (loc.isNotEmpty)
                              Text(
                                loc,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                  color: Theme.of(ctx).colorScheme.primary,
                                ),
                              ),
                            const SizedBox(height: 4),
                            Text(n.text),
                            const SizedBox(height: 6),
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: FilledButton.tonalIcon(
                                icon: const Icon(Icons.auto_fix_high, size: 16),
                                label: Text(
                                  s.isAr ? 'صلّح التعليق ده' : 'Apply Fix',
                                ),
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  onApply(
                                    singleReviewCommentPrompt(
                                      prNumber,
                                      headRef,
                                      n,
                                      arabic: s.isAr,
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

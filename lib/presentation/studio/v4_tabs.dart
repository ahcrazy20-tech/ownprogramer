import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../domain/entities.dart';
import '../../domain/model_leaderboard.dart';
import '../../domain/pr_matrix.dart';
import '../../domain/pr_risk.dart';
import '../../domain/preflight_guard.dart';
import '../common/markdown_preview.dart';
import '../prs/prs_actions_screen.dart';

/// Shows all open PRs in a single matrix with Safe Merge Train & Changelog.
class PrMatrixTab extends ConsumerStatefulWidget {
  const PrMatrixTab({super.key, required this.repo});
  final RepoInfo repo;

  @override
  ConsumerState<PrMatrixTab> createState() => _PrMatrixTabState();
}

class _PrMatrixTabState extends ConsumerState<PrMatrixTab> {
  bool _merging = false;

  Future<void> _runMergeTrain(List<PrMatrixRow> eligible) async {
    if (eligible.isEmpty || _merging) return;
    final s = S.of(context);
    final gh = ref.read(githubProvider);
    if (gh == null) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _merging = true);
    var mergedCount = 0;
    try {
      for (final row in eligible) {
        await gh.mergePullRequest(widget.repo.ref, row.pr.number);
        mergedCount++;
      }
      ref.invalidate(prsProvider(widget.repo.ref));
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            s.isAr
                ? 'تم دمج $mergedCount PR بنجاح عبر Safe Merge Train!'
                : 'Merged $mergedCount PR(s) via Safe Merge Train!',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            s.isAr
                ? 'توقف قطار الدمج بعد $mergedCount PR: $e'
                : 'Merge train stopped after $mergedCount PR(s): $e',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _merging = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final prs = ref.watch(prsProvider(widget.repo.ref)).value ?? const [];
    final openPrs = prs.where((p) => p.isOpen).toList();
    final mergedPrs = prs.where((p) => p.merged).toList();
    final rows = <PrMatrixRow>[
      for (final p in openPrs)
        PrMatrixRow(
          pr: p,
          ci: ref.watch(ciProvider((widget.repo.ref, p.headSha))).value ??
              CiState.none,
          risk: PrRiskAnalyzer.analyze(const []),
        ),
    ];
    final train = PrMatrix.mergeTrainOrder(rows);
    final changelog = ChangelogBuilder.build(mergedPrs, arabic: s.isAr);

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        FilledButton.icon(
          icon: _merging
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.train_outlined),
          label: Text(
            s.isAr
                ? 'قطار الدمج الآمن (${train.length} جاهز)'
                : 'Safe Merge Train (${train.length} ready)',
          ),
          onPressed: (_merging || train.isEmpty)
              ? null
              : () => _runMergeTrain(train),
        ),
        const SizedBox(height: 10),
        if (rows.isEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(s.noPrs),
            ),
          )
        else
          for (final r in rows)
            Card(
              child: ListTile(
                leading: Icon(
                  r.isMergeTrainEligible
                      ? Icons.check_circle
                      : r.hasConflict
                      ? Icons.warning_amber_rounded
                      : Icons.pending_outlined,
                  color: r.isMergeTrainEligible
                      ? Colors.green
                      : r.hasConflict
                      ? Colors.red
                      : Colors.amber,
                ),
                title: Text('#${r.pr.number} ${r.pr.title}'),
                subtitle: Text(
                  '${r.pr.headRef} · CI: ${r.ci.name}'
                  '${r.hasConflict ? ' · Conflict' : ''}',
                ),
              ),
            ),
        const Divider(height: 28),
        Row(
          children: [
            Expanded(
              child: Text(
                s.isAr ? 'ملاحظات الإصدار (Changelog)' : 'Generated Changelog',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.copy),
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: changelog)),
            ),
          ],
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: MarkdownPreview(text: changelog),
          ),
        ),
      ],
    );
  }
}

/// Pure-Dart Pre-Flight Static Guard & Task Specialization detector tab.
class PreFlightTab extends StatefulWidget {
  const PreFlightTab({super.key});

  @override
  State<PreFlightTab> createState() => _PreFlightTabState();
}

class _PreFlightTabState extends State<PreFlightTab> {
  final _codeC = TextEditingController();
  final _promptC = TextEditingController();
  PreflightReport? _report;
  TaskCategory? _detected;

  @override
  void dispose() {
    _codeC.dispose();
    _promptC.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Text(
          s.isAr
              ? 'افحص كود Dart محلياً قبل رفعه لتفادي أخطاء CI:'
              : 'Scan Dart code locally before committing to prevent CI failures:',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _codeC,
          minLines: 4,
          maxLines: 8,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            hintText: s.isAr ? 'الصق الكود هنا للفحص...' : 'Paste Dart code to scan…',
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          icon: const Icon(Icons.verified_user_outlined),
          label: Text(s.isAr ? 'فحص فوري' : 'Run Pre-Flight Check'),
          onPressed: () {
            setState(() {
              _report = PreflightGuard.scan({'snippet.dart': _codeC.text});
            });
          },
        ),
        if (_report != null) ...[
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(
                _report!.passed ? Icons.check_circle : Icons.error_outline,
                color: _report!.passed ? Colors.green : Colors.red,
              ),
              title: Text(
                _report!.passed
                    ? (s.isAr ? 'الكود سليم!' : 'Pre-Flight Passed!')
                    : (s.isAr
                          ? 'توجد ${_report!.errorCount} مشكلة'
                          : '${_report!.errorCount} error(s) found'),
              ),
              subtitle: Text(
                s.isAr
                    ? 'تحذيرات: ${_report!.warningCount}'
                    : 'Warnings: ${_report!.warningCount}',
              ),
            ),
          ),
          for (final issue in _report!.issues)
            ListTile(
              dense: true,
              leading: Icon(
                issue.severity == PreflightSeverity.error
                    ? Icons.cancel
                    : Icons.warning_amber_rounded,
                color: issue.severity == PreflightSeverity.error
                    ? Colors.red
                    : Colors.amber,
                size: 18,
              ),
              title: Text(issue.message(arabic: s.isAr)),
              subtitle: Text('L${issue.line} · ${issue.code}'),
            ),
        ],
        const Divider(height: 28),
        Text(
          s.isAr
              ? 'كاشف تخصص المهمة (Model Specialization):'
              : 'Task Category Detector:',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _promptC,
          onChanged: (v) => setState(
            () => _detected = v.trim().isEmpty ? null : TaskCategoryDetector.detect(v),
          ),
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            hintText: s.isAr
                ? 'اكتب المهمة لنحدد أفضل فئة وموديل لها...'
                : 'Type a task to detect its category…',
          ),
        ),
        if (_detected != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Chip(
              label: Text(TaskCategoryDetector.label(_detected!, arabic: s.isAr)),
            ),
          ),
      ],
    );
  }
}

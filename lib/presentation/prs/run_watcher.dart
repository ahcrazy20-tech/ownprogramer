import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../domain/entities.dart';
import 'prs_actions_screen.dart';

/// While a repo is open: polls Actions every 25s and posts a local
/// notification when a run finishes or a PR's CI changes result.
class RunWatcher extends Notifier<int> {
  RunWatcher(this.repo);
  final RepoRef repo;

  Timer? _timer;
  final Map<int, String> _runStatus = {};
  final Map<int, CiState> _ci = {};
  bool _first = true;

  @override
  int build() {
    _timer = Timer.periodic(const Duration(seconds: 25), (_) => _tick());
    ref.onDispose(() => _timer?.cancel());
    Future.microtask(_tick);
    return 0;
  }

  Future<void> _tick() async {
    final gh = ref.read(githubProvider);
    if (gh == null) return;
    final notify = ref.read(settingsProvider).notificationsEnabled;
    var changed = false;
    try {
      final runs = await gh.listRuns(repo, perPage: 10);
      for (final r in runs) {
        final prev = _runStatus[r.id];
        final now = '${r.status}/${r.conclusion}';
        if (prev != now) changed = true;
        if (!_first && prev != null && prev != now && r.isCompleted && notify) {
          await ref
              .read(notifierProvider)
              .show(
                '${r.name}: ${r.conclusion ?? r.status}',
                '${repo.fullName} · ${r.branch}',
              );
        }
        _runStatus[r.id] = now;
      }
      final prs = await gh.listPullRequests(repo, state: 'open');
      for (final pr in prs.take(5)) {
        final c = await gh.ciState(repo, pr.headSha);
        final prev = _ci[pr.number];
        if (prev != c) changed = true;
        if (!_first &&
            prev == CiState.pending &&
            (c == CiState.success || c == CiState.failure) &&
            notify) {
          await ref
              .read(notifierProvider)
              .show(
                'PR #${pr.number}: ${c == CiState.success ? '✅' : '❌'}',
                pr.title,
              );
        }
        _ci[pr.number] = c;
      }
    } catch (_) {
      return; // Polling is best-effort.
    }
    _first = false;
    if (changed) {
      ref.invalidate(runsProvider(repo));
      ref.invalidate(prsProvider(repo));
      state++;
    }
  }
}

final runWatcherProvider = NotifierProvider.family<RunWatcher, int, RepoRef>(
  RunWatcher.new,
);

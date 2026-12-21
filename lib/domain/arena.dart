import 'entities.dart';

/// One competing attempt in the Parallel Agent Arena (Best-of-N PRs).
class ArenaCandidate {
  const ArenaCandidate({
    required this.label,
    required this.branch,
    this.prNumber,
    this.ci = CiState.none,
    this.leaderApproved,
    this.linesChanged = 0,
    this.filesChanged = 0,
    this.built,
  });

  final String label;
  final String branch;
  final int? prNumber;
  final CiState ci;
  final bool? leaderApproved;
  final int linesChanged;
  final int filesChanged;

  /// The agent ran the project's build + tests itself and they passed (true),
  /// failed (false) or never ran (null).
  final bool? built;
}

class ArenaScored {
  const ArenaScored(this.candidate, this.score, this.summary);
  final ArenaCandidate candidate;
  final double score;
  final String summary;
}

/// Deterministic scorer that picks the best PR among parallel agent runs.
class ArenaScorer {
  static List<ArenaScored> rank(List<ArenaCandidate> candidates) {
    final scored = [
      for (final c in candidates) _scoreOne(c),
    ];
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored;
  }

  static ArenaScored _scoreOne(ArenaCandidate c) {
    var score = 0.0;
    final tags = <String>[];

    switch (c.ci) {
      case CiState.success:
        score += 100;
        tags.add('CI ✅');
      case CiState.pending:
        score += 35;
        tags.add('CI ⏳');
      case CiState.none:
        score += 20;
        tags.add('CI —');
      case CiState.failure:
        score -= 40;
        tags.add('CI ❌');
    }

    // The candidate's own build + test run: tests decide between solutions.
    if (c.built == true) {
      score += 60;
      tags.add('Tests ✅');
    } else if (c.built == false) {
      score -= 40;
      tags.add('Tests ❌');
    }

    if (c.leaderApproved == true) {
      score += 30;
      tags.add('Review ✅');
    } else if (c.leaderApproved == false) {
      score -= 15;
      tags.add('Review ⚠️');
    }

    // Prefer smaller, focused diffs (penalty saturates at 25 points).
    final diffPenalty = (c.linesChanged / 40.0).clamp(0.0, 25.0);
    score -= diffPenalty;
    if (c.filesChanged > 0) {
      tags.add('${c.filesChanged}f/${c.linesChanged}L');
    }

    return ArenaScored(c, score, tags.join(' · '));
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/agent/post_merge.dart';
import 'package:repopilot/domain/entities.dart';

PostMergeWatcher watcher(List<CiState> seq, {bool Function()? cancel}) {
  var i = 0;
  return PostMergeWatcher(
    fetch: () async => seq[i < seq.length ? i++ : seq.length - 1],
    isCancelled: cancel,
    maxPolls: 10,
  );
}

void main() {
  test('failure after merge is reported as broken', () async {
    expect(
      await watcher([CiState.pending, CiState.failure]).run(),
      PostMergeResult.broken,
    );
  });

  test('needs two successes in a row to call it healthy', () async {
    expect(
      await watcher([
        CiState.success,
        CiState.pending,
        CiState.success,
        CiState.success,
      ]).run(),
      PostMergeResult.healthy,
    );
  });

  test('no CI or never finishing is unknown, never broken', () async {
    expect(await watcher([CiState.none]).run(), PostMergeResult.unknown);
    expect(await watcher([CiState.pending]).run(), PostMergeResult.unknown);
  });

  test('network errors and cancellation stop quietly', () async {
    final err = PostMergeWatcher(fetch: () async => throw StateError('x'));
    expect(await err.run(), PostMergeResult.unknown);
    expect(
      await watcher([CiState.pending], cancel: () => true).run(),
      PostMergeResult.cancelled,
    );
  });
}

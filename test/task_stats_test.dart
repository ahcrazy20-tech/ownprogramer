import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/data/storage/task_stats_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

TaskRecord _r(TaskLevel l, int q) =>
    TaskRecord(repo: 'me/app', level: l, requests: q, at: DateTime(2026));

void main() {
  test('report text maps to a level', () {
    expect(levelOfReport('🟢 Low risk'), TaskLevel.green);
    expect(levelOfReport('🟡 x'), TaskLevel.yellow);
    expect(levelOfReport('🔴 x'), TaskLevel.red);
    expect(levelOfReport('hello'), isNull);
  });

  test('stats are stored, summarised and capped', () async {
    SharedPreferences.setMockInitialValues({});
    final store = TaskStatsStore(await SharedPreferences.getInstance());
    expect(store.read().total, 0);
    expect(store.read().greenRate, 0);
    await store.add(_r(TaskLevel.green, 4));
    await store.add(_r(TaskLevel.green, 6));
    await store.add(_r(TaskLevel.red, 2));
    await store.add(_r(TaskLevel.yellow, 8));
    final s = store.read();
    expect(s.total, 4);
    expect(s.greenRate, 0.5);
    expect(s.avgRequests, 5);
    expect(s.count(TaskLevel.red), 1);

    for (var i = 0; i < TaskStatsStore.max + 10; i++) {
      await store.add(_r(TaskLevel.green, 1));
    }
    expect(store.read().total, TaskStatsStore.max);
  });

  test('corrupt data reads as empty', () async {
    SharedPreferences.setMockInitialValues({'task_stats': 'not json'});
    final store = TaskStatsStore(await SharedPreferences.getInstance());
    expect(store.read().total, 0);
  });
}

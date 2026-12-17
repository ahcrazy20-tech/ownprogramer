import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Risk level of a finished task, taken from the app's own report.
enum TaskLevel { green, yellow, red }

TaskLevel? levelOfReport(String report) {
  if (report.startsWith('🟢')) return TaskLevel.green;
  if (report.startsWith('🟡')) return TaskLevel.yellow;
  if (report.startsWith('🔴')) return TaskLevel.red;
  return null;
}

class TaskRecord {
  const TaskRecord({
    required this.repo,
    required this.level,
    required this.requests,
    required this.at,
  });
  final String repo;
  final TaskLevel level;
  final int requests;
  final DateTime at;

  Map<String, Object> toJson() => {
    'r': repo,
    'l': level.index,
    'q': requests,
    't': at.millisecondsSinceEpoch,
  };

  static TaskRecord? fromJson(Object? j) {
    if (j is! Map) return null;
    final l = j['l'];
    if (l is! int || l < 0 || l >= TaskLevel.values.length) return null;
    return TaskRecord(
      repo: '${j['r']}',
      level: TaskLevel.values[l],
      requests: j['q'] is int ? j['q'] as int : 0,
      at: DateTime.fromMillisecondsSinceEpoch(
        j['t'] is int ? j['t'] as int : 0,
      ),
    );
  }
}

class TaskStats {
  const TaskStats(this.records);
  final List<TaskRecord> records;

  int get total => records.length;
  int count(TaskLevel l) => records.where((r) => r.level == l).length;

  /// Share of tasks the app rated low risk (build passed, facts clean).
  double get greenRate => total == 0 ? 0 : count(TaskLevel.green) / total;

  double get avgRequests =>
      total == 0 ? 0 : records.fold(0, (a, r) => a + r.requests) / total;
}

/// Keeps the outcome of the last [max] tasks so quality can be measured over
/// time (does a change to the prompts or guards actually help?).
class TaskStatsStore {
  TaskStatsStore(this._p);
  final SharedPreferences _p;
  static const _k = 'task_stats';
  static const max = 100;

  TaskStats read() {
    final raw = _p.getString(_k);
    if (raw == null) return const TaskStats([]);
    try {
      final list = (jsonDecode(raw) as List)
          .map(TaskRecord.fromJson)
          .whereType<TaskRecord>()
          .toList();
      return TaskStats(list);
    } catch (_) {
      return const TaskStats([]);
    }
  }

  Future<void> add(TaskRecord r) async {
    final all = [...read().records, r];
    final kept = all.length > max ? all.sublist(all.length - max) : all;
    await _p.setString(_k, jsonEncode([for (final x in kept) x.toJson()]));
  }

  Future<void> clear() => _p.remove(_k);
}

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/routing/router.dart';

/// Persistent memory of the smart router: which model succeeds on which kind
/// of task, who is cooling down after a 429, and today's request counts.
class RouterStore implements RouterSnapshot {
  RouterStore(this._p);
  final SharedPreferences _p;

  static const _kStats = 'router_stats';
  static const _kCool = 'router_cooldowns';
  static const _kDaily = 'router_daily';
  static const _kLimits = 'router_req_limits';

  Map<String, dynamic> _load(String k) {
    final s = _p.getString(k);
    if (s == null) return {};
    try {
      return Map<String, dynamic>.from(jsonDecode(s) as Map);
    } catch (_) {
      return {};
    }
  }

  static String _day([DateTime? t]) {
    final d = (t ?? DateTime.now()).toUtc();
    return '${d.year}-${d.month}-${d.day}';
  }

  @override
  (int, int) record(String modelId, TaskTier tier) {
    final v = _load(_kStats)['$modelId|${tier.name}'];
    if (v is List && v.length == 2) return (v[0] as int, v[1] as int);
    return (0, 0);
  }

  Future<void> recordResult(
    String modelId,
    TaskTier tier, {
    required bool success,
  }) {
    final m = _load(_kStats);
    final (s, f) = record(modelId, tier);
    m['$modelId|${tier.name}'] = success ? [s + 1, f] : [s, f + 1];
    return _p.setString(_kStats, jsonEncode(m));
  }

  @override
  DateTime? cooldownUntil(String modelId) {
    final v = _load(_kCool)[modelId];
    return v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
  }

  Future<void> setCooldown(String modelId, Duration d) {
    final m = _load(_kCool);
    m[modelId] = DateTime.now().add(d).millisecondsSinceEpoch;
    return _p.setString(_kCool, jsonEncode(m));
  }

  @override
  int usedToday(String modelId) {
    final v = _load(_kDaily)[modelId];
    if (v is Map && v['day'] == _day()) return (v['n'] as int?) ?? 0;
    return 0;
  }

  /// Counts one request; providers rarely report the daily quota themselves.
  Future<void> countRequest(String modelId) {
    final m = _load(_kDaily);
    m[modelId] = {'day': _day(), 'n': usedToday(modelId) + 1};
    return _p.setString(_kDaily, jsonEncode(m));
  }

  /// Per-request token limit learned from a "request too large" error.
  int? learnedRequestLimit(String modelId) {
    final v = _load(_kLimits)[modelId];
    return v is int ? v : null;
  }

  Future<void> learnRequestLimit(String modelId, int tokens) {
    final m = _load(_kLimits);
    m[modelId] = tokens;
    return _p.setString(_kLimits, jsonEncode(m));
  }

  Future<void> reset() async {
    await _p.remove(_kStats);
    await _p.remove(_kCool);
    await _p.remove(_kDaily);
    await _p.remove(_kLimits);
  }
}

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../app/settings.dart';
import '../../domain/bench/bench_runner.dart';
import '../../domain/bench/bench_tasks.dart';

/// Runs the fixed benchmark against the models the user picks, one task at a
/// time, with the keys already saved in the app. Works on the phone.
class BenchScreen extends ConsumerStatefulWidget {
  const BenchScreen({super.key});

  @override
  ConsumerState<BenchScreen> createState() => _BenchScreenState();
}

class _BenchScreenState extends ConsumerState<BenchScreen> {
  final _picked = <String>{};
  final _results = <String, List<BenchResult>>{};
  final _errors = <String, String>{};
  bool _quick = true;
  bool _running = false;
  bool _stop = false;
  String? _current;

  List<BenchTask> get _tasks => _quick
      ? benchTasks.where((t) => quickBenchIds.contains(t.id)).toList()
      : benchTasks;

  Future<void> _run() async {
    final st = ref.read(settingsProvider);
    final store = ref.read(secureStoreProvider);
    setState(() {
      _running = true;
      _stop = false;
      _results.clear();
      _errors.clear();
    });
    for (final m in st.models.where((m) => _picked.contains(m.id))) {
      if (_stop) break;
      try {
        final provider = await buildLlmProvider(m, store);
        _results[m.id] = [];
        for (final t in _tasks) {
          if (_stop) break;
          setState(() => _current = '${m.label} · ${t.id}');
          final r = await runBenchTask(provider, t);
          _results[m.id]!.add(r);
          // A dead key / quota stops this model, no point burning the rest.
          if (r.error != null && r.steps <= 1) {
            _errors[m.id] = r.error!;
            break;
          }
        }
      } catch (e) {
        _errors[m.id] = '$e';
      }
      if (mounted) setState(() {});
    }
    if (mounted) {
      setState(() {
        _running = false;
        _current = null;
      });
    }
  }

  String _summary() {
    final st = ref.read(settingsProvider);
    final b = StringBuffer('RepoPilot benchmark (${_tasks.length} tasks)\n');
    for (final m in st.models) {
      final rs = _results[m.id];
      if (rs == null) continue;
      final ok = rs.where((r) => r.passed).length;
      final tok = rs.fold<int>(0, (a, r) => a + r.tokens);
      final ms = rs.fold<int>(0, (a, r) => a + r.millis);
      b.writeln(
        '${m.label}: $ok/${rs.length} passed, $tok tokens, ${(ms / 1000).round()}s'
        '${_errors[m.id] != null ? ' (stopped: ${_errors[m.id]})' : ''}',
      );
      final failed = rs.where((r) => !r.passed).map((r) => r.taskId);
      if (failed.isNotEmpty) b.writeln('  failed: ${failed.join(', ')}');
    }
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final st = ref.watch(settingsProvider);
    final models = st.models.where((m) => m.model.isNotEmpty).toList();
    return Scaffold(
      appBar: AppBar(title: Text(s.benchTitle)),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text(s.benchHelp, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, label: Text(s.benchQuick)),
              ButtonSegment(value: false, label: Text(s.benchFull)),
            ],
            selected: {_quick},
            onSelectionChanged: _running
                ? null
                : (v) => setState(() => _quick = v.first),
          ),
          for (final m in models)
            CheckboxListTile(
              dense: true,
              value: _picked.contains(m.id),
              title: Text(m.label),
              subtitle: _resultLine(m.id),
              onChanged: _running
                  ? null
                  : (v) => setState(
                      () =>
                          v == true ? _picked.add(m.id) : _picked.remove(m.id),
                    ),
            ),
          if (_current != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('⏳ $_current'),
            ),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: _running
                      ? () => setState(() => _stop = true)
                      : _picked.isEmpty
                      ? null
                      : _run,
                  child: Text(_running ? s.benchStop : s.benchRun),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _results.isEmpty
                    ? null
                    : () => Clipboard.setData(ClipboardData(text: _summary())),
                child: Text(s.benchCopy),
              ),
            ],
          ),
          if (_picked.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(s.benchNoModels),
            ),
        ],
      ),
    );
  }

  Widget? _resultLine(String id) {
    final rs = _results[id];
    if (rs == null && _errors[id] == null) return null;
    final ok = (rs ?? []).where((r) => r.passed).length;
    final tok = (rs ?? []).fold<int>(0, (a, r) => a + r.tokens);
    final err = _errors[id];
    return Text(
      '$ok/${rs?.length ?? 0} ✓ · $tok tok${err != null ? ' · ⚠ $err' : ''}',
    );
  }
}

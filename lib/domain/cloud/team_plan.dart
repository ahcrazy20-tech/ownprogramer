import 'dart:convert';

/// One teammate: a sub-task with the files it owns.
class TeamTask {
  const TeamTask({required this.title, required this.task, required this.files});
  final String title;
  final String task;

  /// Paths or directory prefixes (`lib/data/`) this agent may change.
  final List<String> files;
}

class TeamPlan {
  const TeamPlan(this.tasks);
  final List<TeamTask> tasks;

  static const maxMembers = 4;

  static bool _overlap(String a, String b) {
    String n(String p) => p.replaceAll('\\', '/').replaceFirst(RegExp(r'^\./'), '');
    final x = n(a), y = n(b);
    if (x == y) return true;
    final xd = x.endsWith('/') ? x : '$x/';
    final yd = y.endsWith('/') ? y : '$y/';
    return xd.startsWith(yd) || yd.startsWith(xd);
  }

  /// Pairs of teammates that own overlapping paths (they would conflict at
  /// merge time). Empty = the split is safe to run in parallel.
  List<String> conflicts() {
    final out = <String>[];
    for (var i = 0; i < tasks.length; i++) {
      for (var j = i + 1; j < tasks.length; j++) {
        for (final a in tasks[i].files) {
          for (final b in tasks[j].files) {
            if (_overlap(a, b)) {
              out.add('"${tasks[i].title}" and "${tasks[j].title}" both touch $a');
            }
          }
        }
      }
    }
    return out;
  }

  /// The task text one teammate receives: its own job, its file ownership,
  /// and what the others do, so it neither duplicates nor collides.
  String instructionsFor(int index, String overall) {
    final me = tasks[index];
    final others = [
      for (var i = 0; i < tasks.length; i++)
        if (i != index) '- ${tasks[i].title}: ${tasks[i].files.join(', ')}',
    ];
    return '''
Overall goal (shared by a team of ${tasks.length} agents working in parallel on separate branches): $overall

YOUR part: ${me.task}

You may change ONLY these paths: ${me.files.join(', ')}.
Other teammates own: 
${others.isEmpty ? '(nobody)' : others.join('\n')}
Do not touch their files. If you need something from them, code against the obvious interface and say so in your summary.'''
        .trim();
  }
}

/// Parses the lead's JSON `{"tasks":[{"title","task","files":[...]}]}`.
/// Returns null when nothing usable (the caller falls back to one agent).
TeamPlan? parseTeamPlan(String raw) {
  final a = raw.indexOf('{');
  final b = raw.lastIndexOf('}');
  if (a < 0 || b <= a) return null;
  try {
    final j = jsonDecode(raw.substring(a, b + 1));
    if (j is! Map) return null;
    final out = <TeamTask>[];
    for (final t in (j['tasks'] as List? ?? const [])) {
      if (t is! Map) continue;
      final files = [
        for (final f in (t['files'] as List? ?? const []))
          if ('$f'.trim().isNotEmpty && !'$f'.contains('..') && !'$f'.startsWith('/')) '$f'.trim(),
      ];
      final task = '${t['task'] ?? ''}'.trim();
      if (task.isEmpty || files.isEmpty) continue;
      out.add(TeamTask(title: '${t['title'] ?? task}'.trim(), task: task, files: files));
      if (out.length >= TeamPlan.maxMembers) break;
    }
    return out.length < 2 ? null : TeamPlan(out);
  } catch (_) {
    return null;
  }
}

String teamLeadPrompt(String languageName, String tree) => '''
You are the TEAM LEAD. Split the task into 2 to ${TeamPlan.maxMembers} independent sub-tasks that separate agents can do IN PARALLEL on separate git branches.
Hard rule: sub-tasks must own DISJOINT files or directories (no two agents edit the same file). If the work cannot be split that way, return {"tasks":[]}.
Answer ONLY with JSON, no prose, no code fences:
{"tasks":[{"title":"short in $languageName","task":"complete instructions for the agent","files":["paths or directory prefixes this agent may change"]}]}
Repository files:
$tree''';

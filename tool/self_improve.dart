// Weekly self-improvement script (run by .github/workflows/self-improve.yml).
// Reads the agent's recent PRs and their failing checks from the GitHub API,
// writes assets/learned_rules.json and docs/self-improve-report.md.
// Usage: dart run tool/self_improve.dart   (needs GITHUB_TOKEN, GITHUB_REPOSITORY)
import 'dart:convert';
import 'dart:io';

import 'package:repopilot/domain/self_improve/analysis.dart';

Future<dynamic> get(HttpClient c, String token, String path) async {
  final req = await c.getUrl(Uri.parse('https://api.github.com$path'));
  req.headers
    ..set('Authorization', 'Bearer $token')
    ..set('Accept', 'application/vnd.github+json')
    ..set('User-Agent', 'repopilot-self-improve');
  final res = await req.close();
  final text = await res.transform(utf8.decoder).join();
  if (res.statusCode >= 400) throw HttpException('$path -> ${res.statusCode}');
  return jsonDecode(text);
}

Future<void> main() async {
  final token = Platform.environment['GITHUB_TOKEN'] ?? '';
  final repo = Platform.environment['GITHUB_REPOSITORY'] ?? '';
  if (token.isEmpty || repo.isEmpty) {
    stderr.writeln('GITHUB_TOKEN and GITHUB_REPOSITORY are required.');
    exit(2);
  }
  final c = HttpClient();
  final since = DateTime.now().toUtc().subtract(const Duration(days: 60));
  final prs = await get(c, token, '/repos/$repo/pulls?state=closed&per_page=100&sort=updated&direction=desc') as List;
  final samples = <PrSample>[];
  for (final p in prs) {
    final head = (p['head']['ref'] as String?) ?? '';
    if (!head.startsWith('ai/') || head.startsWith('ai/revert-pr-')) continue;
    final closedAt = DateTime.tryParse('${p['closed_at']}');
    if (closedAt != null && closedAt.isBefore(since)) continue;
    final merged = p['merged_at'] != null;
    var failure = '';
    try {
      final sha = p['head']['sha'];
      final runs = await get(c, token, '/repos/$repo/commits/$sha/check-runs?per_page=50');
      failure = [
        for (final r in (runs['check_runs'] as List))
          if (r['conclusion'] == 'failure')
            '${r['name']} ${r['output']?['title'] ?? ''} ${r['output']?['summary'] ?? ''}',
      ].join('\n');
    } catch (_) {
      // Checks may be gone; the PR still counts for merge rate.
    }
    samples.add(PrSample(
      number: p['number'] as int,
      headRef: head,
      merged: merged,
      body: (p['body'] as String?) ?? '',
      failureText: failure,
    ));
  }
  final out = analyze(samples, generatedAt: DateTime.now().toUtc().toIso8601String().substring(0, 10));
  File('assets/learned_rules.json').writeAsStringSync('${out.toJsonString()}\n');
  Directory('docs').createSync(recursive: true);
  File('docs/self-improve-report.md').writeAsStringSync(out.report());
  stdout.writeln(out.report());
}

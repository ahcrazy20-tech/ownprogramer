import 'dart:convert';
import 'dart:math' as math;

enum BrainKind { convention, pitfall, decision, architecture }

class BrainEntry {
  const BrainEntry({
    required this.id,
    required this.text,
    required this.kind,
    this.tags = const [],
    this.source = '',
    required this.updatedAt,
  });

  final String id;
  final String text;
  final BrainKind kind;
  final List<String> tags;
  final String source;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'kind': kind.name,
    'tags': tags,
    'source': source,
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory BrainEntry.fromJson(Map<String, dynamic> j) => BrainEntry(
    id: (j['id'] as String?) ?? '${DateTime.now().microsecondsSinceEpoch}',
    text: (j['text'] as String?) ?? '',
    kind: BrainKind.values.firstWhere(
      (k) => k.name == j['kind'],
      orElse: () => BrainKind.convention,
    ),
    tags: [for (final t in (j['tags'] as List?) ?? const []) '$t'],
    source: (j['source'] as String?) ?? '',
    updatedAt:
        DateTime.tryParse((j['updatedAt'] as String?) ?? '') ?? DateTime.now(),
  );
}

/// Pure-Dart long-term project memory (zero extra API cost).
///
/// Uses lightweight BM25 ranking across English and Arabic tokens to surface
/// only the most relevant memories for the active prompt.
class RepoBrain {
  static final _tokenRe = RegExp(r'[\p{L}\p{N}_./-]+', unicode: true);
  static final _stopWords = <String>{
    'the', 'and', 'for', 'with', 'that', 'this', 'from', 'into', 'are', 'was',
    'not', 'use', 'used', 'using', 'will', 'can', 'should', 'have', 'has', 'had',
    'في', 'من', 'على', 'إلى', 'عن', 'مع', 'هذا', 'هذه', 'التي', 'الذي', 'أن',
    'لا', 'ما', 'يا', 'او', 'أو', 'كل', 'بعد', 'قبل',
  };

  static List<String> tokenize(String text) {
    final out = <String>[];
    for (final m in _tokenRe.allMatches(text.toLowerCase())) {
      final t = m.group(0)!;
      if (t.length < 2 || _stopWords.contains(t)) continue;
      out.add(t);
    }
    return out;
  }

  /// Extracts concise reusable entries (conventions, pitfalls, decisions)
  /// from a merged PR summary, CI report, or chat note.
  static List<BrainEntry> extractFromText(
    String text, {
    String source = '',
    int maxEntries = 5,
    DateTime? now,
  }) {
    final t = now ?? DateTime.now();
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.replaceFirst(RegExp(r'^[-*•\d.)\s]+'), '').trim())
        .where((l) => l.length >= 18 && l.length <= 280)
        .toList();

    final out = <BrainEntry>[];
    for (var i = 0; i < lines.length && out.length < maxEntries; i++) {
      final line = lines[i];
      final lower = line.toLowerCase();
      final BrainKind? kind;
      if (lower.contains('never') ||
          lower.contains('avoid') ||
          lower.contains('warning') ||
          lower.contains('error') ||
          lower.contains('failed') ||
          lower.contains('تجنب') ||
          lower.contains('ممنوع') ||
          lower.contains('خطأ') ||
          lower.contains('فشل')) {
        kind = BrainKind.pitfall;
      } else if (lower.contains('always') ||
          lower.contains('must') ||
          lower.contains('use ') ||
          lower.contains('convention') ||
          lower.contains('دايما') ||
          lower.contains('لازم') ||
          lower.contains('استخدم')) {
        kind = BrainKind.convention;
      } else if (lower.contains('decided') ||
          lower.contains('chose') ||
          lower.contains('architecture') ||
          lower.contains('قرار') ||
          lower.contains('معمارية') ||
          lower.contains('هيكلة')) {
        kind = BrainKind.decision;
      } else {
        kind = null;
      }
      if (kind == null) continue;
      final tags = tokenize(line).toSet().take(6).toList();
      out.add(
        BrainEntry(
          id: '${t.microsecondsSinceEpoch}_$i',
          text: line,
          kind: kind,
          tags: tags,
          source: source,
          updatedAt: t,
        ),
      );
    }
    return out;
  }

  /// Returns up to [limit] entries ranked by BM25 relevance against [query].
  static List<BrainEntry> search(
    List<BrainEntry> entries,
    String query, {
    int limit = 5,
  }) {
    if (entries.isEmpty) return const [];
    final qTokens = tokenize(query).toSet();
    if (qTokens.isEmpty) {
      final copy = List.of(entries)
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return copy.take(limit).toList();
    }

    final docs = [
      for (final e in entries) tokenize('${e.text} ${e.tags.join(' ')}'),
    ];
    final avgDl = docs.fold<int>(0, (s, d) => s + d.length) / docs.length;
    final df = <String, int>{};
    for (final q in qTokens) {
      df[q] = docs.where((d) => d.contains(q)).length;
    }

    const k1 = 1.5;
    const b = 0.75;
    final n = entries.length;
    final scored = <(BrainEntry, double)>[];

    for (var i = 0; i < n; i++) {
      final d = docs[i];
      if (d.isEmpty) continue;
      var score = 0.0;
      final freqs = <String, int>{};
      for (final tok in d) {
        freqs[tok] = (freqs[tok] ?? 0) + 1;
      }
      for (final q in qTokens) {
        final f = freqs[q] ?? 0;
        if (f == 0) continue;
        final docFreq = df[q] ?? 0;
        final idf = math.log(((n - docFreq + 0.5) / (docFreq + 0.5)) + 1.0);
        final denom =
            f + k1 * (1.0 - b + b * (d.length / (avgDl <= 0 ? 1 : avgDl)));
        score += idf * ((f * (k1 + 1.0)) / denom);
      }
      if (score > 0) {
        if (entries[i].kind == BrainKind.pitfall) score *= 1.15;
        scored.add((entries[i], score));
      }
    }

    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final s in scored.take(limit)) s.$1];
  }

  /// Formats selected memories into a compact block for prompt injection.
  static String formatPromptBlock(
    List<BrainEntry> relevant, {
    int maxChars = 1200,
  }) {
    if (relevant.isEmpty) return '';
    final buf = StringBuffer('## Repo Brain (Relevant Project Memory)\n');
    for (final e in relevant) {
      final line = '- [${e.kind.name}] ${e.text}\n';
      if (buf.length + line.length > maxChars) break;
      buf.write(line);
    }
    return buf.toString().trim();
  }

  static String encodeList(List<BrainEntry> entries) =>
      jsonEncode([for (final e in entries) e.toJson()]);

  static List<BrainEntry> decodeList(String raw) {
    if (raw.trim().isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return [
        for (final item in list)
          BrainEntry.fromJson(Map<String, dynamic>.from(item as Map)),
      ];
    } catch (_) {
      return const [];
    }
  }
}

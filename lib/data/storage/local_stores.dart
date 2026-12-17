import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/chat.dart';
import '../../domain/tools/tool_executor.dart';

/// Per-repo notes the model can read and extend (idea: repo memory).
class PrefsNotesStore implements NotesStore {
  PrefsNotesStore(this._p);
  final SharedPreferences _p;
  static String _k(String repo) => 'notes_$repo';

  @override
  Future<String> read(String repo) async => _p.getString(_k(repo)) ?? '';

  Future<void> write(String repo, String text) => _p.setString(_k(repo), text);

  @override
  Future<void> append(String repo, String note) async {
    final cur = await read(repo);
    final next = cur.trim().isEmpty ? '- $note' : '$cur\n- $note';
    // Keep the notes small: they are sent with every request.
    await write(
      repo,
      next.length > 3000 ? next.substring(next.length - 3000) : next,
    );
  }
}

/// Persists chat transcripts per repo.
class ChatStore {
  ChatStore(this._p);
  final SharedPreferences _p;
  static String _k(String repo) => 'chat_$repo';
  static String _sk(String repo) => 'chat_session_$repo';

  /// The working branch and open PR of a chat, so a resumed task keeps
  /// committing to the same branch after the app was closed.
  ({String? branch, int? pr}) loadSession(String repo) {
    final s = _p.getString(_sk(repo));
    if (s == null) return (branch: null, pr: null);
    try {
      final j = jsonDecode(s) as Map;
      return (
        branch: j['b'] is String ? j['b'] as String : null,
        pr: j['p'] is int ? j['p'] as int : null,
      );
    } catch (_) {
      return (branch: null, pr: null);
    }
  }

  Future<void> saveSession(String repo, String? branch, int? pr) {
    if (branch == null && pr == null) return _p.remove(_sk(repo));
    return _p.setString(_sk(repo), jsonEncode({'b': branch, 'p': pr}));
  }

  List<ChatMessage> load(String repo) {
    final s = _p.getString(_k(repo));
    if (s == null) return [];
    try {
      return ChatMessage.decodeList(s);
    } catch (_) {
      return [];
    }
  }

  Future<void> save(String repo, List<ChatMessage> messages) {
    final tail = messages.length > 80
        ? messages.sublist(messages.length - 80)
        : messages;
    // Drop a leading tool message left orphaned by trimming.
    var start = 0;
    while (start < tail.length && tail[start].role != ChatRole.user) {
      start++;
    }
    final trimmed = tail.sublist(start).map((m) {
      if (m.role == ChatRole.tool && m.text.length > 3000) {
        return ChatMessage(
          role: m.role,
          text: '${m.text.substring(0, 3000)}\n[truncated]',
          toolCallId: m.toolCallId,
          toolName: m.toolName,
          isError: m.isError,
          at: m.at,
        );
      }
      return m;
    }).toList();
    return _p.setString(_k(repo), ChatMessage.encodeList(trimmed));
  }

  Future<void> clear(String repo) async {
    await _p.remove(_k(repo));
    await _p.remove(_sk(repo));
  }
}

/// Token counters per model and per chat, plus an optional per-chat budget.
class UsageStore {
  UsageStore(this._p);
  final SharedPreferences _p;

  int total() => _p.getInt('usage_total') ?? 0;
  int forModel(String id) => _p.getInt('usage_model_$id') ?? 0;
  int forChat(String repo) => _p.getInt('usage_chat_$repo') ?? 0;

  /// Counters are updated synchronously in the in-memory cache, so readers
  /// see the new value immediately; the returned future is the disk write.
  Future<void> add(String repo, String modelId, int tokens) {
    return Future.wait([
      _p.setInt('usage_total', total() + tokens),
      _p.setInt('usage_model_$modelId', forModel(modelId) + tokens),
      _p.setInt('usage_chat_$repo', forChat(repo) + tokens),
    ]);
  }

  Future<void> resetChat(String repo) => _p.remove('usage_chat_$repo');

  Future<void> resetAll() async {
    for (final k
        in _p.getKeys().where((k) => k.startsWith('usage_')).toList()) {
      await _p.remove(k);
    }
  }
}

class RecentReposStore {
  RecentReposStore(this._p);
  final SharedPreferences _p;
  static const _k = 'recent_repos';

  List<String> load() => _p.getStringList(_k) ?? [];

  Future<void> touch(String fullName) async {
    final l = load()..remove(fullName);
    l.insert(0, fullName);
    await _p.setStringList(_k, l.take(8).toList());
  }
}

/// Cached repo maps, keyed by repo and the default-branch commit they were
/// built from (a new commit invalidates the cache).
class RepoMapStore {
  RepoMapStore(this._p);
  final SharedPreferences _p;
  static String _k(String repo) => 'repomap_$repo';

  String? read(String repo, String sha) {
    final s = _p.getString(_k(repo));
    if (s == null) return null;
    final i = s.indexOf('\n');
    if (i < 0 || s.substring(0, i) != sha) return null;
    return s.substring(i + 1);
  }

  Future<void> write(String repo, String sha, String map) =>
      _p.setString(_k(repo), '$sha\n$map');
}

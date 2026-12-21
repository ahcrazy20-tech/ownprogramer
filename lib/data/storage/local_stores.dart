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

/// Metadata for a named chat thread belonging to a repository.
class ChatThread {
  const ChatThread({
    required this.id,
    required this.title,
    this.branch,
    this.pr,
    required this.updatedAt,
  });

  static const defaultId = 'default';

  final String id;
  final String title;
  final String? branch;
  final int? pr;
  final DateTime updatedAt;

  ChatThread copyWith({
    String? title,
    Object? branch = _keep,
    Object? pr = _keep,
    DateTime? updatedAt,
  }) => ChatThread(
    id: id,
    title: title ?? this.title,
    branch: identical(branch, _keep) ? this.branch : branch as String?,
    pr: identical(pr, _keep) ? this.pr : pr as int?,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'b': branch,
    'p': pr,
    'at': updatedAt.toIso8601String(),
  };

  factory ChatThread.fromJson(Map<String, dynamic> j) => ChatThread(
    id: (j['id'] as String?) ?? defaultId,
    title: (j['title'] as String?) ?? 'Main',
    branch: j['b'] is String ? j['b'] as String : null,
    pr: j['p'] is int ? j['p'] as int : null,
    updatedAt:
        DateTime.tryParse((j['at'] as String?) ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );
}

const Object _keep = Object();

/// Persists chat transcripts per repo (supports multiple named threads while
/// keeping the `'default'` thread on the legacy storage keys).
class ChatStore {
  ChatStore(this._p);
  final SharedPreferences _p;

  static String _k(String repo, [String threadId = ChatThread.defaultId]) =>
      threadId == ChatThread.defaultId ? 'chat_$repo' : 'chat_${repo}__$threadId';
  static String _sk(String repo, [String threadId = ChatThread.defaultId]) =>
      threadId == ChatThread.defaultId
      ? 'chat_session_$repo'
      : 'chat_session_${repo}__$threadId';
  static String _threadsKey(String repo) => 'chat_threads_$repo';
  static String _activeKey(String repo) => 'chat_active_thread_$repo';

  List<ChatThread> listThreads(String repo) {
    final raw = _p.getString(_threadsKey(repo));
    final list = <ChatThread>[];
    if (raw != null) {
      try {
        for (final e in jsonDecode(raw) as List) {
          if (e is Map) {
            list.add(ChatThread.fromJson(Map<String, dynamic>.from(e)));
          }
        }
      } catch (_) {}
    }
    if (!list.any((t) => t.id == ChatThread.defaultId)) {
      final snap = loadSession(repo, threadId: ChatThread.defaultId);
      list.insert(
        0,
        ChatThread(
          id: ChatThread.defaultId,
          title: 'Main',
          branch: snap.branch,
          pr: snap.pr,
          updatedAt: DateTime.now(),
        ),
      );
    }
    return list;
  }

  Future<void> _saveThreads(String repo, List<ChatThread> list) =>
      _p.setString(_threadsKey(repo), jsonEncode([for (final t in list) t.toJson()]));

  String activeThreadId(String repo) {
    final id = _p.getString(_activeKey(repo)) ?? ChatThread.defaultId;
    final list = listThreads(repo);
    return list.any((t) => t.id == id) ? id : ChatThread.defaultId;
  }

  Future<void> setActiveThread(String repo, String threadId) =>
      _p.setString(_activeKey(repo), threadId);

  Future<ChatThread> createThread(String repo, String title) async {
    final list = listThreads(repo);
    final id = 't_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
    final clean = title.trim().isEmpty ? 'Thread ${list.length + 1}' : title.trim();
    final thread = ChatThread(id: id, title: clean, updatedAt: DateTime.now());
    list.add(thread);
    await _saveThreads(repo, list);
    await setActiveThread(repo, id);
    return thread;
  }

  Future<void> renameThread(String repo, String threadId, String title) async {
    final clean = title.trim();
    if (clean.isEmpty) return;
    final list = [
      for (final t in listThreads(repo))
        t.id == threadId ? t.copyWith(title: clean) : t,
    ];
    await _saveThreads(repo, list);
  }

  Future<void> deleteThread(String repo, String threadId) async {
    if (threadId == ChatThread.defaultId) {
      await clear(repo, threadId: threadId);
      return;
    }
    await clear(repo, threadId: threadId);
    final list = listThreads(repo).where((t) => t.id != threadId).toList();
    await _saveThreads(repo, list);
    if (activeThreadId(repo) == threadId) {
      await setActiveThread(repo, ChatThread.defaultId);
    }
  }

  /// The working branch and open PR of a chat, so a resumed task keeps
  /// committing to the same branch after the app was closed.
  ({String? branch, int? pr}) loadSession(
    String repo, {
    String threadId = ChatThread.defaultId,
  }) {
    final s = _p.getString(_sk(repo, threadId));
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

  Future<void> saveSession(
    String repo,
    String? branch,
    int? pr, {
    String threadId = ChatThread.defaultId,
  }) async {
    if (branch == null && pr == null) {
      await _p.remove(_sk(repo, threadId));
    } else {
      await _p.setString(_sk(repo, threadId), jsonEncode({'b': branch, 'p': pr}));
    }
    final list = [
      for (final t in listThreads(repo))
        t.id == threadId
            ? t.copyWith(branch: branch, pr: pr, updatedAt: DateTime.now())
            : t,
    ];
    await _saveThreads(repo, list);
  }

  List<ChatMessage> load(
    String repo, {
    String threadId = ChatThread.defaultId,
  }) {
    final s = _p.getString(_k(repo, threadId));
    if (s == null) return [];
    try {
      return ChatMessage.decodeList(s);
    } catch (_) {
      return [];
    }
  }

  Future<void> save(
    String repo,
    List<ChatMessage> messages, {
    String threadId = ChatThread.defaultId,
  }) {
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
    return _p.setString(_k(repo, threadId), ChatMessage.encodeList(trimmed));
  }

  Future<void> clear(
    String repo, {
    String threadId = ChatThread.defaultId,
  }) async {
    await _p.remove(_k(repo, threadId));
    await _p.remove(_sk(repo, threadId));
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

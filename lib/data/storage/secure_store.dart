import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// All credentials live here and nowhere else. Never logged, never hardcoded.
class SecureStore {
  SecureStore([FlutterSecureStorage? storage])
    : _s = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _s;

  static const _github = 'github_token';
  static String _ai(String ref) => 'ai_key_$ref';

  Future<String?> githubToken() => _s.read(key: _github);
  Future<void> setGithubToken(String? v) => _write(_github, v);

  /// GitHub Models uses the GitHub token (needs the "models" permission)
  /// unless a separate key was saved for it.
  Future<String?> aiKey(String ref) async {
    final v = await _s.read(key: _ai(ref));
    if ((v == null || v.isEmpty) && ref == 'github-models') {
      return githubToken();
    }
    // The leader's own OpenRouter slot reuses the main key until set.
    if ((v == null || v.isEmpty) && ref == 'openrouter#leader') {
      return _s.read(key: _ai('openrouter'));
    }
    return v;
  }
  Future<void> setAiKey(String ref, String? v) => _write(_ai(ref), v);

  static String _mcp(String id) => 'mcp_key_$id';
  Future<String?> mcpKey(String id) => _s.read(key: _mcp(id));
  Future<void> setMcpKey(String id, String? v) => _write(_mcp(id), v);

  Future<void> _write(String k, String? v) async {
    if (v == null || v.trim().isEmpty) {
      await _s.delete(key: k);
    } else {
      await _s.write(key: k, value: v.trim());
    }
  }

  Future<void> clearAll() => _s.deleteAll();
}

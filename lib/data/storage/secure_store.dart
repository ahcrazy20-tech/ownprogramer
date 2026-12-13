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

  Future<String?> aiKey(String ref) => _s.read(key: _ai(ref));
  Future<void> setAiKey(String ref, String? v) => _write(_ai(ref), v);

  Future<void> _write(String k, String? v) async {
    if (v == null || v.trim().isEmpty) {
      await _s.delete(key: k);
    } else {
      await _s.write(key: k, value: v.trim());
    }
  }

  Future<void> clearAll() => _s.deleteAll();
}

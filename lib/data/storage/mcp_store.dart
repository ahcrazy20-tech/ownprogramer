import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/mcp/mcp_server.dart';

/// The user's MCP servers (no keys: those are in the secure store).
class McpStore {
  McpStore(this._p);
  final SharedPreferences _p;
  static const _k = 'mcp_servers';

  List<McpServerConfig> load() {
    final s = _p.getString(_k);
    if (s == null) return const [];
    try {
      return McpServerConfig.decodeList(s);
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(List<McpServerConfig> l) =>
      _p.setString(_k, McpServerConfig.encodeList(l));
}

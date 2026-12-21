import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/storage/mcp_store.dart';
import '../domain/mcp/mcp_server.dart';
import 'providers.dart';
import 'settings.dart';

final mcpStoreProvider = Provider<McpStore>(
  (ref) => McpStore(ref.watch(prefsProvider)),
);

class McpServersNotifier extends Notifier<List<McpServerConfig>> {
  @override
  List<McpServerConfig> build() => ref.read(mcpStoreProvider).load();

  Future<void> _set(List<McpServerConfig> l) async {
    state = l;
    await ref.read(mcpStoreProvider).save(l);
  }

  /// Adds or replaces a server; [key] (when not null) is saved securely.
  Future<void> upsert(McpServerConfig s, {String? key}) async {
    final exists = state.any((x) => x.id == s.id);
    await _set(
      exists ? [for (final x in state) x.id == s.id ? s : x] : [...state, s],
    );
    if (key != null) await ref.read(secureStoreProvider).setMcpKey(s.id, key);
  }

  Future<void> setEnabled(String id, bool on) =>
      _set([for (final x in state) x.id == id ? x.copyWith(enabled: on) : x]);

  Future<void> setToolEnabled(String serverId, String toolName, bool on) {
    return _set([
      for (final x in state)
        if (x.id == serverId)
          x.copyWith(
            disabledTools: on
                ? (Set<String>.of(x.disabledTools)..remove(toolName))
                : (Set<String>.of(x.disabledTools)..add(toolName)),
          )
        else
          x,
    ]);
  }

  Future<void> remove(String id) async {
    await _set([
      for (final x in state)
        if (x.id != id) x,
    ]);
    await ref.read(secureStoreProvider).setMcpKey(id, null);
  }
}

final mcpServersProvider =
    NotifierProvider<McpServersNotifier, List<McpServerConfig>>(
      McpServersNotifier.new,
    );

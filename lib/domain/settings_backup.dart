import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'mcp/mcp_server.dart';
import 'model_config.dart';

/// Exports and imports non-secret RepoPilot configuration (model lineup,
/// leader/worker chains, flags, MCP server configs without keys, and repo notes).
/// API keys and GitHub tokens are NEVER included.
class SettingsBackup {
  static const int currentVersion = 1;

  static const _stringKeys = [
    'lang',
    'theme',
    'default_model',
    'fallback_model',
    'compare_model',
    'debug_reviewer',
  ];
  static const _intKeys = [
    'token_budget',
    'max_review_rounds',
    'max_debug_rounds',
  ];
  static const _boolKeys = [
    'notifications',
    'smart_routing',
    'auto_merge',
    'test_first',
    'claude_auto_review',
    'attach_trace',
    'leader_mode',
  ];
  static const _listKeys = ['leader_chain', 'worker_chain'];

  /// Builds a portable JSON string excluding all API keys and tokens.
  static String exportJson(SharedPreferences prefs) {
    final settings = <String, dynamic>{};
    for (final k in _stringKeys) {
      final v = prefs.getString(k);
      if (v != null) settings[k] = v;
    }
    for (final k in _intKeys) {
      final v = prefs.getInt(k);
      if (v != null) settings[k] = v;
    }
    for (final k in _boolKeys) {
      final v = prefs.getBool(k);
      if (v != null) settings[k] = v;
    }
    for (final k in _listKeys) {
      final v = prefs.getStringList(k);
      if (v != null) settings[k] = v;
    }

    final modelsRaw = prefs.getString('models');
    final models = modelsRaw == null
        ? ModelConfig.defaults.map((m) => m.toJson()).toList()
        : ModelConfig.decodeList(modelsRaw).map((m) => m.toJson()).toList();

    final mcpRaw = prefs.getString('mcp_servers');
    final mcpServers = mcpRaw == null
        ? const <Map<String, dynamic>>[]
        : McpServerConfig.decodeList(mcpRaw).map((s) => s.toJson()).toList();

    final repoNotes = <String, String>{};
    for (final k in prefs.getKeys()) {
      if (k.startsWith('notes_')) {
        final v = prefs.getString(k);
        if (v != null && v.isNotEmpty) {
          repoNotes[k.substring('notes_'.length)] = v;
        }
      }
    }

    return const JsonEncoder.withIndent('  ').convert({
      'app': 'repopilot',
      'version': currentVersion,
      'settings': settings,
      'models': models,
      'mcpServers': mcpServers,
      'repoNotes': repoNotes,
    });
  }

  /// Validates and restores a backup JSON produced by [exportJson].
  /// Returns a summary of restored sections.
  static Future<({int models, int mcpServers, int notes})> importJson(
    SharedPreferences prefs,
    String rawJson,
  ) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException {
      throw const FormatException('Invalid JSON backup.');
    }
    if (decoded is! Map) {
      throw const FormatException('Backup root must be a JSON object.');
    }
    final version = decoded['version'];
    if (version is! int || version > currentVersion) {
      throw const FormatException('Unsupported backup version.');
    }

    final settings = decoded['settings'];
    if (settings is Map) {
      for (final k in _stringKeys) {
        if (settings[k] is String) {
          await prefs.setString(k, settings[k] as String);
        }
      }
      for (final k in _intKeys) {
        if (settings[k] is int) {
          await prefs.setInt(k, settings[k] as int);
        }
      }
      for (final k in _boolKeys) {
        if (settings[k] is bool) {
          await prefs.setBool(k, settings[k] as bool);
        }
      }
      for (final k in _listKeys) {
        if (settings[k] is List) {
          await prefs.setStringList(
            k,
            [for (final e in settings[k] as List) '$e'],
          );
        }
      }
    }

    var modelCount = 0;
    final modelsRaw = decoded['models'];
    if (modelsRaw is List && modelsRaw.isNotEmpty) {
      final parsed = [
        for (final e in modelsRaw)
          if (e is Map) ModelConfig.fromJson(Map<String, dynamic>.from(e)),
      ];
      if (parsed.isNotEmpty) {
        await prefs.setString('models', ModelConfig.encodeList(parsed));
        modelCount = parsed.length;
      }
    }

    var mcpCount = 0;
    final mcpRaw = decoded['mcpServers'];
    if (mcpRaw is List) {
      final parsed = [
        for (final e in mcpRaw)
          if (e is Map) McpServerConfig.fromJson(Map<String, dynamic>.from(e)),
      ];
      await prefs.setString('mcp_servers', McpServerConfig.encodeList(parsed));
      mcpCount = parsed.length;
    }

    var noteCount = 0;
    final notesRaw = decoded['repoNotes'];
    if (notesRaw is Map) {
      for (final e in notesRaw.entries) {
        final key = '${e.key}';
        final val = e.value;
        if (key.isNotEmpty && val is String) {
          await prefs.setString('notes_$key', val);
          noteCount++;
        }
      }
    }

    return (models: modelCount, mcpServers: mcpCount, notes: noteCount);
  }
}

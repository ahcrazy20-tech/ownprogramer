import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/core/zip_extract.dart';
import 'package:repopilot/data/mcp/mcp_client.dart';
import 'package:repopilot/data/storage/local_stores.dart';
import 'package:repopilot/domain/apk_preview.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/conflict_resolver.dart';
import 'package:repopilot/domain/mcp/mcp_hub.dart';
import 'package:repopilot/domain/mcp/mcp_server.dart';
import 'package:repopilot/domain/settings_backup.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Builds a minimal valid stored (method 0) ZIP containing a single file.
Uint8List _buildStoredZip(String filename, List<int> content) {
  final nameBytes = utf8.encode(filename);
  final out = BytesBuilder();

  void u16(BytesBuilder b, int v) =>
      b.add([v & 0xff, (v >> 8) & 0xff]);
  void u32(BytesBuilder b, int v) => b.add([
    v & 0xff,
    (v >> 8) & 0xff,
    (v >> 16) & 0xff,
    (v >> 24) & 0xff,
  ]);

  // Local file header
  u32(out, 0x04034b50);
  u16(out, 20);
  u16(out, 0);
  u16(out, 0); // stored
  u16(out, 0);
  u16(out, 0);
  u32(out, 0); // crc32 (unchecked by minimal reader)
  u32(out, content.length);
  u32(out, content.length);
  u16(out, nameBytes.length);
  u16(out, 0);
  out.add(nameBytes);
  out.add(content);

  final cdOffset = out.length;
  final cd = BytesBuilder();
  u32(cd, 0x02014b50);
  u16(cd, 20);
  u16(cd, 20);
  u16(cd, 0);
  u16(cd, 0); // stored
  u16(cd, 0);
  u16(cd, 0);
  u32(cd, 0);
  u32(cd, content.length);
  u32(cd, content.length);
  u16(cd, nameBytes.length);
  u16(cd, 0);
  u16(cd, 0);
  u16(cd, 0);
  u16(cd, 0);
  u32(cd, 0);
  u32(cd, 0); // local header offset
  cd.add(nameBytes);
  final cdBytes = cd.toBytes();
  out.add(cdBytes);

  // End of central directory
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, 1);
  u16(out, 1);
  u32(out, cdBytes.length);
  u32(out, cdOffset);
  u16(out, 0);

  return out.toBytes();
}

void main() {
  test('extractFirstApkFromZip extracts stored APK entry', () {
    final payload = [1, 2, 3, 4, 5];
    final zip = _buildStoredZip('build/repopilot.apk', payload);
    final hit = extractFirstApkFromZip(zip);
    expect(hit, isNotNull);
    expect(hit!.name, 'build/repopilot.apk');
    expect(hit.bytes, Uint8List.fromList(payload));
  });

  test('ApkPreview.pickWithId returns artifact id, name, and size', () {
    final hit = ApkPreview.pickWithId([
      {'id': 1, 'name': 'logs', 'size_in_bytes': 100, 'expired': false},
      {'id': 2, 'name': 'old-apk', 'size_in_bytes': 200, 'expired': true},
      {'id': 99, 'name': 'repopilot-apk', 'size_in_bytes': 4096, 'expired': false},
    ]);
    expect(hit, (99, 'repopilot-apk', 4096));
    expect(ApkPreview.pick([
      {'id': 99, 'name': 'repopilot-apk', 'size_in_bytes': 4096, 'expired': false},
    ]), ('repopilot-apk', 4096));
  });

  test('ConflictResolver detects markers, parses hunks, and builds prompt', () {
    const text = '''
line1
<<<<<<< HEAD
ours line
=======
theirs line
>>>>>>> main
line2
''';
    expect(ConflictResolver.hasConflictMarkers(text), isTrue);
    final hunks = ConflictResolver.parseHunks(text);
    expect(hunks.length, 1);
    expect(hunks.first.ours.trim(), 'ours line');
    expect(hunks.first.theirs.trim(), 'theirs line');
    expect(hunks.first.oursLabel, 'HEAD');
    expect(hunks.first.theirsLabel, 'main');

    final prompt = ConflictResolver.buildPrPrompt(
      prNumber: 42,
      headRef: 'ai/fix',
      baseRef: 'main',
      files: ['lib/a.dart'],
      arabic: false,
    );
    expect(prompt, contains('PR #42'));
    expect(prompt, contains('ai/fix'));
    expect(prompt, contains('lib/a.dart'));
    expect(ConflictResolver.stripCodeFence('```dart\nint x = 1;\n```'), 'int x = 1;');
  });

  test('McpServerConfig persists disabledTools and McpHub skips them', () {
    const cfg = McpServerConfig(
      id: 'srv1',
      name: 'Docs',
      url: 'https://example.com/mcp',
      disabledTools: {'dangerous_tool'},
    );
    final decoded = McpServerConfig.decodeList(McpServerConfig.encodeList([cfg])).single;
    expect(decoded.disabledTools, {'dangerous_tool'});

    final hub = McpHub([
      McpConnection(
        cfg,
        McpClient(url: cfg.url),
        const [
          McpToolInfo(name: 'search_docs', description: 'ok', inputSchema: {}),
          McpToolInfo(name: 'dangerous_tool', description: 'no', inputSchema: {}),
        ],
      ),
    ]);
    expect(hub.specs.length, 1);
    expect(hub.specs.single.name, contains('search_docs'));
  });

  test('SettingsBackup exports and restores non-secret settings only', () async {
    SharedPreferences.setMockInitialValues({
      'lang': 'en',
      'leader_chain': ['lead-glm'],
      'worker_chain': ['gemini-helium'],
      'notes_o/r': '- use Riverpod',
      'mcp_servers': McpServerConfig.encodeList([
        const McpServerConfig(
          id: 'm1',
          name: 'Context7',
          url: 'https://mcp.context7.com/mcp',
          disabledTools: {'old_tool'},
        ),
      ]),
      'extra_key_refs': ['gemini#2'],
    });
    final src = await SharedPreferences.getInstance();
    final json = SettingsBackup.exportJson(src);
    expect(json, isNot(contains('extra_key_refs')));
    expect(json, isNot(contains('githubToken')));

    SharedPreferences.setMockInitialValues({});
    final dst = await SharedPreferences.getInstance();
    final summary = await SettingsBackup.importJson(dst, json);
    expect(summary.mcpServers, 1);
    expect(summary.notes, 1);
    expect(dst.getString('lang'), 'en');
    expect(dst.getStringList('leader_chain'), ['lead-glm']);
    expect(dst.getString('notes_o/r'), '- use Riverpod');
    expect(dst.getString('mcp_servers'), contains('old_tool'));
  });

  test('ChatStore supports multiple isolated threads per repo', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = ChatStore(prefs);
    const repo = 'owner/repo';

    // Default thread keeps legacy behavior
    await store.save(repo, [ChatMessage.user('hello main')]);
    await store.saveSession(repo, 'ai/main-task', 10);

    final t2 = await store.createThread(repo, 'Feature X');
    await store.save(repo, [ChatMessage.user('hello x')], threadId: t2.id);
    await store.saveSession(repo, 'ai/feature-x', 22, threadId: t2.id);

    expect(store.activeThreadId(repo), t2.id);
    expect(store.listThreads(repo).length, 2);
    expect(store.load(repo).single.text, 'hello main');
    expect(store.loadSession(repo).branch, 'ai/main-task');
    expect(store.loadSession(repo).pr, 10);
    expect(store.load(repo, threadId: t2.id).single.text, 'hello x');
    expect(store.loadSession(repo, threadId: t2.id).branch, 'ai/feature-x');
    expect(store.loadSession(repo, threadId: t2.id).pr, 22);

    await store.renameThread(repo, t2.id, 'Feature Y');
    expect(store.listThreads(repo).firstWhere((t) => t.id == t2.id).title, 'Feature Y');

    await store.deleteThread(repo, t2.id);
    expect(store.listThreads(repo).length, 1);
    expect(store.activeThreadId(repo), ChatThread.defaultId);
  });
}

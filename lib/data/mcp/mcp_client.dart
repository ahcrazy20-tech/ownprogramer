import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/errors.dart';
import '../../domain/mcp/mcp_server.dart';

class McpException extends AppException {
  McpException(super.message);
}

/// Minimal MCP client over Streamable HTTP (spec 2025-06-18): every request is
/// a JSON-RPC POST; the answer is plain JSON or a short SSE stream.
class McpClient {
  McpClient({
    required this.url,
    this.keyHeader = 'Authorization',
    this.key,
    Dio? dio,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 45),
               followRedirects: false, // never forward the key to another host
               validateStatus: (_) => true,
               responseType: ResponseType.plain,
             ),
           );

  static const protocolVersion = '2025-06-18';

  final String url;
  final String keyHeader;
  final String? key;
  final Dio _dio;
  String? _sessionId;
  String _negotiated = protocolVersion;
  bool _initialized = false;
  int _nextId = 1;

  Map<String, String> get _headers => {
    'Accept': 'application/json, text/event-stream',
    'Content-Type': 'application/json',
    if (_initialized) 'MCP-Protocol-Version': _negotiated,
    'Mcp-Session-Id': ?_sessionId,
    if (key != null && key!.isNotEmpty)
      keyHeader: keyHeader.toLowerCase() == 'authorization'
          ? 'Bearer $key'
          : key!,
  };

  Future<void> initialize() async {
    if (_initialized) return;
    final r = await _rpc('initialize', {
      'protocolVersion': protocolVersion,
      'capabilities': <String, dynamic>{},
      'clientInfo': {'name': 'RepoPilot', 'version': '1.0'},
    });
    final v = r is Map ? r['protocolVersion'] : null;
    if (v is String && v.isNotEmpty) _negotiated = v;
    _initialized = true;
    try {
      await _post({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
    } on McpException {
      // Some servers answer oddly to notifications; the session still works.
    }
  }

  Future<List<McpToolInfo>> listTools() async {
    await initialize();
    final out = <McpToolInfo>[];
    String? cursor;
    for (var page = 0; page < 5; page++) {
      final r = await _rpc('tools/list', {'cursor': ?cursor});
      final list = r is Map ? r['tools'] : null;
      if (list is List) {
        for (final t in list) {
          if (t is! Map || t['name'] is! String) continue;
          final schema = t['inputSchema'];
          final ann = t['annotations'];
          out.add(
            McpToolInfo(
              name: t['name'] as String,
              description: (t['description'] as String?) ?? '',
              inputSchema: schema is Map
                  ? Map<String, dynamic>.from(schema)
                  : {'type': 'object'},
              readOnly: ann is Map && ann['readOnlyHint'] == true,
            ),
          );
        }
      }
      cursor = r is Map && r['nextCursor'] is String
          ? r['nextCursor'] as String
          : null;
      if (cursor == null) break;
    }
    return out;
  }

  /// Returns the text of the result; throws [McpException] when the tool
  /// reports an error.
  Future<String> callTool(String name, Map<String, dynamic> args) async {
    await initialize();
    final r = await _rpc('tools/call', {'name': name, 'arguments': args});
    final buf = StringBuffer();
    final content = r is Map ? r['content'] : null;
    if (content is List) {
      for (final c in content) {
        if (c is! Map) continue;
        if (c['type'] == 'text' && c['text'] is String) {
          buf.writeln(c['text']);
        } else if (c['type'] == 'resource' && c['resource'] is Map) {
          final t = (c['resource'] as Map)['text'];
          if (t is String) buf.writeln(t);
        } else {
          buf.writeln('[${c['type']} content omitted]');
        }
      }
    }
    if (buf.isEmpty && r is Map && r['structuredContent'] != null) {
      buf.write(jsonEncode(r['structuredContent']));
    }
    final text = buf.toString().trim();
    if (r is Map && r['isError'] == true) {
      throw McpException(text.isEmpty ? 'The tool reported an error.' : text);
    }
    return text;
  }

  /// Ends the server session (best effort).
  Future<void> close() async {
    final id = _sessionId;
    if (id == null) return;
    try {
      await _dio.delete(url, options: Options(headers: _headers));
    } catch (_) {}
    _sessionId = null;
    _initialized = false;
  }

  // ------------------------------------------------------------------ wire

  Future<dynamic> _rpc(String method, Map<String, dynamic> params) async {
    final id = _nextId++;
    final msg = await _post({
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params,
    }, expectId: id);
    final err = msg?['error'];
    if (err is Map) {
      throw McpException('MCP error ${err['code']}: ${err['message']}');
    }
    return msg?['result'];
  }

  Future<Map<String, dynamic>?> _post(
    Map<String, dynamic> body, {
    int? expectId,
  }) async {
    final Response<dynamic> res;
    try {
      res = await _dio.post<dynamic>(
        url,
        data: jsonEncode(body),
        options: Options(headers: _headers),
      );
    } on DioException catch (e) {
      throw McpException('Could not reach the MCP server: ${e.type.name}');
    }
    final status = res.statusCode ?? 0;
    final sid = res.headers.value('mcp-session-id');
    if (sid != null && sid.isNotEmpty) _sessionId = sid;
    if (status == 401 || status == 403) {
      throw McpException('The MCP server refused the key (HTTP $status).');
    }
    if (status >= 300 && status < 400) {
      throw McpException(
        'The MCP server redirected (HTTP $status); use its final URL.',
      );
    }
    if (status == 404 && _sessionId != null) {
      _sessionId = null;
      _initialized = false;
      throw McpException('The MCP session expired. Try again.');
    }
    if (expectId == null) {
      if (status >= 400) throw McpException('MCP server error (HTTP $status).');
      return null;
    }
    if (status >= 400) throw McpException('MCP server error (HTTP $status).');
    final text = res.data is String ? res.data as String : '${res.data ?? ''}';
    final type = res.headers.value('content-type') ?? '';
    final msg = type.contains('text/event-stream')
        ? _fromSse(text, expectId)
        : _fromJson(text, expectId);
    if (msg == null) throw McpException('The MCP server sent no answer.');
    return msg;
  }

  Map<String, dynamic>? _fromJson(String text, int id) {
    try {
      final d = jsonDecode(text);
      if (d is Map && d['id'] == id) return Map<String, dynamic>.from(d);
      if (d is List) {
        for (final e in d) {
          if (e is Map && e['id'] == id) return Map<String, dynamic>.from(e);
        }
      }
    } on FormatException {
      // fall through
    }
    return null;
  }

  Map<String, dynamic>? _fromSse(String text, int id) {
    final data = StringBuffer();
    Map<String, dynamic>? found;
    void flush() {
      if (data.isEmpty) return;
      try {
        final d = jsonDecode(data.toString());
        if (d is Map && d['id'] == id) found = Map<String, dynamic>.from(d);
      } on FormatException {
        // not JSON; ignore
      }
      data.clear();
    }

    for (final line in const LineSplitter().convert(text)) {
      if (line.isEmpty) {
        flush();
      } else if (line.startsWith('data:')) {
        if (data.isNotEmpty) data.write('\n');
        data.write(line.substring(5).trimLeft());
      }
    }
    flush();
    return found;
  }
}

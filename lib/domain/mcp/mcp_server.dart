import 'dart:convert';

/// A remote MCP server the user added in Settings. The key is NOT here: it
/// lives in the secure store under [id].
class McpServerConfig {
  const McpServerConfig({
    required this.id,
    required this.name,
    required this.url,
    this.keyHeader = 'Authorization',
    this.enabled = true,
    this.disabledTools = const {},
  });

  final String id;
  final String name;
  final String url;

  /// Header that carries the key. `Authorization` sends `Bearer <key>`, any
  /// other header sends the key as is.
  final String keyHeader;
  final bool enabled;

  /// Raw MCP tool names turned off by the user for this server.
  final Set<String> disabledTools;

  McpServerConfig copyWith({
    String? name,
    String? url,
    String? keyHeader,
    bool? enabled,
    Set<String>? disabledTools,
  }) => McpServerConfig(
    id: id,
    name: name ?? this.name,
    url: url ?? this.url,
    keyHeader: keyHeader ?? this.keyHeader,
    enabled: enabled ?? this.enabled,
    disabledTools: disabledTools ?? this.disabledTools,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'keyHeader': keyHeader,
    'enabled': enabled,
    if (disabledTools.isNotEmpty) 'disabledTools': disabledTools.toList()..sort(),
  };

  factory McpServerConfig.fromJson(Map<String, dynamic> j) => McpServerConfig(
    id: j['id'] as String,
    name: j['name'] as String,
    url: j['url'] as String,
    keyHeader: (j['keyHeader'] as String?) ?? 'Authorization',
    enabled: (j['enabled'] as bool?) ?? true,
    disabledTools: {
      if (j['disabledTools'] is List)
        for (final t in j['disabledTools'] as List) '$t',
    },
  );

  static String encodeList(List<McpServerConfig> l) =>
      jsonEncode([for (final s in l) s.toJson()]);

  static List<McpServerConfig> decodeList(String s) => [
    for (final e in jsonDecode(s) as List)
      McpServerConfig.fromJson(Map<String, dynamic>.from(e as Map)),
  ];

  /// Only https is accepted (keys travel in headers); redirects are refused by
  /// the client so a key can never be forwarded to another host.
  static String? validateUrl(String url) {
    final u = Uri.tryParse(url.trim());
    if (u == null || !u.hasAuthority || u.host.isEmpty) return 'invalid';
    if (u.scheme != 'https') return 'https';
    return null;
  }
}

/// A ready-made server entry the user only has to add a key to.
class McpPreset {
  const McpPreset({
    required this.id,
    required this.name,
    required this.url,
    required this.keyHeader,
    required this.descAr,
    required this.descEn,
    this.keyRequired = false,
  });
  final String id;
  final String name;
  final String url;
  final String keyHeader;
  final String descAr;
  final String descEn;
  final bool keyRequired;

  static const all = <McpPreset>[
    McpPreset(
      id: 'context7',
      name: 'Context7',
      url: 'https://mcp.context7.com/mcp',
      keyHeader: 'CONTEXT7_API_KEY',
      descAr: 'دوكيومنتيشن رسمية محدّثة لأي مكتبة (المفتاح اختياري)',
      descEn: 'Up-to-date official docs for any library (key optional)',
    ),
    McpPreset(
      id: 'github',
      name: 'GitHub',
      url: 'https://api.githubcopilot.com/mcp/',
      keyHeader: 'Authorization',
      descAr: 'issues وPRs وبحث في الكود على كل GitHub (محتاج GitHub token)',
      descEn:
          'Issues, PRs and code search across GitHub (needs a GitHub token)',
      keyRequired: true,
    ),
    McpPreset(
      id: 'exa',
      name: 'Exa',
      url: 'https://mcp.exa.ai/mcp',
      keyHeader: 'x-api-key',
      descAr: 'بحث في النت معمول للموديلات (المفتاح اختياري، بيدّي حد أعلى)',
      descEn: 'Web search built for models (key optional, raises the limit)',
    ),
  ];
}

/// A tool advertised by an MCP server (`tools/list`).
class McpToolInfo {
  const McpToolInfo({
    required this.name,
    required this.description,
    required this.inputSchema,
    this.readOnly = false,
  });
  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;

  /// The server marked the tool `readOnlyHint: true`. Every other tool needs
  /// the user's approval for each call.
  final bool readOnly;
}

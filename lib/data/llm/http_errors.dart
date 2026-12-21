import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/errors.dart';

/// Reads a (possibly streamed) error response and maps it to an LlmException.
Future<Never> throwLlmError(Response<ResponseBody> res, String provider) async {
  final status = res.statusCode ?? 0;
  var body = '';
  try {
    final bytes = <int>[];
    await for (final c in res.data!.stream) {
      bytes.addAll(c);
    }
    body = utf8.decode(bytes, allowMalformed: true);
  } catch (_) {}
  var msg = body;
  try {
    final j = jsonDecode(body);
    final e = j is List ? j.first : j;
    if (e is Map && e['error'] is Map && e['error']['message'] != null) {
      msg = e['error']['message'].toString();
      final meta = e['error']['metadata'];
      if (meta is Map && meta['raw'] != null) {
        msg = '$msg (${meta['raw']})';
      }
    } else if (e is Map && e['error'] is String) {
      msg = e['error'] as String;
    }
  } catch (_) {}
  if (msg.length > 300) msg = msg.substring(0, 300);
  final lower = msg.toLowerCase();
  final lim = RegExp(r'limit[: ]+(\d+)[, ]+(?:used \d+, )?requested[: ]+(\d+)').firstMatch(lower);
  final limit = lim == null ? null : int.parse(lim.group(1)!);
  final requested = lim == null ? null : int.parse(lim.group(2)!);
  final tooBig = status == 413 ||
      lower.contains('request too large') ||
      lower.contains('maximum context length') ||
      lower.contains('context_length_exceeded') ||
      lower.contains('reduce your message size') ||
      lower.contains('prompt is too long') ||
      (limit != null && requested != null && requested > limit);
  if (tooBig) {
    throw ContextTooLargeException(
      '$provider: request too large. $msg',
      limitTokens: limit,
      requestedTokens: requested,
    );
  }
  final retry = int.tryParse(res.headers.value('retry-after') ?? '');
  // 402 = out of credits (OpenRouter/DeepSeek): treat like a quota error so
  // the router switches to the next model instead of retrying.
  if (status == 429 || status == 402 || msg.toLowerCase().contains('quota')) {
    final upstream = lower.contains('provider returned error') &&
        !RegExp(r'per-day|per day|daily').hasMatch(lower);
    final daily = status == 402 ||
        RegExp(
          r'per day|daily|per-day|insufficient|balance|exceeded_current_quota|billing|credit|recharge|1113',
        ).hasMatch(lower);
    throw QuotaException(
      '$provider: quota or rate limit reached. $msg',
      retryAfter: retry == null ? null : Duration(seconds: retry),
      daily: daily,
      upstream: upstream && !daily,
    );
  }
  if (status == 401 || status == 403) {
    throw LlmAuthException('$provider: API key rejected. $msg');
  }
  throw LlmException('$provider: HTTP $status $msg', statusCode: status);
}

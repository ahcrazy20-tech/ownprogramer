import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import '../../core/errors.dart';

/// Turns a raw byte stream of Server-Sent Events into `data:` payload strings.
/// Connection failures mid-stream surface as [LlmNetworkException] so the
/// agent can retry instead of failing the whole task.
Stream<String> sseData(Stream<List<int>> bytes) async* {
  final lines = bytes
      .cast<List<int>>()
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  final data = StringBuffer();
  try {
    await for (final line in lines) {
      if (line.isEmpty) {
        if (data.isNotEmpty) {
          yield data.toString();
          data.clear();
        }
      } else if (line.startsWith('data:')) {
        if (data.isNotEmpty) data.write('\n');
        data.write(line.substring(5).trimLeft());
      }
    }
  } on SocketException catch (e) {
    throw LlmNetworkException('Connection lost: ${e.message}');
  } on HttpException catch (e) {
    throw LlmNetworkException('Connection lost: ${e.message}');
  } on TimeoutException {
    throw LlmNetworkException('Connection timed out');
  } on DioException catch (e) {
    throw LlmNetworkException('Connection lost: ${e.message ?? e.type.name}');
  } on TlsException catch (e) {
    throw LlmNetworkException('Secure connection failed: ${e.message}');
  }
  if (data.isNotEmpty) yield data.toString();
}

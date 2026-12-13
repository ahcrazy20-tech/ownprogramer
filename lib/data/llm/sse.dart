import 'dart:async';
import 'dart:convert';

/// Turns a raw byte stream of Server-Sent Events into `data:` payload strings.
Stream<String> sseData(Stream<List<int>> bytes) async* {
  final lines = bytes.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
  final data = StringBuffer();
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
  if (data.isNotEmpty) yield data.toString();
}

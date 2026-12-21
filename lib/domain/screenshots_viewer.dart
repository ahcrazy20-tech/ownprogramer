import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'issue_task.dart';

/// Pure-Dart extractor for all image entries inside a GitHub Actions
/// screenshots artifact ZIP, enabling in-app visual PR review.
List<({String name, Uint8List bytes})> extractImagesFromZip(Uint8List zipBytes) {
  final out = <({String name, Uint8List bytes})>[];
  final data = ByteData.sublistView(zipBytes);
  final len = zipBytes.length;

  var eocd = -1;
  final minPos = (len - 65557).clamp(0, len);
  for (var i = len - 22; i >= minPos; i--) {
    if (data.getUint32(i, Endian.little) == 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) return out;

  final totalEntries = data.getUint16(eocd + 10, Endian.little);
  var offset = data.getUint32(eocd + 16, Endian.little);

  for (var i = 0; i < totalEntries; i++) {
    if (offset + 46 > len) break;
    if (data.getUint32(offset, Endian.little) != 0x02014b50) break;

    final method = data.getUint16(offset + 10, Endian.little);
    final compressedSize = data.getUint32(offset + 20, Endian.little);
    final nameLen = data.getUint16(offset + 28, Endian.little);
    final extraLen = data.getUint16(offset + 30, Endian.little);
    final commentLen = data.getUint16(offset + 32, Endian.little);
    final localHeaderOffset = data.getUint32(offset + 42, Endian.little);

    final nameStart = offset + 46;
    final nameEnd = nameStart + nameLen;
    if (nameEnd > len) break;
    final name = utf8.decode(
      zipBytes.sublist(nameStart, nameEnd),
      allowMalformed: true,
    );
    offset = nameEnd + extraLen + commentLen;

    final lower = name.toLowerCase();
    final isImg =
        lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp');
    if (!isImg) continue;
    if (localHeaderOffset + 30 > len) continue;
    if (data.getUint32(localHeaderOffset, Endian.little) != 0x04034b50) {
      continue;
    }

    final localNameLen = data.getUint16(localHeaderOffset + 26, Endian.little);
    final localExtraLen = data.getUint16(localHeaderOffset + 28, Endian.little);
    final dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen;
    final dataEnd = dataStart + compressedSize;
    if (dataEnd > len) continue;

    final raw = zipBytes.sublist(dataStart, dataEnd);
    if (method == 0) {
      out.add((name: name, bytes: Uint8List.fromList(raw)));
    } else if (method == 8) {
      final decoded = ZLibDecoder(raw: true).convert(raw);
      out.add((name: name, bytes: Uint8List.fromList(decoded)));
    }
  }

  out.sort((a, b) => a.name.compareTo(b.name));
  return out;
}

/// Builds a targeted prompt to apply a single PR review comment.
String singleReviewCommentPrompt(
  int prNumber,
  String headRef,
  ReviewNote note, {
  bool arabic = true,
}) {
  final where = note.path == null
      ? ''
      : ' (${note.path}${note.line == null ? '' : ':${note.line}'})';
  if (arabic) {
    return 'طبّق ملاحظة المراجعة دي فقط على PR #$prNumber (الفرع `$headRef`)$where:\n'
        '> ${note.text}\n'
        'اعمل أقل تعديل مطلوب وcommit على `$headRef`.';
  }
  return 'Apply only this review comment on PR #$prNumber (branch `$headRef`)$where:\n'
      '> ${note.text}\n'
      'Make the minimal required fix and commit to `$headRef`.';
}

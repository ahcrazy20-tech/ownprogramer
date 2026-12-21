import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Minimal pure-Dart ZIP reader using `dart:io`'s built-in deflate decoder.
/// Supports stored (method 0) and deflated (method 8) entries without adding
/// external package dependencies.
({String name, Uint8List bytes})? extractFirstApkFromZip(Uint8List zipBytes) {
  return extractFileFromZip(
    zipBytes,
    (name) => name.toLowerCase().endsWith('.apk'),
  );
}

/// Extracts the first entry matching [predicate] from a ZIP archive.
({String name, Uint8List bytes})? extractFileFromZip(
  Uint8List zipBytes,
  bool Function(String name) predicate,
) {
  final data = ByteData.sublistView(zipBytes);
  final len = zipBytes.length;

  // Locate End of Central Directory (EOCD) record signature 0x06054b50.
  var eocd = -1;
  final minPos = (len - 65557).clamp(0, len);
  for (var i = len - 22; i >= minPos; i--) {
    if (data.getUint32(i, Endian.little) == 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) return null;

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

    if (!predicate(name)) continue;
    if (localHeaderOffset + 30 > len) return null;
    if (data.getUint32(localHeaderOffset, Endian.little) != 0x04034b50) {
      return null;
    }

    final localNameLen = data.getUint16(localHeaderOffset + 26, Endian.little);
    final localExtraLen = data.getUint16(localHeaderOffset + 28, Endian.little);
    final dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen;
    final dataEnd = dataStart + compressedSize;
    if (dataEnd > len) return null;

    final compressed = zipBytes.sublist(dataStart, dataEnd);
    if (method == 0) {
      return (name: name, bytes: Uint8List.fromList(compressed));
    }
    if (method == 8) {
      final decoded = ZLibDecoder(raw: true).convert(compressed);
      return (name: name, bytes: Uint8List.fromList(decoded));
    }
    return null;
  }
  return null;
}

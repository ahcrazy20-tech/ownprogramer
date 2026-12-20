import 'dart:convert';

import '../../core/secret_scanner.dart';
import 'github_service.dart';

/// Result of turning picked device files into commit entries.
class UploadPlan {
  const UploadPlan(this.writes, this.findings);
  final List<FileWrite> writes;

  /// Credentials found in text files; a non-empty list must block the upload.
  final List<SecretFinding> findings;
}

/// Builds [FileWrite]s from raw bytes: valid UTF-8 without NUL bytes is sent
/// as text (and scanned with [SecretScanner]), everything else as base64.
UploadPlan buildUploadPlan(String dir, Map<String, List<int>> files) {
  final writes = <FileWrite>[];
  final findings = <SecretFinding>[];
  files.forEach((name, bytes) {
    final target = dir.isEmpty ? name : '$dir/$name';
    if (!bytes.contains(0)) {
      try {
        final text = utf8.decode(bytes);
        findings.addAll(SecretScanner.scan(target, text));
        writes.add(FileWrite(target, text));
        return;
      } on FormatException {
        // Not UTF-8: upload as binary below.
      }
    }
    writes.add(FileWrite(target, base64Encode(bytes), encoding: 'base64'));
  });
  return UploadPlan(writes, findings);
}

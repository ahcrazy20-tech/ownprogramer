/// Detects short "who is the leader / which model is working" questions that
/// the app answers itself from its settings (no model call, no tools).
bool isStatusQuestion(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty || t.length > 90) return false;
  const patterns = [
    r'مين\s+(هو\s+)?(ال)?(قائد|عامل|موديل|مراجع)',
    r'من\s+هو\s+(ال)?(قائد|عامل|موديل)',
    r'(ايه|إيه|ما|انهي|أنهي|اي)\s+(هو\s+)?(ال)?(موديل|نموذج)',
    r'(ال)?موديل(ز|ات)?\s+(الا|اللي|التي|الذي)\s',
    r'مين\s+(الا|اللي)\s+(شغال|بيشتغل)',
    r'who\s+(is|are)\s+(the\s+)?(leader|worker|reviewer|lead)',
    r'which\s+(model|models)',
    r'what\s+(model|models)\s+(are|is)',
  ];
  return patterns.any((p) => RegExp(p).hasMatch(t));
}

/// A short "merge it" command ("ادمج", "merge") typed in the chat. The app
/// handles it itself (the worker has no merge tool and must not guess).
bool isMergeRequest(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty || t.length > 40 || t.contains('?') || t.contains('؟')) {
    return false;
  }
  return RegExp(
    r'(^|\s)(ادمج|ادمجه|ادمجها|دمجه|دمجها|يلا ادمج|merge|merge it|merge the pr)(\s|$|[!.])',
  ).hasMatch(t);
}

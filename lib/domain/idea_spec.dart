class IdeaSpec {
  const IdeaSpec({
    required this.title,
    required this.summary,
    required this.affectedAreas,
    required this.planSteps,
    required this.edgeCases,
    required this.acceptanceCriteria,
  });

  final String title;
  final String summary;
  final List<String> affectedAreas;
  final List<String> planSteps;
  final List<String> edgeCases;
  final List<String> acceptanceCriteria;

  String toPrompt({bool arabic = true}) {
    final buf = StringBuffer();
    if (arabic) {
      buf.writeln('# $title');
      buf.writeln(summary);
      buf.writeln('\n## المناطق المتأثرة');
      for (final a in affectedAreas) {
        buf.writeln('- $a');
      }
      buf.writeln('\n## خطة التنفيذ');
      for (var i = 0; i < planSteps.length; i++) {
        buf.writeln('${i + 1}. ${planSteps[i]}');
      }
      buf.writeln('\n## الحالات الحدية');
      for (final e in edgeCases) {
        buf.writeln('- $e');
      }
      buf.writeln('\n## معايير القبول');
      for (final c in acceptanceCriteria) {
        buf.writeln('- [ ] $c');
      }
      buf.writeln('\nابدأ التنفيذ على فرع `ai/...` وافتح PR مع اختبارات.');
      return buf.toString().trim();
    }

    buf.writeln('# $title');
    buf.writeln(summary);
    buf.writeln('\n## Affected Areas');
    for (final a in affectedAreas) {
      buf.writeln('- $a');
    }
    buf.writeln('\n## Execution Plan');
    for (var i = 0; i < planSteps.length; i++) {
      buf.writeln('${i + 1}. ${planSteps[i]}');
    }
    buf.writeln('\n## Edge Cases');
    for (final e in edgeCases) {
      buf.writeln('- $e');
    }
    buf.writeln('\n## Acceptance Criteria');
    for (final c in acceptanceCriteria) {
      buf.writeln('- [ ] $c');
    }
    buf.writeln('\nImplement on an `ai/...` branch and open a PR with tests.');
    return buf.toString().trim();
  }
}

/// Converts a quick Arabic or English idea/voice note into a structured,
/// ready-to-run engineering specification with zero extra API calls.
class IdeaSpecBuilder {
  static IdeaSpec build(
    String rawIdea, {
    bool arabic = true,
    List<String> repoHints = const [],
  }) {
    final cleaned = rawIdea.replaceAll(RegExp(r'\s+'), ' ').trim();
    final lower = cleaned.toLowerCase();
    final title = cleaned.length > 52
        ? '${cleaned.substring(0, 52).trim()}…'
        : cleaned;

    final areas = <String>[];
    final edges = <String>[];
    final isUi = _hasAny(lower, [
      'زرار', 'شاشة', 'صفحة', 'تصميم', 'ألوان', 'واجهة', 'مؤشر', 'قائمة',
      'button', 'screen', 'page', 'ui', 'theme', 'sheet', 'dialog', 'list',
    ]);
    final isExport = _hasAny(lower, [
      'تصدير', 'استيراد', 'حفظ', 'نسخ', 'مشاركة', 'pdf', 'json', 'csv',
      'export', 'import', 'backup', 'share', 'download',
    ]);
    final isAuth = _hasAny(lower, [
      'دخول', 'حساب', 'مفتاح', 'صلاحية', 'توكن', 'أمان',
      'auth', 'login', 'key', 'token', 'permission', 'security',
    ]);
    final isPerf = _hasAny(lower, [
      'سرعة', 'أداء', 'بطء', 'توكنز', 'ذاكرة', 'ضغط',
      'fast', 'perf', 'slow', 'cache', 'token', 'compress', 'memory',
    ]);
    final isApi = _hasAny(lower, [
      'api', 'github', 'pr', 'issue', 'ci', 'actions', 'webhook', 'طلب',
    ]);

    if (isUi) {
      areas.add(arabic ? 'طبقة الواجهة (`lib/presentation/`)' : 'UI layer (`lib/presentation/`)');
      edges.add(arabic ? 'دعم الاتجاهين RTL / LTR والشاشات الصغيرة.' : 'RTL/LTR directionality and small phone screens.');
    }
    if (isExport) {
      areas.add(arabic ? 'التخزين المحلي والتصدير (`lib/domain/` & `lib/data/`)' : 'Local storage / export (`lib/domain/` & `lib/data/`)');
      edges.add(arabic ? 'بيانات فارغة أو ملف غير صالح أثناء الاستيراد.' : 'Empty payload or malformed file on import.');
    }
    if (isAuth) {
      areas.add(arabic ? 'الأمان والتخزين الآمن (`lib/data/storage/secure_store.dart`)' : 'Security & secret storage (`lib/data/storage/secure_store.dart`)');
      edges.add(arabic ? 'عدم تسريب أي مفاتيح أو Tokens في السجلات أو النسخ الاحتياطي.' : 'Never leak keys or tokens in logs or backups.');
    }
    if (isPerf) {
      areas.add(arabic ? 'منطق التحسين والـ Caching (`lib/domain/agent/`)' : 'Optimization & caching (`lib/domain/agent/`)');
      edges.add(arabic ? 'الحفاظ على صحة النتائج مع تقليل الاستهلاك.' : 'Preserve correctness while reducing token/memory cost.');
    }
    if (isApi) {
      areas.add(arabic ? 'تكامل GitHub / الشبكة (`lib/data/github/`)' : 'GitHub / network integration (`lib/data/github/`)');
      edges.add(arabic ? 'انقطاع الشبكة أو تجاوز حد الطلبات (429 / timeout).' : 'Offline mode, timeouts, or rate limits (429).');
    }
    if (areas.isEmpty) {
      areas.add(arabic ? 'طبقة المنطق (`lib/domain/`) والواجهة المرتبطة' : 'Core domain logic (`lib/domain/`) and matching UI');
    }
    for (final h in repoHints.take(3)) {
      if (!areas.contains(h)) areas.add(h);
    }
    if (edges.isEmpty) {
      edges.add(arabic ? 'مدخلات فارغة أو حالات خطأ غير متوقعة.' : 'Empty inputs and unexpected error states.');
    }

    final plan = arabic
        ? [
            'تحديد الملفات المتأثرة بدقة قبل أي تعديل.',
            'بناء المنطق الأساسي كدالة/كلاس نقي قابل للاختبار في `lib/domain/`.',
            'ربط الواجهة الحالية بأقل تغيير ممكن مع دعم العربي والإنجليزي.',
            'إضافة Unit Tests تغطي الحالة الطبيعية والحالات الحدية.',
            'تشغيل `flutter analyze` و `flutter test` عبر CI والتحقق من النجاح.',
          ]
        : [
            'Inspect affected files before editing.',
            'Implement core logic cleanly and testably in `lib/domain/`.',
            'Wire into existing UI with minimal diff and AR/EN support.',
            'Add unit tests covering happy path and edge cases.',
            'Verify `flutter analyze` and `flutter test` pass in CI.',
          ];

    final criteria = arabic
        ? [
            'تنفيذ الفكرة المطلوبة بالكامل بدون كسر الميزات الحالية.',
            'صفر تحذيرات من `flutter analyze`.',
            'نجاح جميع الاختبارات الجديدة والقديمة.',
          ]
        : [
            'Requested feature works end-to-end without regressions.',
            'Zero warnings from `flutter analyze`.',
            'All existing and new unit tests pass.',
          ];

    return IdeaSpec(
      title: title.isEmpty ? (arabic ? 'مهمة جديدة' : 'New Task') : title,
      summary: cleaned,
      affectedAreas: areas,
      planSteps: plan,
      edgeCases: edges,
      acceptanceCriteria: criteria,
    );
  }

  static bool _hasAny(String text, List<String> terms) =>
      terms.any((t) => text.contains(t));
}

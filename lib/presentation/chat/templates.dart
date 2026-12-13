/// One-tap task templates shown from the composer.
class TaskTemplate {
  const TaskTemplate(this.icon, this.ar, this.en, this.promptAr, this.promptEn);
  final String icon;
  final String ar;
  final String en;
  final String promptAr;
  final String promptEn;
}

const taskTemplates = <TaskTemplate>[
  TaskTemplate(
    '🔧',
    'صلّح آخر build فشل',
    'Fix the last failed build',
    'شوف آخر run فشل في GitHub Actions، اقرا اللوج، وصلّح المشكلة على فرع جديد وافتح PR.',
    'Find the last failed GitHub Actions run, read its logs, fix the cause on a new branch and open a PR.',
  ),
  TaskTemplate(
    '🛡️',
    'راجع الأمان',
    'Security review',
    'راجع الكود بحثاً عن ثغرات أمنية وأسرار مكشوفة وصلاحيات زايدة، وصلّح الواضح منها وسجّل الباقي في ملاحظات الريبو.',
    'Review the code for security issues, exposed secrets and excess permissions; fix the clear ones and record the rest in repo notes.',
  ),
  TaskTemplate(
    '🌍',
    'ترجم الواجهة',
    'Translate the UI',
    'ابحث عن النصوص الثابتة في الواجهة وانقلها لملفات ترجمة، وأضف ترجمة عربية وإنجليزية.',
    'Find hard-coded UI strings, move them to localisation files and add Arabic and English translations.',
  ),
  TaskTemplate(
    '📝',
    'اكتب README',
    'Write the README',
    'اقرا هيكل المشروع واكتب README واضح: الوصف، التشغيل، البناء، الهيكل.',
    'Read the project structure and write a clear README: description, setup, build, structure.',
  ),
  TaskTemplate(
    '🧪',
    'أضف اختبارات',
    'Add tests',
    'أضف اختبارات وحدة للأجزاء الأهم اللي مفيهاش اختبارات، وتأكد إن الـ CI ينجح.',
    'Add unit tests for the most important untested parts and make sure CI passes.',
  ),
  TaskTemplate(
    '🧹',
    'نظّف الكود',
    'Clean up the code',
    'دور على كود ميت وتحذيرات ومتغيرات غير مستخدمة ونظّفها بدون تغيير السلوك.',
    'Find dead code, warnings and unused variables and clean them up without changing behaviour.',
  ),
];

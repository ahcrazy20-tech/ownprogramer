/// Blueprints for the One-Prompt App Factory: turn a short idea into a new
/// GitHub repository with CI, structure, and a working starter PR.
class AppBlueprint {
  const AppBlueprint({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.stackLabel,
    required this.ciWorkflowPath,
    required this.ciWorkflowYaml,
    required this.readmeNotes,
  });

  final String id;
  final String nameAr;
  final String nameEn;
  final String stackLabel;
  final String ciWorkflowPath;
  final String ciWorkflowYaml;
  final String readmeNotes;

  String buildTaskPrompt(String idea, {bool arabic = true}) {
    final clean = idea.trim();
    if (arabic) {
      return 'ابني مشروع **$nameAr** ($stackLabel) كامل وقابل للتشغيل بناءً على الفكرة التالية:\n'
          '«$clean»\n\n'
          'المطلوب:\n'
          '1. هيكل ملفات نظيف ومقسّم بأفضل ممارسات $stackLabel.\n'
          '2. شاشة/نقطة دخول شغالة فعلًا تغطي الميزة الأساسية.\n'
          '3. اختبارات وحدة أساسية وتأكد أن الـ CI في `$ciWorkflowPath` ينجح بالكامل.\n'
          '4. ملف README.md مختصر يوضح طريقة التشغيل والبناء.';
    }
    return 'Build a complete, runnable **$nameEn** ($stackLabel) project from this idea:\n'
        '"$clean"\n\n'
        'Requirements:\n'
        '1. Clean, idiomatic $stackLabel folder structure.\n'
        '2. Working core feature end-to-end.\n'
        '3. Unit tests passing under `$ciWorkflowPath`.\n'
        '4. Concise README.md with setup and build instructions.';
  }

  static const all = <AppBlueprint>[
    AppBlueprint(
      id: 'flutter_android',
      nameAr: 'تطبيق Flutter Android',
      nameEn: 'Flutter Android App',
      stackLabel: 'Flutter / Dart',
      ciWorkflowPath: '.github/workflows/ci.yml',
      ciWorkflowYaml: '''name: CI
on: [push, pull_request]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
      - run: flutter pub get
      - run: flutter analyze
      - run: flutter test
      - run: flutter build apk --debug
''',
      readmeNotes: 'Flutter Android starter with CI analyze, test, and APK build.',
    ),
    AppBlueprint(
      id: 'python_fastapi',
      nameAr: 'خادم Python FastAPI',
      nameEn: 'Python FastAPI Backend',
      stackLabel: 'Python 3.12 / FastAPI',
      ciWorkflowPath: '.github/workflows/ci.yml',
      ciWorkflowYaml: '''name: CI
on: [push, pull_request]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-python@v5
        with:
          python-version: "3.12"
      - run: pip install fastapi pytest httpx
      - run: pytest
''',
      readmeNotes: 'FastAPI REST backend with pytest CI.',
    ),
    AppBlueprint(
      id: 'nextjs_web',
      nameAr: 'موقع Next.js Web',
      nameEn: 'Next.js Web App',
      stackLabel: 'TypeScript / Next.js',
      ciWorkflowPath: '.github/workflows/ci.yml',
      ciWorkflowYaml: '''name: CI
on: [push, pull_request]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: "22"
      - run: npm install
      - run: npm run build
''',
      readmeNotes: 'Next.js TypeScript web app with build CI.',
    ),
    AppBlueprint(
      id: 'go_api',
      nameAr: 'خدمة Go API / CLI',
      nameEn: 'Go API / CLI Service',
      stackLabel: 'Go 1.24',
      ciWorkflowPath: '.github/workflows/ci.yml',
      ciWorkflowYaml: '''name: CI
on: [push, pull_request]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-go@v5
        with:
          go-version: "1.24"
      - run: go test ./...
''',
      readmeNotes: 'Go service/CLI with automated go test CI.',
    ),
  ];
}

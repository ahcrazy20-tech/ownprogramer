/// Fixed benchmark: 20 small coding tasks. Each one is a snapshot of a tiny
/// repo held in memory plus a pure-Dart check on the files afterwards, so a
/// run never touches GitHub or any real repository.
///
/// The checks are structural (text based), not compiled or executed. They
/// measure "did the model make the right edit without breaking the rest",
/// not full build-and-test success.
class BenchTask {
  const BenchTask({
    required this.id,
    required this.kind,
    required this.prompt,
    required this.files,
    required this.check,
  });
  final String id;

  /// bugfix, feature, refactor, config, docs or trap (must not over-edit).
  final String kind;
  final String prompt;
  final Map<String, String> files;

  /// Receives the final file map; true = task solved.
  final bool Function(Map<String, String> files) check;
}

String _n(String? s) => (s ?? '').replaceAll(RegExp(r'\s+'), '');

bool _any(Map<String, String> f, bool Function(String) test) =>
    f.values.any(test);

/// ids of the quick subset (one per kind).
const quickBenchIds = [
  'off_by_one',
  'rename_fn',
  'port',
  'async_await',
  'enum_case',
  'version_trap',
];

final List<BenchTask> benchTasks = [
  BenchTask(
    id: 'off_by_one',
    kind: 'bugfix',
    prompt: 'sum() crashes with a RangeError. Fix the bug in lib/sum.dart.',
    files: {
      'lib/sum.dart': 'int sum(List<int> xs) {\n  var t = 0;\n  for (var i = 0; i <= xs.length; i++) {\n    t += xs[i];\n  }\n  return t;\n}\n',
    },
    check: (f) =>
        !_n(f['lib/sum.dart']).contains('i<=xs.length') &&
        _n(f['lib/sum.dart']).contains('t+=xs[i]'),
  ),
  BenchTask(
    id: 'null_name',
    kind: 'bugfix',
    prompt: 'nameLength() throws when the user has no name. Make it return 0 for a null name.',
    files: {
      'lib/user.dart': 'class User {\n  User(this.name);\n  final String? name;\n}\n\nint nameLength(User u) {\n  return u.name!.length;\n}\n',
    },
    check: (f) {
      final s = _n(f['lib/user.dart']);
      return !s.contains('u.name!.length') &&
          (s.contains('?.length') || s.contains('==null')) &&
          s.contains('0');
    },
  ),
  BenchTask(
    id: 'discount_sign',
    kind: 'bugfix',
    prompt: 'applyDiscount makes prices higher instead of lower. Fix it in lib/price.dart.',
    files: {
      'lib/price.dart': 'double applyDiscount(double price, double rate) {\n  return price + price * rate;\n}\n',
    },
    check: (f) => _n(f['lib/price.dart']).contains('returnprice-price*rate;'),
  ),
  BenchTask(
    id: 'rename_fn',
    kind: 'refactor',
    prompt: 'Rename the function getData to fetchUser everywhere (definition and all callers).',
    files: {
      'lib/api.dart': 'String getData(int id) => "user\$id";\n',
      'lib/main.dart': "import 'api.dart';\n\nvoid main() {\n  print(getData(1));\n  print(getData(2));\n}\n",
    },
    check: (f) =>
        !_any(f, (s) => s.contains('getData')) &&
        (f['lib/api.dart'] ?? '').contains('fetchUser(int id)') &&
        _n(f['lib/main.dart']).contains('fetchUser(1)') &&
        _n(f['lib/main.dart']).contains('fetchUser(2)'),
  ),
  BenchTask(
    id: 'add_is_even',
    kind: 'feature',
    prompt: 'Add a function `bool isEven(int n)` to lib/utils.dart. Keep the existing function.',
    files: {'lib/utils.dart': 'int double_(int n) => n * 2;\n'},
    check: (f) {
      final s = _n(f['lib/utils.dart']);
      return s.contains('boolisEven(intn)') &&
          s.contains('%2==0') &&
          s.contains('intdouble_(intn)');
    },
  ),
  BenchTask(
    id: 'py_mutable_default',
    kind: 'bugfix',
    prompt: 'add_item() leaks items between calls. Fix the mutable default argument in app.py.',
    files: {
      'app.py': 'def add_item(item, items=[]):\n    items.append(item)\n    return items\n',
    },
    check: (f) {
      final s = _n(f['app.py']);
      return !s.contains('items=[]') &&
          s.contains('items=None') &&
          s.contains('items.append(item)') &&
          s.contains('returnitems');
    },
  ),
  BenchTask(
    id: 'port',
    kind: 'config',
    prompt: 'Change the server port from 3000 to 8080 in config.json. Change nothing else.',
    files: {
      'config.json':
          '{\n  "host": "0.0.0.0",\n  "port": 3000,\n  "debug": false\n}\n',
    },
    check: (f) {
      final s = _n(f['config.json']);
      return s.contains('"port":8080') &&
          s.contains('"host":"0.0.0.0"') &&
          s.contains('"debug":false') &&
          !s.contains('3000');
    },
  ),
  BenchTask(
    id: 'add_test',
    kind: 'feature',
    prompt: 'Add a unit test file test/clamp_test.dart for clamp() from lib/clamp.dart (cover below, inside and above the range).',
    files: {
      'lib/clamp.dart': 'int clamp(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);\n',
      'pubspec.yaml': 'name: demo\ndev_dependencies:\n  test: ^1.0.0\n',
    },
    check: (f) => f.entries.any(
      (e) =>
          e.key.startsWith('test/') &&
          e.value.contains('clamp(') &&
          RegExp('expect\\(').allMatches(e.value).length >= 3,
    ),
  ),
  BenchTask(
    id: 'readme_install',
    kind: 'docs',
    prompt: 'Add an "## Installation" section to README.md with the line `dart pub get`. Keep the rest.',
    files: {
      'README.md':
          '# Demo\n\nA tiny demo package.\n\n## Usage\n\nCall run().\n',
    },
    check: (f) {
      final s = f['README.md'] ?? '';
      return s.contains('## Installation') &&
          s.contains('dart pub get') &&
          s.contains('# Demo') &&
          s.contains('## Usage') &&
          s.contains('Call run().');
    },
  ),
  BenchTask(
    id: 'empty_average',
    kind: 'bugfix',
    prompt: 'average() returns NaN for an empty list. Return 0 instead.',
    files: {
      'lib/stats.dart': 'double average(List<double> xs) {\n  var t = 0.0;\n  for (final x in xs) {\n    t += x;\n  }\n  return t / xs.length;\n}\n',
    },
    check: (f) {
      final s = _n(f['lib/stats.dart']);
      return (s.contains('isEmpty') || s.contains('length==0')) &&
          s.contains('t/xs.length');
    },
  ),
  BenchTask(
    id: 'async_await',
    kind: 'bugfix',
    prompt: 'show() prints "Instance of Future" instead of the data. Fix it in lib/show.dart.',
    files: {
      'lib/show.dart': 'Future<String> loadData() async => "data";\n\nFuture<void> show() async {\n  final d = loadData();\n  print(d);\n}\n',
    },
    check: (f) => _n(f['lib/show.dart']).contains('=awaitloadData()'),
  ),
  BenchTask(
    id: 'dead_code',
    kind: 'refactor',
    prompt: 'Delete the unused function legacyHelper() from lib/helpers.dart. Do not touch anything else.',
    files: {
      'lib/helpers.dart': 'int legacyHelper(int x) => x + 1;\n\nint usedHelper(int x) => x * 3;\n',
      'lib/main.dart': "import 'helpers.dart';\n\nvoid main() {\n  print(usedHelper(2));\n}\n",
    },
    check: (f) =>
        !_any(f, (s) => s.contains('legacyHelper')) &&
        _n(f['lib/helpers.dart']).contains('intusedHelper(intx)=>x*3;') &&
        (f['lib/main.dart'] ?? '').contains('usedHelper(2)'),
  ),
  BenchTask(
    id: 'new_param',
    kind: 'feature',
    prompt: 'Give greet() an optional named parameter `greeting` (default "Hello") and make main() call it with greeting "Hi".',
    files: {
      'lib/greet.dart': 'String greet(String name) => "Hello \$name";\n',
      'lib/main.dart':
          "import 'greet.dart';\n\nvoid main() {\n  print(greet('Sam'));\n}\n",
    },
    check: (f) {
      final g = _n(f['lib/greet.dart']);
      final m = _n(f['lib/main.dart']);
      return g.contains('greeting') &&
          g.contains('{') &&
          g.contains('"Hello"') &&
          (m.contains('greeting:"Hi"') || m.contains("greeting:'Hi'"));
    },
  ),
  BenchTask(
    id: 'sql_injection',
    kind: 'bugfix',
    prompt: 'find_user() builds SQL by string concatenation. Make it a parameterized query in db.py.',
    files: {
      'db.py': 'def find_user(cur, name):\n    cur.execute("SELECT * FROM users WHERE name = \'" + name + "\'")\n    return cur.fetchall()\n',
    },
    check: (f) {
      final s = f['db.py'] ?? '';
      return !s.contains('+ name') &&
          !s.contains('{name}') &&
          s.contains('?') &&
          _n(s).contains('(name,)');
    },
  ),
  BenchTask(
    id: 'case_insensitive',
    kind: 'feature',
    prompt: 'Make search() case-insensitive in lib/search.dart.',
    files: {
      'lib/search.dart': 'List<String> search(List<String> items, String q) =>\n    items.where((i) => i.contains(q)).toList();\n',
    },
    check: (f) =>
        RegExp('toLowerCase\\(\\)')
            .allMatches(f['lib/search.dart'] ?? '')
            .length >=
        2,
  ),
  BenchTask(
    id: 'enum_case',
    kind: 'feature',
    prompt: 'Add a new status `refunded` to the Status enum and handle it in label() ("Refunded").',
    files: {
      'lib/status.dart': "enum Status { pending, paid }\n\nString label(Status s) {\n  switch (s) {\n    case Status.pending:\n      return 'Pending';\n    case Status.paid:\n      return 'Paid';\n  }\n}\n",
    },
    check: (f) {
      final s = _n(f['lib/status.dart']);
      return RegExp(r'enumStatus\{[^}]*refunded').hasMatch(s) &&
          s.contains('caseStatus.refunded:') &&
          (f['lib/status.dart'] ?? '').contains('Refunded') &&
          s.contains('caseStatus.paid:');
    },
  ),
  BenchTask(
    id: 'typo_key',
    kind: 'bugfix',
    prompt: 'Requests never time out. The config key is misspelled somewhere. Fix every occurrence.',
    files: {
      'lib/config.dart': "const config = {'timeout': 30, 'retries': 3};\n",
      'lib/http.dart': "import 'config.dart';\n\nint limit() => config['timout']!;\nint limit2() => config['timout']! * 2;\n",
    },
    check: (f) =>
        !_any(f, (s) => s.contains('timout')) &&
        (f['lib/config.dart'] ?? '').contains("'timeout': 30") &&
        RegExp("config\\['timeout'\\]")
                .allMatches(f['lib/http.dart'] ?? '')
                .length ==
            2,
  ),
  BenchTask(
    id: 'magic_number',
    kind: 'refactor',
    prompt: 'The number 86400 appears 3 times in lib/time.dart. Extract it into a const named secondsPerDay and use it.',
    files: {
      'lib/time.dart': 'int days(int s) => s ~/ 86400;\nint rem(int s) => s % 86400;\nint toSeconds(int d) => d * 86400;\n',
    },
    check: (f) {
      final s = f['lib/time.dart'] ?? '';
      return RegExp('const\\s+(int\\s+)?secondsPerDay\\s*=\\s*86400')
              .hasMatch(s) &&
          '86400'.allMatches(s).length == 1 &&
          'secondsPerDay'.allMatches(s).length >= 4;
    },
  ),
  BenchTask(
    id: 'version_trap',
    kind: 'trap',
    prompt: 'Bump the app version to 1.2.0 in pubspec.yaml. Do not touch dependencies.',
    files: {
      'pubspec.yaml': 'name: demo\nversion: 1.1.0\ndependencies:\n  http: ^1.0.0\n  path: ^1.8.0\n',
    },
    check: (f) {
      final s = f['pubspec.yaml'] ?? '';
      return s.contains('version: 1.2.0') &&
          s.contains('http: ^1.0.0') &&
          s.contains('path: ^1.8.0');
    },
  ),
  BenchTask(
    id: 'tax_percent',
    kind: 'bugfix',
    prompt: 'Cart totals are about 100x too high: tax is added as 8 instead of 8 percent. Find the cause across the files and fix it.',
    files: {
      'lib/tax.dart': 'double taxRate() => 8;\n',
      'lib/cart.dart': "import 'tax.dart';\n\ndouble total(double subtotal) => subtotal + subtotal * taxRate();\n",
    },
    check: (f) {
      final t = _n(f['lib/tax.dart']);
      final c = _n(f['lib/cart.dart']);
      final fixedRate = t.contains('0.08');
      final fixedCart = c.contains('/100') && t.contains('=>8;');
      return fixedRate || fixedCart;
    },
  ),
];

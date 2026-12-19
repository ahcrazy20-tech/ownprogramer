/// Test-first repair: a bug fix should come with a test that reproduces the
/// bug (it fails before the fix and passes after). The app checks this from
/// facts: the request looks like a bug fix, the repo already has tests, and
/// the task's commits touch no test file.
final _bugWords = RegExp(
  r'\b(fix|bug|crash(es|ed|ing)?|broken|regression|fails?|failing|error|exception|not working|doesn.?t work|wrong)\b'
  r'|اصلح|أصلح|صلح|صلّح|مشكلة|مشكله|بوظ|بايظ|خطأ|غلط|لا يعمل|مش شغال|مش بيشتغل|بيقفل|كراش|عطل',
  caseSensitive: false,
);

/// The user's message asks to repair something that is broken.
bool isBugFixRequest(String text) => _bugWords.hasMatch(text);

final _testPath = RegExp(
  r'(^|/)(test|tests|__tests__|spec|androidTest)/'
  r'|_test\.\w+$|\.(test|spec)\.\w+$|Tests?\.(kt|java|swift|cs)$|(^|/)test_[^/]+\.py$',
);

bool isTestPath(String path) => _testPath.hasMatch(path.replaceAll('\\', '/'));

/// [tree] is the app's file listing (one path per line).
bool treeHasTests(String tree) => tree.split('\n').any(isTestPath);

bool touchesTests(Iterable<String> paths) => paths.any(isTestPath);

const testFirstMessage =
    'This task is a bug fix and the repo has tests, but your commits touch no '
    'test file. Add or update a test that reproduces the bug (it must fail on '
    'the old code and pass with your fix), commit it, then call '
    'open_pull_request again. If the bug truly cannot be covered by a test '
    '(UI-only or build config), say why in the PR description and open the PR '
    'again.';

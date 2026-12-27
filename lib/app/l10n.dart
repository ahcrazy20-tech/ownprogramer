import 'package:flutter/widgets.dart';

import '../domain/llm/llm_provider.dart';

/// Tiny hand-rolled localization (Arabic default, English). Adding a string =
/// adding one getter, no code generation required.
class S {
  const S(this.code);
  final String code;
  bool get isAr => code == 'ar';

  static S of(BuildContext context) =>
      S(Localizations.localeOf(context).languageCode);

  String _t(String ar, String en) => isAr ? ar : en;

  // General
  String get appName => 'RepoPilot';
  String get settings => _t('الإعدادات', 'Settings');
  String get cancel => _t('إلغاء', 'Cancel');
  String get ok => _t('تمام', 'OK');
  String get save => _t('حفظ', 'Save');
  String get retry => _t('إعادة المحاولة', 'Retry');
  String get close => _t('إغلاق', 'Close');
  String get refresh => _t('تحديث', 'Refresh');
  String get none => _t('بدون', 'None');
  String get confirm => _t('تأكيد', 'Confirm');
  String get copy => _t('نسخ', 'Copy');
  String error(String m) => _t('حصل خطأ: $m', 'Error: $m');

  // Onboarding
  String get welcome => _t('أهلاً بيك في RepoPilot', 'Welcome to RepoPilot');
  String get welcomeSub => _t(
    'اتكلم مع الذكاء الاصطناعي وخليه يعدّل الكود في ريبوهات GitHub بتاعتك من الموبايل.',
    'Chat with AI that edits your GitHub repos from your phone.',
  );
  String get githubToken =>
      _t('GitHub Personal Access Token', 'GitHub Personal Access Token');
  String get githubTokenHelp => _t(
    'اعمل Fine-grained token بصلاحيات Read/Write على: Contents, Pull requests, Actions, Workflows (و Metadata للقراءة). بيتخزن مشفّر على جهازك بس.',
    'Create a fine-grained token with Read/Write on: Contents, Pull requests, Actions, Workflows (plus Metadata read). It is stored encrypted on this device only.',
  );
  String get createToken =>
      _t('إنشاء Token من GitHub', 'Create token on GitHub');
  String get aiKeys => _t(
    'مفاتيح الذكاء الاصطناعي (اختياري دلوقتي)',
    'AI keys (optional for now)',
  );
  String get aiKeysHelp => _t(
    'ممكن تضيفها بعدين من الإعدادات. مفتاح Gemini المجاني من Google AI Studio كفاية للبداية.',
    'You can add these later in Settings. A free Gemini key from Google AI Studio is enough to start.',
  );
  String get geminiKey =>
      _t('مفتاح Gemini (AI Studio)', 'Gemini API key (AI Studio)');
  String get xaiKey => _t('مفتاح xAI Grok', 'xAI Grok API key');
  String get openrouterKey => _t('مفتاح OpenRouter', 'OpenRouter API key');

  /// Plain reason a model was skipped (shown next to "A → B").
  String switchReason(String raw) {
    final m = raw.toLowerCase();
    final clip = raw.length > 140 ? '${raw.substring(0, 140)}…' : raw;
    if (m.contains('balance') ||
        m.contains('insufficient') ||
        m.contains('exceeded_current_quota') ||
        m.contains('recharge') ||
        m.contains('billing') ||
        m.contains('credit') ||
        m.contains('1113')) {
      return _t(
        'الرصيد خلصان أو الحساب مش مفعّل للدفع: $clip',
        'No balance / paid plan needed: $clip',
      );
    }
    return clip;
  }

  String get routeOrderTitle =>
      _t('ترتيب الموديلات الفعلي', 'Actual model order');
  String get routeOrderHelp => _t(
    'اللي التطبيق هيجرّبه بالترتيب لكل نوع مهمة (الموديلات من غير مفتاح بتتخطّى)',
    'What the app tries, in order, for each task type (models without a key are skipped)',
  );
  String get routeNoKey => _t('مفيش مفتاح', 'no key');
  String get routeHard => _t('مهام كبيرة (هيكلة / ميزة جديدة)', 'Big tasks');
  String get routeStandard => _t('تعديل كود', 'Code changes');
  String get routeLight => _t('أسئلة وشرح', 'Questions & explanations');
  String get routeLeader =>
      _t('القائد (تخطيط ومراجعة)', 'Leader (plan & review)');
  String weakApprovalQuestion(String model) => _t(
    'كل الموديلات القوية وقفت. أشغّل الموديل الضعيف "$model"؟ ممكن يغلط في الكود.',
    'All strong models are unavailable. Run the weak model "$model"? It may make mistakes in code.',
  );
  String get weakApprovalYes => _t('أيوه شغّله', 'Yes, run it');
  String get weakApprovalNo => _t('لا، وقّف', 'No, stop');
  String get routeWeak => _t(
    'ضعيفة (بموافقتك بس، بعد كل القوية)',
    'Weak (only with your approval, after all strong ones)',
  );
  String get writeModeQuestion => _t(
    'الرسالة دي سؤال عادي بس الموديل حاول يعدّل في الكود. أشغّلها في الوضع الكامل (موديل قوي + قائد + اختبار أول)؟',
    'This looked like a plain question, but the model tried to change code. Run it in full mode (strong model + leader + test first)?',
  );
  String get writeModeYes => _t('أيوه، الوضع الكامل', 'Yes, full mode');
  String get writeModeNo => _t('لا، سيبه', 'No, leave it');
  String get writeModeDeclined => _t(
    'تمام، ما اتغيّرش حاجة في الكود.',
    'OK, nothing was changed in the code.',
  );
  String get testKeys => _t('اختبر كل المفاتيح', 'Test all keys');
  String keyTestLine(String slot, String status, String detail) =>
      '$slot: $status${detail.isEmpty ? '' : '\n   $detail'}';
  String get keyWorks => _t('شغال ✅', 'works ✅');
  String get keyBad => _t('المفتاح غلط أو مرفوض ❌', 'bad key ❌');
  String get keyNoBalance => _t(
    'الرصيد أو الحد اليومي خلصان ❌ (جرّب بكرة أو موديل تاني)',
    'balance or daily limit used up ❌ (try tomorrow or another model)',
  );
  String get keyRate =>
      _t('حد الدقيقة (المفتاح سليم) ⏳', 'rate limited (key is fine) ⏳');
  String get keySlow => _t(
    'مفيش رد في الوقت ده: الموديل المجاني في طابور وبطيء (مش غلط في المفتاح) ⏳',
    'no answer in time: the free endpoint is queued/slow (not a key error) ⏳',
  );
  String restoreModelName(String name) =>
      _t('استرجع الاسم الأصلي: $name', 'Restore original name: $name');
  String get keyUpstream => _t(
    'المزوّد الأصلي للموديل مضغوط (مش مشكلة في مفتاحك) ⏳',
    "the model's host is overloaded (not your key) ⏳",
  );
  String get keyWrongModel => _t('اسم الموديل غلط ❌', 'wrong model id ❌');
  String get keyError => _t('خطأ ❌', 'error ❌');
  String get noKeysToTest =>
      _t('مفيش مفاتيح محفوظة للموديل ده.', 'No saved keys for this model.');

  String get testFirst =>
      _t('اختبر قبل ما تفتح PR', 'Test before opening a PR');
  String get testFirstHelp => _t(
    'العامل يكتب اختبارات ولا يفتح الـ PR إلا بعد نجاح الـ CI على الفرع.',
    'The worker writes tests and only opens the PR after CI passes on the branch.',
  );
  String get compareModel =>
      _t('مقارنة موديلين (للمهام الصعبة)', 'Compare two models (hard tasks)');
  String get compareModelHelp => _t(
    'موديل ثانٍ يقترح خطة والقائد يختار الأفضل قبل التنفيذ. يستهلك طلبين زيادة.',
    'A second model proposes a plan and the leader picks the better one. Costs 2 extra requests.',
  );
  String get usageDashboard => _t('لوحة الاستهلاك', 'Usage dashboard');
  String get benchTitle => _t('اختبار قياس النماذج', 'Model benchmark');
  String get benchHelp => _t(
    '20 مهمة برمجية صغيرة على نسخ ثابتة داخل التطبيق (لا يلمس ريبوهاتك). الفحص نصّي: بيقيس صحة التعديل مش البناء الكامل. كل نموذج بيستهلك طلبات من حصته اليومية.',
    '20 small coding tasks on fixed in-app snapshots (never touches your repos). Checks are text-based: they measure edit correctness, not a full build. Each model uses requests from its daily quota.',
  );
  String get benchQuick => _t('سريع (6 مهام)', 'Quick (6 tasks)');
  String get benchFull => _t('كامل (20 مهمة)', 'Full (20 tasks)');
  String get benchRun => _t('ابدأ الاختبار', 'Run benchmark');
  String get benchStop => _t('إيقاف', 'Stop');
  String get benchCopy => _t('نسخ النتائج', 'Copy results');
  String get benchNoModels =>
      _t('اختر نموذجاً واحداً على الأقل', 'Pick at least one model');
  String get templates => _t('قوالب المهام', 'Task templates');
  String get attachImage => _t('إرفاق صورة/لقطة شاشة', 'Attach a screenshot');
  String get imageHint => _t(
    'الصور تحتاج موديل يدعمها مثل Gemini.',
    'Images need a vision model such as Gemini.',
  );
  String queuedN(int n) => _t('في الطابور: $n', 'Queued: $n');
  String get queueHint => _t(
    'اكتب مهمة تانية وهتتنفذ بعد الحالية',
    'Type another task; it runs after the current one',
  );
  String get rollback => _t('تراجع عن الدمج', 'Roll back merge');
  String get rollbackConfirm => _t(
    'هيتفتح PR يعكس الدمج ده. تكمل؟',
    'This opens a PR that reverts the merge. Continue?',
  );
  String mergeBrokeMain(int n) => _t(
    'تحذير: بعد دمج PR #$n الـ CI على الفرع الرئيسي فشل. اضغط تراجع (Undo) على الـ PR ده لفتح PR يعكس الدمج.',
    'Warning: CI failed on the main branch after merging PR #$n. Tap Undo on that PR to open a revert PR.',
  );
  String get rollbackOpened => _t(
    'اتفتح PR التراجع. ادمجه لإتمام التراجع.',
    'Revert PR opened. Merge it to finish the rollback.',
  );
  String get unreadFilesHelp => _t(
    'الموديل هيكتب الملفات دي كاملة من غير ما يقراها في المحادثة دي، فممكن يمسح كود موجود. الأسلم ترفض وتقوله يقراها الأول.',
    'The model will overwrite these files in full without having read them in this chat, which can erase existing code. Safer: reject and ask it to read them first.',
  );
  String claudeAsked(int n) => _t(
    '📨 اتبعت PR #$n لـ Claude للمراجعة. هيرد بتعليق على الـ PR.',
    '📨 PR #$n sent to Claude for review. It will reply with a comment on the PR.',
  );
  String claudeAskFailed(String m) =>
      _t('تعذر طلب مراجعة Claude: $m', 'Could not ask Claude: $m');
  String feedbackSent(String url) => _t(
    '✅ اتفتحت issue لتطوير التطبيق: $url',
    '✅ Issue opened to improve the app: $url',
  );
  String get claudeReview => _t('مراجعة Claude', 'Ask Claude');
  String get claudeWaiting => _t('Claude بيراجع…', 'Claude is reviewing…');
  String get sendFeedback => _t(
    'ابعت ملاحظات Claude لتطوير التطبيق',
    'Send Claude\'s feedback to improve the app',
  );
  String get feedbackConfirm => _t(
    'هتتفتح issue عامة في ahcrazy20-tech/ownprogramer بالنص ده. راجعه وتأكد إنه من غير كود أو أسرار خاصة قبل ما توافق:',
    'A public issue will be opened in ahcrazy20-tech/ownprogramer with this text. Check it has no private code or secrets before approving:',
  );
  String get claudeSupervisor => _t('مشرف Claude', 'Claude supervisor');
  String get claudeAutoReview => _t(
    'مراجعة Claude تلقائية للمشبوه والكبير فقط',
    'Auto-ask Claude only for risky or large PRs',
  );
  String get claudeAutoReviewHelp => _t(
    'يطلب المراجعة لوحده لما الحارس يحذّر أو القائد يرفض أو الـ CI يفشل أو الـ PR كبير (8 ملفات أو 400 سطر). الباقي بزر يدوي. كل مراجعة تستهلك من اشتراكك.',
    'Asks by itself when the guard warns, the leader rejects, CI fails or the PR is large (8 files or 400 lines). Everything else uses the button. Each review uses your subscription.',
  );
  String get attachTrace => _t(
    'إضافة أثر التشغيل لوصف الـ PR',
    'Add the run trace to PR descriptions',
  );
  String get attachTraceHelp => _t(
    'ملخص مطوي بخطوات الأجنت يساعد Claude يفهم اللي حصل.',
    'A collapsed summary of the agent\'s steps that helps Claude understand what happened.',
  );
  String get supervisorInstall => _t(
    'ثبّت مشرف Claude في الريبو ده',
    'Install the Claude supervisor in this repo',
  );
  String get supervisorExists => _t(
    'المشرف مثبّت بالفعل في الريبو ده.',
    'The supervisor workflow already exists in this repo.',
  );
  String supervisorPrOpened(String url) => _t(
    'اتفتح PR لإضافة المشرف: $url\nادمجه، وبعدها أضف سر CLAUDE_CODE_OAUTH_TOKEN في إعدادات الريبو.',
    'PR opened to add the supervisor: $url\nMerge it, then add the CLAUDE_CODE_OAUTH_TOKEN secret in the repo settings.',
  );
  String get supervisorHelp => _t(
    '1) ثبّت تطبيق Claude على GitHub لهذا الريبو: github.com/apps/claude\n'
        '2) اعمل توكن من اشتراكك بالأمر: claude setup-token (من Codespaces في المتصفح لو معندكش كمبيوتر)\n'
        '3) ضيفه كسر باسم CLAUDE_CODE_OAUTH_TOKEN في Settings > Secrets and variables > Actions للريبو\n'
        '4) اضغط الزر تحت لتثبيت ملف التشغيل (بيفتح PR تدمجه)\n'
        '5) في المحادثة اضغط "مراجعة Claude" على أي PR',
    '1) Install the Claude GitHub App on this repo: github.com/apps/claude\n'
        '2) Create a token from your subscription: claude setup-token (use a Codespace in the browser if you have no computer)\n'
        '3) Add it as the secret CLAUDE_CODE_OAUTH_TOKEN in Settings > Secrets and variables > Actions of the repo\n'
        '4) Tap the button below to add the workflow file (opens a PR to merge)\n'
        '5) In the chat tap "Ask Claude" on any PR',
  );
  String get autoMerge => _t('دمج تلقائي', 'Auto-merge');
  String get autoMergeHelp => _t(
    'يدمج التطبيق الـ PR وحده بعد نجاح الـ CI وموافقة القائد (والمراجع لو مفعّل). أي فشل يوقفه ويسألك.',
    'Merges the PR by itself once CI passes and the leader (and debug reviewer, if on) approve. Any failure stops and asks you.',
  );
  String prBarTitle(int n) => _t('طلب الدمج #$n', 'Pull request #$n');
  String get mergeNow => _t('دمج الآن', 'Merge now');
  String get mergedOk => _t('تم الدمج ✅', 'Merged ✅');
  String get ciWaiting => _t('بانتظار الـ CI', 'Waiting for CI');
  String get autoMergeWaiting =>
      _t('دمج تلقائي: بانتظار نجاح الـ CI…', 'Auto-merge: waiting for CI…');
  String autoMergeDone(int n) =>
      _t('✅ تم دمج PR #$n تلقائياً.', '✅ PR #$n merged automatically.');
  String autoMergeStopped(String why) => _t(
    '⛔ الدمج التلقائي توقف: $why. ادمج يدوياً من الزر لو تحب.',
    '⛔ Auto-merge stopped: $why. Merge manually with the button if you like.',
  );
  String get whyNoApproval => _t(
    'القائد أو المراجع لم يوافق',
    'the leader or reviewer did not approve',
  );
  String get whyCiFailed => _t('الـ CI فشل', 'CI failed');
  String get whyCiTimeout => _t('الـ CI تأخر كثيراً', 'CI took too long');
  String get whyNotMergeable =>
      _t('الـ PR لا يمكن دمجه (تعارض؟)', 'the PR cannot be merged (conflict?)');
  String get sambanovaKey => _t('مفتاح SambaNova', 'SambaNova API key');
  String get keySlot => _t('خانة المفتاح', 'Key slot');
  String keyN(String n) => _t('المفتاح $n', 'Key $n');
  String get addKeySlot => _t('+ إضافة مفتاح جديد', '+ Add another key');
  String get debugReviewer =>
      _t('مراجع الأخطاء (اختياري)', 'Debug reviewer (optional)');
  String get debugReviewerHelp => _t(
    'نموذج ثالث بمفتاحه الخاص يراجع بحثاً عن الأخطاء بعد القائد. كل جولة تستهلك طلباً.',
    'A third model with its own key hunts for bugs after the leader. Each round costs a request.',
  );
  String debugRounds(int n) =>
      _t('جولات إصلاح المراجع: $n', 'Debug fix rounds: $n');
  String get mistralKey => _t('مفتاح Mistral', 'Mistral API key');
  String get continueBtn => _t('كمّل', 'Continue');
  String get signingIn => _t('بتأكد من الـ Token...', 'Verifying token...');

  // Repos
  String get chooseRepo => _t('اختار ريبو', 'Choose a repository');
  String get searchRepos => _t('ابحث عن ريبو', 'Search repositories');
  String get recent => _t('الأخيرة', 'Recent');
  String get noRepos => _t('مفيش ريبوهات', 'No repositories found');
  String get privateRepo => _t('خاص', 'Private');
  String get newRepo => _t('ريبو جديد', 'New repository');
  String get repoName => _t('اسم الريبو', 'Repository name');
  String get repoDesc => _t('الوصف (اختياري)', 'Description (optional)');
  String get create => _t('إنشاء', 'Create');

  // Tabs
  String get chat => _t('المحادثة', 'Chat');
  String get files => _t('الملفات', 'Files');
  String get prsActions => _t('PRs و Actions', 'PRs & Actions');

  // Files
  String get emptyDir => _t('المجلد فاضي', 'Empty directory');
  String get root => _t('الجذر', 'Root');

  // Chat
  String get typeMessage => _t('اكتب مهمتك...', 'Describe your task...');
  String get emptyChatHint => _t(
    'اطلب أي تعديل: "ضيف شاشة إعدادات"، "اصلح الـ build"، "اشرحلي هيكل المشروع".\nمش هيتكتب أي حاجة على الفرع الرئيسي، كل مهمة ليها فرع و PR.',
    'Ask for anything: "add a settings screen", "fix the build", "explain this repo".\nNothing is written to the default branch; every task gets its own branch and PR.',
  );
  String get stop => _t('إيقاف', 'Stop');
  String get thinking => _t('بيفكر...', 'Thinking...');
  String get running => _t('بينفّذ', 'Running');
  String get approveCommit => _t('وافق واعمل Commit', 'Approve & commit');
  String get questionTitle => _t('محتاج رأيك', 'I need your input');
  String get questionOther =>
      _t('أو اكتب إجابة تانية', 'Or type another answer');
  String get questionSend => _t('ابعت', 'Send');
  String get reject => _t('ارفض', 'Reject');
  String get approvalTitle => _t('مراجعة التعديلات', 'Review changes');
  String commitTo(String b) => _t('Commit على الفرع $b', 'Commit to $b');
  String filesCount(int n) => _t('$n ملف', '$n file(s)');
  String get riskyTitle =>
      _t('تعديل حساس، راجعه كويس', 'Sensitive change, review carefully');
  String get understand => _t('فاهم وموافق', 'I understand and agree');
  String reason(String k) => switch (k) {
    'deletesFiles' => _t('بيمسح ملفات', 'Deletes files'),
    'manyFiles' => _t('عدد ملفات كبير', 'Touches many files'),
    'largeChange' => _t('تعديل كبير جداً', 'Very large change'),
    'unrelatedFiles' => _t(
      'بيعدّل ملفات ما قراهاش ولا في الخطة',
      'Edits files it never read or planned',
    ),
    'guardOverride' => _t(
      'حد أمان اتخطّى: وافق بس لو انت عايزه',
      'A safety limit was exceeded: approve only if you want this',
    ),
    'rewritesFile' => _t('بيعيد كتابة معظم ملف', 'Rewrites most of a file'),
    'touchesWorkflows' => _t(
      'بيعدّل ملفات CI/Actions',
      'Modifies CI workflows',
    ),
    _ => k,
  };
  String get newFile => _t('جديد', 'new');
  String get deletedFile => _t('محذوف', 'deleted');
  String get args => _t('المدخلات', 'Arguments');
  String get result => _t('النتيجة', 'Result');
  String get model => _t('الموديل', 'Model');
  String tokens(int n) => _t('$n توكن', '$n tokens');
  String get issues => _t('Issues', 'Issues');
  String get noIssues => _t('مفيش issues مفتوحة', 'No open issues');
  String get solveWithAi => _t('حلّها بالـ AI', 'Solve with AI');
  String get applyReview =>
      _t('نفّذ ملاحظات المراجعة', 'Apply review comments');
  String get noReviewComments =>
      _t('مفيش ملاحظات مراجعة على الـ PR ده', 'No review comments on this PR');
  String get scheduleTask => _t('مهمة مجدولة', 'Scheduled task');
  String get scheduleHint => _t(
    'مثال: حدّث الـ dependencies وافتح PR',
    'e.g. Update the dependencies and open a PR',
  );
  String get daily => _t('يومياً', 'Daily');
  String get weekly => _t('أسبوعياً (الاثنين)', 'Weekly (Monday)');
  String scheduleOpened(int n, String when) => _t(
    'فتحت PR رقم #$n بيضيف مهمة مجدولة ($when). ادمجه عشان تشتغل. المهمة بتستهلك حصة الموديل في كل تشغيل.',
    'Opened PR #$n adding a scheduled task ($when). Merge it to activate. Each run spends model quota.',
  );
  String get screenshots => _t('شوف لقطات الشاشة', 'View screenshots');
  String get noScreenshots => _t(
    'مفيش لقطات شاشة للـ PR ده لسه (محتاج workflow اللقطات يشتغل).',
    'No screenshots for this PR yet (the screenshots workflow must run).',
  );
  String get testBuild => _t('نزّل APK للتجربة', 'Download test APK');
  String get noTestBuild => _t(
    'مفيش APK جاهز للـ PR ده لسه (الـ CI لازم ينجح ويرفع الـ APK).',
    'No APK is ready for this PR yet (CI must pass and upload the APK).',
  );
  String get exportChat =>
      _t('نسخ المحادثة (Markdown)', 'Copy chat as Markdown');
  String get runSteps => _t('خطوات البرنامج', 'Run steps');
  String get copyTrace => _t('نسخ الخطوات', 'Copy steps');
  String get traceCopied => _t('اتنسخت الخطوات', 'Steps copied');
  String get traceEmpty => _t(
    'لسه مفيش خطوات. ابعت مهمة الأول.',
    'No steps yet. Send a task first.',
  );
  String traceRequests(int n) => _t('$n طلب للموديل', '$n model requests');
  String traceTools(int n) => _t('$n أداة', '$n tool calls');
  String traceTokens(int n) => _t('$n توكن', '$n tokens');
  String traceErrors(int n) => _t('$n خطأ', '$n errors');
  String traceStops(int n) => _t('$n توقف', '$n stops');
  String get chatCopied => _t('اتنسخت المحادثة', 'Chat copied');
  String get clearChat => _t('مسح المحادثة', 'Clear chat');
  String get repoNotes => _t('ملاحظات الريبو', 'Repo notes');
  String get repoNotesHint => _t(
    'معلومات دايمة عن المشروع (اللغة، أوامر البناء، قواعد). بتتبعت للموديل مع كل رسالة.',
    'Durable facts about this project (stack, build commands, rules). Sent with every request.',
  );
  String switchedModel(String m) =>
      _t('اتحوّل لموديل بديل: $m', 'Switched to fallback: $m');
  String get quotaTitle =>
      _t('خلصت الحصة أو في ضغط (429)', 'Quota exhausted or rate limited (429)');
  String get quotaHelp => _t(
    'جرّب موديل تاني أو اختار موديل بديل تلقائي من الإعدادات.',
    'Try another model, or set an automatic fallback model in Settings.',
  );
  String get switchModel => _t('غيّر الموديل', 'Switch model');
  String get budgetReached => _t(
    'وصلت للحد الأقصى للتوكنز في المحادثة دي',
    'Token budget for this chat reached',
  );
  String stoppedBecause(StopReason? r) => switch (r) {
    StopReason.length => _t(
      'الموديل وقف لأن الرد اتقطع عند حد التوكنز الخارجة. اكتب "كمّل" عشان يكمل بخطوات أصغر.',
      'The model stopped because its reply hit the output limit. Type "continue" to resume in smaller steps.',
    ),
    StopReason.blocked => _t(
      'المزود رفض أو حجب الرد (فلتر أمان). جرّب صياغة تانية أو موديل تاني.',
      'The provider blocked the reply (safety filter). Rephrase or switch model.',
    ),
    StopReason.malformed => _t(
      'الموديل فشل يكتب استدعاء أداة صحيح بعد محاولتين. اكتب "كمّل" أو غيّر الموديل.',
      'The model could not produce a valid tool call after two retries. Type "continue" or switch model.',
    ),
    null => _t(
      'الموديل رجّع رد فاضي بعد محاولتين. اكتب "كمّل" أو غيّر الموديل.',
      'The model returned an empty reply after two retries. Type "continue" or switch model.',
    ),
  };
  String get raiseBudget => _t(
    'زوّد الحد من الإعدادات أو امسح المحادثة.',
    'Raise the budget in Settings or clear the chat.',
  );
  String limitReached(int n) => _t(
    'وصل للحد الأقصى ($n استدعاء أداة). تكمّل؟',
    'Reached the $n tool-call limit. Continue?',
  );
  String get continueWork => _t('كمّل', 'Continue');
  String get voiceUnavailable =>
      _t('الإدخال الصوتي مش متاح', 'Voice input unavailable');
  String get listening => _t('بسمعك...', 'Listening...');
  String get branchLabel => _t('الفرع', 'Branch');
  String get toolListFiles => _t('عرض الملفات', 'List files');
  String toolTitle(String name) => switch (name) {
    'list_files' => _t('عرض الملفات', 'List files'),
    'read_file' => _t('قراءة ملف', 'Read file'),
    'search_code' => _t('بحث في الكود', 'Search code'),
    'check_dependencies' => _t(
      'فحص الثغرات في المكتبات',
      'Dependency security scan',
    ),
    'lookup_package_docs' => _t('فحص توثيق مكتبة', 'Lookup package docs'),
    'find_references' => _t('أماكن الاستخدام', 'Find references'),
    'go_to_definition' => _t('مكان التعريف', 'Go to definition'),
    'create_or_update_files' => _t('كتابة ملفات', 'Write files'),
    'edit_file' => _t('تعديل ملف', 'Edit file'),
    'delete_file' => _t('حذف ملف', 'Delete file'),
    'create_branch' => _t('إنشاء فرع', 'Create branch'),
    'open_pull_request' => _t('فتح Pull Request', 'Open pull request'),
    'list_workflows' => _t('عرض الـ workflows', 'List workflows'),
    'run_workflow' => _t('تشغيل workflow', 'Run workflow'),
    'get_run_status' => _t('حالة التشغيل', 'Run status'),
    'get_run_logs' => _t('لوج التشغيل', 'Run logs'),
    'remember' => _t('حفظ ملاحظة', 'Save note'),
    'add_screenshot_workflow' => _t(
      'إضافة لقطات شاشة من CI',
      'Add CI screenshots',
    ),
    'explore' => _t('استكشاف الكود', 'Explore code'),
    'update_plan' => _t('تحديث الخطة', 'Update plan'),
    'ask_user' => _t('سؤال ليك', 'Question for you'),
    'revert_last_commit' => _t('التراجع عن آخر commit', 'Revert last commit'),
    'audit_repo' => _t('مراجعة شاملة للمشروع', 'Audit repo'),
    'analyze_crash' => _t('تحليل الكراش', 'Analyze crash'),
    'list_open_prs' => _t('عرض الـ PRs المفتوحة', 'List open PRs'),
    'close_pull_request' => _t('إغلاق Pull Request', 'Close pull request'),
    'add_checks_workflow' => _t(
      'إضافة فحوصات CI (اختبارات + lint)',
      'Add CI checks (tests + lint)',
    ),
    _ => name,
  };

  // PRs & Actions
  String get pullRequests => _t('Pull Requests', 'Pull Requests');
  String get actions => _t('Actions', 'Actions');
  String get noPrs => _t('مفيش Pull Requests', 'No pull requests');
  String get noRuns => _t('مفيش تشغيلات', 'No workflow runs');
  String get merge => _t('دمج (Squash)', 'Merge (squash)');
  String get mergeConfirm => _t(
    'تدمج الـ PR ده في الفرع الرئيسي؟',
    'Merge this PR into the default branch?',
  );
  String get undo => _t('تراجع', 'Undo');
  String get undoOpenConfirm => _t(
    'هيتقفل الـ PR ويتمسح الفرع بتاعه. متأكد؟',
    'This closes the PR and deletes its branch. Sure?',
  );
  String get undoMergedConfirm => _t(
    'هيتفتح PR جديد بيرجّع التعديلات دي. متأكد؟',
    'This opens a new PR that reverts these changes. Sure?',
  );
  String get openOnGitHub => _t('افتح على GitHub', 'Open on GitHub');
  String get changedFiles => _t('الملفات المتغيّرة', 'Changed files');
  String get runWorkflow => _t('شغّل workflow', 'Run workflow');
  String get rerunFailed => _t('أعد تشغيل الفاشل', 'Re-run failed jobs');
  String get rerunAll => _t('أعد التشغيل كله', 'Re-run all');
  String get fixWithAi => _t('اصلحه بالـ AI', 'Fix with AI');
  String get failingLogs => _t('لوج الخطوة الفاشلة', 'Failing step log');
  String get loadLogs => _t('حمّل اللوج', 'Load log');
  String get jobs => _t('المهام', 'Jobs');
  String get stateOpen => _t('مفتوح', 'Open');
  String get stateMerged => _t('اتدمج', 'Merged');
  String get stateClosed => _t('مقفول', 'Closed');
  String get ciPassing => _t('ناجح', 'Passing');
  String get ciFailing => _t('فاشل', 'Failing');
  String get ciPending => _t('شغال', 'Running');
  String get ciNone => _t('بدون فحوصات', 'No checks');
  String runState(String status, String? conclusion) {
    if (status != 'completed') {
      return status == 'queued'
          ? _t('في الانتظار', 'Queued')
          : _t('شغال', 'Running');
    }
    return switch (conclusion) {
      'success' => _t('نجح', 'Success'),
      'failure' => _t('فشل', 'Failed'),
      'cancelled' => _t('اتلغى', 'Cancelled'),
      'skipped' => _t('اتخطى', 'Skipped'),
      _ => conclusion ?? '-',
    };
  }

  String get done => _t('تم', 'Done');
  String get triggered => _t('اتبعت طلب التشغيل', 'Workflow triggered');
  String get noWorkflows =>
      _t('مفيش workflows قابلة للتشغيل اليدوي', 'No workflows found');
  String get revertOpened => _t('اتفتح PR للتراجع', 'Revert PR opened');
  String fixRunPrompt(int id, String name) => _t(
    'التشغيل رقم $id ("$name") فشل. اقرا اللوج بتاعه، شوف السبب، اصلحه في فرع جديد، وافتح PR.',
    'Workflow run $id ("$name") failed. Read its logs, find the cause, fix it on a new branch and open a PR.',
  );

  // Settings
  String get language => _t('اللغة', 'Language');
  String get theme => _t('المظهر', 'Theme');
  String get dark => _t('داكن', 'Dark');
  String get light => _t('فاتح', 'Light');
  String get system => _t('حسب الجهاز', 'System');
  String get defaultModel => _t('الموديل الافتراضي', 'Default model');
  String get fallbackModel =>
      _t('الموديل البديل (لو الحصة خلصت)', 'Fallback model (on quota errors)');
  String get models => _t('الموديلات والمفاتيح', 'Models & keys');
  String get apiKeysHeader =>
      _t('مفاتيح API (حساب 1 وحساب 2)', 'API keys (Account 1 & Account 2)');
  String get apiKeysHelp => _t(
    'ضيف مفتاحين لكل مزود (من حسابين مختلفين) والتطبيق هيبدّل بينهم تلقائي لما الأول يوصّل للحد أو يدي 429/503.',
    'Add two keys per provider (from two accounts) and the app rotates automatically when the first hits quota or 429/503.',
  );
  String accountN(int n) => _t('حساب $n', 'Account $n');
  String get resetModels => _t(
    'إعادة ضبط الموديلات للترتيب النظيف',
    'Reset models to clean defaults',
  );
  String get resetModelsDone => _t(
    'تمت إعادة ضبط الموديلات والترتيب',
    'Models and chains reset to defaults',
  );
  String get suggestCloud => _t(
    'مهمة كبيرة — الأفضل تتنفذ في السحابة ببناء واختبار حقيقي',
    'Big task — best run in Cloud Agent with real build & tests',
  );
  String get runInCloudShort => _t('شغّل في السحابة', 'Run in Cloud');
  String get apiKey => _t('مفتاح API', 'API key');
  String get fetchModels =>
      _t('هات الموديلات المتاحة للمفتاح', 'Fetch models for this key');
  String chooseModelFor(String label) =>
      _t('اختار موديل لـ $label', 'Choose a model for $label');
  String get modelUnavailable => _t(
    'الموديل ده مش متاح عند المزود. اختار موديل من القائمة.',
    'This model is not available from the provider. Pick one from the list.',
  );
  String get autoRouter => _t('تلقائي (الراوتر الذكي)', 'Auto (smart router)');
  String roleLine(String role, String value) => '$role: $value';
  String get leaderRole => _t('القائد', 'Leader');
  String get workerRole => _t('العامل', 'Worker');
  String get debugRole => _t('مراجع الأخطاء', 'Debug reviewer');
  String get fallbackRole => _t('الاحتياطي', 'Fallback');
  String get notSet => _t('غير مفعّل', 'not set');
  String get statusTitle =>
      _t('الموديلز الشغالة دلوقتي:', 'Models in use right now:');
  String baselineWarning(String branch, String where, String analysis) => _t(
    '⚠️ الـ CI على الفرع الرئيسي ($branch) بيفشل من قبل ما نبدأ'
        '${where.isEmpty ? '' : ' (عند: $where)'}. يعني أي تعديل مش هيتأكد ببناء حقيقي. '
        'لازم نصلح إعداد الـ CI الأول (مثلاً ملف توقيع/keystore ناقص). '
        'اطلب مني "أصلح الـ CI" وأنا هبدأ بيه.'
        '${analysis.isEmpty ? '' : '\n$analysis'}',
    '⚠️ CI on the default branch ($branch) was already failing before this task'
        '${where.isEmpty ? '' : ' (at: $where)'}. Changes cannot be verified by a real build. '
        'Fix the CI setup first (e.g. a missing keystore): ask me to "fix CI".'
        '${analysis.isEmpty ? '' : '\n$analysis'}',
  );
  String budgetWarning(String id, int left) => _t(
    '⚠️ حصة الموديل "$id" اليومية قربت تخلص (باقي حوالي $left طلب والمهمة العادية بتحتاج حوالي 9). '
        'ممكن المهمة توقف في النص؛ جرّب موديل تاني أو استنى لبكرة.',
    '⚠️ Daily quota for "$id" is almost used up (about $left requests left; a normal task needs about 9). '
        'The task may stop halfway: use another model or wait until tomorrow.',
  );
  String get cloudAgent =>
      _t('تشغيل في السحابة (Actions)', 'Run in the cloud (Actions)');
  String get cloudTaskHint => _t(
    'اكتب المهمة اللي هتتنفذ على GitHub Actions',
    'Describe the task to run on GitHub Actions',
  );
  String get cloudNoModel => _t(
    'مفيش موديل جاهز بمفتاح. اختار موديل ومفتاحه من الإعدادات الأول.',
    'No model with a key is ready. Pick a model and add its key in Settings first.',
  );
  String cloudInstallOpened(int n) => _t(
    'فتحت PR رقم #$n بيضيف الوكيل السحابي للريبو. ادمجه من الشريط اللي تحت وبعدين ابعت المهمة تاني.',
    'Opened PR #$n adding the cloud agent to this repo. Merge it from the bar below, then send the task again.',
  );
  String cloudStarted(String model, String cmd) => _t(
    '☁️ بدأ الوكيل السحابي بالموديل $model. أمر البناء اللي لازم ينجح: $cmd',
    '☁️ Cloud agent started with $model. Build it must pass: $cmd',
  );
  String cloudFailed(String conclusion, String url) => _t(
    '❌ الوكيل السحابي ما رفعش تعديلات (النتيجة: $conclusion). اللوج: $url',
    '❌ The cloud agent pushed no changes (result: $conclusion). Log: $url',
  );
  String cloudDone(int pr, bool? built, String url) => _t(
    '✅ فتحت PR #$pr من الوكيل السحابي. البناء: ${built == true
        ? 'نجح'
        : built == false
        ? 'فشل'
        : 'لم يتم التحقق'}. التشغيل: $url',
    '✅ Opened PR #$pr from the cloud agent. Build: ${built == true
        ? 'passed'
        : built == false
        ? 'FAILED'
        : 'not verified'}. Run: $url',
  );
  String get contestNeedsModels => _t(
    'محتاج موديلين مختلفين على الأقل من نفس المزوّد في سلسلة العمّال. زوّدهم من الإعدادات.',
    'The contest needs at least two different models of the same provider in the worker chain. Add them in Settings.',
  );
  String contestStarted(int n) => _t(
    '🏁 بدأت مسابقة $n حلول بموديلات مختلفة على فروع منفصلة. الاختبارات هتحكم.',
    '🏁 Started a contest: $n solutions by different models on separate branches. Tests decide.',
  );
  String get contestNoWinner => _t(
    '❌ ولا حل منهم رفع تعديلات. شوف لوج التشغيلات في تبويب Actions.',
    '❌ None of the solutions pushed changes. Check the runs in Actions.',
  );
  String contestDone(int pr, String table) => _t(
    '🏆 فتحت PR #$pr للحل الفايز.\n$table',
    '🏆 Opened PR #$pr for the winning solution.\n$table',
  );
  String get teamNotSplittable => _t(
    'المهمة دي مش بتتقسم لملفات منفصلة بأمان، فهشغّل وكيل سحابي واحد.',
    'This task cannot be split into separate files safely, so I will run a single cloud agent.',
  );
  String teamStarted(List<String> titles) => _t(
    '👥 فريق من ${titles.length} وكلاء بيشتغلوا بالتوازي: ${titles.join(' · ')}',
    '👥 A team of ${titles.length} agents works in parallel: ${titles.join(' · ')}',
  );
  String teamNoPr(List<String> failed, List<String> conflicted) => _t(
    '❌ ما قدرتش أجمّع شغل الفريق. فشل: ${failed.isEmpty ? '-' : failed.join(', ')}. تعارض: ${conflicted.isEmpty ? '-' : conflicted.join(', ')}.',
    '❌ Could not assemble the team\'s work. Failed: ${failed.isEmpty ? '-' : failed.join(', ')}. Conflicts: ${conflicted.isEmpty ? '-' : conflicted.join(', ')}.',
  );
  String teamDone(
    int pr,
    int merged,
    List<String> conflicted,
    List<String> failed,
  ) => _t(
    '✅ جمّعت شغل $merged وكلاء في PR #$pr.${conflicted.isEmpty ? '' : ' تعارض واتساب بره: ${conflicted.join(', ')}.'}${failed.isEmpty ? '' : ' ما رفعوش شغل: ${failed.join(', ')}.'}',
    '✅ Merged the work of $merged agents into PR #$pr.${conflicted.isEmpty ? '' : ' Left out (conflict): ${conflicted.join(', ')}.'}${failed.isEmpty ? '' : ' Pushed nothing: ${failed.join(', ')}.'}',
  );
  String get teamButton =>
      _t('فريق وكلاء بالتوازي (سحابي)', 'Agent team in parallel (Cloud)');
  String get contestButton => _t('مسابقة ٣ حلول (سحابي)', 'Best of 3 (Cloud)');
  String cloudError(String m) =>
      _t('❌ خطأ في الوكيل السحابي: $m', '❌ Cloud agent error: $m');
  String mergeNoPr(String? branch) => _t(
    'مفيش PR مفتوح${branch == null ? '' : ' للفرع $branch'} أدمجه. قولي "افتح PR" الأول وبعدها قول ادمج.',
    'There is no open PR${branch == null ? '' : ' for branch $branch'} to merge. Ask me to open the PR first, then say merge.',
  );
  String mergeAlready(int n) =>
      _t('PR #$n اندمج قبل كده.', 'PR #$n is already merged.');
  String mergeCiPending(int n) => _t(
    'PR #$n لسه الـ CI شغال عليه. استنى لحد ما يخلص وقول ادمج تاني.',
    'CI is still running on PR #$n. Wait for it to finish, then say merge again.',
  );
  String mergeDone(int n) => _t('✅ دمجت PR #$n.', '✅ Merged PR #$n.');
  String mergeRefused(String why) =>
      _t('⛔ ما دمجتش: $why', '⛔ Not merged: $why');
  String get leaderBadge => _t('قائد+عامل', 'leader+worker');
  String get routing => _t('القائد والراوتر', 'Leader & router');
  String get smartRouting => _t('الراوتر الذكي', 'Smart router');
  String get smartRoutingHelp => _t(
    'يختار العامل تلقائياً، يحوّل لو الحصة خلصت، ويفضّل الموديل اللي بينجح أكتر.',
    'Picks the worker automatically, fails over on quota errors and prefers models that succeed more.',
  );
  String get leaderMode => _t('وضع القائد والعامل', 'Leader & worker mode');
  String get leaderModeHelp => _t(
    'موديل قوي يعمل الخطة ويراجع الـ diff (طلبين تقريباً لكل مهمة)، والعامل يعمل الشغل. بيتخطى المهام البسيطة.',
    'A strong model plans and reviews the diff (about 2 requests per task); the worker does the steps. Simple questions skip it.',
  );
  String get leaderOrder =>
      _t('ترتيب القادة (الأقوى أولاً)', 'Leader order (strongest first)');
  String get workerOrder => _t('ترتيب العمال', 'Worker order');
  String reviewRounds(int n) =>
      _t('جولات إصلاح بعد المراجعة: $n', 'Fix rounds after review: $n');
  String get dailyLimit => _t(
    'حد الطلبات اليومي (0 = غير معروف)',
    'Daily request limit (0 = unknown)',
  );
  String get interruptedTitle =>
      _t('المهمة الأخيرة وقفت في النص', 'The last task stopped midway');
  String get interruptedBody => _t(
    'التطبيق اتقفل أو النت قطع قبل ما تخلص. الفرع والـ PR متحفوظين، تقدر تكمّل من آخر خطوة.',
    'The app closed or the connection dropped. The branch and PR are saved; you can continue from the last step.',
  );
  String get resumeTask => _t('كمّل المهمة', 'Resume task');
  String get qualityTitle => _t('جودة المهام', 'Task quality');
  String get qualityEmpty => _t(
    'لسه مفيش مهام اتسجلت. هتظهر هنا بعد أول مهمة فيها تقرير.',
    'No tasks recorded yet. They appear after the first task with a report.',
  );
  String qualityTasks(int n) => _t('آخر $n مهمة', 'Last $n tasks');
  String qualityGreen(int pct) =>
      _t('🟢 نجحت ببناء حقيقي: $pct%', '🟢 Passed a real build: $pct%');
  String qualityMix(int y, int r) => _t(
    '🟡 غير مؤكدة: $y   🔴 خطر عالي: $r',
    '🟡 Unproven: $y   🔴 High risk: $r',
  );
  String qualityRequests(String avg) =>
      _t('متوسط الطلبات للمهمة: $avg', 'Average requests per task: $avg');
  String usedToday(int n) => _t('استُخدم اليوم: $n', 'Used today: $n');
  String get addModel =>
      _t('أضف موديل تاني على نفس المفتاح', 'Add another model on this key');
  String get removeModel => _t('احذف الموديل', 'Remove model');
  String get notReady =>
      _t('مش جاهز (ناقص مفتاح أو موديل)', 'not ready (missing key or model)');
  String get resetRouter => _t('تصفير ذاكرة الراوتر', 'Reset router memory');
  String get privacyWarn => _t(
    'تنبيه خصوصية: موديلات OpenRouter المجانية وGemini المجاني وNVIDIA ممكن تسجل المدخلات. متستخدمهاش مع كود سري.',
    'Privacy: free OpenRouter models, free Gemini and NVIDIA may log or train on inputs. Do not use them for secret code.',
  );
  String get pickModel => _t('اختار موديل', 'Choose a model');
  String get searchModels => _t('ابحث في الموديلات', 'Search models');
  String get noKeyToFetch =>
      _t('اكتب المفتاح الأول أو احفظه', 'Enter or save the key first');
  String modelsFound(int n) => _t('لقيت $n موديل', 'Found $n models');
  String contextLimit(String n) => _t('سياق $n', 'context $n');
  String get toolsYes => _t('بيدعم الأدوات', 'tools supported');
  String get toolsNo => _t('مش بيدعم الأدوات', 'no tool support');
  String get quotaNote => _t(
    'الحصة الفعلية مش بتتاح من API عند Gemini، بتظهر هنا لو المزود بيبعتها.',
    'Some providers (e.g. Gemini) do not expose quota through the API; limits show when the provider sends them.',
  );
  String get keySaved => _t('المفتاح محفوظ', 'Key saved');
  String get keyMissing => _t('مفيش مفتاح', 'No key');
  String get modelName => _t('اسم الموديل', 'Model name');
  String get baseUrl => _t('Base URL', 'Base URL');
  String get tokenBudget =>
      _t('حد التوكنز لكل محادثة', 'Token budget per chat');
  String get unlimited => _t('بدون حد', 'Unlimited');
  String get usage => _t('الاستخدام', 'Usage');
  String get totalTokens => _t('إجمالي التوكنز', 'Total tokens');
  String get resetUsage => _t('تصفير العداد', 'Reset counters');
  String get notifications => _t('الإشعارات', 'Notifications');
  String get updates => _t('التحديثات', 'Updates');
  String currentVersion(String v) =>
      _t('النسخة الحالية: $v', 'Current version: $v');
  String get checkUpdates => _t('دوّر على تحديث', 'Check for updates');
  String get upToDate => _t('إنت على آخر نسخة', 'You are up to date');
  String updateAvailable(String v) =>
      _t('في تحديث جديد ($v)', 'Update available ($v)');
  String get download => _t('نزّل وثبّت', 'Download & install');
  String get later => _t('بعدين', 'Later');
  String get downloading => _t('بينزّل...', 'Downloading...');
  String get installPrompt => _t(
    'هيفتح مثبّت أندرويد. لو طلب إذن "التثبيت من مصدر غير معروف" وافق عليه.',
    'Android\'s installer will open. If asked, allow installing from this app.',
  );
  String get signOut => _t('تسجيل الخروج', 'Sign out');
  String get signOutConfirm => _t(
    'هتتمسح كل المفاتيح من الجهاز. متأكد؟',
    'This removes all stored keys from this device. Sure?',
  );
  String get about => _t('عن التطبيق', 'About');

  // MCP
  String get mcpTitle => _t('أدوات خارجية (MCP)', 'External tools (MCP)');
  String get mcpIntro => _t(
    'وصّل سيرفرات MCP على النت (دوكيومنتيشن، بحث، GitHub...) وأدواتها تبقى متاحة للموديل. السيرفرات اللي على الإنترنت بس. أي أداة مش للقراءة بس بتسألك قبل ما تشتغل، ونتايجها بتتعامل كبيانات مش أوامر.',
    'Connect online MCP servers (docs, search, GitHub...) and the model can use their tools. Remote servers only. Tools that are not read-only ask you first, and results are treated as data, never as instructions.',
  );
  String get mcpAdd => _t('إضافة سيرفر', 'Add server');
  String get mcpPresets => _t('جاهزة', 'Presets');
  String get mcpCustom => _t('سيرفر مخصص', 'Custom server');
  String get mcpName => _t('الاسم', 'Name');
  String get mcpUrl => _t('رابط السيرفر (https)', 'Server URL (https)');
  String get mcpKeyHeader => _t('اسم الهيدر بتاع المفتاح', 'Key header name');
  String get mcpKeyOptional => _t('المفتاح (اختياري)', 'Key (optional)');
  String get mcpBadUrl =>
      _t('الرابط لازم يبدأ بـ https://', 'URL must start with https://');
  String get mcpTest => _t('اختبار واكتشاف الأدوات', 'Test & discover tools');
  String get mcpTesting => _t('بيتصل...', 'Connecting...');
  String mcpTools(int n) => _t('$n أداة', '$n tools');
  String get mcpDelete => _t('حذف', 'Delete');
  String get mcpNone => _t('مفيش سيرفرات لسه', 'No servers yet');
}

# RepoPilot 🚀

تطبيق أندرويد (Flutter) بتتكلم فيه مع موديلات ذكاء اصطناعي بتقرا وتكتب وتدير الكود في ريبوهات GitHub بتاعتك، وتفتح Pull Requests وتشغّل وتتابع GitHub Actions، كله من الموبايل. مفيش محتاج PC: التطبيق بيتبني على GitHub Actions.

## الفكرة (Worker / Supervisor)
- **Worker**: موديل سريع (الافتراضي Gemini Flash، وبيدعم xAI Grok و Mistral و OpenRouter وأي endpoint متوافق مع OpenAI). بينفّذ عن طريق function calling.
- **ممنوع** الـ Worker يكتب على الفرع الرئيسي. كل مهمة = فرع `ai/<اسم-المهمة>` + Pull Request، وإنت اللي بتدمج من التطبيق بعد المراجعة.
- **Supervisor (Claude)**: لسه مش متفعّل، متأجل لحد ما تقرر.

## التثبيت أول مرة
1. ادمج الـ Pull Request اللي فيه الكود في فرع `main`.
2. روح تبويب **Actions** في الريبو وانتظر شغل **Build APK** يخلص (حوالي 5–8 دقايق).
3. بعد ما يخلص هتلاقي **Release** جديد في الريبو (تبويب Releases) فيه ملف `repopilot.apk`. نزّله على الموبايل وثبّته (وافق على "التثبيت من مصدر غير معروف" لو طلب).
   - بديل: من صفحة شغل الـ Action نفسه نزّل الـ artifact اسمه `repopilot-apk` (ملف zip فيه الـ APK).
4. افتح التطبيق وأدخل الـ Token والمفاتيح.

## الحاجات اللي محتاج تجهزها (مرة واحدة)

### 1) GitHub Token (إجباري)
من GitHub: Settings ← Developer settings ← Personal access tokens ← **Fine-grained tokens** ← Generate new token.
- Repository access: الريبوهات اللي عايز التطبيق يشتغل عليها.
- Permissions (Read and write): **Contents**, **Pull requests**, **Actions**, **Workflows**. (و Metadata للقراءة بتتضاف لوحدها.)
- الـ Token بيتخزن مشفّر على موبايلك بس (flutter_secure_storage) ومش بيتكتب في أي لوج.

### 2) مفتاح Gemini (مجاني)
من https://aistudio.google.com/apikey اعمل API key وحطه في التطبيق. مفاتيح Grok و OpenRouter اختيارية.

## الـ Secrets في الريبو
**مفيش Secrets مطلوبة.** مفاتيح الـ AI والـ GitHub بتتحط جوه التطبيق مش في GitHub. الـ Secret الوحيد المستقبلي هو `CLAUDE_CODE_OAUTH_TOKEN` وده لما نفعّل Claude كمراجع (متأجل).

## التحديث التلقائي
كل push على `main` بيعمل Release جديد (`v1.0.<رقم>`). التطبيق بيتشيّك على آخر Release كل ما تفتحه، ولو في نسخة أحدث بيعرض لك تحديث وتنزّله وتثبّته من جوه التطبيق. (الإعدادات ← دوّر على تحديث للفحص اليدوي.)

> **التوقيع:** مفيش حاجة تعملها. الـ CI بيولّد مفتاح توقيع مرة واحدة ويحفظه في cache الخاص بـ GitHub Actions، فالتحديث من جوه التطبيق بيركّب فوق القديم. لو الـ cache اتمسح (بعد فترة طويلة من غير أي build) المفتاح بيتغير وتحتاج تمسح التطبيق وتثبّته تاني مرة واحدة. اختياري: لو عايز مفتاح ثابت للأبد حط Secretين `REPOPILOT_KEYSTORE_BASE64` و `REPOPILOT_KEYSTORE_PASSWORD`.

## المميزات
- شات مع Streaming، كروت أدوات قابلة للطي، و diff ملوّن مع syntax highlighting، و **Approve & commit** قبل أي كتابة.
- تبويب PRs و Actions: badges للحالة، عارض لوج الخطوة الفاشلة، إعادة تشغيل، دمج (Squash)، و **تراجع (Undo)**.
- زر **اصلحه بالـ AI** على أي run فاشل.
- فحص الأسرار قبل أي commit، ونظام موافقة إضافية للتعديلات الحساسة (حذف ملفات، تعديل كبير، ملفات CI).
- ذاكرة لكل ريبو (ملاحظات بتتبعت للموديل).
- موديل بديل تلقائي عند خلوص الحصة (429)، وعداد توكنز وحد أقصى لكل محادثة.
- إدخال صوتي بالعربي، وإشعارات لما شغل Actions أو فحوصات PR تخلص.
- عربي (RTL) افتراضي + إنجليزي، ووضع داكن.

## بنية الكود
```
lib/
  app/           theme, settings, providers, l10n
  core/          errors, redaction, secret scanner, line diff
  domain/        entities, LlmProvider, tool defs + executor, AgentLoop
  data/          github (dio), llm providers, storage, updater, notifications
  presentation/  onboarding, repos, chat, files, prs, settings
test/            اختبارات: tool parsing, agent loop, GitHubService (mocked)
```
إضافة موديل جديد = كلاس واحد بيطبّق `LlmProvider`.

## تطوير
```
flutter pub get
flutter analyze
flutter test
```

## ملاحظات الاستهلاك والاتصال
- عداد التوكنز بيجمع **كل طلبات** المحادثة: كل خطوة للموديل بتبعت التاريخ كله تاني. علشان كده الرقم بيزيد بسرعة. التطبيق بيقلّله بـ: عدم إعادة قراءة نفس الملف في نفس الرسالة، اختصار نتايج الأدوات القديمة قبل إرسالها، وقراءة جزء من الملف بالأسطر (`start_line`/`end_line`).
- لما الموديل يشتغل، التطبيق بيشغّل إشعار "خدمة أمامية" عشان الاتصال ميتقطعش لو خرجت من التطبيق. وفي إعادة محاولة تلقائية (مرتين) لو النت اتقطع.
- في الإعدادات ← الموديلات: زر "هات الموديلات المتاحة للمفتاح" بيعرض الموديلات وحدود السياق. حصة الاستهلاك الفعلية بتظهر لو المزود بيبعتها (OpenRouter بيدي الرصيد، وبعض المزودين بيبعتوا الباقي في الـ headers).

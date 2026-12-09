# اتواصل معانا — المرحلة 1

## الإعداد (مرة واحدة)
1. أنشئ مشروعًا في Supabase.
2. SQL Editor: الصق `supabase/schema.sql` وشغّله. (لا تشغّل ملفات `supabase/test`.)
3. Authentication > Sign In / Providers > Email: مفعّل، و"Confirm email" و"Secure email change" مفعّلان.
4. Authentication > Emails > SMTP Settings: فعّل Custom SMTP. (إجباري: بدونه لا يمكن تعديل القوالب في المشاريع المجانية الجديدة.) مثال Gmail:
   - فعّل التحقق بخطوتين في حساب Google، ثم أنشئ App password.
   - Host `smtp.gmail.com`، Port `465`، Username وSender email هو بريدك، Password هو App password، Sender name `اتواصل معانا`.
5. Authentication > Emails > Templates: في **Confirm signup** و **Magic Link** و **Change Email Address** ضع هذا المحتوى:
   `<h2>اتواصل معانا</h2><p>رمز التحقق: <b>{{ .Token }}</b></p>`
6. GitHub > Settings > Secrets and variables > Actions: أضف `SUPABASE_URL` و `SUPABASE_ANON_KEY`.
   - مفتاح anon/publishable فقط. لا تضع service_role أبدًا.

Gmail مناسب للتجربة (حدود يومية). للنشر استخدم خدمة بريد بنطاقك.

## المرحلة 2: الوسائط
SQL Editor: شغّل `supabase/phase2.sql` مرة واحدة (بعد `schema.sql`).

## المرحلة 2: الإشعارات
1. console.firebase.google.com: أنشئ مشروعًا، وأضف تطبيق Android باسم الحزمة `com.mazen.mazen_chat`.
2. نزّل `google-services.json` وارفعه إلى جذر المستودع.
3. Firebase > Project settings > Service accounts > Generate new private key.
4. Supabase > Edge Functions > Secrets: أضف `FIREBASE_SERVICE_ACCOUNT` وقيمته محتوى ملف المفتاح كاملًا. هذا الملف سري: لا ترفعه إلى GitHub.
5. Supabase > Edge Functions > Deploy a new function > Via editor: الاسم `notify`، الصق `supabase/functions/notify/index.ts`، وأوقف "Verify JWT" (الدالة تتحقق من المستخدم بنفسها).
6. أعد البناء من Actions > Build APK > Run workflow.

## الإصدار 1.3.0: سجل الإشعارات
- SQL Editor: شغّل `supabase/notifications.sql` مرة واحدة (بعد `phase2.sql`).
- أعد نشر الدالة `notify` بالكود الجديد (Edge Functions > notify > Edit > الصق > Deploy).
- الإعدادات > سجل الإشعارات: يعرض آخر 200 إشعار، والضغط على إشعار يفتح محادثته.

## البناء
ارفع محتوى الملف المضغوط إلى جذر المستودع (مع مجلد `.github`). حمّل APK من Actions > Artifacts.
كل بناء يوقّع بمفتاح مؤقت مختلف، فاحذف النسخة القديمة قبل تثبيت الجديدة.

## اختبار يدوي (بجهازين أو بريدين)
تسجيل ← إنشاء ملف ← بحث عن الآخر ← إرسال ← علامات ✓/✓✓/أزرق ← "يكتب الآن" ← رد/تعديل/حذف/توجيه ← تثبيت ← بحث ← حظر ← إبلاغ.

## النشر (لاحقًا)
قبل النشر في المتجر: مفتاح توقيع ثابت، بناء AAB، سياسة خصوصية، وحذف الحساب.

## تحديث الهوية — الإصدار 1.2.0
- تمت إضافة خيار **عن التطبيق والمطور** داخل الإعدادات.
- تعرض الصفحة صورة المطور مازن محمد، وتعريفاً مختصراً بهوية MAZEN TECH وحقوق التطوير.
- تمت إضافة أيقونة تطبيق مخصصة بألوان وهوية تواصل معانا، وتُنسخ تلقائياً إلى موارد Android أثناء بناء APK.
- لم تتم إضافة لوحة تحكم إدارية أو جمع معلومات أنواع الهواتف والأجهزة في هذا التحديث.
- صورة المطور مأخوذة من صورة الملف الشخصي التي أرسلها المستخدم ضمن لقطة شاشة الإعدادات.

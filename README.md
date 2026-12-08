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

## البناء
ارفع محتوى الملف المضغوط إلى جذر المستودع (مع مجلد `.github`). حمّل APK من Actions > Artifacts.
كل بناء يوقّع بمفتاح مؤقت مختلف، فاحذف النسخة القديمة قبل تثبيت الجديدة.

## اختبار يدوي (بجهازين أو بريدين)
تسجيل ← إنشاء ملف ← بحث عن الآخر ← إرسال ← علامات ✓/✓✓/أزرق ← "يكتب الآن" ← رد/تعديل/حذف/توجيه ← تثبيت ← بحث ← حظر ← إبلاغ.

## النشر (لاحقًا)
قبل النشر في المتجر: مفتاح توقيع ثابت، بناء AAB، سياسة خصوصية، وحذف الحساب.

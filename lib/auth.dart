import 'dart:async';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'common.dart';

String _latinDigits(String s) => s.replaceAllMapped(
    RegExp('[٠-٩]'), (m) => (m[0]!.codeUnitAt(0) - 0x0660).toString());

/// Email + OTP. With [changeEmail] it changes the email of the signed-in user.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key, this.changeEmail = false});
  final bool changeEmail;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _oldCode = TextEditingController();
  final String _oldEmail = db.auth.currentUser?.email ?? '';
  String? _sentTo;
  bool _busy = false, _oldDone = false;
  int _wait = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    _code.dispose();
    _oldCode.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    await guard(context, action);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _send() async {
    final email = _email.text.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      toast(context, context.t('البريد الإلكتروني غير صحيح', 'Invalid email'));
      return;
    }
    await _run(() async {
      if (widget.changeEmail) {
        await db.auth.updateUser(UserAttributes(email: email));
      } else {
        await db.auth.signInWithOtp(email: email);
      }
      if (!mounted) return;
      setState(() {
        _sentTo = email;
        _oldDone = false;
        _wait = 60;
      });
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted || _wait <= 1) t.cancel();
        if (mounted) setState(() => _wait--);
      });
    });
  }

  Future<void> _check(String email, TextEditingController code, OtpType type) => db.auth.verifyOTP(
      email: email, token: _latinDigits(code.text).trim(), type: type);

  Future<void> _verify() => _run(() async {
        if (!widget.changeEmail) {
          await _check(_sentTo!, _code, OtpType.email);
          return;
        }
        // Secure email change: one code from the old email, one from the new.
        if (!_oldDone) {
          try {
            await _check(_oldEmail, _oldCode, OtpType.emailChange);
          } on AuthException catch (e) {
            // The server accepts the first code without returning a session yet.
            if (!e.message.contains('on token verification')) rethrow;
          }
          _oldDone = true;
        }
        await _check(_sentTo!, _code, OtpType.emailChange);
        if (mounted) {
          toast(context, context.t('تم تغيير البريد', 'Email changed'));
          Navigator.pop(context);
        }
      });

  Widget _codeField(TextEditingController c, String label) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: TextField(
          controller: c,
          maxLength: 10,
          keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: label),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: widget.changeEmail ? AppBar(title: Text(context.t('تغيير البريد', 'Change email'))) : null,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Icon(Icons.forum_rounded, size: 72, color: Theme.of(context).colorScheme.primary),
                  const Text('اتواصل معانا',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 32),
                  if (_sentTo == null)
                    TextField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                          labelText: widget.changeEmail
                              ? context.t('البريد الجديد', 'New email')
                              : context.t('البريد الإلكتروني', 'Email')),
                    )
                  else ...[
                    Text(context.t('أدخل الرمز المرسل إلى بريدك (راجع الرسائل المزعجة أيضًا)',
                        'Enter the code sent to your email (check spam too)')),
                    if (widget.changeEmail) _codeField(_oldCode, context.t('رمز $_oldEmail', 'Code from $_oldEmail')),
                    _codeField(_code, context.t('رمز $_sentTo', 'Code from $_sentTo')),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy ? null : (_sentTo == null ? _send : _verify),
                    child: _busy
                        ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(_sentTo == null ? context.t('إرسال الرمز', 'Send code') : context.t('تحقق', 'Verify')),
                  ),
                  if (_sentTo != null) ...[
                    TextButton(
                      onPressed: _busy || _wait > 0 ? null : _send,
                      child: Text(context.t('إعادة الإرسال', 'Resend') + (_wait > 0 ? ' ($_wait)' : '')),
                    ),
                    TextButton(
                      onPressed: _busy ? null : () => setState(() => _sentTo = null),
                      child: Text(context.t('تعديل البريد', 'Edit email')),
                    ),
                  ] else if (!widget.changeEmail)
                    TextButton(
                      onPressed: () {
                        language.value = language.value == 'ar' ? 'en' : 'ar';
                        prefs.setString('lang', language.value);
                      },
                      child: Text(context.t('English', 'العربية')),
                    ),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// Create (current == null) or edit the profile.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.current, required this.onSaved});
  final Map<String, dynamic>? current;
  final VoidCallback onSaved;
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  late final _name = TextEditingController(text: widget.current?['display_name'] as String?);
  late final _user = TextEditingController(text: widget.current?['username'] as String?);
  late String? _avatar = widget.current?['avatar_url'] as String?;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _user.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    setState(() => _busy = true);
    await guard(context, () async {
      final file = await ImagePicker()
          .pickImage(source: ImageSource.gallery, maxWidth: 512, maxHeight: 512, imageQuality: 80);
      if (file == null) return;
      final png = file.name.toLowerCase().endsWith('.png');
      final path = '$myId/avatar';
      final storage = db.storage.from('avatars');
      await storage.uploadBinary(path, await file.readAsBytes(),
          fileOptions: FileOptions(upsert: true, contentType: png ? 'image/png' : 'image/jpeg'));
      // Query string forces the new image past the cache.
      _avatar = '${storage.getPublicUrl(path)}?v=${DateTime.now().millisecondsSinceEpoch}';
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final user = _user.text.trim().toLowerCase();
    if (name.isEmpty || !RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(user)) {
      toast(context,
          context.t('اكتب اسمك، واسم مستخدم 3-24 (أحرف إنجليزية وأرقام و _)', 'Enter a name and a 3-24 username (a-z, 0-9, _)'));
      return;
    }
    setState(() => _busy = true);
    final ok = await guard(context, () async {
      final data = {'display_name': name, 'username': user, 'avatar_url': _avatar};
      if (widget.current == null) {
        await db.from('profiles').insert({'id': myId, ...data});
      } else {
        await db.from('profiles').update(data).eq('id', myId);
      }
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) widget.onSaved();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.t('الملف الشخصي', 'Profile'))),
        body: Centered(
          width: 420,
          child: ListView(padding: const EdgeInsets.all(24), children: [
            Center(
              child: InkWell(
                onTap: _busy ? null : _pickPhoto,
                child: Avatar(_name.text, _avatar, radius: 52),
              ),
            ),
            TextButton(onPressed: _busy ? null : _pickPhoto, child: Text(context.t('اختيار صورة', 'Choose photo'))),
            const SizedBox(height: 12),
            TextField(controller: _name, maxLength: 50, decoration: InputDecoration(labelText: context.t('الاسم', 'Name'))),
            TextField(
              controller: _user,
              maxLength: 24,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: context.t('اسم المستخدم', 'Username'), prefixText: '@'),
            ),
            const SizedBox(height: 12),
            FilledButton(onPressed: _busy ? null : _save, child: Text(context.t('حفظ', 'Save'))),
            if (widget.current == null)
              TextButton(onPressed: () => db.auth.signOut(), child: Text(context.t('تسجيل الخروج', 'Sign out'))),
          ]),
        ),
      );
}

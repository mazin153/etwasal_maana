import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

late SharedPreferences prefs;
final language = ValueNotifier<String>('ar');
final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);
final navigatorKey = GlobalKey<NavigatorState>();

SupabaseClient get db => Supabase.instance.client;
String get myId => db.auth.currentUser?.id ?? '';

extension Tr on BuildContext {
  String t(String ar, String en) => Localizations.localeOf(this).languageCode == 'ar' ? ar : en;
}

String errorText(BuildContext c, Object e) {
  final s = e.toString();
  // A reply from the server is not a connection problem.
  if (e is AuthException && e.statusCode == '500') {
    return c.t('خطأ في الخادم. إذا كان أثناء إرسال الرمز فراجع إعدادات SMTP.', 'Server error. If sending a code, check SMTP settings.');
  }
  if (s.contains('Maximum size') || s.contains('25 ميجابايت') || s.contains('Payload too large')) {
    return c.t('الحد الأقصى 25 ميجابايت', 'Maximum size is 25 MB');
  }
  if (s.contains('SocketException') || s.contains('ClientException') || s.contains('AuthRetryableFetchException')) {
    return c.t('تعذر الاتصال. تحقق من الإنترنت.', 'Connection failed. Check your internet.');
  }
  if (s.contains('blocked') || s.contains('row-level security')) {
    return c.t('غير مسموح بهذه العملية.', 'This action is not allowed.');
  }
  if (e is PostgrestException && e.code == '23505') return c.t('هذا الاسم مستخدم مسبقًا.', 'Already taken.');
  if (s.contains('expired or is invalid')) return c.t('الرمز خطأ أو انتهت صلاحيته.', 'Wrong or expired code.');
  if (s.contains('rate limit') || s.contains('security purposes')) {
    return c.t('محاولات كثيرة. انتظر قليلًا.', 'Too many attempts. Please wait.');
  }
  if (s.contains('Error sending') || s.contains('not authorized')) {
    return c.t('تعذر إرسال البريد. راجع إعدادات SMTP في Supabase.', 'Could not send email. Check SMTP in Supabase.');
  }
  if (e is AuthException) return e.message;
  return c.t('حدث خطأ. حاول مرة أخرى.', 'Something went wrong. Try again.');
}

void toast(BuildContext c, String text) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(text)));

/// Runs an action and shows its error, returns true on success.
Future<bool> guard(BuildContext c, Future<void> Function() action) async {
  try {
    await action();
    return true;
  } catch (e) {
    if (c.mounted) toast(c, errorText(c, e));
    return false;
  }
}

class ErrorRetry extends StatelessWidget {
  const ErrorRetry(this.error, this.onRetry, {super.key});
  final Object error;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.cloud_off, size: 48),
          const SizedBox(height: 12),
          Text(errorText(context, error), textAlign: TextAlign.center),
          TextButton(onPressed: onRetry, child: Text(context.t('إعادة المحاولة', 'Retry'))),
        ]),
      );
}

class Avatar extends StatelessWidget {
  const Avatar(this.name, this.url, {super.key, this.radius = 22});
  final String name;
  final String? url;
  final double radius;
  @override
  Widget build(BuildContext context) => CircleAvatar(
        radius: radius,
        foregroundImage: url == null ? null : NetworkImage(url!),
        child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase()),
      );
}

/// Keeps content readable on wide screens.
class Centered extends StatelessWidget {
  const Centered({super.key, required this.child, this.width = 720});
  final Widget child;
  final double width;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: child),
      );
}

String shortTime(BuildContext c, String iso) {
  final d = DateTime.parse(iso).toLocal();
  final now = DateTime.now();
  final l = MaterialLocalizations.of(c);
  return d.year == now.year && d.month == now.month && d.day == now.day
      ? l.formatTimeOfDay(TimeOfDay.fromDateTime(d))
      : l.formatShortDate(d);
}

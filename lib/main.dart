import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth.dart';
import 'common.dart';
import 'home.dart';
import 'push.dart';

const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseKey = String.fromEnvironment('SUPABASE_ANON_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  prefs = await SharedPreferences.getInstance();
  language.value = prefs.getString('lang') ?? 'ar';
  themeMode.value = ThemeMode.values[prefs.getInt('theme') ?? 0];
  final configured = supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty;
  if (configured) await Supabase.initialize(url: supabaseUrl, anonKey: supabaseKey);
  if (configured) await initPush();
  runApp(MazenApp(configured: configured));
}

class MazenApp extends StatelessWidget {
  const MazenApp({super.key, required this.configured});
  final bool configured;

  ThemeData _theme(Brightness b) => ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0F766E), brightness: b),
        inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([language, themeMode]),
        builder: (_, _) => MaterialApp(
          title: 'اتواصل معانا',
          debugShowCheckedModeBanner: false,
          navigatorKey: navigatorKey,
          locale: Locale(language.value),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: _theme(Brightness.light),
          darkTheme: _theme(Brightness.dark),
          themeMode: themeMode.value,
          home: configured ? const AuthGate() : const SetupMissing(),
        ),
      );
}

class SetupMissing extends StatelessWidget {
  const SetupMissing({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              context.t('لم يتم ضبط الخادم.\nأضف SUPABASE_URL و SUPABASE_ANON_KEY في GitHub Secrets ثم أعد البناء.',
                  'Server not configured.\nAdd SUPABASE_URL and SUPABASE_ANON_KEY to GitHub Secrets and rebuild.'),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
}

/// Login -> profile -> home. No access without a verified session.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final StreamSubscription<AuthState> _sub;
  String? _userId = db.auth.currentUser?.id;
  Future<Map<String, dynamic>?>? _profile;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = db.auth.onAuthStateChange.listen((s) {
      final id = s.session?.user.id;
      if (id == _userId || !mounted) return;
      navigatorKey.currentState?.popUntil((r) => r.isFirst);
      setState(() {
        _userId = id;
        _load();
      });
    }, onError: (_) {});
  }

  void _load() {
    final id = _userId;
    _profile = id == null ? null : db.from('profiles').select().eq('id', id).maybeSingle();
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_userId == null) return const LoginPage();
    return FutureBuilder(
      key: ValueKey(_userId),
      future: _profile,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (snap.hasError) {
          return Scaffold(body: ErrorRetry(snap.error!, () => setState(_load)));
        }
        if (snap.data == null) return ProfilePage(onSaved: () => setState(_load));
        return const HomePage();
      },
    );
  }
}

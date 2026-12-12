import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

import 'chat.dart';
import 'common.dart';
import 'home.dart';
import 'update.dart';

/// Push notifications. Everything is a no-op when the APK was built without google-services.json.
bool _ready = false;
String? _token;
final _subs = <StreamSubscription<dynamic>>[];

Future<void> initPush() async {
  try {
    await Firebase.initializeApp();
    _ready = true;
  } catch (_) {
    _ready = false;
  }
}

Future<void> _save(String token) async {
  _token = token;
  await db.rpc('register_device', params: {'t': token});
}

Future<void> _open(RemoteMessage m) async {
  try {
    if (m.data['type'] == 'update') {
      final c = navigatorKey.currentContext;
      if (c != null && c.mounted) await checkUpdate(c, force: true);
      return;
    }
    final id = m.data['conversation_id'];
    final chat = (await fetchChats()).where((c) => c['id'] == id).firstOrNull;
    final context = navigatorKey.currentContext;
    if (chat != null && id != openChatId && context != null && context.mounted) await openChat(context, chat);
  } catch (_) {
    // The home screen is already showing.
  }
}

Future<void> startPush() async {
  if (!_ready) return;
  try {
    final fm = FirebaseMessaging.instance;
    await fm.requestPermission();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs
      ..clear()
      ..add(fm.onTokenRefresh.listen((t) => _save(t).catchError((_) {})))
      ..add(FirebaseMessaging.onMessageOpenedApp.listen(_open))
      ..add(FirebaseMessaging.onMessage.listen((m) {
        final context = navigatorKey.currentContext;
        if (context == null || m.data['conversation_id'] == openChatId) return;
        final n = m.notification;
        if (n != null) toast(context, '${n.title}: ${n.body}');
      }));
    final token = await fm.getToken();
    if (token != null) await _save(token);
    final initial = await fm.getInitialMessage();
    if (initial != null) await _open(initial);
  } catch (_) {
    // No network or no Google services: retried on next start.
  }
}

Future<void> stopPush() async {
  try {
    if (_token != null) await db.rpc('unregister_device', params: {'t': _token});
  } catch (_) {}
}

Future<void> dropOtherDevices() async => db.rpc('drop_other_devices', params: {'t': _token});

/// Asks the server to notify the other side. Failure never blocks sending.
void notifyMessage(String messageId) =>
    unawaited(db.functions.invoke('notify', body: {'message_id': messageId}).then((_) {}, onError: (_) {}));

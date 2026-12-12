import 'package:supabase_flutter/supabase_flutter.dart';

import 'common.dart';

RealtimeChannel? _ch;

/// يبث أن هذا المستخدم متصل الآن (قناة مشتركة؛ لا أحد غير المطوّر يقدر يقرأها).
void startPresence() {
  stopPresence();
  final ch = db.channel('presence:online');
  ch.onPresenceSync((_) {}).subscribe((status, _) async {
    if (status != RealtimeSubscribeStatus.subscribed) return;
    var name = myId;
    try {
      final p = await db.from('profiles').select('display_name, username').eq('id', myId).single();
      name = '${p['display_name']} @${p['username']}';
    } catch (_) {}
    ch.track({'user_id': myId, 'name': name});
  });
  _ch = ch;
}

Future<void> stopPresence() async {
  final c = _ch;
  _ch = null;
  if (c != null) await db.removeChannel(c);
}

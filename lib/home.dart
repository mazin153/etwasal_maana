import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth.dart';
import 'about.dart';
import 'notifications.dart';
import 'chat.dart';
import 'common.dart';
import 'groups.dart';
import 'push.dart';
import 'presence.dart';
import 'telemetry.dart';
import 'update.dart';

Future<List<Map<String, dynamic>>> fetchChats() async =>
    List<Map<String, dynamic>>.from(await db.rpc('my_chats') as List);

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    startPush();
    startPresence();
    reportDevice();
    refreshLocationIfEnabled();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) checkUpdate(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = [
      (Icons.chat_bubble_outline, context.t('المحادثات', 'Chats')),
      (Icons.person_search_outlined, context.t('الأشخاص', 'People')),
      (Icons.settings_outlined, context.t('الإعدادات', 'Settings')),
    ];
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final body = Centered(
      child: IndexedStack(index: _tab, children: const [ChatsTab(), PeopleTab(), SettingsTab()]),
    );
    return Scaffold(
      appBar: AppBar(title: Text(_tab == 0 ? 'اتواصل معانا' : items[_tab].$2)),
      floatingActionButton: _tab == 0
          ? FloatingActionButton(
              tooltip: context.t('مجموعة جديدة', 'New group'),
              onPressed: () async {
                final chat = await Navigator.push<Map<String, dynamic>>(
                    context, MaterialPageRoute(builder: (_) => const NewGroupPage()));
                if (chat != null && context.mounted) await openChat(context, chat);
              },
              child: const Icon(Icons.group_add),
            )
          : null,
      body: wide
          ? Row(children: [
              NavigationRail(
                selectedIndex: _tab,
                labelType: NavigationRailLabelType.all,
                onDestinationSelected: (i) => setState(() => _tab = i),
                destinations: [for (final i in items) NavigationRailDestination(icon: Icon(i.$1), label: Text(i.$2))],
              ),
              Expanded(child: body),
            ])
          : body,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              destinations: [for (final i in items) NavigationDestination(icon: Icon(i.$1), label: i.$2)],
            ),
    );
  }
}

class ChatsTab extends StatefulWidget {
  const ChatsTab({super.key});
  @override
  State<ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends State<ChatsTab> with WidgetsBindingObserver {
  List<Map<String, dynamic>>? _chats;
  List<Map<String, dynamic>> _found = [];
  Object? _error;
  String _query = '';
  Timer? _debounce, _searchDebounce;
  late final RealtimeChannel _channel;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _channel = db.channel('home:$myId');
    for (final table in ['messages', 'conversation_members']) {
      _channel.onPostgresChanges(
          event: PostgresChangeEvent.all, schema: 'public', table: table, callback: (_) => _later());
    }
    _channel.subscribe((status, _) {
      if (status == RealtimeSubscribeStatus.subscribed) _later();
    });
    _load();
  }

  void _later() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _load);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    try {
      await db.rpc('mark_delivered');
      final chats = await fetchChats();
      if (mounted) {
        setState(() {
          _chats = chats;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Searches message text; RLS limits results to my chats.
  void _search(String q) {
    setState(() {
      _query = q.trim().toLowerCase();
      _found = [];
    });
    _searchDebounce?.cancel();
    if (_query.length < 2) return;
    _searchDebounce = Timer(const Duration(milliseconds: 500), () async {
      final asked = _query;
      await guard(context, () async {
        final pattern = '%${asked.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%';
        final rows = await db
            .from('messages')
            .select('conversation_id, body, created_at')
            .ilike('body', pattern)
            .order('created_at', ascending: false)
            .limit(30);
        if (mounted && asked == _query) setState(() => _found = rows);
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _searchDebounce?.cancel();
    db.removeChannel(_channel);
    super.dispose();
  }

  Future<void> _open(Map<String, dynamic> chat) async {
    await openChat(context, chat);
    _load();
  }

  Future<void> _togglePin(Map<String, dynamic> c) async {
    await guard(context, () async {
      await db
          .from('conversation_members')
          .update({'pinned': !(c['pinned'] as bool)})
          .eq('conversation_id', c['id'] as String)
          .eq('user_id', myId);
      await _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final chats = _chats;
    if (chats == null) {
      return _error == null ? const Center(child: CircularProgressIndicator()) : ErrorRetry(_error!, _load);
    }
    final shown = chats
        .where((c) => '${c['display_name']} ${c['username'] ?? ''}'.toLowerCase().contains(_query))
        .toList();
    final byId = {for (final c in chats) c['id']: c};
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        if (_error != null)
          ListTile(
            leading: const Icon(Icons.cloud_off),
            title: Text(errorText(context, _error!)),
            onTap: _load,
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            onChanged: _search,
            decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search), hintText: context.t('بحث في المحادثات', 'Search chats')),
          ),
        ),
        if (chats.isEmpty)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(context.t('لا توجد محادثات. ابدأ من تبويب الأشخاص.', 'No chats yet. Start from People.'),
                textAlign: TextAlign.center),
          ),
        for (final c in shown)
          ListTile(
            leading: c['type'] == 'group'
                ? const CircleAvatar(radius: 22, child: Icon(Icons.group))
                : Avatar(c['display_name'] as String, c['avatar_url'] as String?),
            title: Text(c['display_name'] as String, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              c['last_deleted'] == true
                  ? context.t('رسالة محذوفة', 'Deleted message')
                  : (c['last_body'] as String? ?? ''),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(shortTime(context, c['last_message_at'] as String), style: Theme.of(context).textTheme.bodySmall),
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (c['pinned'] == true) const Icon(Icons.push_pin, size: 16),
                if ((c['unread'] as int) > 0) Badge(label: Text('${c['unread']}')),
              ]),
            ]),
            onTap: () => _open(c),
            onLongPress: () => _togglePin(c),
          ),
        if (chats.isNotEmpty && _query.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(context.t('اضغط مطولًا على محادثة لتثبيتها', 'Long press a chat to pin it'),
                textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          ),
        if (_found.isNotEmpty) ListTile(title: Text(context.t('الرسائل', 'Messages'))),
        for (final m in _found)
          if (byId[m['conversation_id']] case final c?)
            ListTile(
              leading: const Icon(Icons.search),
              title: Text(c['display_name'] as String),
              subtitle: Text(m['body'] as String, maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: () => _open(c),
            ),
      ]),
    );
  }
}

class PeopleTab extends StatefulWidget {
  const PeopleTab({super.key});
  @override
  State<PeopleTab> createState() => _PeopleTabState();
}

class _PeopleTabState extends State<PeopleTab> {
  final _q = TextEditingController();
  List<Map<String, dynamic>>? _results;
  bool _busy = false;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_q.text.trim().length < 3) {
      toast(context, context.t('اكتب 3 أحرف على الأقل', 'Type at least 3 characters'));
      return;
    }
    setState(() => _busy = true);
    await guard(context, () async {
      final rows = await db.rpc('find_users', params: {'q': _q.text.trim()}) as List;
      _results = List<Map<String, dynamic>>.from(rows);
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _start(Map<String, dynamic> p) => guard(context, () async {
        final id = await db.rpc('start_direct', params: {'other': p['id']}) as String;
        if (!mounted) return;
        await openChat(context, {...p, 'id': id, 'peer_id': p['id']});
      });

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(12), children: [
        TextField(
          controller: _q,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            hintText: context.t('اسم المستخدم أو البريد كاملًا', 'Username or full email'),
            suffixIcon: IconButton(onPressed: _busy ? null : _search, icon: const Icon(Icons.search)),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_results != null && _results!.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(context.t('لا توجد نتائج', 'No results'), textAlign: TextAlign.center),
          ),
        for (final p in _results ?? const <Map<String, dynamic>>[])
          ListTile(
            leading: Avatar(p['display_name'] as String, p['avatar_url'] as String?),
            title: Text(p['display_name'] as String),
            subtitle: Text('@${p['username']}', textDirection: TextDirection.ltr),
            onTap: () => _start(p),
          ),
      ]);
}

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});
  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  Map<String, dynamic>? _me;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final me = await db.from('profiles').select().eq('id', myId).single();
      if (mounted) setState(() => _me = me);
    } catch (_) {
      // The header stays as a retry tile.
    }
  }

  Future<void> _editProfile() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (c) => ProfilePage(current: _me, onSaved: () => Navigator.pop(c)),
      ),
    );
    _load();
  }

  Future<void> _blocked() async {
    await guard(context, () async {
      final rows = await db
          .from('blocks')
          .select('blocked_id, profiles!blocks_blocked_id_fkey(display_name, username)')
          .eq('blocker_id', myId);
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        builder: (c) => ListView(shrinkWrap: true, children: [
          if (rows.isEmpty) ListTile(title: Text(c.t('لا يوجد محظورون', 'No blocked users'))),
          for (final r in rows)
            ListTile(
              title: Text((r['profiles'] as Map?)?['display_name'] as String? ?? '—'),
              trailing: TextButton(
                child: Text(c.t('إلغاء الحظر', 'Unblock')),
                onPressed: () async {
                  final ok = await guard(
                      c,
                      () => db
                          .from('blocks')
                          .delete()
                          .eq('blocker_id', myId)
                          .eq('blocked_id', r['blocked_id'] as String));
                  if (ok && c.mounted) Navigator.pop(c);
                },
              ),
            ),
        ]),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final me = _me;
    final email = db.auth.currentUser?.email ?? '';
    return ListView(children: [
      ListTile(
        leading: Avatar(me?['display_name'] as String? ?? '', me?['avatar_url'] as String?, radius: 28),
        title: Text(me?['display_name'] as String? ?? context.t('تحديث', 'Refresh')),
        subtitle: me == null ? null : Text('@${me['username']}\n$email', textDirection: TextDirection.ltr),
        trailing: const Icon(Icons.edit),
        onTap: me == null ? _load : _editProfile,
      ),
      const Divider(),
      const LocationTile(),
      ListTile(
        leading: const Icon(Icons.system_update_outlined),
        title: Text(context.t('التحقق من التحديثات', 'Check for updates')),
        onTap: () => checkUpdate(context, force: true, report: true),
      ),
      const Divider(),
      Padding(
        padding: const EdgeInsets.all(12),
        child: SegmentedButton<ThemeMode>(
          segments: [
            ButtonSegment(value: ThemeMode.system, label: Text(context.t('تلقائي', 'Auto'))),
            ButtonSegment(value: ThemeMode.light, label: Text(context.t('نهاري', 'Light'))),
            ButtonSegment(value: ThemeMode.dark, label: Text(context.t('ليلي', 'Dark'))),
          ],
          selected: {themeMode.value},
          onSelectionChanged: (s) {
            setState(() => themeMode.value = s.first);
            prefs.setInt('theme', s.first.index);
          },
        ),
      ),
      ListTile(
        leading: const Icon(Icons.language),
        title: Text(context.t('English', 'العربية')),
        onTap: () {
          language.value = language.value == 'ar' ? 'en' : 'ar';
          prefs.setString('lang', language.value);
        },
      ),
      ListTile(
        leading: const Icon(Icons.alternate_email),
        title: Text(context.t('تغيير البريد الإلكتروني', 'Change email')),
        onTap: () async {
          await Navigator.push(
              context, MaterialPageRoute<void>(builder: (_) => const LoginPage(changeEmail: true)));
          if (mounted) setState(() {});
        },
      ),
      ListTile(
        leading: const Icon(Icons.block),
        title: Text(context.t('المحظورون', 'Blocked users')),
        onTap: _blocked,
      ),
      ListTile(
        leading: const Icon(Icons.devices),
        title: Text(context.t('تسجيل الخروج من الأجهزة الأخرى', 'Sign out other devices')),
        onTap: () async {
          final ok = await guard(context, () async {
            await db.auth.signOut(scope: SignOutScope.others);
            await dropOtherDevices();
          });
          if (ok && context.mounted) toast(context, context.t('تم', 'Done'));
        },
      ),
      ListTile(
        leading: const Icon(Icons.notifications_none),
        title: Text(context.t('سجل الإشعارات', 'Notification history')),
        onTap: () => Navigator.push(
            context, MaterialPageRoute<void>(builder: (_) => const NotificationsPage())),
      ),
      ListTile(
        leading: const Icon(Icons.info_outline),
        title: Text(context.t('عن التطبيق والمطور', 'About the app & developer')),
        subtitle: const Text('MAZEN TECH'),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const AboutAppPage()),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.logout),
        title: Text(context.t('تسجيل الخروج', 'Sign out')),
        onTap: () => guard(context, () async {
          await stopPush();
          await stopPresence();
          await db.auth.signOut();
        }),
      ),
    ]);
  }
}

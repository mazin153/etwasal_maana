import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'common.dart';
import 'groups.dart';
import 'home.dart';
import 'media.dart';
import 'push.dart';

/// The chat on screen, so its notifications are not repeated inside the app.
String? openChatId;

Future<void> openChat(BuildContext context, Map<String, dynamic> chat) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ChatPage(chat)));

class ChatPage extends StatefulWidget {
  const ChatPage(this.chat, {super.key});

  /// Needs: id, peer_id, display_name, avatar_url
  final Map<String, dynamic> chat;
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  late final String _id = widget.chat['id'] as String;
  late final String? _peer = widget.chat['peer_id'] as String?;
  bool get _group => widget.chat['type'] == 'group';
  Map<String, Map<String, dynamic>> _people = {}, _polls = {};
  final _input = TextEditingController();
  List<Map<String, dynamic>>? _messages; // newest first
  Map<String, dynamic>? _peerState, _replyTo, _editing;
  Object? _error;
  int _limit = 50;
  bool _sending = false, _typing = false;
  Timer? _debounce, _typingTimer;
  DateTime _typingSent = DateTime(0);
  late final RealtimeChannel _changes, _typingChannel;

  @override
  void initState() {
    super.initState();
    openChatId = _id;
    WidgetsBinding.instance.addObserver(this);
    final filter = PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'conversation_id', value: _id);
    _changes = db.channel('chat:$_id');
    for (final table in ['messages', 'conversation_members']) {
      _changes.onPostgresChanges(
          event: PostgresChangeEvent.all, schema: 'public', table: table, filter: filter, callback: (_) => _later());
    }
    if (_group) {
      // Row security limits these events to polls I can see.
      _changes.onPostgresChanges(
          event: PostgresChangeEvent.all, schema: 'public', table: 'poll_votes', callback: (_) => _later());
    }
    _changes.subscribe((status, _) {
      if (status == RealtimeSubscribeStatus.subscribed) _later();
    });
    _typingChannel = db.channel('typing:$_id', opts: const RealtimeChannelConfig(private: true));
    _typingChannel
        .onBroadcast(
            event: 'typing',
            callback: (_) {
              if (!mounted) return;
              setState(() => _typing = true);
              _typingTimer?.cancel();
              _typingTimer = Timer(const Duration(seconds: 3), () {
                if (mounted) setState(() => _typing = false);
              });
            })
        .subscribe();
    _load();
  }

  @override
  void dispose() {
    if (openChatId == _id) openChatId = null;
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _typingTimer?.cancel();
    db.removeChannel(_changes);
    db.removeChannel(_typingChannel);
    _input.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  void _later() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _load);
  }

  Future<void> _load() async {
    try {
      final rows = await db
          .from('messages')
          .select()
          .eq('conversation_id', _id)
          .order('created_at', ascending: false)
          .limit(_limit);
      Map<String, dynamic>? peer;
      var people = <String, Map<String, dynamic>>{};
      if (_group) {
        final members = await db
            .from('conversation_members')
            .select('user_id, profiles(display_name)')
            .eq('conversation_id', _id);
        people = {
          for (final r in members) r['user_id'] as String: Map<String, dynamic>.from((r['profiles'] as Map?) ?? {})
        };
      } else {
        peer = await db
            .from('conversation_members')
            .select('last_read_at, last_delivered_at')
            .eq('conversation_id', _id)
            .eq('user_id', _peer!)
            .maybeSingle();
      }
      final polls = <String, Map<String, dynamic>>{};
      final pollMessages = [
        for (final m in rows)
          if (m['kind'] == 'poll' && m['deleted_at'] == null) m['id'] as String
      ];
      if (pollMessages.isNotEmpty) {
        final found = await db
            .from('polls')
            .select('id, message_id, multiple, poll_options(id, label, position)')
            .inFilter('message_id', pollMessages);
        final votes = found.isEmpty
            ? <Map<String, dynamic>>[]
            : await db
                .from('poll_votes')
                .select('poll_id, option_id, user_id')
                .inFilter('poll_id', [for (final p in found) p['id'] as String]);
        for (final p in found) {
          polls[p['message_id'] as String] = {
            ...p,
            'votes': [for (final v in votes) if (v['poll_id'] == p['id']) v],
          };
        }
      }
      if (!mounted) return;
      setState(() {
        _messages = rows;
        _peerState = peer;
        _people = people;
        _polls = polls;
        _error = null;
      });
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused) {
        await db.rpc('mark_read', params: {'c': _id});
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _onTyping(String _) {
    if (DateTime.now().difference(_typingSent).inSeconds < 2) return;
    _typingSent = DateTime.now();
    _typingChannel.sendBroadcastMessage(event: 'typing', payload: {});
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    final ok = await guard(context, () async {
      if (_editing != null) {
        await db.from('messages').update({'body': text}).eq('id', _editing!['id'] as String);
      } else {
        final row = await db
            .from('messages')
            .insert({'conversation_id': _id, 'sender_id': myId, 'body': text, 'reply_to': _replyTo?['id']})
            .select('id')
            .single();
        notifyMessage(row['id'] as String);
      }
    });
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (ok) {
        _input.clear();
        _replyTo = _editing = null;
      }
    });
    if (ok) _load();
  }

  Future<void> _upload(XFile file, String kind) async {
    setState(() => _sending = true);
    final ok = await guard(context, () => sendMedia(context, _id, file, kind, replyTo: _replyTo?['id']));
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (ok) _replyTo = null;
    });
    if (ok) _load();
  }

  Future<void> _vote(String pollId, String optionId, bool on) async {
    if (await guard(context, () => db.rpc('vote_poll', params: {'p': pollId, 'o': optionId, 'on_': on}))) _load();
  }

  Future<void> _poll() async {
    final r = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => const PollDialog());
    if (r == null || !mounted) return;
    setState(() => _sending = true);
    final ok = await guard(context, () async {
      final id = await db.rpc('create_poll',
          params: {'c': _id, 'question': r['question'], 'options': r['options'], 'multi': r['multi']});
      notifyMessage(id as String);
    });
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) _load();
  }

  Future<void> _attach() => guard(context, () async {
        final picked = await pickAttachment(context);
        if (picked != null && mounted) await _upload(picked.$1, picked.$2);
      });

  Future<void> _delete(Map<String, dynamic> m) async {
    final ok = await guard(
        context,
        () => db
            .from('messages')
            .update({'deleted_at': DateTime.now().toUtc().toIso8601String()})
            .eq('id', m['id'] as String));
    if (ok && m['media_path'] != null && mounted) {
      await guard(context, () => db.storage.from('media').remove([m['media_path'] as String]));
    }
    _load();
  }

  Future<void> _forward(Map<String, dynamic> m) async {
    await guard(context, () async {
      final chats = await fetchChats();
      if (!mounted) return;
      final target = await showModalBottomSheet<String>(
        context: context,
        builder: (c) => ListView(shrinkWrap: true, children: [
          for (final chat in chats)
            ListTile(
              leading: Avatar(chat['display_name'] as String, chat['avatar_url'] as String?),
              title: Text(chat['display_name'] as String),
              onTap: () => Navigator.pop(c, chat['id'] as String),
            ),
        ]),
      );
      if (target == null) return;
      await forwardMessage(m, target);
      if (mounted) toast(context, context.t('تم التحويل', 'Forwarded'));
    });
  }

  void _actions(Map<String, dynamic> m) {
    final mine = m['sender_id'] == myId;
    final body = m['body'] as String;
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) {
        Widget item(IconData icon, String label, VoidCallback run) => ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () {
                Navigator.pop(sheet);
                run();
              },
            );
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            item(Icons.reply, context.t('رد', 'Reply'), () => setState(() {
                  _replyTo = m;
                  if (_editing != null) _input.clear();
                  _editing = null;
                })),
            if (m['kind'] == 'text')
              item(Icons.copy, context.t('نسخ', 'Copy'), () => Clipboard.setData(ClipboardData(text: body))),
            if (m['kind'] != 'poll') item(Icons.forward, context.t('إعادة توجيه', 'Forward'), () => _forward(m)),
            if (mine) ...[
              if (m['kind'] == 'text')
              item(Icons.edit, context.t('تعديل', 'Edit'), () => setState(() {
                    _editing = m;
                    _replyTo = null;
                    _input.text = body;
                  })),
              item(Icons.delete, context.t('حذف للجميع', 'Delete for everyone'), () => _delete(m)),
            ],
          ]),
        );
      },
    );
  }

  Future<void> _block() => guard(context, () async {
        try {
          await db.from('blocks').insert({'blocker_id': myId, 'blocked_id': _peer!});
        } on PostgrestException catch (e) {
          if (e.code != '23505') rethrow; // already blocked
        }
        if (mounted) {
          toast(context, context.t('تم الحظر. يمكنك إلغاؤه من الإعدادات.', 'Blocked. Undo it in Settings.'));
        }
      });

  Future<void> _report() async {
    var reason = '';
    final send = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(c.t('الإبلاغ عن المستخدم', 'Report user')),
        content: TextField(
            maxLength: 500,
            maxLines: 3,
            onChanged: (v) => reason = v,
            decoration: InputDecoration(hintText: c.t('السبب', 'Reason'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(c.t('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(c.t('إرسال', 'Send'))),
        ],
      ),
    );
    if (send != true || !mounted) return;
    if (reason.trim().length < 3) {
      toast(context, context.t('اكتب السبب', 'Enter a reason'));
      return;
    }
    final ok = await guard(context,
        () => db.from('reports').insert({'reporter_id': myId, 'reported_id': _peer!, 'reason': reason.trim()}));
    if (ok && mounted) toast(context, context.t('تم استلام البلاغ', 'Report received'));
  }

  Future<void> _info() => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => GroupInfoPage(widget.chat)));

  Widget _status(Map<String, dynamic> m, Color color) {
    final sent = DateTime.parse(m['created_at'] as String);
    bool reached(String key) {
      final at = _peerState?[key] as String?;
      return at != null && !DateTime.parse(at).isBefore(sent);
    }

    if (reached('last_read_at')) return const Icon(Icons.done_all, size: 16, color: Colors.lightBlue);
    return Icon(reached('last_delivered_at') ? Icons.done_all : Icons.check, size: 16, color: color);
  }

  String _preview(Map<String, dynamic> m) => switch (m['kind']) {
        'image' => context.t('📷 صورة', '📷 Photo'),
        'video' => context.t('🎥 فيديو', '🎥 Video'),
        'audio' => context.t('🎤 رسالة صوتية', '🎤 Voice message'),
        'file' => '📎 ${m['file_name'] ?? ''}',
        'poll' => '📊 ${m['body']}',
        _ => m['body'] as String,
      };

  Widget _bubble(Map<String, dynamic> m, Map<Object?, Map<String, dynamic>> byId) {
    final mine = m['sender_id'] == myId;
    final deleted = m['deleted_at'] != null;
    final scheme = Theme.of(context).colorScheme;
    final fg = mine ? scheme.onPrimaryContainer : scheme.onSurface;
    final quoted = byId[m['reply_to']];
    return Align(
      alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: GestureDetector(
        onLongPress: deleted ? null : () => _actions(m),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          padding: const EdgeInsets.all(10),
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width.clamp(0, 720) * 0.8),
          decoration: BoxDecoration(
            color: mine ? scheme.primaryContainer : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (m['forwarded'] == true && !deleted)
              Text(context.t('مُعاد توجيهها', 'Forwarded'), style: TextStyle(fontSize: 11, color: fg)),
            if (m['reply_to'] != null && !deleted)
              Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(8)),
                child: Text(
                  quoted == null || quoted['deleted_at'] != null
                      ? context.t('رسالة سابقة', 'Earlier message')
                      : _preview(quoted),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (_group && !mine && !deleted)
              Text(_people[m['sender_id']]?['display_name'] as String? ?? '',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: scheme.primary)),
            if (!deleted && m['kind'] == 'poll' && _polls[m['id']] != null)
              PollView(question: m['body'] as String, poll: _polls[m['id']]!, onVote: _vote)
            else if (!deleted && m['media_path'] != null)
              MediaContent(m, key: ValueKey(m['media_path']))
            else
              Text(
                deleted ? context.t('تم حذف هذه الرسالة', 'This message was deleted') : m['body'] as String,
                style: TextStyle(color: fg, fontStyle: deleted ? FontStyle.italic : null),
              ),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text(
                '${shortTime(context, m['created_at'] as String)}'
                '${m['edited_at'] != null && !deleted ? context.t(' • معدلة', ' • edited') : ''}',
                style: TextStyle(fontSize: 11, color: fg),
              ),
              if (mine && !deleted) ...[const SizedBox(width: 4), _status(m, fg)],
            ]),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final messages = _messages;
    final byId = <Object?, Map<String, dynamic>>{for (final m in messages ?? const []) m['id']: m};
    final pending = _editing ?? _replyTo;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: _group ? _info : null,
          child: Row(children: [
            _group
                ? const CircleAvatar(radius: 18, child: Icon(Icons.group, size: 20))
                : Avatar(widget.chat['display_name'] as String, widget.chat['avatar_url'] as String?, radius: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.chat['display_name'] as String, overflow: TextOverflow.ellipsis),
                if (_typing) Text(context.t('يكتب الآن...', 'typing...'), style: const TextStyle(fontSize: 12)),
              ]),
            ),
          ]),
        ),
        actions: [
          if (_group)
            IconButton(icon: const Icon(Icons.info_outline), onPressed: _info)
          else
            PopupMenuButton<VoidCallback>(
              onSelected: (run) => run(),
              itemBuilder: (c) => [
                PopupMenuItem(value: _block, child: Text(c.t('حظر', 'Block'))),
                PopupMenuItem(value: _report, child: Text(c.t('إبلاغ', 'Report'))),
              ],
            ),
        ],
      ),
      body: SafeArea(
        child: Centered(
          child: Column(children: [
            if (_error != null && messages != null)
              ListTile(leading: const Icon(Icons.cloud_off), title: Text(errorText(context, _error!)), onTap: _load),
            Expanded(
              child: messages == null
                  ? (_error == null ? const Center(child: CircularProgressIndicator()) : ErrorRetry(_error!, _load))
                  : ListView.builder(
                      reverse: true,
                      itemCount: messages.length + (messages.length >= _limit ? 1 : 0),
                      itemBuilder: (_, i) => i < messages.length
                          ? _bubble(messages[i], byId)
                          : TextButton(
                              onPressed: () {
                                _limit += 50;
                                _load();
                              },
                              child: Text(context.t('رسائل أقدم', 'Older messages')),
                            ),
                    ),
            ),
            if (_sending) const LinearProgressIndicator(),
            if (pending != null)
              ListTile(
                dense: true,
                leading: Icon(_editing != null ? Icons.edit : Icons.reply),
                title: Text(_preview(pending), maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() {
                    if (_editing != null) _input.clear();
                    _replyTo = _editing = null;
                  }),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                IconButton(onPressed: _sending || _editing != null ? null : _attach, icon: const Icon(Icons.attach_file)),
                if (_group) IconButton(onPressed: _sending || _editing != null ? null : _poll, icon: const Icon(Icons.poll_outlined)),
                Expanded(
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: 5,
                    maxLength: 4000,
                    onChanged: _onTyping,
                    decoration: InputDecoration(hintText: context.t('اكتب رسالة', 'Message'), counterText: ''),
                  ),
                ),
                const SizedBox(width: 4),
                if (_editing == null) VoiceButton(onRecorded: (file) => _upload(file, 'audio')),
                IconButton.filled(onPressed: _sending ? null : _send, icon: const Icon(Icons.send)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'common.dart';
import 'home.dart';

/// Pick people from my chats, or search by username or full email. Returns the picked profiles.
class PeoplePicker extends StatefulWidget {
  const PeoplePicker({super.key, required this.title, this.exclude = const {}});
  final String title;
  final Set<String> exclude;
  @override
  State<PeoplePicker> createState() => _PeoplePickerState();
}

class _PeoplePickerState extends State<PeoplePicker> {
  final _q = TextEditingController();
  final _picked = <String, Map<String, dynamic>>{};
  List<Map<String, dynamic>> _contacts = [];
  List<Map<String, dynamic>>? _found;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _loadContacts() async {
    await guard(context, () async {
      final chats = await fetchChats();
      _contacts = [
        for (final c in chats)
          if (c['type'] != 'group' && c['peer_id'] != null)
            {
              'id': c['peer_id'],
              'display_name': c['display_name'],
              'username': c['username'],
              'avatar_url': c['avatar_url'],
            }
      ];
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _search() async {
    final q = _q.text.trim();
    if (q.length < 3) {
      toast(context, context.t('اكتب 3 أحرف على الأقل', 'Type at least 3 characters'));
      return;
    }
    setState(() => _busy = true);
    await guard(context, () async {
      final rows = await db.rpc('find_users', params: {'q': q}) as List;
      _found = List<Map<String, dynamic>>.from(rows);
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final filter = _q.text.trim().toLowerCase();
    final list = (_found ??
            _contacts.where((p) => '${p['display_name']} ${p['username'] ?? ''}'.toLowerCase().contains(filter)))
        .where((p) => !widget.exclude.contains(p['id']))
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          TextButton(
            onPressed: _picked.isEmpty ? null : () => Navigator.pop(context, _picked.values.toList()),
            child: Text('${context.t('تم', 'Done')} (${_picked.length})'),
          ),
        ],
      ),
      body: Centered(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _q,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() => _found = null),
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hintText: context.t('ابحث بين محادثاتك، أو اضغط بحث لاسم مستخدم أو بريد كامل', 'Filter your chats, or search a username or full email'),
                suffixIcon: IconButton(onPressed: _busy ? null : _search, icon: const Icon(Icons.search)),
              ),
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: list.isEmpty && !_busy
                ? Center(child: Text(context.t('لا توجد نتائج', 'No results')))
                : ListView(children: [
                    for (final p in list)
                      CheckboxListTile(
                        value: _picked.containsKey(p['id']),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            _picked[p['id'] as String] = p;
                          } else {
                            _picked.remove(p['id']);
                          }
                        }),
                        secondary: Avatar(p['display_name'] as String, p['avatar_url'] as String?),
                        title: Text(p['display_name'] as String),
                        subtitle: p['username'] == null ? null : Text('@${p['username']}', textDirection: TextDirection.ltr),
                      ),
                  ]),
          ),
        ]),
      ),
    );
  }
}

/// Creates a group and pops the new chat map.
class NewGroupPage extends StatefulWidget {
  const NewGroupPage({super.key});
  @override
  State<NewGroupPage> createState() => _NewGroupPageState();
}

class _NewGroupPageState extends State<NewGroupPage> {
  final _name = TextEditingController();
  List<Map<String, dynamic>> _members = [];
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final picked = await Navigator.push<List<Map<String, dynamic>>>(
      context,
      MaterialPageRoute(
        builder: (_) => PeoplePicker(
            title: context.t('إضافة أعضاء', 'Add members'), exclude: {for (final m in _members) m['id'] as String}),
      ),
    );
    if (picked != null && mounted) setState(() => _members = [..._members, ...picked]);
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      toast(context, context.t('اكتب اسم المجموعة', 'Enter a group name'));
      return;
    }
    setState(() => _busy = true);
    String? id;
    await guard(context, () async {
      id = await db.rpc('create_group', params: {'title': name, 'members': [for (final m in _members) m['id']]}) as String;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (id != null) {
      Navigator.pop(context, {'id': id, 'type': 'group', 'peer_id': null, 'display_name': name, 'avatar_url': null});
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.t('مجموعة جديدة', 'New group'))),
        body: Centered(
          width: 520,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            TextField(
                controller: _name,
                maxLength: 60,
                decoration: InputDecoration(labelText: context.t('اسم المجموعة', 'Group name'))),
            const SizedBox(height: 8),
            OutlinedButton.icon(
                onPressed: _busy ? null : _add,
                icon: const Icon(Icons.person_add),
                label: Text(context.t('إضافة أصدقاء', 'Add friends'))),
            for (final m in _members)
              ListTile(
                leading: Avatar(m['display_name'] as String, m['avatar_url'] as String?),
                title: Text(m['display_name'] as String),
                trailing: IconButton(
                    icon: const Icon(Icons.close), onPressed: () => setState(() => _members.remove(m))),
              ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _create,
              child: _busy
                  ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(context.t('إنشاء', 'Create')),
            ),
          ]),
        ),
      );
}

/// Members, roles and admin actions of a group.
class GroupInfoPage extends StatefulWidget {
  const GroupInfoPage(this.chat, {super.key});
  final Map<String, dynamic> chat;
  @override
  State<GroupInfoPage> createState() => _GroupInfoPageState();
}

class _GroupInfoPageState extends State<GroupInfoPage> {
  late final String _id = widget.chat['id'] as String;
  Map<String, dynamic>? _group;
  List<Map<String, dynamic>>? _members;
  Object? _error;

  String get _mine => (_members ?? const []).where((m) => m['user_id'] == myId).firstOrNull?['role'] as String? ?? 'member';
  bool get _admin => _mine == 'owner' || _mine == 'admin';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final g = await db.from('conversations').select('title, description').eq('id', _id).single();
      final rows = await db
          .from('conversation_members')
          .select('user_id, role, profiles(display_name, username, avatar_url)')
          .eq('conversation_id', _id);
      const order = {'owner': 0, 'admin': 1, 'member': 2};
      rows.sort((a, b) => order[a['role']]!.compareTo(order[b['role']]!));
      if (mounted) {
        setState(() {
          _group = g;
          _members = rows;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _call(String fn, Map<String, dynamic> params) async {
    if (await guard(context, () => db.rpc(fn, params: params))) _load();
  }

  Future<void> _edit() async {
    final title = TextEditingController(text: _group!['title'] as String?);
    final about = TextEditingController(text: _group!['description'] as String?);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(c.t('تعديل المجموعة', 'Edit group')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: title, maxLength: 60, decoration: InputDecoration(labelText: c.t('الاسم', 'Name'))),
          TextField(
              controller: about,
              maxLength: 300,
              maxLines: 3,
              decoration: InputDecoration(labelText: c.t('الوصف', 'Description'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(c.t('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(c.t('حفظ', 'Save'))),
        ],
      ),
    );
    final newTitle = title.text.trim(), newAbout = about.text.trim();
    title.dispose();
    about.dispose();
    if (ok == true && newTitle.isNotEmpty && mounted) {
      await _call('update_group', {'c': _id, 'new_title': newTitle, 'new_description': newAbout});
    }
  }

  Future<void> _add() async {
    final picked = await Navigator.push<List<Map<String, dynamic>>>(
      context,
      MaterialPageRoute(
        builder: (_) => PeoplePicker(
            title: context.t('إضافة أصدقاء', 'Add friends'),
            exclude: {for (final m in _members!) m['user_id'] as String}),
      ),
    );
    if (picked == null || !mounted) return;
    await _call('add_members', {'c': _id, 'users': [for (final p in picked) p['id']]});
  }

  Future<void> _leave() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(c.t('مغادرة المجموعة؟', 'Leave group?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(c.t('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(c.t('مغادرة', 'Leave'))),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    if (await guard(context, () => db.rpc('leave_group', params: {'c': _id})) && mounted) {
      Navigator.popUntil(context, (r) => r.isFirst);
    }
  }

  bool _canManage(String role) => _mine == 'owner' ? role != 'owner' : (_mine == 'admin' && role == 'member');

  @override
  Widget build(BuildContext context) {
    final members = _members, group = _group;
    final roles = {
      'owner': context.t('المالك', 'Owner'),
      'admin': context.t('مشرف', 'Admin'),
      'member': '',
    };
    return Scaffold(
      appBar: AppBar(title: Text(context.t('معلومات المجموعة', 'Group info'))),
      body: Centered(
        child: members == null || group == null
            ? (_error == null ? const Center(child: CircularProgressIndicator()) : ErrorRetry(_error!, _load))
            : ListView(children: [
                ListTile(
                  leading: const CircleAvatar(radius: 28, child: Icon(Icons.group)),
                  title: Text(group['title'] as String? ?? ''),
                  subtitle: Text(group['description'] as String? ?? ''),
                  trailing: _admin ? IconButton(icon: const Icon(Icons.edit), onPressed: _edit) : null,
                ),
                const Divider(),
                if (_admin)
                  ListTile(
                      leading: const Icon(Icons.person_add),
                      title: Text(context.t('إضافة أصدقاء', 'Add friends')),
                      onTap: _add),
                for (final m in members)
                  ListTile(
                    leading: Avatar(
                        (m['profiles'] as Map?)?['display_name'] as String? ?? '', (m['profiles'] as Map?)?['avatar_url'] as String?),
                    title: Text((m['profiles'] as Map?)?['display_name'] as String? ?? ''),
                    subtitle: roles[m['role']]!.isEmpty ? null : Text(roles[m['role']]!),
                    trailing: m['user_id'] == myId || !_canManage(m['role'] as String)
                        ? null
                        : PopupMenuButton<String>(
                            onSelected: (a) => switch (a) {
                              'remove' => _call('remove_member', {'c': _id, 'u': m['user_id']}),
                              'admin' => _call('set_member_role', {'c': _id, 'u': m['user_id'], 'r': 'admin'}),
                              _ => _call('set_member_role', {'c': _id, 'u': m['user_id'], 'r': 'member'}),
                            },
                            itemBuilder: (c) => [
                              if (_mine == 'owner' && m['role'] == 'member')
                                PopupMenuItem(value: 'admin', child: Text(c.t('تعيين مشرف', 'Make admin'))),
                              if (_mine == 'owner' && m['role'] == 'admin')
                                PopupMenuItem(value: 'member', child: Text(c.t('إزالة الإشراف', 'Remove admin'))),
                              PopupMenuItem(value: 'remove', child: Text(c.t('إزالة من المجموعة', 'Remove from group'))),
                            ],
                          ),
                  ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.exit_to_app, color: Colors.red),
                  title: Text(context.t('مغادرة المجموعة', 'Leave group'), style: const TextStyle(color: Colors.red)),
                  onTap: _leave,
                ),
              ]),
      ),
    );
  }
}

/// A poll inside a group chat. [poll] has: id, multiple, poll_options, votes.
class PollView extends StatelessWidget {
  const PollView({super.key, required this.question, required this.poll, required this.onVote});
  final String question;
  final Map<String, dynamic> poll;
  final Future<void> Function(String pollId, String optionId, bool on) onVote;

  @override
  Widget build(BuildContext context) {
    final options = [...poll['poll_options'] as List]..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
    final votes = poll['votes'] as List;
    final voters = {for (final v in votes) v['user_id']}.length;
    final multi = poll['multiple'] == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text('📊 $question', style: const TextStyle(fontWeight: FontWeight.bold)),
      Text(multi ? context.t('يمكن اختيار أكثر من خيار', 'Multiple choices allowed') : context.t('خيار واحد', 'Single choice'),
          style: const TextStyle(fontSize: 11)),
      const SizedBox(height: 6),
      for (final o in options)
        Builder(builder: (_) {
          final count = votes.where((v) => v['option_id'] == o['id']).length;
          final mine = votes.any((v) => v['option_id'] == o['id'] && v['user_id'] == myId);
          return InkWell(
            onTap: () => onVote(poll['id'] as String, o['id'] as String, !mine),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(mine ? Icons.check_circle : Icons.radio_button_unchecked, size: 18),
                  const SizedBox(width: 6),
                  Expanded(child: Text(o['label'] as String)),
                  Text('$count'),
                ]),
                LinearProgressIndicator(value: voters == 0 ? 0 : count / voters),
              ]),
            ),
          );
        }),
      Text(context.t('$voters مصوّت', '$voters voted'), style: const TextStyle(fontSize: 11)),
    ]);
  }
}

class PollDialog extends StatefulWidget {
  const PollDialog({super.key});
  @override
  State<PollDialog> createState() => _PollDialogState();
}

class _PollDialogState extends State<PollDialog> {
  final _question = TextEditingController();
  final _options = [TextEditingController(), TextEditingController()];
  bool _multi = false;

  @override
  void dispose() {
    _question.dispose();
    for (final o in _options) {
      o.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final options = [for (final o in _options) if (o.text.trim().isNotEmpty) o.text.trim()];
    if (_question.text.trim().isEmpty || options.length < 2) {
      toast(context, context.t('اكتب السؤال وخيارين على الأقل', 'Enter a question and at least 2 options'));
      return;
    }
    Navigator.pop(context, {'question': _question.text.trim(), 'options': options, 'multi': _multi});
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(context.t('استطلاع جديد', 'New poll')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: _question,
                maxLength: 200,
                decoration: InputDecoration(labelText: context.t('السؤال', 'Question'))),
            for (var i = 0; i < _options.length; i++)
              TextField(
                  controller: _options[i],
                  maxLength: 100,
                  decoration: InputDecoration(labelText: '${context.t('خيار', 'Option')} ${i + 1}', counterText: '')),
            if (_options.length < 6)
              TextButton.icon(
                  onPressed: () => setState(() => _options.add(TextEditingController())),
                  icon: const Icon(Icons.add),
                  label: Text(context.t('إضافة خيار', 'Add option'))),
            SwitchListTile(
                value: _multi,
                onChanged: (v) => setState(() => _multi = v),
                title: Text(context.t('السماح بأكثر من خيار', 'Allow multiple choices'))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.t('إلغاء', 'Cancel'))),
          FilledButton(onPressed: _submit, child: Text(context.t('إرسال', 'Send'))),
        ],
      );
}

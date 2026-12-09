import 'package:flutter/material.dart';

import 'chat.dart';
import 'common.dart';
import 'home.dart';

/// Saved history of the notifications sent to this account.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  List<Map<String, dynamic>>? _items;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await db.from('notifications').select().order('id', ascending: false).limit(200);
      if (mounted) {
        setState(() {
          _items = rows;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _open(Map<String, dynamic> n) => guard(context, () async {
        final chat = (await fetchChats()).where((c) => c['id'] == n['conversation_id']).firstOrNull;
        if (!mounted) return;
        if (chat == null) {
          toast(context, context.t('المحادثة غير متاحة', 'Chat not available'));
          return;
        }
        await openChat(context, chat);
      });

  Future<void> _clear() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(c.t('مسح السجل؟', 'Clear history?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(c.t('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(c.t('مسح', 'Clear'))),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    if (await guard(context, () => db.from('notifications').delete().eq('user_id', myId))) _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('سجل الإشعارات', 'Notification history')),
        actions: [
          if (items != null && items.isNotEmpty)
            IconButton(onPressed: _clear, icon: const Icon(Icons.delete_sweep), tooltip: context.t('مسح الكل', 'Clear all')),
        ],
      ),
      body: Centered(
        child: items == null
            ? (_error == null ? const Center(child: CircularProgressIndicator()) : ErrorRetry(_error!, _load))
            : items.isEmpty
                ? Center(child: Text(context.t('لا توجد إشعارات', 'No notifications')))
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) => ListTile(
                        leading: const Icon(Icons.notifications),
                        title: Text(items[i]['title'] as String, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(items[i]['body'] as String, maxLines: 2, overflow: TextOverflow.ellipsis),
                        trailing: Text(shortTime(context, items[i]['created_at'] as String),
                            style: Theme.of(context).textTheme.bodySmall),
                        onTap: () => _open(items[i]),
                      ),
                    ),
                  ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import 'order_detail_screen.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  int _version = 0;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final role = context.read<AppState>().user?.role ?? UserRole.customer;
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications'), actions: [
        TextButton(
          onPressed: () async {
            await guard(context, api.notifications.markAllRead);
            if (!context.mounted) return;
            context.read<AppState>().refreshUnread();
            setState(() => _version++);
          },
          child: const Text('Mark all read'),
        ),
      ]),
      body: PagedList<AppNotification>(
        key: ValueKey(_version),
        load: (page) => api.notifications.list(page: page),
        emptyMessage: 'No notifications yet.',
        emptyIcon: Icons.notifications_none,
        itemBuilder: (c, n, reload) => ListTile(
          leading: Icon(
            n.isRead ? Icons.notifications_none : Icons.notifications_active,
            color: n.isRead ? Theme.of(c).colorScheme.outline : Theme.of(c).colorScheme.primary,
          ),
          title: Text(n.title, style: TextStyle(fontWeight: n.isRead ? FontWeight.normal : FontWeight.bold)),
          subtitle: Text('${n.body}\n${dateTime(n.createdAt)}'),
          isThreeLine: true,
          onTap: () async {
            if (!n.isRead) {
              await guard(c, () => api.notifications.markRead(n.id));
              if (c.mounted) c.read<AppState>().refreshUnread();
            }
            if (n.orderId != null && c.mounted) {
              await Navigator.push(c, MaterialPageRoute(builder: (_) => OrderDetailScreen(orderId: n.orderId!, viewer: role)));
            }
            reload();
          },
        ),
      ),
    );
  }
}

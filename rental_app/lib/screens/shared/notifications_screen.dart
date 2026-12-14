import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import 'booking_detail_screen.dart';

/// UC-20: the notification list.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  int _version = 0;

  IconData _icon(String type) => switch (type) {
        'booking_requested' => Icons.inbox_outlined,
        'booking_approved' || 'booking_confirmed' => Icons.check_circle_outline,
        'payment_succeeded' || 'refund_issued' => Icons.payments_outlined,
        'payment_failed' || 'booking_rejected' || 'booking_cancelled' || 'booking_expired' => Icons.cancel_outlined,
        'pickup_reminder' || 'return_reminder' => Icons.alarm,
        'dispute_opened' || 'dispute_resolved' => Icons.gavel_outlined,
        'review_received' => Icons.star_outline,
        _ => Icons.notifications_none,
      };

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final isAdmin = context.read<AppState>().user?.isAdmin ?? false;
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
          leading: Icon(_icon(n.type),
              color: n.isRead ? Theme.of(c).colorScheme.outline : Theme.of(c).colorScheme.primary),
          title: Text(n.title, style: TextStyle(fontWeight: n.isRead ? FontWeight.normal : FontWeight.bold)),
          subtitle: Text('${n.message}\n${dateTime(n.createdAt)}'),
          isThreeLine: true,
          onTap: () async {
            if (!n.isRead) {
              await guard(c, () => api.notifications.markRead(n.id));
              if (c.mounted) c.read<AppState>().refreshUnread();
            }
            if (n.bookingId != null && !isAdmin && c.mounted) {
              await Navigator.push(c, MaterialPageRoute(builder: (_) => BookingDetailScreen(bookingId: n.bookingId!)));
            }
            reload();
          },
        ),
      ),
    );
  }
}

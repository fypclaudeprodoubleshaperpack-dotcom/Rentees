import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../shared/order_detail_screen.dart';

class RenterOrdersScreen extends StatefulWidget {
  const RenterOrdersScreen({super.key});

  @override
  State<RenterOrdersScreen> createState() => _RenterOrdersScreenState();
}

class _RenterOrdersScreenState extends State<RenterOrdersScreen> {
  OrderStatus? _status = OrderStatus.pending;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Orders'), actions: const [NotificationBell()]),
      body: Column(children: [
        FilterChips<OrderStatus>(
          options: {
            OrderStatus.pending: 'New requests',
            OrderStatus.accepted: 'To hand over',
            OrderStatus.active: 'Out now',
            OrderStatus.completed: 'Completed',
            OrderStatus.cancelled: 'Cancelled',
            OrderStatus.rejected: 'Rejected',
            null: 'All',
          },
          selected: _status,
          onSelected: (s) => setState(() => _status = s),
        ),
        Expanded(
          child: PagedList<Order>(
            key: ValueKey(_status),
            load: (page) => api.renter.orders(status: _status, page: page),
            emptyMessage: _status == null ? 'No orders yet.' : 'No ${orderStatusLabel(_status!).toLowerCase()} orders.',
            emptyIcon: Icons.receipt_long_outlined,
            itemBuilder: (c, o, reload) => OrderTile(
              order: o,
              showCustomer: true,
              onTap: () async {
                await Navigator.push(
                    c, MaterialPageRoute(builder: (_) => OrderDetailScreen(orderId: o.id, viewer: UserRole.renter)));
                reload();
              },
            ),
          ),
        ),
      ]),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../shared/order_detail_screen.dart';

class MyOrdersScreen extends StatefulWidget {
  const MyOrdersScreen({super.key});

  @override
  State<MyOrdersScreen> createState() => _MyOrdersScreenState();
}

class _MyOrdersScreenState extends State<MyOrdersScreen> {
  OrderStatus? _status;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('My rentals'), actions: const [NotificationBell()]),
      body: Column(children: [
        FilterChips<OrderStatus>(
          options: {null: 'All', for (final s in OrderStatus.values) s: orderStatusLabel(s)},
          selected: _status,
          onSelected: (s) => setState(() => _status = s),
        ),
        Expanded(
          child: PagedList<Order>(
            key: ValueKey(_status),
            load: (page) => api.customer.orders(status: _status, page: page),
            emptyMessage: "You haven't rented anything yet.",
            emptyIcon: Icons.receipt_long_outlined,
            itemBuilder: (c, o, reload) => OrderTile(
              order: o,
              showRenter: true,
              onTap: () async {
                await Navigator.push(
                    c, MaterialPageRoute(builder: (_) => OrderDetailScreen(orderId: o.id, viewer: UserRole.customer)));
                reload();
              },
            ),
          ),
        ),
      ]),
    );
  }
}

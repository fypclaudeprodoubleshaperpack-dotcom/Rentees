import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../shared/order_detail_screen.dart';

class AdminOrdersScreen extends StatefulWidget {
  const AdminOrdersScreen({super.key, this.initialStatus});

  final OrderStatus? initialStatus;

  @override
  State<AdminOrdersScreen> createState() => _AdminOrdersScreenState();
}

class _AdminOrdersScreenState extends State<AdminOrdersScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  late OrderStatus? _status = widget.initialStatus;
  bool _unpaidOnly = false;
  int _version = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('All orders'),
        actions: [
          IconButton(
            tooltip: 'Unpaid only',
            icon: Icon(_unpaidOnly ? Icons.money_off : Icons.attach_money),
            isSelected: _unpaidOnly,
            onPressed: () => setState(() {
              _unpaidOnly = !_unpaidOnly;
              _version++;
            }),
          ),
          const NotificationBell(),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SearchBar(
              controller: _search,
              hintText: 'Order number, product, customer, renter',
              leading: const Icon(Icons.search),
              elevation: const WidgetStatePropertyAll(0),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 400), () => setState(() => _version++));
              },
            ),
          ),
        ),
      ),
      body: Column(children: [
        FilterChips<OrderStatus>(
          options: {null: 'All', for (final s in OrderStatus.values) s: orderStatusLabel(s)},
          selected: _status,
          onSelected: (s) => setState(() => _status = s),
        ),
        Expanded(
          child: PagedList<Order>(
            key: ValueKey('$_status$_version'),
            load: (page) => api.admin.orders(
              status: _status,
              paymentStatus: _unpaidOnly ? PaymentStatus.unpaid : null,
              search: _search.text.trim().isEmpty ? null : _search.text.trim(),
              page: page,
            ),
            emptyMessage: 'No orders found.',
            emptyIcon: Icons.receipt_long_outlined,
            itemBuilder: (c, o, reload) => OrderTile(
              order: o,
              showCustomer: true,
              showRenter: true,
              onTap: () async {
                await Navigator.push(
                    c, MaterialPageRoute(builder: (_) => OrderDetailScreen(orderId: o.id, viewer: UserRole.admin)));
                reload();
              },
            ),
          ),
        ),
      ]),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../shared/product_detail_screen.dart';
import 'product_form_screen.dart';
import 'renter_shell.dart';

class RenterProductsScreen extends StatefulWidget {
  const RenterProductsScreen({super.key});

  @override
  State<RenterProductsScreen> createState() => _RenterProductsScreenState();
}

class _RenterProductsScreenState extends State<RenterProductsScreen> {
  ProductStatus? _status;
  int _version = 0;

  Future<void> _add() async {
    final created = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const ProductFormScreen()));
    if (created == true) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final approved = context.watch<AppState>().user?.isApproved ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('My items'), actions: const [NotificationBell()]),
      floatingActionButton: approved
          ? FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add item'))
          : null,
      body: Column(children: [
        const ApprovalBanner(),
        FilterChips<ProductStatus>(
          options: {null: 'All', for (final s in ProductStatus.values) s: productStatusLabel(s)},
          selected: _status,
          onSelected: (s) => setState(() => _status = s),
        ),
        Expanded(
          child: PagedList<Product>(
            key: ValueKey('$_status$_version'),
            load: (page) => api.renter.products(ProductQuery(status: _status, page: page)),
            emptyMessage: approved ? 'No items yet. Tap "Add item" to list your first one.' : 'No items yet.',
            emptyIcon: Icons.inventory_2_outlined,
            itemBuilder: (c, p, reload) => ProductTile(
              product: p,
              onTap: () async {
                await Navigator.push(
                    c, MaterialPageRoute(builder: (_) => ProductDetailScreen(productId: p.id, viewer: UserRole.renter)));
                reload();
              },
              trailing: Switch(
                value: p.isAvailable,
                onChanged: (v) async {
                  final r = await guard(c, () => api.renter.setAvailable(p.id, v));
                  if (r != null && c.mounted) {
                    showMessage(c, v ? 'Item is visible to customers' : 'Item hidden from customers');
                    reload();
                  }
                },
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

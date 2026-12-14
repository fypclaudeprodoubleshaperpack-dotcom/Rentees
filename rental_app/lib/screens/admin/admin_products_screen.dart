import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../shared/product_detail_screen.dart';

class AdminProductsScreen extends StatefulWidget {
  const AdminProductsScreen({super.key, this.initialStatus});

  final ProductStatus? initialStatus;

  @override
  State<AdminProductsScreen> createState() => _AdminProductsScreenState();
}

class _AdminProductsScreenState extends State<AdminProductsScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  late ProductStatus? _status = widget.initialStatus;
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
        title: const Text('Products'),
        actions: const [NotificationBell()],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SearchBar(
              controller: _search,
              hintText: 'Search title, renter, city',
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
        FilterChips<ProductStatus>(
          options: {
            ProductStatus.pending: 'Waiting approval',
            ProductStatus.approved: 'Approved',
            ProductStatus.rejected: 'Rejected',
            null: 'All',
          },
          selected: _status,
          onSelected: (s) => setState(() => _status = s),
        ),
        Expanded(
          child: PagedList<Product>(
            key: ValueKey('$_status$_version'),
            load: (page) => api.admin.products(ProductQuery(status: _status, search: _search.text, page: page)),
            emptyMessage: _status == ProductStatus.pending ? 'Nothing to review. 🎉' : 'No products found.',
            emptyIcon: Icons.inventory_2_outlined,
            itemBuilder: (c, p, reload) => ProductTile(
              product: p,
              showRenter: true,
              onTap: () async {
                await Navigator.push(
                    c, MaterialPageRoute(builder: (_) => ProductDetailScreen(productId: p.id, viewer: UserRole.admin)));
                reload();
              },
              trailing: p.status == ProductStatus.pending
                  ? IconButton.filledTonal(
                      tooltip: 'Approve',
                      icon: const Icon(Icons.check),
                      onPressed: () async {
                        final r = await guard(c, () => api.admin.approveProduct(p.id));
                        if (r != null && c.mounted) {
                          showMessage(c, '"${p.title}" approved');
                          reload();
                        }
                      },
                    )
                  : Text(productStatusLabel(p.status), style: Theme.of(c).textTheme.bodySmall),
            ),
          ),
        ),
      ]),
    );
  }
}

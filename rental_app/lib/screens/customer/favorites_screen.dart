import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../shared/product_detail_screen.dart';

class FavoritesScreen extends StatelessWidget {
  const FavoritesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Saved'), actions: const [NotificationBell()]),
      body: PagedList<Favorite>(
        load: (page) => api.customer.favorites(page: page),
        gridItemWidth: 220,
        emptyMessage: 'Tap the heart on a product to save it here.',
        emptyIcon: Icons.favorite_border,
        itemBuilder: (c, f, reload) => f.product == null
            ? const SizedBox()
            : ProductCard(
                product: f.product!,
                onTap: () async {
                  final changed = await Navigator.push<bool>(
                    c,
                    MaterialPageRoute(builder: (_) => ProductDetailScreen(productId: f.productId, viewer: UserRole.customer)),
                  );
                  if (changed == true) reload();
                },
              ),
      ),
    );
  }
}

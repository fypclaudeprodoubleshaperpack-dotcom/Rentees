import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../shared/listing_detail_screen.dart';

/// UC-09: favourites and recently viewed items.
class SavedScreen extends StatelessWidget {
  const SavedScreen({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Saved'),
            actions: const [NotificationBell()],
            bottom: const TabBar(tabs: [Tab(text: 'Favourites'), Tab(text: 'Recently viewed')]),
          ),
          body: const TabBarView(children: [_Favourites(), _Recent()]),
        ),
      );
}

void _open(BuildContext context, Listing l, VoidCallback reload) async {
  await Navigator.push(context, MaterialPageRoute(builder: (_) => ListingDetailScreen(listingId: l.id)));
  reload();
}

class _Favourites extends StatelessWidget {
  const _Favourites();

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return PagedList<Listing>(
      load: (page) => api.listings.favourites(page: page),
      emptyMessage: 'Tap the heart on an item to save it here.',
      emptyIcon: Icons.favorite_border,
      gridItemWidth: 230,
      itemBuilder: (c, l, reload) => ListingCard(
        listing: l,
        onTap: () => _open(c, l, reload),
        onFavourite: () async {
          await guard(c, () => api.listings.setFavourite(l.id, false));
          reload();
        },
      ),
    );
  }
}

class _Recent extends StatelessWidget {
  const _Recent();

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return AsyncView<List<Listing>>(
      load: api.listings.recentlyViewed,
      builder: (c, items, reload) => items.isEmpty
          ? const EmptyView(message: 'Items you open appear here.', icon: Icons.history)
          : RefreshIndicator(
              onRefresh: reload,
              child: ListView(children: [
                for (final l in items) ListingTile(listing: l, onTap: () => _open(c, l, reload)),
              ]),
            ),
    );
  }
}

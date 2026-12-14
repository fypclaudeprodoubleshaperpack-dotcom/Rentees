import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import 'listing_form_screen.dart';

/// My Items tab: the owner's listings (UC-05).
class MyItemsScreen extends StatefulWidget {
  const MyItemsScreen({super.key});

  @override
  State<MyItemsScreen> createState() => _MyItemsScreenState();
}

class _MyItemsScreenState extends State<MyItemsScreen> {
  ListingStatus? _status;
  int _version = 0;

  Future<void> _edit([String? id]) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ListingFormScreen(listingId: id)));
    setState(() => _version++);
  }

  Future<void> _menu(Listing l, String action, VoidCallback reload) async {
    final api = apiOf(context);
    switch (action) {
      case 'pause':
        await guard(context, () => api.myListings.pause(l.id));
      case 'resume':
        await guard(context, () => api.myListings.resume(l.id));
      case 'submit':
        await guard(context, () => api.myListings.submit(l.id));
      case 'delete':
        if (await confirm(context, title: 'Delete "${l.title}"?',
            message: 'Items with a booking in progress cannot be deleted.', okLabel: 'Delete', danger: true)) {
          if (!mounted) return;
          await guard(context, () => api.myListings.delete(l.id));
        }
    }
    reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('My Items'), actions: const [NotificationBell()]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Add item'),
      ),
      body: Column(children: [
        FilterChips<ListingStatus>(
          options: {
            null: 'All',
            for (final s in [ListingStatus.active, ListingStatus.pendingReview, ListingStatus.paused,
                ListingStatus.draft, ListingStatus.rejected])
              s: listingStatusLabel(s),
          },
          selected: _status,
          onSelected: (s) => setState(() => _status = s),
        ),
        Expanded(
          child: PagedList<Listing>(
            key: ValueKey('$_status$_version'),
            load: (page) => api.myListings.list(status: _status, page: page),
            emptyMessage: 'You have not listed anything yet.\nEarn from things you rarely use: tap "Add item".',
            emptyIcon: Icons.inventory_2_outlined,
            itemBuilder: (c, l, reload) => ListingTile(
              listing: l,
              subtitle: [
                '${ratesLabel(l)} · deposit ${money(l.deposit)}',
                if (l.status == ListingStatus.rejected && l.rejectReason.isNotEmpty) 'Rejected: ${l.rejectReason}',
              ].join('\n'),
              onTap: () => _edit(l.id),
              trailing: PopupMenuButton<String>(
                onSelected: (a) => _menu(l, a, reload),
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('Edit')),
                  if (l.status == ListingStatus.active) const PopupMenuItem(value: 'pause', child: Text('Pause')),
                  if (l.status == ListingStatus.paused) const PopupMenuItem(value: 'resume', child: Text('Resume')),
                  if (l.status == ListingStatus.draft || l.status == ListingStatus.rejected)
                    const PopupMenuItem(value: 'submit', child: Text('Send for review')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

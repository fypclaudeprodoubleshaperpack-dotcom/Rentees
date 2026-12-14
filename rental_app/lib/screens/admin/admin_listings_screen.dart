import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';

/// UC-21: approve or reject pending listings, remove listings.
class AdminListingsScreen extends StatefulWidget {
  const AdminListingsScreen({super.key});

  @override
  State<AdminListingsScreen> createState() => _AdminListingsScreenState();
}

class _AdminListingsScreenState extends State<AdminListingsScreen> {
  ListingStatus? _status = ListingStatus.pendingReview;
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: TextField(
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search title or owner'),
          onSubmitted: (v) => setState(() => _search = v.trim()),
        ),
      ),
      FilterChips<ListingStatus>(
        options: {
          ListingStatus.pendingReview: 'Pending review',
          ListingStatus.active: 'Active',
          ListingStatus.paused: 'Paused',
          ListingStatus.rejected: 'Rejected',
          ListingStatus.draft: 'Draft',
          ListingStatus.deleted: 'Removed',
          null: 'All',
        },
        selected: _status,
        onSelected: (s) => setState(() => _status = s),
      ),
      Expanded(
        child: PagedList<Listing>(
          key: ValueKey('$_status$_search'),
          load: (page) => api.admin.listings(status: _status, search: _search, page: page),
          emptyMessage: 'No listings here.',
          itemBuilder: (c, l, reload) => ListingTile(
            listing: l,
            subtitle: '${ratesLabel(l)} · ${l.categoryName} · ${l.owner?.fullName ?? ''} (${l.ownerEmail ?? ''})'
                '${l.flaggedKeywords.isNotEmpty ? '\n⚠ Restricted words: ${l.flaggedKeywords}' : ''}',
            onTap: () async {
              await showDialog(context: c, builder: (_) => _ListingReview(listing: l));
              reload();
            },
          ),
        ),
      ),
    ]);
  }
}

class _ListingReview extends StatelessWidget {
  const _ListingReview({required this.listing});

  final Listing listing;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final l = listing;

    Future<void> act(Future<void> Function() f, String msg) async {
      final ok = await guard(context, () async {
        await f();
        return true;
      });
      if (ok == true && context.mounted) {
        showMessage(context, msg);
        Navigator.pop(context);
      }
    }

    return AlertDialog(
      title: Text(l.title),
      content: SizedBox(
        width: 560,
        child: AsyncView<Listing>(
          load: () => api.listings.get(l.id),
          builder: (c, d, _) => SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (d.images.isNotEmpty)
                SizedBox(
                  height: 140,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (final i in d.images)
                      Padding(padding: const EdgeInsets.only(right: 8), child: NetImage(i.url, width: 180, height: 140)),
                  ]),
                ),
              const SizedBox(height: 8),
              StatusPill(listingStatusLabel(d.status), listingStatusColor(d.status)),
              const SizedBox(height: 8),
              Text('${d.categoryName} · ${conditionLabel(d.condition)} · ${ratesLabel(d)} · deposit ${money(d.deposit)}'),
              Text('Area: ${d.areaText}'),
              if (d.pickupAddress != null) Text('Pickup: ${d.pickupAddress}'),
              Text('Available ${date(d.availableFrom)} – ${d.availableTo == null ? 'open' : date(d.availableTo)}'),
              Text('Owner: ${d.owner?.fullName ?? ''}'),
              if (d.flaggedKeywords.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Restricted words found: ${d.flaggedKeywords}',
                      style: TextStyle(color: Theme.of(c).colorScheme.error)),
                ),
              if (d.rejectReason.isNotEmpty) Text('Reason: ${d.rejectReason}'),
              const Divider(),
              Text(d.description),
              if (d.reviewCount > 0) ...[const SizedBox(height: 8), Stars(d.avgRating ?? 0)],
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        if (l.status != ListingStatus.deleted)
          TextButton(
            onPressed: () async {
              final reason = await askText(context, title: 'Remove listing', label: 'Reason', okLabel: 'Remove', required: true);
              if (reason != null) await act(() => api.admin.removeListing(l.id, reason), 'Listing removed.');
            },
            child: const Text('Remove'),
          ),
        if (l.status == ListingStatus.pendingReview) ...[
          OutlinedButton(
            onPressed: () async {
              final reason = await askText(context, title: 'Reject listing', label: 'Reason for the owner', okLabel: 'Reject',
                  required: true);
              if (reason != null) await act(() => api.admin.rejectListing(l.id, reason), 'Listing rejected.');
            },
            child: const Text('Reject'),
          ),
          FilledButton(
            onPressed: () => act(() => api.admin.approveListing(l.id), 'Listing approved and live.'),
            child: const Text('Approve'),
          ),
        ],
      ],
    );
  }
}

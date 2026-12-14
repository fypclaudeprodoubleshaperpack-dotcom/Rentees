import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../user/listing_form_screen.dart';
import 'booking_request_screen.dart';
import 'report_dialog.dart';
import '../../widgets/map_view.dart';

/// UC-06 step 4: photos, rate, deposit, condition, approximate area,
/// availability, owner and reviews. Book from here.
class ListingDetailScreen extends StatefulWidget {
  const ListingDetailScreen({super.key, required this.listingId});

  final String listingId;

  @override
  State<ListingDetailScreen> createState() => _ListingDetailScreenState();
}

class _ListingDetailScreenState extends State<ListingDetailScreen> {
  int _version = 0;
  bool? _fav;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final isAdmin = context.read<AppState>().user?.isAdmin ?? false;
    return AsyncView<Listing>(
      key: ValueKey(_version),
      load: () => api.listings.get(widget.listingId),
      builder: (context, l, reload) {
        final fav = _fav ?? l.isFavourite;
        final canBook = !l.isOwn && !isAdmin && l.status == ListingStatus.active;
        return Scaffold(
          appBar: AppBar(title: Text(l.title), actions: [
            if (!l.isOwn && !isAdmin)
              IconButton(
                tooltip: fav ? 'Remove from saved' : 'Save',
                icon: Icon(fav ? Icons.favorite : Icons.favorite_border, color: fav ? Colors.redAccent : null),
                onPressed: () async {
                  setState(() => _fav = !fav);
                  final ok = await guard(context, () async {
                    await api.listings.setFavourite(l.id, !fav);
                    return true;
                  });
                  if (ok == null && mounted) setState(() => _fav = fav);
                },
              ),
            if (l.isOwn)
              IconButton(
                tooltip: 'Edit',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => ListingFormScreen(listingId: l.id)));
                  setState(() => _version++);
                },
              ),
            if (!l.isOwn && !isAdmin)
              PopupMenuButton<String>(
                onSelected: (_) => showReportDialog(context, isListing: true, targetId: l.id, name: l.title),
                itemBuilder: (_) => const [PopupMenuItem(value: 'report', child: Text('Report listing'))],
              ),
          ]),
          bottomNavigationBar: canBook
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Row(children: [
                      Expanded(
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${money(l.hourlyRate)} / hour',
                              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                          Text('${money(l.dailyRate)} / day · + ${money(l.deposit)} deposit',
                              style: Theme.of(context).textTheme.bodySmall),
                        ]),
                      ),
                      FilledButton.icon(
                        icon: const Icon(Icons.event_available),
                        label: const Text('Book'),
                        onPressed: () => Navigator.push(
                            context, MaterialPageRoute(builder: (_) => BookingRequestScreen(listing: l))),
                      ),
                    ]),
                  ),
                )
              : null,
          body: RefreshIndicator(
            onRefresh: reload,
            child: ContentWidth(
              maxWidth: 820,
              child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                _Gallery(l),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      StatusPill(l.categoryName, kpiBlue),
                      StatusPill('Condition: ${conditionLabel(l.condition)}', kpiGreen),
                      if (l.status != ListingStatus.active) StatusPill(listingStatusLabel(l.status), listingStatusColor(l.status)),
                    ]),
                    const SizedBox(height: 10),
                    Text(l.title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Row(children: [
                      if (l.avgRating != null) ...[Stars(l.avgRating!), const SizedBox(width: 6)],
                      Text(rating(l.avgRating, l.reviewCount)),
                    ]),
                    const SizedBox(height: 12),
                    _InfoRow(Icons.payments_outlined, '${ratesLabel(l)} · deposit ${money(l.deposit)}'),
                    _InfoRow(Icons.place_outlined, l.pickupAddress ?? '${l.areaText} (approximate; the exact address is shared after payment)'),
                    if ((l.exactLatitude ?? l.latitude) != null && (l.exactLongitude ?? l.longitude) != null) ...[
                      const SizedBox(height: 4),
                      AreaMap(
                        latitude: l.exactLatitude ?? l.latitude!,
                        longitude: l.exactLongitude ?? l.longitude!,
                        exact: l.exactLatitude != null,
                      ),
                      const SizedBox(height: 8),
                    ],
                    _InfoRow(Icons.event_outlined,
                        'Available from ${date(l.availableFrom)}${l.availableTo != null ? ' to ${date(l.availableTo)}' : ''}'),
                    if (l.status == ListingStatus.rejected && l.rejectReason.isNotEmpty)
                      _InfoRow(Icons.info_outline, 'Rejected: ${l.rejectReason}'),
                    const SizedBox(height: 12),
                    Text('About this item', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(l.description),
                    if (l.owner != null) ...[
                      const SizedBox(height: 16),
                      Card(
                        child: ListTile(
                          leading: Avatar(name: l.owner!.fullName, url: l.owner!.photo),
                          title: Text(l.owner!.fullName),
                          subtitle: Text('Owner · ${rating(l.owner!.avgRating, l.owner!.reviewCount)}'),
                        ),
                      ),
                    ],
                  ]),
                ),
                _ListingReviews(listingId: l.id),
                if (!l.isOwn) _Similar(listingId: l.id),
              ]),
            ),
          ),
        );
      },
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ]),
      );
}

class _Gallery extends StatelessWidget {
  const _Gallery(this.l);

  final Listing l;

  @override
  Widget build(BuildContext context) {
    final urls = l.images.map((i) => i.url).toList();
    if (urls.isEmpty) return const AspectRatio(aspectRatio: 16 / 9, child: NetImage(null, radius: 0));
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: PageView(children: [for (final u in urls) NetImage(u, radius: 0)]),
    );
  }
}

class _ListingReviews extends StatelessWidget {
  const _ListingReviews({required this.listingId});

  final String listingId;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return FutureBuilder<Paginated<Review>>(
      future: api.listings.reviews(listingId),
      builder: (c, snap) {
        final reviews = snap.data?.results ?? const <Review>[];
        if (reviews.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SectionTitle('Reviews'),
          for (final r in reviews.take(5)) ReviewTile(r),
        ]);
      },
    );
  }
}

class _Similar extends StatelessWidget {
  const _Similar({required this.listingId});

  final String listingId;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return FutureBuilder<List<Listing>>(
      future: api.listings.similar(listingId),
      builder: (c, snap) {
        final items = snap.data ?? const <Listing>[];
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SectionTitle('Similar items'),
          SizedBox(
            height: 250,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (c, i) => SizedBox(
                width: 180,
                child: ListingCard(
                  listing: items[i],
                  onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => ListingDetailScreen(listingId: items[i].id))),
                ),
              ),
            ),
          ),
        ]);
      },
    );
  }
}

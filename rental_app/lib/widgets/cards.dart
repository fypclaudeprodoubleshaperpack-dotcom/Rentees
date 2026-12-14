import 'package:material_ui/material_ui.dart';

import '../api/rental_api.dart';
import '../util/format.dart';
import 'brand.dart';
import 'common.dart';

/// Grid card for search results and recommendations.
class ListingCard extends StatelessWidget {
  const ListingCard({super.key, required this.listing, required this.onTap, this.onFavourite});

  final Listing listing;
  final VoidCallback onTap;
  final VoidCallback? onFavourite;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = listing;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: Stack(fit: StackFit.expand, children: [
                NetImage(l.cover, radius: 0),
                if (onFavourite != null)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: IconButton.filledTonal(
                      tooltip: l.isFavourite ? 'Remove from saved' : 'Save',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(l.isFavourite ? Icons.favorite : Icons.favorite_border,
                          color: l.isFavourite ? Colors.redAccent : null),
                      onPressed: onFavourite,
                    ),
                  ),
                if (l.matchScore != null && l.matchScore! > 0)
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: StatusPill('${(l.matchScore! * 100).clamp(1, 99).round()}% match', kpiViolet),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text('${money(l.hourlyRate)}/h · ${money(l.dailyRate)}/day', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Row(children: [
                  Icon(Icons.place_outlined, size: 14, color: theme.colorScheme.outline),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Text(
                      l.distanceKm != null ? '${l.distanceKm!.toStringAsFixed(1)} km · ${l.areaText}' : l.areaText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
                    ),
                  ),
                ]),
                const SizedBox(height: 2),
                Row(children: [
                  const Icon(Icons.star_rounded, size: 15, color: kpiAmber),
                  const SizedBox(width: 2),
                  Text(l.avgRating == null ? 'New' : l.avgRating!.toStringAsFixed(1), style: theme.textTheme.bodySmall),
                  const Spacer(),
                  Text(conditionLabel(l.condition), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
                ]),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

/// A row for lists (my items, admin moderation).
class ListingTile extends StatelessWidget {
  const ListingTile({super.key, required this.listing, this.onTap, this.trailing, this.subtitle});

  final Listing listing;
  final VoidCallback? onTap;
  final Widget? trailing;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: ListTile(
          onTap: onTap,
          contentPadding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
          leading: NetImage(listing.cover, width: 60, height: 60),
          title: Text(listing.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(subtitle ?? '${ratesLabel(listing)} · deposit ${money(listing.deposit)}'),
            const SizedBox(height: 4),
            StatusPill(listingStatusLabel(listing.status), listingStatusColor(listing.status)),
          ]),
          trailing: trailing,
        ),
      );
}

class BookingTile extends StatelessWidget {
  const BookingTile({super.key, required this.booking, required this.onTap});

  final Booking booking;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final b = booking;
    final who = b.myRole == 'owner'
        ? 'Renter: ${b.renter.fullName}'
        : b.myRole == 'renter'
            ? 'Owner: ${b.owner.fullName}'
            : '${b.renter.fullName} from ${b.owner.fullName}';
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
        leading: NetImage(b.listing.cover, width: 56, height: 56),
        title: Text(b.listing.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${timeRange(b.startTime, b.endTime)}\n$who'),
          const SizedBox(height: 4),
          StatusPill(bookingStatusLabel(b.status), bookingStatusColor(b.status)),
        ]),
        isThreeLine: true,
        trailing: Text(money(b.total), style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }
}

/// Five stars from a rating.
class Stars extends StatelessWidget {
  const Stars(this.value, {super.key, this.size = 16});

  final double value;
  final double size;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 1; i <= 5; i++)
          Icon(value >= i ? Icons.star_rounded : (value >= i - .5 ? Icons.star_half_rounded : Icons.star_outline_rounded),
              size: size, color: kpiAmber),
      ]);
}

class ReviewTile extends StatelessWidget {
  const ReviewTile(this.review, {super.key});

  final Review review;

  @override
  Widget build(BuildContext context) => ListTile(
        leading: Avatar(name: review.reviewer.fullName, url: review.reviewer.photo),
        title: Row(children: [
          Expanded(child: Text(review.reviewer.fullName)),
          Stars(review.rating.toDouble(), size: 14),
        ]),
        subtitle: Text([if (review.comment.isNotEmpty) review.comment, date(review.createdAt)].join('\n')),
      );
}

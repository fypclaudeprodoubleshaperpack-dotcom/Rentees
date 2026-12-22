// Small widgets and helpers used on many screens.

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'models.dart';
import 'providers.dart';

const green = Color(0xFF176B52);   // buttons and icons
const ink = Color(0xFF12291F);     // dark text
const muted = Color(0xFF5A6B63);   // less important text
const line = Color(0xFFDDE5E1);    // thin borders
const tint = Color(0xFFE6F2ED);    // light green behind the header and icons

// ---------- text helpers ----------

String pkr(num value) {
  final whole = value.round().toString();
  final withCommas = whole.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');
  return 'PKR $withCommas';
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "2026-12-20" -> "20 Dec 2026"
String niceDate(String iso) {
  final d = DateTime.parse(iso);
  return '${d.day} ${_months[d.month - 1]} ${d.year}';
}

/// DateTime -> "2026-12-20" (the format the server uses)
String isoDate(DateTime d) => d.toIso8601String().substring(0, 10);

void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

/// Runs a server call, shows an error if it fails. Returns true when it worked.
Future<bool> tryCall(BuildContext context, Future Function() action, {String? done}) async {
  try {
    await action();
    if (done != null && context.mounted) showMessage(context, done);
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, errorText(e));
    return false;
  }
}

// ---------- loading and errors ----------

class Loading extends StatelessWidget {
  const Loading({super.key});
  @override
  Widget build(BuildContext context) => const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
}

class ErrorBox extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;
  const ErrorBox(this.error, this.onRetry, {super.key});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off, size: 48, color: Colors.grey),
            const SizedBox(height: 8),
            Text(errorText(error), textAlign: TextAlign.center),
            TextButton(onPressed: onRetry, child: const Text('Try again')),
          ]),
        ),
      );
}

class EmptyText extends StatelessWidget {
  final String text;
  const EmptyText(this.text, {super.key});
  @override
  Widget build(BuildContext context) =>
      Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(text, textAlign: TextAlign.center)));
}

// ---------- pictures ----------

class Photo extends StatelessWidget {
  final String? path;
  final double? width, height;
  const Photo(this.path, {this.width, this.height, super.key});

  @override
  Widget build(BuildContext context) {
    final empty = Container(width: width, height: height, color: Colors.grey.shade200,
        child: const Icon(Icons.handyman, color: Colors.grey));
    if (path == null) return empty;
    return Image.network(api.photo(path!), width: width, height: height, fit: BoxFit.cover,
        errorBuilder: (context, error, stack) => empty);
  }
}

class Stars extends StatelessWidget {
  final double? rating;
  const Stars(this.rating, {super.key});
  @override
  Widget build(BuildContext context) {
    if (rating == null) return const Text('No reviews', style: TextStyle(color: muted, fontSize: 12));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.star, color: Colors.amber, size: 16),
      Text(' ${rating!.toStringAsFixed(1)}', style: const TextStyle(fontSize: 12, color: ink)),
    ]);
  }
}

// ---------- listing card ----------

class ListingCard extends ConsumerWidget {
  final Listing item;
  const ListingCard(this.item, {super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const titleStyle = TextStyle(fontSize: 14, height: 1.3, color: ink);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/listing/${item.id}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Stack(children: [
            AspectRatio(aspectRatio: 4 / 3, child: Photo(item.images.isEmpty ? null : item.images.first, width: double.infinity)),
            if (item.ownerId != ref.watch(sessionProvider)?.id) Positioned(top: 4, right: 4, child: HeartButton(item.id)),
          ]),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PriceText(item.dailyRate, size: 16),
              const SizedBox(height: 4),
              // always two lines high, so all cards in a row have the same height
              SizedBox(
                height: MediaQuery.textScalerOf(context).scale(14) * 1.3 * 2,
                child: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: titleStyle),
              ),
              const SizedBox(height: 4),
              Text(item.areaText, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 12)),
              const SizedBox(height: 4),
              Row(children: [
                Stars(item.rating),
                const Spacer(),
                if (item.distanceKm != null) Text('${item.distanceKm} km', style: const TextStyle(color: muted, fontSize: 12)),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// "PKR 900 / day"
class PriceText extends StatelessWidget {
  final double price;
  final double size;
  const PriceText(this.price, {this.size = 16, super.key});

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(children: [
          TextSpan(text: pkr(price), style: TextStyle(fontSize: size, fontWeight: FontWeight.w800, color: ink)),
          TextSpan(text: ' / day', style: TextStyle(fontSize: size * 0.75, color: muted)),
        ]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
}

/// Adds an item to the favourites or removes it.
class HeartButton extends ConsumerWidget {
  final String listingId;
  const HeartButton(this.listingId, {super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = (ref.watch(favouritesProvider).value ?? []).any((l) => l.id == listingId);
    return IconButton(
      tooltip: on ? 'Remove from favourites' : 'Add to favourites',
      style: IconButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: 0.92)),
      iconSize: 20,
      icon: Icon(on ? Icons.favorite : Icons.favorite_border, color: on ? Colors.red : ink),
      onPressed: () async {
        await tryCall(context, () => api.setFavourite(listingId, !on));
        ref.invalidate(favouritesProvider);
      },
    );
  }
}

class SectionTitle extends StatelessWidget {
  final String text;
  const SectionTitle(this.text, {super.key});
  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: ink));
}

/// A wide card: photo on the left, text on the right (bookings and my listings).
class ItemRow extends StatelessWidget {
  final Listing item;
  final String status;
  final List<Widget> lines;
  final List<Widget> actions;
  final VoidCallback onTap;
  const ItemRow(this.item, {required this.status, required this.lines, required this.onTap, this.actions = const [], super.key});

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Photo(item.images.isEmpty ? null : item.images.first, width: 92, height: 92),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [
                  StatusChip(status),
                  Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: ink)),
                  ...lines,
                ]),
              ),
            ]),
            if (actions.isNotEmpty) Row(mainAxisAlignment: MainAxisAlignment.end, children: actions),
          ]),
        ),
      ),
    );
  }
}

// ---------- status ----------

const statusText = {
  'requested': 'Waiting for owner',
  'approved': 'Approved - pay now',
  'confirmed': 'Paid',
  'active': 'With renter',
  'returned': 'Returned',
  'disputed': 'In dispute',
  'completed': 'Completed',
  'rejected': 'Rejected',
  'cancelled': 'Cancelled',
  'expired': 'Expired',
  'pending_review': 'Waiting for admin',
  'paused': 'Paused',
};

class StatusChip extends StatelessWidget {
  final String status;
  const StatusChip(this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    final bad = ['rejected', 'cancelled', 'expired', 'disputed'].contains(status);
    final good = ['confirmed', 'active', 'completed'].contains(status);
    final color = bad ? Colors.red : good ? green : Colors.orange.shade800;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
      child: Text(statusText[status] ?? status, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

// ---------- maps (OpenStreetMap) ----------

TileLayer osmTiles() => TileLayer(
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      userAgentPackageName: 'com.rentalapp.rentease',
    );

/// A small map with a circle around the approximate place (the exact address stays hidden).
class AreaMap extends StatelessWidget {
  final double lat, lng;
  final bool exact;
  const AreaMap(this.lat, this.lng, {this.exact = false, super.key});

  @override
  Widget build(BuildContext context) {
    final point = LatLng(lat, lng);
    return SizedBox(
      height: 180,
      child: FlutterMap(
        options: MapOptions(initialCenter: point, initialZoom: 14),
        children: [
          osmTiles(),
          if (exact)
            MarkerLayer(markers: [Marker(point: point, child: const Icon(Icons.location_pin, color: Colors.red, size: 36))])
          else
            CircleLayer(circles: [
              CircleMarker(point: point, radius: 700, useRadiusInMeter: true,
                  color: green.withValues(alpha: 0.2), borderColor: green, borderStrokeWidth: 2),
            ]),
        ],
      ),
    );
  }
}

/// Full screen map: tap to choose a place. Returns a LatLng.
class MapPicker extends StatefulWidget {
  final LatLng start;
  const MapPicker(this.start, {super.key});
  @override
  State<MapPicker> createState() => _MapPickerState();
}

class _MapPickerState extends State<MapPicker> {
  late LatLng picked = widget.start;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tap to choose the place'), actions: [
        TextButton(onPressed: () => Navigator.pop(context, picked), child: const Text('Done')),
      ]),
      body: FlutterMap(
        options: MapOptions(initialCenter: widget.start, initialZoom: 14,
            onTap: (tap, point) => setState(() => picked = point)),
        children: [
          osmTiles(),
          MarkerLayer(markers: [Marker(point: picked, child: const Icon(Icons.location_pin, color: Colors.red, size: 40))]),
        ],
      ),
    );
  }
}

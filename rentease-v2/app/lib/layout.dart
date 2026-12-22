// The page layout: header, search box, category tiles, rows and grids of items.
//
// The same screens work on a phone and on a computer:
// - phone: search on top and the five tabs at the bottom
// - wide window (900+): one header on top with the search box and the same five tabs

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'providers.dart';
import 'widgets.dart';

bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 900;

/// Space left and right of the page, so the content is never wider than [max].
double sides(BuildContext context, {double max = 1200}) {
  final width = MediaQuery.sizeOf(context).width;
  return math.max(width < 600 ? 12 : 24, (width - max) / 2);
}

/// Padding for a simple page (forms and lists) that stays narrow on a computer.
EdgeInsets pagePadding(BuildContext context, {double max = 720}) =>
    EdgeInsets.fromLTRB(sides(context, max: max), 16, sides(context, max: max), 40);

/// Opens the Search tab with these words or this category.
void openSearch(BuildContext context, WidgetRef ref, {String q = '', int? category}) {
  ref.read(searchRequestProvider.notifier).open(q, category);
  openTab(context, ref, 1);
}

/// Shows one of the five tabs: 0 Home, 1 Search, 2 Bookings, 3 Alerts, 4 Profile.
void openTab(BuildContext context, WidgetRef ref, int tab) {
  ref.read(tabProvider.notifier).open(tab);
  ref.invalidate(unreadProvider);
  if (tab == 2) ref.invalidate(myBookingsProvider);
  if (tab == 3) ref.invalidate(notificationsProvider);
  context.go('/');
}

// ---------- header parts ----------

class Brand extends StatelessWidget {
  const Brand({super.key});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.asset('assets/logo.png', width: 34, height: 34)),
        const SizedBox(width: 8),
        const Text('RentEase', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: ink)),
      ]);
}

/// The user's main address. Tap to change it.
class PlaceButton extends ConsumerWidget {
  const PlaceButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(addressesProvider).value ?? [];
    final main = list.where((a) => a['is_default'] == true).firstOrNull ?? list.firstOrNull;
    return TextButton.icon(
      onPressed: () => context.push('/addresses'),
      style: TextButton.styleFrom(foregroundColor: ink, padding: const EdgeInsets.symmetric(horizontal: 8)),
      icon: const Icon(Icons.location_on, color: green, size: 20),
      label: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: Text(main == null ? 'Gujrat' : '${main['label']}', maxLines: 1, overflow: TextOverflow.ellipsis)),
        const Icon(Icons.expand_more, size: 20),
      ]),
    );
  }
}

InputDecoration searchDecoration(String hint, {Widget? suffix}) => InputDecoration(
      hintText: hint,
      hintMaxLines: 1,
      prefixIcon: const Icon(Icons.search),
      suffixIcon: suffix,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    );

/// The header of wide windows: brand, place, search, menu, and the category links.
class SiteHeader extends ConsumerStatefulWidget {
  final int? tab;   // the open tab, to colour its button
  const SiteHeader({this.tab, super.key});
  @override
  ConsumerState<SiteHeader> createState() => _SiteHeaderState();
}

class _SiteHeaderState extends ConsumerState<SiteHeader> {
  final text = TextEditingController();

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final unread = ref.watch(unreadProvider).value ?? 0;
    final categories = ref.watch(categoriesProvider).value ?? [];
    void submit() => openSearch(context, ref, q: text.text.trim());
    ref.listen(searchRequestProvider, (_, request) => text.text = request.q);

    Widget tabButton(int tab, IconData icon, String label, {int badge = 0}) => IconButton(
          tooltip: label,
          color: widget.tab == tab ? green : ink,
          onPressed: () => openTab(context, ref, tab),
          icon: Badge(isLabelVisible: badge > 0, label: Text('$badge'), child: Icon(icon)),
        );

    return Material(
      color: Colors.white,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          color: tint,
          padding: EdgeInsets.symmetric(horizontal: sides(context), vertical: 12),
          child: Row(children: [
            InkWell(onTap: () => openTab(context, ref, 0), child: const Brand()),
            const SizedBox(width: 12),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 170), child: const PlaceButton()),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: text,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => submit(),
                decoration: searchDecoration('Find drills, ladders, cameras and more',
                    suffix: IconButton(tooltip: 'Search', icon: const Icon(Icons.arrow_forward, color: green), onPressed: submit)),
              ),
            ),
            const SizedBox(width: 12),
            tabButton(0, Icons.home_outlined, 'Home'),
            tabButton(1, Icons.search, 'Search'),
            tabButton(2, Icons.event_note_outlined, 'Bookings'),
            tabButton(3, Icons.notifications_none, 'Alerts', badge: unread),
            tabButton(4, Icons.person_outline, 'Profile'),
            const SizedBox(width: 8),
            FilledButton.icon(onPressed: () => context.push('/sell'), icon: const Icon(Icons.add), label: const Text('List an item')),
          ]),
        ),
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: sides(context) - 12),
            children: [
              for (final c in [{'category_id': null, 'name': 'All items'}, ...categories])
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: ink, padding: const EdgeInsets.symmetric(horizontal: 12)),
                  onPressed: () => openSearch(context, ref, category: c['category_id']),
                  child: Text(c['name']),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
      ]),
    );
  }
}

// ---------- categories ----------

IconData categoryIcon(String name) {
  final n = name.toLowerCase();

  if (n.contains('hand tool')) return Icons.handyman_outlined;
  if (n.contains('garden')) return Icons.grass;
  if (n.contains('clean')) return Icons.cleaning_services_outlined;
  if (n.contains('generator')) return Icons.bolt_outlined;
  if (n.contains('ladder')) return Icons.stairs_outlined;
  if (n.contains('camera')) return Icons.photo_camera_outlined;
  if (n.contains('event')) return Icons.celebration_outlined;
  return Icons.category_outlined;
}

/// Square tiles, 4 in a row on a phone and all in one row on a computer.
class CategoryTiles extends ConsumerWidget {
  const CategoryTiles({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories = ref.watch(categoriesProvider).value ?? [];
    return LayoutBuilder(builder: (context, box) {
      final perRow = box.maxWidth < 760 ? 4 : math.max(8, math.min(10, categories.length));
      return Wrap(runSpacing: 12, children: [
        for (final c in categories)
          SizedBox(
            width: box.maxWidth / perRow,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => openSearch(context, ref, category: c['category_id']),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Column(children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(12)),
                    child: Icon(categoryIcon(c['name']), color: green, size: 32),
                  ),
                  const SizedBox(height: 6),
                  Text(c['name'], maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12, height: 1.2, color: ink)),
                ]),
              ),
            ),
          ),
      ]);
    });
  }
}

// ---------- groups of items ----------

int _columns(double width) => width < 600 ? 2 : width < 840 ? 3 : width < 1100 ? 4 : 5;

/// All items in a grid.
class ListingGrid extends StatelessWidget {
  final List<Listing> items;
  final bool oneRow;
  const ListingGrid(this.items, {this.oneRow = false, super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      const gap = 12.0;
      final columns = _columns(box.maxWidth);
      final width = ((box.maxWidth - gap * (columns - 1)) / columns).floorToDouble();
      return Wrap(spacing: gap, runSpacing: gap, children: [
        for (final item in oneRow ? items.take(columns) : items) SizedBox(width: width, child: ListingCard(item)),
      ]);
    });
  }
}

/// A title with "View more" and one row of items. On a phone the row slides sideways.
class ListingShelf extends StatelessWidget {
  final String title;
  final List<Listing> items;
  final VoidCallback? onMore;
  const ListingShelf(this.title, this.items, {this.onMore, super.key});

  @override
  Widget build(BuildContext context) {
    final side = sides(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: side),
          child: SizedBox(
            height: 48,
            child: Row(children: [
              Expanded(child: SectionTitle(title)),
              if (onMore != null) TextButton(onPressed: onMore, child: const Text('View more')),
            ]),
          ),
        ),
        if (MediaQuery.sizeOf(context).width < 600)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: side),
            child: Row(spacing: 10, children: [for (final item in items) SizedBox(width: 164, child: ListingCard(item))]),
          )
        else
          Padding(padding: EdgeInsets.symmetric(horizontal: side), child: ListingGrid(items, oneRow: true)),
      ]),
    );
  }
}

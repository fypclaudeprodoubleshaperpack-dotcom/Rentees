// Search (UC-06, UC-07) and item details (FR-05.6).

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../layout.dart';
import '../models.dart';
import '../providers.dart';
import '../widgets.dart';

// ---------- Search tab ----------

class SearchTab extends ConsumerStatefulWidget {
  const SearchTab({super.key});
  @override
  ConsumerState<SearchTab> createState() => _SearchTabState();
}

class _SearchTabState extends ConsumerState<SearchTab> {
  final text = TextEditingController();
  bool smart = true;          // AI search on or off
  bool showMap = false;
  Future<List<Listing>>? results;

  // filters
  int? categoryId;
  String? condition;
  double? minPrice, maxPrice, minRating, maxKm;
  DateTimeRange? dates;
  String sort = 'newest';

  @override
  void initState() {
    super.initState();
    search();
  }

  Future<void> search() async {
    final place = await ref.read(myPlaceProvider.future);
    if (!mounted) return;
    setState(() {
      results = api.search({
        'q': text.text.trim(),
        'smart': smart,
        'category_id': categoryId,
        'condition': condition,
        'min_price': minPrice,
        'max_price': maxPrice,
        'min_rating': minRating,
        'max_km': maxKm,
        'lat': place.$1,
        'lng': place.$2,
        'start': dates == null ? null : isoDate(dates!.start),
        'end': dates == null ? null : isoDate(dates!.end),
        'sort': sort,
      });
    });
  }

  int clears = 0;   // makes new input boxes after "Clear"

  int get filterCount => [categoryId, condition, minPrice, maxPrice, minRating, maxKm, dates].where((f) => f != null).length;

  void clearFilters() {
    categoryId = condition = minPrice = maxPrice = minRating = maxKm = dates = null;
    clears++;
  }

  /// The filter boxes. [update] redraws the place they are shown in (side panel or bottom sheet).
  Widget filterFields(BuildContext context, void Function(VoidCallback) update, VoidCallback onShow) {
    final categories = ref.read(categoriesProvider).value ?? [];
    return Column(
      key: ValueKey('$clears ${categories.length}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Row(children: [
          const Expanded(child: SectionTitle('Filters')),
          TextButton(onPressed: () => update(clearFilters), child: const Text('Clear')),
        ]),
        DropdownButtonFormField<int?>(
          initialValue: categoryId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Category'),
          items: [
            const DropdownMenuItem(value: null, child: Text('All categories')),
            for (final c in categories)
              DropdownMenuItem(value: c['category_id'] as int, child: Text(c['name'], overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => update(() => categoryId = v),
        ),
        DropdownButtonFormField<String?>(
          initialValue: condition,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Condition'),
          items: const [
            DropdownMenuItem(value: null, child: Text('Any')),
            DropdownMenuItem(value: 'new', child: Text('New')),
            DropdownMenuItem(value: 'good', child: Text('Good')),
            DropdownMenuItem(value: 'fair', child: Text('Fair')),
          ],
          onChanged: (v) => update(() => condition = v),
        ),
        Row(spacing: 12, children: [
          Expanded(child: _number('Min price', minPrice, (v) => minPrice = v)),
          Expanded(child: _number('Max price', maxPrice, (v) => maxPrice = v)),
        ]),
        Row(spacing: 12, children: [
          Expanded(child: _number('Rating 1-5', minRating, (v) => minRating = v)),
          Expanded(child: _number('Within km', maxKm, (v) => maxKm = v)),
        ]),
        OutlinedButton.icon(
          icon: const Icon(Icons.date_range),
          label: Text(dates == null ? 'Any dates' : '${niceDate(isoDate(dates!.start))} - ${niceDate(isoDate(dates!.end))}'),
          onPressed: () async {
            final picked = await showDateRangePicker(
                context: context, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)));
            if (picked != null) update(() => dates = picked);
          },
        ),
        FilledButton(onPressed: onShow, child: const Text('Show results')),
      ],
    );
  }

  Widget _number(String label, double? value, void Function(double?) save) => TextFormField(
        initialValue: value == null ? '' : value.toString().replaceFirst(RegExp(r'\.0$'), ''),
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: label),
        onChanged: (v) => save(double.tryParse(v)),
      );

  Future<void> openFilters() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 16),
          child: filterFields(context, update, () => Navigator.pop(context)),
        ),
      ),
    );
    search();
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(categoriesProvider);
    // another page asked for a search (header, category tile, "View more")
    ref.listen(searchRequestProvider, (_, request) {
      text.text = request.q;
      clearFilters();
      categoryId = request.category;
      search();
    });
    final wide = isWide(context);
    final side = sides(context);

    final smartChip = Tooltip(
      message: 'Finds items by meaning, not only exact words',
      child: FilterChip(
        avatar: smart ? null : const Icon(Icons.auto_awesome, size: 18),
        label: const Text('Smart search (AI)'),
        selected: smart,
        onSelected: (v) {
          smart = v;
          search();
        },
      ),
    );
    final mapChip = ActionChip(
      avatar: Icon(showMap ? Icons.grid_view : Icons.map_outlined, size: 18),
      label: Text(showMap ? 'List' : 'Map'),
      onPressed: () => setState(() => showMap = !showMap),
    );

    final resultList = FutureBuilder<List<Listing>>(
      future: results,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Loading();
        if (snap.hasError) return ErrorBox(snap.error!, search);
        final items = snap.data!;
        return Column(children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: wide ? 0 : side),
            child: SizedBox(
              height: 52,
              child: Row(children: [
                Expanded(
                  child: Text('${items.length} ${items.length == 1 ? 'item' : 'items'}',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: ink)),
                ),
                if (wide) ...[smartChip, const SizedBox(width: 8), mapChip, const SizedBox(width: 16)],
                // with search words the server puts the best match first
                if (text.text.trim().isNotEmpty)
                  const Text('Best match first', style: TextStyle(color: muted))
                else
                  DropdownButton<String>(
                    value: sort,
                    underline: const SizedBox(),
                    items: const [
                      DropdownMenuItem(value: 'newest', child: Text('Newest')),
                      DropdownMenuItem(value: 'distance', child: Text('Nearest')),
                      DropdownMenuItem(value: 'price', child: Text('Lowest price')),
                      DropdownMenuItem(value: 'rating', child: Text('Best rating')),
                    ],
                    onChanged: (v) {
                      sort = v!;
                      search();
                    },
                  ),
              ]),
            ),
          ),
          Expanded(
            child: items.isEmpty
                ? const EmptyText('Nothing found. Try other words or fewer filters.')
                : showMap
                    ? _ResultsMap(items)
                    : RefreshIndicator(
                        onRefresh: search,
                        child: ListView(
                          padding: EdgeInsets.fromLTRB(wide ? 0 : side, 0, wide ? 0 : side, 32),
                          children: [ListingGrid(items)],
                        ),
                      ),
          ),
        ]);
      },
    );

    if (wide) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: side),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 250,
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: filterFields(context, setState, search),
            ),
          ),
          const SizedBox(width: 28),
          Expanded(child: resultList),
        ]),
      );
    }
    return Column(children: [
      Container(
        color: tint,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(side, 12, side, 12),
            child: TextField(
              controller: text,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => search(),
              decoration: searchDecoration(smart ? 'e.g. "something to cut wood"' : 'Item name',
                  suffix: IconButton(tooltip: 'Search', icon: const Icon(Icons.arrow_forward, color: green), onPressed: search)),
            ),
          ),
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(side, 8, side, 0),
          child: Row(spacing: 8, children: [
            ActionChip(
              avatar: const Icon(Icons.tune, size: 18),
              label: Text(filterCount == 0 ? 'Filters' : 'Filters ($filterCount)'),
              onPressed: openFilters,
            ),
            smartChip,
            mapChip,
          ]),
        ),
      ),
      Expanded(child: resultList),
    ]);
  }
}

/// Search results on a map (FR-05.5). Tap a pin to open the item.
class _ResultsMap extends StatelessWidget {
  final List<Listing> items;
  const _ResultsMap(this.items);

  @override
  Widget build(BuildContext context) {
    return FlutterMap(
      options: MapOptions(initialCenter: LatLng(items.first.lat, items.first.lng), initialZoom: 13),
      children: [
        osmTiles(),
        MarkerLayer(markers: [
          for (final item in items)
            Marker(
              point: LatLng(item.lat, item.lng),
              width: 90,
              height: 46,
              child: GestureDetector(
                onTap: () => context.push('/listing/${item.id}'),
                child: Column(children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    color: Colors.white,
                    child: Text(pkr(item.dailyRate), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                  const Icon(Icons.location_pin, color: green, size: 28),
                ]),
              ),
            ),
        ]),
      ],
    );
  }
}

// ---------- Item details ----------

class ListingScreen extends ConsumerWidget {
  final String id;
  const ListingScreen(this.id, {super.key});

  Future<void> report(BuildContext context) async {
    final reason = TextEditingController();
    final send = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Report this listing'),
        content: TextField(controller: reason, maxLines: 3, decoration: const InputDecoration(hintText: 'What is wrong?')),
        actions: [FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Send report'))],
      ),
    );
    if (send == true && context.mounted) {
      await tryCall(context, () => api.report('listing', id, reason.text), done: 'Report sent to the admin.');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(listingProvider(id));
    return data.when(
      loading: () => Scaffold(appBar: AppBar(), body: const Loading()),
      error: (e, _) => Scaffold(appBar: AppBar(), body: ErrorBox(e, () => ref.invalidate(listingProvider(id)))),
      data: (item) => isWide(context) ? _widePage(context, ref, item) : _phonePage(context, ref, item),
    );
  }

  // ----- the two layouts -----

  Widget _phonePage(BuildContext context, WidgetRef ref, Listing item) => Scaffold(
        appBar: AppBar(title: Text(item.title), actions: [
          if (!item.isMine) HeartButton(id),
          if (!item.isMine) IconButton(tooltip: 'Report', icon: const Icon(Icons.flag_outlined), onPressed: () => report(context)),
        ]),
        body: ListView(children: [
          SizedBox(height: MediaQuery.sizeOf(context).width * 0.7, child: Gallery(item.images)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ..._titleAndPrice(item),
              const Divider(height: 32),
              ..._details(item),
              const Divider(height: 32),
              _owner(item),
              const Divider(height: 32),
              ..._location(item),
              const Divider(height: 32),
              ..._availability(item),
              const Divider(height: 32),
              ..._reviews(item),
            ]),
          ),
        ]),
        bottomNavigationBar: DecoratedBox(
          decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: line))),
          child: SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: _mainButton(context, item))),
        ),
      );

  Widget _widePage(BuildContext context, WidgetRef ref, Listing item) => Scaffold(
        body: Column(children: [
          const SiteHeader(),
          Expanded(
            child: ListView(padding: EdgeInsets.fromLTRB(sides(context), 8, sides(context), 40), children: [
              Row(children: [
                if (context.canPop())
                  TextButton.icon(onPressed: () => context.pop(), icon: const Icon(Icons.arrow_back, size: 18), label: const Text('Back')),
                TextButton(onPressed: () => openSearch(context, ref, category: item.categoryId), child: Text(item.category)),
              ]),
              const SizedBox(height: 8),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ClipRRect(borderRadius: BorderRadius.circular(10), child: SizedBox(height: 420, child: Gallery(item.images))),
                    const SizedBox(height: 24),
                    ..._details(item),
                    const Divider(height: 40),
                    ..._location(item),
                    const Divider(height: 40),
                    ..._reviews(item),
                  ]),
                ),
                const SizedBox(width: 24),
                SizedBox(
                  width: 340,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
                    _box([
                      ..._titleAndPrice(item),
                      const SizedBox(height: 16),
                      SizedBox(width: double.infinity, child: _mainButton(context, item)),
                      if (!item.isMine)
                        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                          HeartButton(id),
                          TextButton.icon(
                              onPressed: () => report(context), icon: const Icon(Icons.flag_outlined, size: 18), label: const Text('Report')),
                        ]),
                    ]),
                    _box([_owner(item)]),
                    _box(_availability(item)),
                  ]),
                ),
              ]),
            ]),
          ),
        ]),
      );

  Widget _box(List<Widget> children) => Card(
      child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children)));

  // ----- the parts of the page, used by both layouts -----

  Widget _mainButton(BuildContext context, Listing item) => item.isMine
      ? OutlinedButton(onPressed: () => context.push('/sell/$id'), child: const Text('Edit my listing'))
      : FilledButton(onPressed: () => context.push('/listing/$id/book'), child: const Text('Choose dates and book'));

  List<Widget> _titleAndPrice(Listing item) => [
        PriceText(item.dailyRate, size: 26),
        const SizedBox(height: 4),
        Text(item.title, style: const TextStyle(fontSize: 18, color: ink)),
        const SizedBox(height: 8),
        Row(children: [
          const Icon(Icons.location_on_outlined, size: 16, color: muted),
          const SizedBox(width: 4),
          Expanded(child: Text(item.areaText, style: const TextStyle(color: muted))),
          Stars(item.rating),
        ]),
      ];

  List<Widget> _details(Listing item) {
    Widget fact(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            SizedBox(width: 150, child: Text(label, style: const TextStyle(color: muted))),
            Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w600, color: ink))),
          ]),
        );
    return [
      const SectionTitle('Details'),
      const SizedBox(height: 6),
      fact('Category', item.category),
      fact('Condition', '${item.condition[0].toUpperCase()}${item.condition.substring(1)}'),
      fact('Refundable deposit', pkr(item.deposit)),
      const SizedBox(height: 18),
      const SectionTitle('Description'),
      const SizedBox(height: 6),
      Text(item.description, style: const TextStyle(height: 1.5)),
    ];
  }

  Widget _owner(Listing item) => Row(children: [
        const CircleAvatar(radius: 24, backgroundColor: tint, child: Icon(Icons.person, color: green)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Owner', style: TextStyle(color: muted, fontSize: 12)),
            Text(item.ownerName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: ink)),
          ]),
        ),
        Stars(item.ownerRating),
      ]);

  List<Widget> _location(Listing item) => [
        const SectionTitle('Pickup area'),
        const SizedBox(height: 6),
        Text(item.areaText),
        const Text('The exact address is shared after payment.', style: TextStyle(color: muted)),
        const SizedBox(height: 10),
        ClipRRect(borderRadius: BorderRadius.circular(10), child: AreaMap(item.lat, item.lng)),
      ];

  List<Widget> _availability(Listing item) => [
        const SectionTitle('Availability'),
        const SizedBox(height: 6),
        Text('From ${niceDate(item.availableFrom)}${item.availableTo != null ? ' to ${niceDate(item.availableTo!)}' : ''}'),
        for (final b in [...item.busyDates, ...item.blocks])
          Text('Not free: ${niceDate(b['start'])} - ${niceDate(b['end'])}', style: const TextStyle(color: Colors.red)),
      ];

  List<Widget> _reviews(Listing item) => [
        SectionTitle('Reviews (${item.reviews.length})'),
        const SizedBox(height: 6),
        if (item.reviews.isEmpty) const Text('No reviews yet.', style: TextStyle(color: muted)),
        for (final r in item.reviews)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Stars((r['rating'] as num).toDouble()),
            title: Text(r['comment'] ?? ''),
            subtitle: Text('${r['reviewer']} · ${niceDate(r['date'])}'),
          ),
      ];
}

/// The photos of an item: slide, or use the arrows.
class Gallery extends StatefulWidget {
  final List<String> images;
  const Gallery(this.images, {super.key});
  @override
  State<Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<Gallery> {
  final pages = PageController();
  int page = 0;

  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  Widget arrow(IconData icon, String label, int to) => IconButton.filledTonal(
        tooltip: label,
        icon: Icon(icon),
        onPressed: to < 0 || to >= widget.images.length
            ? null
            : () => pages.animateToPage(to, duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
      );

  @override
  Widget build(BuildContext context) {
    final count = widget.images.length;
    if (count == 0) return const Photo(null, width: double.infinity);
    return Stack(fit: StackFit.expand, children: [
      PageView(controller: pages, onPageChanged: (i) => setState(() => page = i), children: [for (final p in widget.images) Photo(p)]),
      if (count > 1) ...[
        Align(alignment: Alignment.centerLeft, child: arrow(Icons.chevron_left, 'Previous photo', page - 1)),
        Align(alignment: Alignment.centerRight, child: arrow(Icons.chevron_right, 'Next photo', page + 1)),
        Positioned(
          right: 12,
          bottom: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
            child: Text('${page + 1} / $count', style: const TextStyle(color: Colors.white, fontSize: 12)),
          ),
        ),
      ],
    ]);
  }
}

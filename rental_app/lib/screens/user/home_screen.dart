import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../shared/listing_detail_screen.dart';

/// Home tab: keyword or AI search with filters (UC-06, UC-07),
/// recommendations (UC-08) and categories.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _search = TextEditingController();
  ListingQuery _query = const ListingQuery();
  List<Category> _categories = [];
  Address? _home;
  Timer? _debounce;

  // results
  final _items = <Listing>[];
  int _page = 0;
  bool _hasMore = true;
  bool _loading = false;
  Object? _error;
  String _mode = 'none';
  int _generation = 0;
  Recommendations? _recs;

  bool get _searching => _query.q.trim().isNotEmpty || _query.hasFilters;

  @override
  void initState() {
    super.initState();
    final api = apiOf(context);
    api.listings.categories().then((c) {
      if (mounted) setState(() => _categories = c.where((x) => !x.isProhibited).toList());
    }, onError: (_) {});
    api.auth.addresses().then((a) {
      final home = a.where((x) => x.isDefault && x.latitude != null).firstOrNull;
      if (mounted) setState(() => _home = home);
    }, onError: (_) {});
    _loadRecs();
    _reload();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadRecs() async {
    try {
      final r = await apiOf(context).listings.recommended(limit: 10);
      if (mounted) setState(() => _recs = r);
    } catch (_) {
      // recommendations are optional
    }
  }

  Future<void> _reload() async {
    _generation++;
    setState(() {
      _items.clear();
      _page = 0;
      _hasMore = true;
      _error = null;
    });
    await _more();
  }

  Future<void> _more() async {
    if (_loading || !_hasMore) return;
    final gen = _generation;
    setState(() => _loading = true);
    try {
      final p = await apiOf(context).listings.search(_query, page: _page + 1);
      if (!mounted || gen != _generation) return;
      setState(() {
        _items.addAll(p.results);
        _page++;
        _hasMore = p.hasMore;
        _mode = p.extra['search_mode'] as String? ?? 'none';
      });
    } catch (e) {
      if (mounted && gen == _generation) setState(() => _error = e);
    } finally {
      if (mounted && gen == _generation) setState(() => _loading = false);
    }
  }

  void _setQuery(ListingQuery q) {
    setState(() => _query = q);
    _reload();
  }

  void _onSearchChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () => _setQuery(_query.copyWith(q: text)));
  }

  Future<void> _toggleFavourite(Listing l, void Function(Listing) replace) async {
    replace(l.copyWith(isFavourite: !l.isFavourite));
    final ok = await guard(context, () async {
      await apiOf(context).listings.setFavourite(l.id, !l.isFavourite);
      return true;
    });
    if (ok == null) replace(l);
  }

  void _open(Listing l) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ListingDetailScreen(listingId: l.id)));
    _loadRecs();
  }

  Future<void> _filters() async {
    final q = await showModalBottomSheet<ListingQuery>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _FilterSheet(query: _query, categories: _categories, home: _home),
    );
    if (q != null) _setQuery(q);
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AppState>().user;
    final ai = _query.mode == SearchMode.ai;
    final width = MediaQuery.sizeOf(context).width;
    final columns = (width / 230).floor().clamp(2, 6);

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.pixels > n.metrics.maxScrollExtent - 500) _more();
        return false;
      },
      child: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([_reload(), _loadRecs()]);
        },
        child: CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: BrandHeader(
              panel: 'Rent & share',
              title: '${timeGreeting()}, ${firstName(user?.fullName)}',
              subtitle: ai
                  ? 'Describe what you need in your own words, e.g. "something to make holes in a wall".'
                  : 'Find items near you and rent them by the day.',
              bottom: Column(children: [
                TextField(
                  controller: _search,
                  onChanged: _onSearchChanged,
                  onSubmitted: (t) => _setQuery(_query.copyWith(q: t)),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: ai ? 'Describe what you need…' : 'Search drills, generators, ladders…',
                    prefixIcon: Icon(ai ? Icons.auto_awesome : Icons.search),
                    suffixIcon: IconButton(
                      tooltip: 'Filters',
                      icon: Badge(isLabelVisible: _query.hasFilters, child: const Icon(Icons.tune)),
                      onPressed: _filters,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: SegmentedButton<SearchMode>(
                    style: SegmentedButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: .12),
                      foregroundColor: Colors.white,
                      selectedBackgroundColor: Colors.white,
                      selectedForegroundColor: brandDark,
                    ),
                    segments: const [
                      ButtonSegment(value: SearchMode.keyword, icon: Icon(Icons.search), label: Text('Keyword')),
                      ButtonSegment(value: SearchMode.ai, icon: Icon(Icons.auto_awesome), label: Text('AI search')),
                    ],
                    selected: {_query.mode},
                    onSelectionChanged: (s) => _setQuery(_query.copyWith(mode: s.first)),
                  ),
                ),
              ]),
            ),
          ),
          if (_categories.isNotEmpty)
            SliverToBoxAdapter(
              child: FilterChips<int>(
                options: {null: 'All', for (final c in _categories) c.id: c.name},
                selected: _query.categoryId,
                onSelected: (id) => _setQuery(_query.copyWith(categoryId: () => id)),
              ),
            ),
          if (!_searching && _recs != null && _recs!.results.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: SectionTitle(_recs!.kind == 'personal' ? 'Recommended for you' : 'Popular near you'),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 262,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: _recs!.results.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (c, i) {
                    final l = _recs!.results[i];
                    return SizedBox(
                      width: 190,
                      child: ListingCard(
                        listing: l,
                        onTap: () => _open(l),
                        onFavourite: () => _toggleFavourite(
                            l, (n) => setState(() => _recs!.results[i] = n)),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
          SliverToBoxAdapter(
            child: SectionTitle(
              _searching ? (_mode == 'ai' ? 'Best matches (AI search)' : 'Results') : 'All items',
              trailing: _query.hasFilters
                  ? TextButton(
                      onPressed: () => _setQuery(ListingQuery(q: _query.q, mode: _query.mode)),
                      child: const Text('Clear filters'),
                    )
                  : null,
            ),
          ),
          if (_error != null && _items.isEmpty)
            SliverFillRemaining(hasScrollBody: false, child: ErrorView(error: _error!, onRetry: _reload))
          else if (!_loading && _items.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyView(message: 'Nothing found. Try other words, dates or filters.', icon: Icons.search_off),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  mainAxisExtent: 252,
                ),
                itemCount: _items.length,
                itemBuilder: (c, i) => ListingCard(
                  listing: _items[i],
                  onTap: () => _open(_items[i]),
                  onFavourite: () => _toggleFavourite(_items[i], (n) => setState(() => _items[i] = n)),
                ),
              ),
            ),
          if (_loading)
            const SliverToBoxAdapter(
              child: Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
            ),
        ]),
      ),
    );
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.query, required this.categories, required this.home});

  final ListingQuery query;
  final List<Category> categories;
  final Address? home;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late ListingQuery q = widget.query;
  late final _min = TextEditingController(text: q.minPrice?.toStringAsFixed(0) ?? '');
  late final _max = TextEditingController(text: q.maxPrice?.toStringAsFixed(0) ?? '');

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final home = widget.home;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Filters', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            initialValue: q.categoryId,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Any category')),
              for (final c in widget.categories) DropdownMenuItem(value: c.id, child: Text(c.name)),
            ],
            onChanged: (v) => setState(() => q = q.copyWith(categoryId: () => v)),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(controller: _min, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Min per day', prefixText: '$currency ')),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(controller: _max, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Budget per day', prefixText: '$currency ')),
            ),
          ]),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.date_range),
            label: Text(q.startDate == null
                ? 'Available on dates…'
                : 'Free ${shortDate(q.startDate)} – ${shortDate(q.endDate)}'),
            onPressed: () async {
              final r = await showDateRangePicker(
                context: context,
                firstDate: DateTime(today.year, today.month, today.day),
                lastDate: today.add(const Duration(days: 365)),
              );
              if (r != null) setState(() => q = q.copyWith(startDate: () => r.start, endDate: () => r.end));
            },
          ),
          if (q.startDate != null)
            TextButton(
              onPressed: () => setState(() => q = q.copyWith(startDate: () => null, endDate: () => null)),
              child: const Text('Any dates'),
            ),
          const SizedBox(height: 8),
          Text('Condition', style: Theme.of(context).textTheme.labelLarge),
          Wrap(spacing: 6, children: [
            for (final c in [null, ...ItemCondition.values])
              ChoiceChip(
                label: Text(c == null ? 'Any' : conditionLabel(c)),
                selected: q.condition == c,
                onSelected: (_) => setState(() => q = q.copyWith(condition: () => c)),
              ),
          ]),
          const SizedBox(height: 8),
          if (home != null) ...[
            Text('Distance from ${home.label}', style: Theme.of(context).textTheme.labelLarge),
            Wrap(spacing: 6, children: [
              for (final km in [null, 2.0, 5.0, 10.0, 25.0])
                ChoiceChip(
                  label: Text(km == null ? 'Any' : '${km.round()} km'),
                  selected: q.radiusKm == km,
                  onSelected: (_) => setState(() => q = q.copyWith(
                        radiusKm: () => km,
                        latitude: () => km == null ? null : home.latitude,
                        longitude: () => km == null ? null : home.longitude,
                      )),
                ),
            ]),
          ] else
            Text('Save an address with coordinates in Profile to filter by distance.',
                style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          DropdownButtonFormField<ListingSort?>(
            initialValue: q.sort,
            decoration: const InputDecoration(labelText: 'Sort by'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Default')),
              for (final s in ListingSort.values)
                if (s != ListingSort.distance || q.latitude != null) DropdownMenuItem(value: s, child: Text(s.label)),
            ],
            onChanged: (v) => setState(() => q = q.copyWith(sort: () => v)),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              q.copyWith(
                minPrice: () => double.tryParse(_min.text.trim()),
                maxPrice: () => double.tryParse(_max.text.trim()),
              ),
            ),
            child: const Text('Show results'),
          ),
        ]),
      ),
    );
  }
}

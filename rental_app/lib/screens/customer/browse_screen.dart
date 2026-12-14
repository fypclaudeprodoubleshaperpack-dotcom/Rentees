import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../renter/renter_shell.dart' show ApprovalBanner;
import '../shared/product_detail_screen.dart';

class BrowseScreen extends StatefulWidget {
  const BrowseScreen({super.key});

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<Category> _categories = [];
  int? _categoryId;
  RentalPlan? _plan;
  double? _maxPrice;
  String _city = '';
  String _ordering = '-created_at';
  int _version = 0;

  static const _sorts = {
    '-created_at': 'Newest',
    'price_1_day': 'Price: low to high',
    '-price_1_day': 'Price: high to low',
    '-avg_rating': 'Top rated',
  };

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _loadCategories() async {
    try {
      final c = await apiOf(context).catalog.categories();
      if (mounted) setState(() => _categories = c);
    } catch (_) {/* chips are optional */}
  }

  void _reload() => setState(() => _version++);

  ProductQuery _query(int page) => ProductQuery(
        search: _search.text,
        categoryId: _categoryId,
        plan: _plan,
        maxPrice: _maxPrice,
        city: _city.isEmpty ? null : _city,
        ordering: _ordering == '-created_at' || _plan == null ? _ordering : _ordering.replaceAll('price_1_day', _plan!.priceField),
        page: page,
      );

  int get _activeFilters => [_plan, _maxPrice, if (_city.isNotEmpty) _city, if (_ordering != '-created_at') _ordering]
      .where((e) => e != null)
      .length;

  Future<void> _openFilters() async {
    var plan = _plan;
    final maxCtrl = TextEditingController(text: _maxPrice?.toStringAsFixed(0) ?? '');
    final cityCtrl = TextEditingController(text: _city);
    var ordering = _ordering;
    final apply = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(c).viewInsets.bottom + 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Filters', style: Theme.of(c).textTheme.titleLarge),
            const SizedBox(height: 12),
            const Text('Rental period'),
            const SizedBox(height: 6),
            Wrap(spacing: 6, children: [
              ChoiceChip(label: const Text('Any'), selected: plan == null, onSelected: (_) => setS(() => plan = null)),
              for (final p in RentalPlan.values)
                ChoiceChip(label: Text(p.label), selected: plan == p, onSelected: (_) => setS(() => plan = p)),
            ]),
            const SizedBox(height: 12),
            TextField(
              controller: maxCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Max price ($currency)',
                helperText: 'For ${plan?.label ?? '1 day'}',
              ),
            ),
            const SizedBox(height: 12),
            TextField(controller: cityCtrl, decoration: const InputDecoration(labelText: 'City')),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: ordering,
              decoration: const InputDecoration(labelText: 'Sort by'),
              items: [for (final e in _sorts.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => ordering = v ?? ordering,
            ),
            const SizedBox(height: 16),
            Row(children: [
              TextButton(
                onPressed: () {
                  plan = null;
                  maxCtrl.clear();
                  cityCtrl.clear();
                  ordering = '-created_at';
                  Navigator.pop(c, true);
                },
                child: const Text('Clear all'),
              ),
              const Spacer(),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Show results')),
            ]),
          ]),
        ),
      ),
    );
    if (apply != true) return;
    setState(() {
      _plan = plan;
      _maxPrice = double.tryParse(maxCtrl.text.trim());
      _city = cityCtrl.text.trim();
      _ordering = ordering;
      _version++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final name = firstName(context.watch<AppState>().user?.fullName);
    final width = MediaQuery.sizeOf(context).width;
    final pad = width >= 1000 ? 32.0 : 16.0;

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BrandHeader(
          panel: 'Marketplace',
          title: 'Find something to rent',
          subtitle: name.isEmpty
              ? 'Cameras, tools, party gear and more, by the hour or day.'
              : '${timeGreeting()}, $name! Rent anything by the hour or day.',
          horizontalPadding: pad,
          bottom: _SearchRow(
            controller: _search,
            activeFilters: _activeFilters,
            onChanged: (_) {
              setState(() {}); // show / hide the clear button
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 450), _reload);
            },
            onSubmitted: _reload,
            onClear: () {
              _search.clear();
              _reload();
            },
            onFilters: _openFilters,
          ),
        ),
        const ContentWidth(child: ApprovalBanner()),
        if (_categories.isNotEmpty)
          ContentWidth(
            child: SizedBox(
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: pad),
                children: [
                  for (final e in <int?, String>{null: 'All', for (final c in _categories) c.id: c.name}.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _CategoryChip(
                        label: e.value,
                        icon: e.key == null ? Icons.apps_rounded : categoryIcon(e.value),
                        selected: _categoryId == e.key,
                        onTap: () => setState(() {
                          _categoryId = e.key;
                          _version++;
                        }),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ContentWidth(
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad + 2, 14, pad, 0),
            child: Row(
              children: [
                Text(
                  _search.text.trim().isEmpty ? 'Explore items' : 'Results for "${_search.text.trim()}"',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                ),
                const Spacer(),
                Text(
                  _sorts[_ordering] ?? '',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        body: PagedList<Product>(
          reloadKey: _version,
          header: header,
          load: (page) => api.catalog.products(_query(page)),
          gridItemWidth: 220,
          emptyMessage: 'No products match your search.',
          emptyIcon: Icons.search_off,
          itemBuilder: (c, p, reload) => ProductCard(
            product: p,
            onTap: () async {
              final changed = await Navigator.push<bool>(
                c,
                MaterialPageRoute(builder: (_) => ProductDetailScreen(productId: p.id, viewer: UserRole.customer)),
              );
              if (changed == true) reload();
            },
          ),
        ),
      ),
    );
  }
}

/// Icon for a category, guessed from its name.
IconData categoryIcon(String name) {
  final n = name.toLowerCase();
  if (n.contains('camera') || n.contains('photo')) return Icons.photo_camera_rounded;
  if (n.contains('tool') || n.contains('hardware')) return Icons.handyman_rounded;
  if (n.contains('party') || n.contains('event')) return Icons.celebration_rounded;
  if (n.contains('car') || n.contains('vehicle') || n.contains('bike')) return Icons.directions_car_rounded;
  if (n.contains('electronic') || n.contains('laptop') || n.contains('computer')) return Icons.devices_rounded;
  if (n.contains('sport') || n.contains('fitness')) return Icons.sports_soccer_rounded;
  if (n.contains('camp') || n.contains('outdoor')) return Icons.forest_rounded;
  if (n.contains('furniture') || n.contains('home')) return Icons.chair_rounded;
  if (n.contains('cloth') || n.contains('dress') || n.contains('fashion')) return Icons.checkroom_rounded;
  if (n.contains('music') || n.contains('audio') || n.contains('sound')) return Icons.headphones_rounded;
  if (n.contains('game')) return Icons.sports_esports_rounded;
  return Icons.category_rounded;
}

class _SearchRow extends StatelessWidget {
  const _SearchRow({
    required this.controller,
    required this.activeFilters,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.onFilters,
  });

  final TextEditingController controller;
  final int activeFilters;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;
  final VoidCallback onClear;
  final VoidCallback onFilters;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fill = isDark ? const Color(0xFF1A2420) : Colors.white;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    );

    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            onChanged: onChanged,
            onSubmitted: (_) => onSubmitted(),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search cameras, tools, cars…',
              prefixIcon: Icon(Icons.search_rounded, color: scheme.primary),
              suffixIcon: controller.text.isEmpty
                  ? null
                  : IconButton(tooltip: 'Clear', icon: const Icon(Icons.close_rounded), onPressed: onClear),
              filled: true,
              fillColor: fill,
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
              border: border,
              enabledBorder: border,
              focusedBorder: border.copyWith(borderSide: const BorderSide(color: brandMint, width: 2)),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Material(
          color: fill,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onFilters,
            child: Tooltip(
              message: 'Filters',
              child: SizedBox(
                width: 52,
                height: 52,
                child: Badge(
                  isLabelVisible: activeFilters > 0,
                  label: Text('$activeFilters'),
                  alignment: const AlignmentDirectional(.55, -.55),
                  child: Center(child: Icon(Icons.tune_rounded, color: scheme.primary)),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bg = selected ? brandDark : (theme.cardTheme.color ?? scheme.surface);
    final fg = selected ? Colors.white : scheme.onSurface;

    return Material(
      color: bg,
      shape: StadiumBorder(
        side: BorderSide(color: selected ? brandDark : scheme.outlineVariant.withValues(alpha: .7)),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: selected ? brandMint : scheme.primary),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

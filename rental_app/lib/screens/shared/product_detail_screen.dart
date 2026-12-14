import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/common.dart';
import '../customer/booking_screen.dart';
import '../renter/product_form_screen.dart';

/// A product as seen by a customer (rent it), its renter (edit it)
/// or an admin (approve / reject / hide / delete it).
class ProductDetailScreen extends StatefulWidget {
  const ProductDetailScreen({super.key, required this.productId, required this.viewer});

  final int productId;
  final UserRole viewer;

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  Product? _p;
  Object? _error;
  List<Review> _reviews = [];
  int _reviewCount = 0;
  int _imageIndex = 0;
  bool _busy = false;
  bool _changed = false;

  RentalApi get _api => apiOf(context);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await switch (widget.viewer) {
        UserRole.customer => _api.catalog.product(widget.productId),
        UserRole.renter => _api.renter.product(widget.productId),
        UserRole.admin => _api.admin.product(widget.productId),
      };
      if (!mounted) return;
      setState(() {
        _p = p;
        _error = null;
      });
      if (p.status == ProductStatus.approved) {
        final r = await _api.catalog.reviews(p.id);
        if (mounted) {
          setState(() {
          _reviews = r.results.take(5).toList();
          _reviewCount = r.count;
        });
        }
      }
    } catch (e) {
      if (mounted && _p == null) setState(() => _error = e);
    }
  }

  Future<void> _act(Future<dynamic> Function() action, String done, {bool pop = false}) async {
    setState(() => _busy = true);
    final ok = await guard(context, () async {
      await action();
      return true;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok == true) {
      _changed = true;
      showMessage(context, done);
      if (pop) {
        Navigator.pop(context, true);
      } else {
        _load();
      }
    }
  }

  Future<void> _toggleFavorite() async {
    final p = _p!;
    await _act(
      () => p.isFavorite ? _api.customer.removeFavorite(p.id) : _api.customer.addFavorite(p.id),
      p.isFavorite ? 'Removed from favorites' : 'Saved to favorites',
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(p?.title ?? 'Product', maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            if (p != null && widget.viewer == UserRole.customer)
              IconButton(
                tooltip: p.isFavorite ? 'Remove from favorites' : 'Save',
                icon: Icon(p.isFavorite ? Icons.favorite : Icons.favorite_border, color: p.isFavorite ? Colors.redAccent : null),
                onPressed: _busy ? null : _toggleFavorite,
              ),
            if (p != null && widget.viewer == UserRole.renter)
              IconButton(
                tooltip: 'Edit',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () async {
                  final changed = await Navigator.push<bool>(
                      context, MaterialPageRoute(builder: (_) => ProductFormScreen(product: p)));
                  if (changed == true && mounted) {
                    _changed = true;
                    _load();
                  }
                },
              ),
          ],
        ),
        body: p == null
            ? (_error != null ? ErrorView(error: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
            : RefreshIndicator(onRefresh: _load, child: _body(p)),
        bottomNavigationBar: p == null ? null : _bottomBar(p),
      ),
    );
  }

  Widget? _bottomBar(Product p) {
    Widget bar(List<Widget> children) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: AbsorbPointer(
              absorbing: _busy,
              child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.end, children: children),
            ),
          ),
        );

    switch (widget.viewer) {
      case UserRole.customer:
        return bar([
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              icon: const Icon(Icons.event_available),
              label: Text('Rent now · from ${money(p.minPrice)}'),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => BookingScreen(product: p))),
            ),
          ),
        ]);
      case UserRole.renter:
        return null;
      case UserRole.admin:
        return bar([
          if (p.status != ProductStatus.approved)
            FilledButton.icon(
              icon: const Icon(Icons.check),
              label: const Text('Approve'),
              onPressed: () => _act(() => _api.admin.approveProduct(p.id), 'Product approved'),
            ),
          if (p.status != ProductStatus.rejected)
            OutlinedButton.icon(
              icon: const Icon(Icons.block),
              label: const Text('Reject'),
              onPressed: () async {
                final reason = await askText(context, title: 'Reject product', label: 'Reason (sent to the renter)', required: true);
                if (reason != null) await _act(() => _api.admin.rejectProduct(p.id, reason: reason), 'Product rejected');
              },
            ),
          OutlinedButton(
            onPressed: () => _act(() => _api.admin.updateProduct(p.id, ProductInput(isAvailable: !p.isAvailable)),
                p.isAvailable ? 'Listing hidden' : 'Listing visible'),
            child: Text(p.isAvailable ? 'Hide' : 'Unhide'),
          ),
          IconButton(
            tooltip: 'Delete',
            icon: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
            onPressed: () async {
              if (await confirm(context, title: 'Delete product?', message: 'This cannot be undone.', danger: true, okLabel: 'Delete')) {
                await _act(() => _api.admin.deleteProduct(p.id), 'Product deleted', pop: true);
              }
            },
          ),
        ]);
    }
  }

  Widget _body(Product p) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return ListView(padding: EdgeInsets.zero, children: [
      AspectRatio(
        aspectRatio: 4 / 3,
        child: p.images.isEmpty
            ? const NetImage(null, radius: 0)
            : Stack(children: [
                PageView.builder(
                  itemCount: p.images.length,
                  onPageChanged: (i) => setState(() => _imageIndex = i),
                  itemBuilder: (_, i) => NetImage(p.images[i].image, radius: 0, width: double.infinity),
                ),
                if (p.images.length > 1)
                  Positioned(
                    bottom: 8,
                    left: 0,
                    right: 0,
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      for (var i = 0; i < p.images.length; i++)
                        Container(
                          width: 8,
                          height: 8,
                          margin: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i == _imageIndex ? Colors.white : Colors.white54,
                          ),
                        ),
                    ]),
                  ),
              ]),
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (widget.viewer != UserRole.customer) ...[
            Wrap(spacing: 6, children: [
              StatusChip(productStatusLabel(p.status), productStatusColor(p.status)),
              if (!p.isAvailable) const StatusChip('Hidden', Colors.grey),
            ]),
            if (p.status == ProductStatus.rejected && p.rejectionReason.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Reason: ${p.rejectionReason}', style: TextStyle(color: scheme.error)),
              ),
            const SizedBox(height: 10),
          ],
          Text(p.title, style: t.headlineSmall),
          const SizedBox(height: 4),
          Row(children: [
            Icon(Icons.category_outlined, size: 16, color: scheme.outline),
            const SizedBox(width: 4),
            Text(p.categoryName, style: t.bodySmall),
            if (p.city.isNotEmpty) ...[
              const SizedBox(width: 12),
              Icon(Icons.place_outlined, size: 16, color: scheme.outline),
              const SizedBox(width: 2),
              Flexible(child: Text(p.city, style: t.bodySmall, overflow: TextOverflow.ellipsis)),
            ],
            if (p.avgRating != null) ...[
              const SizedBox(width: 12),
              const Icon(Icons.star, size: 16, color: Colors.amber),
              Text(' ${p.avgRating!.toStringAsFixed(1)} ($_reviewCount)', style: t.bodySmall),
            ],
          ]),
          const SizedBox(height: 16),
          Text('Rental prices', style: t.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Row(children: [
            for (final plan in RentalPlan.values)
              Expanded(
                child: Card(
                  margin: const EdgeInsets.only(right: 6),
                  color: p.priceFor(plan) == null ? null : scheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                    child: Column(children: [
                      Text(plan.label, style: t.labelSmall),
                      const SizedBox(height: 4),
                      FittedBox(
                        child: Text(
                          p.priceFor(plan) == null ? '—' : money(p.priceFor(plan)),
                          style: t.labelLarge?.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 8),
          Text(
            'Refundable deposit: ${money(p.securityDeposit)} per item · ${p.stock} item${p.stock == 1 ? '' : 's'} available',
            style: t.bodySmall,
          ),
          if (p.description.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('About', style: t.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(p.description),
          ],
          if (p.address.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Pickup location', style: t.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(p.address),
          ],
          if (p.renter != null && widget.viewer != UserRole.renter) ...[
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Avatar(name: p.renter!.fullName, url: p.renter!.avatar),
              title: Text(p.renter!.fullName),
              subtitle: Text(['Renter', if (p.renter!.city.isNotEmpty) p.renter!.city].join(' · ')),
            ),
          ],
          if (_reviews.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Reviews ($_reviewCount)', style: t.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
            for (final r in _reviews)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Avatar(name: r.customer?.fullName ?? '?', url: r.customer?.avatar, radius: 16),
                title: Row(children: [
                  for (var i = 1; i <= 5; i++)
                    Icon(i <= r.rating ? Icons.star : Icons.star_border, color: Colors.amber, size: 16),
                  const SizedBox(width: 8),
                  Flexible(child: Text(r.customer?.fullName ?? '', style: t.bodySmall, overflow: TextOverflow.ellipsis)),
                ]),
                subtitle: r.comment.isEmpty ? null : Text(r.comment),
              ),
          ],
          const SizedBox(height: 24),
        ]),
      ),
    ]);
  }
}

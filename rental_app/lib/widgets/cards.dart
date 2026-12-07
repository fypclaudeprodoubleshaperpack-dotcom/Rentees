import 'package:flutter/material.dart';

import '../api/models.dart';
import '../util/format.dart';
import 'common.dart';

/// Grid card for browsing.
class ProductCard extends StatelessWidget {
  const ProductCard({super.key, required this.product, required this.onTap});

  final Product product;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final p = product;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              NetImage(p.coverImage, radius: 0),
              // soft shade so the badges read on any photo
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.center,
                    colors: [Color(0x55000000), Color(0x00000000)],
                  ),
                ),
              ),
              if (p.categoryName.isNotEmpty)
                Positioned(
                  top: 8,
                  left: 8,
                  child: _Badge(text: p.categoryName),
                ),
              if (p.isFavorite)
                const Positioned(top: 6, right: 6, child: Icon(Icons.favorite, color: Colors.redAccent, size: 22)),
              if (p.avgRating != null)
                Positioned(
                  bottom: 8,
                  left: 8,
                  child: _Badge(text: p.avgRating!.toStringAsFixed(1), icon: Icons.star_rounded),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              Row(children: [
                Icon(Icons.place_outlined, size: 14, color: scheme.onSurfaceVariant),
                const SizedBox(width: 2),
                Expanded(
                  child: Text(p.city.isEmpty ? 'Available' : p.city,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall),
                ),
              ]),
              const SizedBox(height: 6),
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: 'from ', style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                  TextSpan(
                    text: money(p.minPrice),
                    style: t.titleSmall?.copyWith(color: scheme.primary, fontWeight: FontWeight.w800),
                  ),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// List row for renter / admin product lists.
class ProductTile extends StatelessWidget {
  const ProductTile({super.key, required this.product, this.onTap, this.trailing, this.showRenter = false});

  final Product product;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool showRenter;

  @override
  Widget build(BuildContext context) {
    final p = product;
    return ListTile(
      onTap: onTap,
      leading: NetImage(p.coverImage, width: 56, height: 56),
      title: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          [if (showRenter && p.renter != null) p.renter!.fullName, p.categoryName, 'from ${money(p.minPrice)}']
              .join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 4),
        Wrap(spacing: 6, children: [
          StatusChip(productStatusLabel(p.status), productStatusColor(p.status)),
          if (!p.isAvailable) const StatusChip('Hidden', Colors.grey),
        ]),
      ]),
      isThreeLine: true,
      trailing: trailing,
    );
  }
}

class OrderTile extends StatelessWidget {
  const OrderTile({super.key, required this.order, required this.onTap, this.showCustomer = false, this.showRenter = false});

  final Order order;
  final VoidCallback onTap;
  final bool showCustomer;
  final bool showRenter;

  @override
  Widget build(BuildContext context) {
    final o = order;
    final who = [
      if (showCustomer) 'Customer: ${o.customer.fullName}',
      if (showRenter) 'Renter: ${o.renter.fullName}',
    ];
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            NetImage(o.product.image, width: 64, height: 64),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(o.product.title,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall),
                  ),
                  StatusChip(orderStatusLabel(o.status), orderStatusColor(o.status)),
                ]),
                const SizedBox(height: 4),
                Text('${o.orderNumber} · ${planLabel(o.plan, o.planQuantity)}${o.units > 1 ? ' · ${o.units} items' : ''}',
                    style: Theme.of(context).textTheme.bodySmall),
                Text('From ${dateTime(o.startTime)}', style: Theme.of(context).textTheme.bodySmall),
                if (who.isNotEmpty) Text(who.join(' · '), style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 4),
                Row(children: [
                  Text(money(o.totalAmount), style: Theme.of(context).textTheme.labelLarge),
                  const SizedBox(width: 8),
                  if (o.paymentStatus == PaymentStatus.paid) const StatusChip('Paid', Colors.green),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Small dark pill over a photo.
class _Badge extends StatelessWidget {
  const _Badge({required this.text, this.icon});

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .55),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: Colors.amber),
            const SizedBox(width: 2),
          ],
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
        ]),
      );
}

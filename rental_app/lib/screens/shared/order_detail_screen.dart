import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/common.dart';

/// One order, with the buttons the [viewer]'s role is allowed to use.
class OrderDetailScreen extends StatefulWidget {
  const OrderDetailScreen({super.key, required this.orderId, required this.viewer});

  final int orderId;
  final UserRole viewer;

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  Order? _order;
  Object? _error;
  bool _busy = false;

  RentalApi get _api => apiOf(context);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<Order> _fetch() => switch (widget.viewer) {
        UserRole.customer => _api.customer.order(widget.orderId),
        UserRole.renter => _api.renter.order(widget.orderId),
        UserRole.admin => _api.admin.order(widget.orderId),
      };

  Future<void> _load() async {
    try {
      final o = await _fetch();
      if (mounted) {
        setState(() {
        _order = o;
        _error = null;
      });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<Order> Function() action, String done) async {
    setState(() => _busy = true);
    final o = await guard(context, action);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (o != null) _order = o;
    });
    if (o != null) {
      showMessage(context, done);
      context.read<AppState>().refreshUnread();
    }
  }

  // ------------------------------------------------------------------ actions

  Future<void> _withNote(String title, String done, Future<Order> Function(String note) action,
      {String label = 'Note (optional)', bool required = false}) async {
    final note = await askText(context, title: title, label: label, required: required);
    if (note == null) return;
    await _run(() => action(note), done);
  }

  Future<void> _review() async {
    var rating = 5;
    final comment = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: const Text('Rate this rental'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  icon: Icon(i <= rating ? Icons.star : Icons.star_border, color: Colors.amber, size: 32),
                  onPressed: () => setS(() => rating = i),
                ),
            ]),
            TextField(controller: comment, maxLines: 3, decoration: const InputDecoration(labelText: 'Comment (optional)')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Submit')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final r = await guard(context, () => _api.customer.review(_order!.id, rating: rating, comment: comment.text.trim()));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r != null) {
      showMessage(context, 'Thanks for your review!');
      _load();
    }
  }

  List<Widget> _actions(Order o) {
    final id = o.id;
    final unpaid = o.paymentStatus == PaymentStatus.unpaid && !(o.status == OrderStatus.rejected || o.status == OrderStatus.cancelled);
    final cancelBtn = OutlinedButton.icon(
      icon: const Icon(Icons.close),
      label: const Text('Cancel order'),
      style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
      onPressed: () => _withNote('Cancel this order?', 'Order cancelled', label: 'Reason',
          (n) => switch (widget.viewer) {
                UserRole.customer => _api.customer.cancel(id, reason: n),
                UserRole.renter => _api.renter.cancel(id, reason: n),
                UserRole.admin => _api.admin.cancelOrder(id, reason: n),
              }),
    );

    switch (widget.viewer) {
      case UserRole.customer:
        return [
          if (o.canReview)
            FilledButton.icon(icon: const Icon(Icons.star_outline), label: const Text('Write a review'), onPressed: _review),
          if (o.canCancel) cancelBtn,
        ];
      case UserRole.renter:
        return [
          if (o.status == OrderStatus.pending) ...[
            FilledButton.icon(
              icon: const Icon(Icons.check),
              label: const Text('Accept'),
              onPressed: () => _withNote('Accept order', 'Order accepted', label: 'Message to customer (optional)',
                  (n) => _api.renter.accept(id, note: n)),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.block),
              label: const Text('Reject'),
              onPressed: () => _withNote('Reject order', 'Order rejected', label: 'Reason',
                  (n) => _api.renter.reject(id, reason: n)),
            ),
          ],
          if (o.status == OrderStatus.accepted) ...[
            FilledButton.icon(
              icon: const Icon(Icons.handshake_outlined),
              label: const Text('Handed over — start rental'),
              onPressed: () => _run(() => _api.renter.start(id), 'Rental started'),
            ),
            cancelBtn,
          ],
          if (o.status == OrderStatus.active)
            FilledButton.icon(
              icon: const Icon(Icons.assignment_turned_in_outlined),
              label: const Text('Item returned — complete'),
              onPressed: () => _run(() => _api.renter.complete(id), 'Rental completed'),
            ),
          if (unpaid)
            OutlinedButton.icon(
              icon: const Icon(Icons.payments_outlined),
              label: const Text('Mark as paid'),
              onPressed: () => _run(() => _api.renter.markPaid(id), 'Marked as paid'),
            ),
        ];
      case UserRole.admin:
        final next = switch (o.status) {
          OrderStatus.pending => [OrderStatus.accepted, OrderStatus.rejected],
          OrderStatus.accepted => [OrderStatus.active, OrderStatus.pending],
          OrderStatus.active => [OrderStatus.completed],
          _ => <OrderStatus>[],
        };
        return [
          for (final s in next)
            FilledButton.tonal(
              onPressed: () => _withNote('Set status to ${orderStatusLabel(s)}?', 'Status changed',
                  (n) => _api.admin.updateOrder(id, status: s, note: n)),
              child: Text('Set ${orderStatusLabel(s).toLowerCase()}'),
            ),
          if (unpaid)
            OutlinedButton(
              onPressed: () => _run(() => _api.admin.updateOrder(id, paymentStatus: PaymentStatus.paid), 'Marked as paid'),
              child: const Text('Mark as paid'),
            ),
          if (o.paymentStatus == PaymentStatus.paid)
            OutlinedButton(
              onPressed: () => _run(() => _api.admin.updateOrder(id, paymentStatus: PaymentStatus.refunded), 'Marked as refunded'),
              child: const Text('Mark as refunded'),
            ),
          if (!o.status.isClosed) cancelBtn,
        ];
    }
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final o = _order;
    return Scaffold(
      appBar: AppBar(title: Text(o?.orderNumber ?? 'Order')),
      body: o == null
          ? (_error != null ? ErrorView(error: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(onRefresh: _load, child: _body(o)),
    );
  }

  Widget _body(Order o) {
    final t = Theme.of(context).textTheme;
    final actions = _actions(o);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        NetImage(o.product.image, width: 80, height: 80),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(o.product.title, style: t.titleMedium),
            if (o.product.city.isNotEmpty) Text(o.product.city, style: t.bodySmall),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 4, children: [
              StatusChip(orderStatusLabel(o.status), orderStatusColor(o.status)),
              StatusChip(
                switch (o.paymentStatus) {
                  PaymentStatus.paid => 'Paid',
                  PaymentStatus.unpaid => 'Unpaid',
                  PaymentStatus.refunded => 'Refunded',
                },
                o.paymentStatus == PaymentStatus.paid ? Colors.green : Colors.grey,
              ),
            ]),
          ]),
        ),
      ]),
      if (actions.isNotEmpty) ...[
        const SizedBox(height: 16),
        AbsorbPointer(
          absorbing: _busy,
          child: Opacity(
            opacity: _busy ? 0.5 : 1,
            child: Wrap(spacing: 8, runSpacing: 8, children: actions),
          ),
        ),
      ],
      const SizedBox(height: 16),
      _card('Rental', [
        _row('Plan', planLabel(o.plan, o.planQuantity)),
        _row('Items', '${o.units}'),
        _row('Starts', dateTime(o.startTime)),
        _row('Ends', dateTime(o.endTime)),
      ]),
      _card('Price', [
        _row('${money(o.unitPrice)} × ${o.planQuantity}${o.units > 1 ? ' × ${o.units}' : ''}', money(o.subtotal)),
        _row('Security deposit (refundable)', money(o.securityDeposit)),
        const Divider(),
        _row('Total', money(o.totalAmount), bold: true),
        _row('Payment', switch (o.paymentMethod) {
          PaymentMethod.cash => 'Cash',
          PaymentMethod.card => 'Card',
          PaymentMethod.online => 'Online',
        }),
      ]),
      _card('People', [
        if (widget.viewer != UserRole.customer) _person('Customer', o.customer),
        if (widget.viewer != UserRole.renter) _person('Renter', o.renter),
        if (o.contactPhone.isNotEmpty) _row('Contact phone', o.contactPhone),
        if (o.deliveryAddress.isNotEmpty) _row('Address', o.deliveryAddress),
      ]),
      if (o.customerNote.isNotEmpty || o.renterNote.isNotEmpty || o.cancelReason.isNotEmpty)
        _card('Notes', [
          if (o.customerNote.isNotEmpty) _row('Customer', o.customerNote),
          if (o.renterNote.isNotEmpty) _row('Renter', o.renterNote),
          if (o.cancelReason.isNotEmpty) _row('Reason', o.cancelReason),
        ]),
      _card('History', [
        _row('Ordered', dateTime(o.createdAt)),
        if (o.acceptedAt != null) _row('Accepted', dateTime(o.acceptedAt)),
        if (o.startedAt != null) _row('Started', dateTime(o.startedAt)),
        if (o.completedAt != null) _row('Completed', dateTime(o.completedAt)),
        if (o.cancelledAt != null) _row(orderStatusLabel(o.status), dateTime(o.cancelledAt)),
      ]),
      if (o.review != null)
        _card('Review', [
          Row(children: [
            for (var i = 1; i <= 5; i++)
              Icon(i <= o.review!.rating ? Icons.star : Icons.star_border, color: Colors.amber, size: 20),
          ]),
          if (o.review!.comment.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(o.review!.comment)),
        ]),
    ]);
  }

  Widget _card(String title, List<Widget> children) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );

  Widget _row(String label, String value, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.outline))),
          const SizedBox(width: 12),
          Flexible(
            child: Text(value,
                textAlign: TextAlign.end, style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
          ),
        ]),
      );

  Widget _person(String label, PublicUser u) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Avatar(name: u.fullName, url: u.avatar),
        title: Text(u.fullName),
        subtitle: Text([label, if (u.phone.isNotEmpty) u.phone, if (u.city.isNotEmpty) u.city].join(' · ')),
      );
}

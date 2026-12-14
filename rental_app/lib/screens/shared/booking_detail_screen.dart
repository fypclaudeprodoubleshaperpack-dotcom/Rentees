import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/photo_picker.dart';
import 'listing_detail_screen.dart';
import 'report_dialog.dart';
import '../../widgets/map_view.dart';

/// One booking: dates, money, status, condition reports, payments,
/// dispute and reviews, plus the buttons the server allows right now
/// (approve, pay, hand over, confirm return, dispute, review ...).
class BookingDetailScreen extends StatefulWidget {
  const BookingDetailScreen({super.key, required this.bookingId, this.adminView = false});

  final String bookingId;
  final bool adminView;

  @override
  State<BookingDetailScreen> createState() => _BookingDetailScreenState();
}

class _BookingDetailScreenState extends State<BookingDetailScreen> {
  int _version = 0;

  void _reload() => setState(() => _version++);

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Booking')),
      body: AsyncView<Booking>(
        key: ValueKey(_version),
        load: () => widget.adminView ? api.admin.booking(widget.bookingId) : api.bookings.get(widget.bookingId),
        builder: (context, b, reload) => RefreshIndicator(
          onRefresh: reload,
          child: ContentWidth(
            maxWidth: 760,
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              _Header(b),
              const SizedBox(height: 12),
              if (!widget.adminView) _Actions(booking: b, onDone: _reload),
              _Money(b),
              _People(b, adminView: widget.adminView),
              if (b.renterMessage.isNotEmpty || b.note.isNotEmpty) _Notes(b),
              if (b.conditionReports.isNotEmpty) _Reports(b),
              if (b.dispute != null) _DisputeCard(b.dispute!),
              if (b.payments.isNotEmpty) _Payments(b),
              if (b.reviews.isNotEmpty)
                _Section(title: 'Reviews', icon: Icons.star_outline, children: [
                  for (final r in b.reviews) ReviewTile(r),
                ]),
              if (b.policy != null) _PolicyCard(b.policy!),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.icon, required this.children});

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = bold ? const TextStyle(fontWeight: FontWeight.w800) : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Expanded(child: Text(label, style: style)),
        Text(value, style: style),
      ]),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.b);

  final Booking b;

  String _hint() => switch (b.status) {
        BookingStatus.requested => b.iAmOwner
            ? 'Approve or reject this request.'
            : 'Waiting for the owner to answer.',
        BookingStatus.approved => b.iAmOwner
            ? 'Waiting for the renter to pay${b.paymentDueAt != null ? ' (until ${dateTime(b.paymentDueAt)})' : ''}.'
            : 'Pay before ${dateTime(b.paymentDueAt)} to confirm the booking.',
        BookingStatus.confirmed => b.handedOverAt == null
            ? (b.iAmOwner ? 'Hand the item over at ${dayClock(b.startTime)} and record its condition.' : 'Pick the item up at ${dayClock(b.startTime)}.')
            : (b.iAmOwner ? 'Waiting for the renter to confirm the pickup.' : 'Check the owner\'s condition report and confirm the pickup.'),
        BookingStatus.active => 'Return due ${dayClock(b.endTime)}.',
        BookingStatus.returned => 'The deposit is refunded automatically after ${dateTime(b.disputeDeadline)} unless a dispute is raised.',
        BookingStatus.disputed => 'The admin is looking at the dispute. The deposit is held until then.',
        BookingStatus.completed => 'All done. The deposit was settled.',
        _ => b.note.isNotEmpty ? b.note : '',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ListingDetailScreen(listingId: b.listing.id))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        NetImage(b.listing.cover, width: 84, height: 84, radius: 14),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(b.listing.title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            Text('${b.reference} · ${duration(b.days, b.hours)}', style: theme.textTheme.bodySmall),
            Text(timeRange(b.startTime, b.endTime), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 4, children: [
              StatusPill(bookingStatusLabel(b.status), bookingStatusColor(b.status)),
              if (b.isLate) const StatusPill('Returned late', Color(0xFFE5484D)),
            ]),
            const SizedBox(height: 6),
            Text(_hint(), style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
      ]),
    );
  }
}

class _Money extends StatelessWidget {
  const _Money(this.b);

  final Booking b;

  @override
  Widget build(BuildContext context) => _Section(title: 'Price', icon: Icons.receipt_long_outlined, children: [
        if (b.days > 0) _Row('${money(b.dailyRate)} × ${duration(b.days, 0)}', money(b.days * b.dailyRate)),
        if (b.hours > 0) _Row('${money(b.hourlyRate)} × ${duration(0, b.hours)}', money(b.hours * b.hourlyRate)),
        _Row('Rental', money(b.rentalFee)),
        _Row('Service fee', money(b.serviceFee)),
        _Row('Refundable deposit', money(b.deposit)),
        const Divider(),
        _Row('Total', money(b.total), bold: true),
        if (b.iAmOwner) ...[
          const SizedBox(height: 6),
          Text('You earn ${money(b.rentalFee)} when the booking is completed.',
              style: TextStyle(color: Theme.of(context).colorScheme.primary)),
        ],
      ]);
}

class _People extends StatelessWidget {
  const _People(this.b, {required this.adminView});

  final Booking b;
  final bool adminView;

  @override
  Widget build(BuildContext context) {
    final people = adminView ? [('Renter', b.renter), ('Owner', b.owner)] : [(b.iAmOwner ? 'Renter' : 'Owner', b.otherParty)];
    return _Section(title: 'Contact and pickup', icon: Icons.handshake_outlined, children: [
      for (final (label, p) in people)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Avatar(name: p.fullName, url: p.photo),
          title: Text('${p.fullName}  ·  $label'),
          subtitle: Text([
            p.avgRating == null ? 'No reviews yet' : '★ ${p.avgRating!.toStringAsFixed(1)} (${p.reviewCount})',
            if (p.phone != null && p.phone!.isNotEmpty) p.phone!,
          ].join('  ·  ')),
          trailing: adminView
              ? null
              : IconButton(
                  tooltip: 'Report user',
                  icon: const Icon(Icons.flag_outlined),
                  onPressed: () => showReportDialog(context, isListing: false, targetId: p.id, name: p.fullName),
                ),
        ),
      const SizedBox(height: 4),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.place_outlined, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(b.pickupAddress ??
              '${b.listing.areaText}\nThe exact pickup address and phone number are shown once the booking is paid.'),
        ),
      ]),
      if (b.pickupLatitude != null && b.pickupLongitude != null) ...[
        const SizedBox(height: 8),
        AreaMap(latitude: b.pickupLatitude!, longitude: b.pickupLongitude!, exact: true, height: 160),
      ],
    ]);
  }
}

class _Notes extends StatelessWidget {
  const _Notes(this.b);

  final Booking b;

  @override
  Widget build(BuildContext context) => _Section(title: 'Messages', icon: Icons.chat_bubble_outline, children: [
        if (b.renterMessage.isNotEmpty) Text('Renter: ${b.renterMessage}'),
        if (b.note.isNotEmpty) ...[const SizedBox(height: 4), Text('Note: ${b.note}')],
      ]);
}

class _Reports extends StatelessWidget {
  const _Reports(this.b);

  final Booking b;

  @override
  Widget build(BuildContext context) => _Section(title: 'Condition reports', icon: Icons.fact_check_outlined, children: [
        for (final r in b.conditionReports) ...[
          Text('${r.isPickup ? 'Pickup' : 'Return'} · ${r.createdByName} (${r.byOwner ? 'owner' : 'renter'}) · ${dateTime(r.createdAt)}',
              style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 2),
          Text(r.notes),
          const SizedBox(height: 6),
          PhotoStrip(r.photos),
          const SizedBox(height: 10),
        ],
      ]);
}

class _DisputeCard extends StatelessWidget {
  const _DisputeCard(this.d);

  final Dispute d;

  @override
  Widget build(BuildContext context) => _Section(title: 'Dispute', icon: Icons.gavel_outlined, children: [
        Text('Raised by ${d.raisedByName} · ${disputeStatusLabel(d.status)}', style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        Text(d.description),
        const SizedBox(height: 6),
        PhotoStrip(d.evidence),
        if (d.decision != null) ...[
          const Divider(),
          Text('Decision: ${disputeDecisionLabel(d.decision!)}'
              '${(d.deductionAmount ?? 0) > 0 ? ', ${money(d.deductionAmount)} kept from the deposit' : ''}'),
          if (d.adminNote.isNotEmpty) Text(d.adminNote),
        ],
      ]);
}

class _Payments extends StatelessWidget {
  const _Payments(this.b);

  final Booking b;

  @override
  Widget build(BuildContext context) => _Section(title: 'Payments and receipts', icon: Icons.payments_outlined, children: [
        for (final p in b.payments)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(p.isRefund ? Icons.undo : Icons.credit_card),
            title: Text('${paymentKindLabel(p.kind)} · ${paymentStatusLabel(p.status)}'),
            subtitle: Text([if (p.receiptNo != null) 'Receipt ${p.receiptNo}', dateTime(p.createdAt)].join(' · ')),
            trailing: Text(money(p.amount), style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
      ]);
}

class _PolicyCard extends StatelessWidget {
  const _PolicyCard(this.p);

  final Policy p;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: ExpansionTile(
          leading: const Icon(Icons.policy_outlined),
          title: const Text('Cancellation, damage and deposit policy'),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [Text('${p.cancellation}\n\n${p.damage}\n\n${p.deposit}')],
        ),
      );
}

// ------------------------------------------------------------------ actions

class _Actions extends StatefulWidget {
  const _Actions({required this.booking, required this.onDone});

  final Booking booking;
  final VoidCallback onDone;

  @override
  State<_Actions> createState() => _ActionsState();
}

class _ActionsState extends State<_Actions> {
  bool _busy = false;

  Booking get b => widget.booking;

  Future<void> _run(Future<void> Function() action, [String? done]) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      if (done != null) showMessage(context, done);
      context.read<AppState>().refreshUnread();
      widget.onDone();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    final api = apiOf(context);
    final preview = await guard(context, () => api.bookings.cancelPreview(b.id));
    if (preview == null || !mounted) return;
    final reason = await askText(
      context,
      title: 'Cancel booking?',
      message: '${preview.policy}\n\n${preview.paid ? 'Refund: ${money(preview.totalRefund)}' : 'Nothing has been paid yet.'}',
      label: 'Reason (optional)',
      okLabel: 'Cancel booking',
      required: false,
    );
    if (reason == null) return;
    await _run(() => api.bookings.cancel(b.id, reason), 'Booking cancelled.');
  }

  Future<void> _pay() async {
    final api = apiOf(context);
    final session = await guard(context, () => api.bookings.pay(b.id));
    if (session == null || !mounted) return;
    final paid = await Navigator.push<bool>(
        context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => SandboxCheckoutScreen(sessionId: session)));
    if (paid != null && mounted) {
      showMessage(context, paid ? 'Payment received. Your booking is confirmed.' : 'Payment failed. You can try again.');
      widget.onDone();
    }
  }

  Future<void> _condition({required String title, required String hint, required bool notesRequired,
      required Future<Booking> Function(String, List<UploadFile>) send, required String done}) async {
    final result = await showModalBottomSheet<(String, List<UploadFile>)>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _NotesPhotosSheet(title: title, hint: hint, notesRequired: notesRequired, button: title),
    );
    if (result == null) return;
    await _run(() => send(result.$1, result.$2), done);
  }

  Future<void> _review() async {
    final result = await showDialog<(int, String)>(context: context, builder: (_) => _ReviewDialog(name: b.otherParty.fullName));
    if (result == null || !mounted) return;
    final api = apiOf(context);
    await _run(() => api.bookings.review(b.id, result.$1, result.$2), 'Thank you for your review.');
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final buttons = <Widget>[];
    void add(String label, IconData icon, VoidCallback onTap, {bool primary = true, bool danger = false}) {
      final style = danger ? OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error) : null;
      buttons.add(primary
          ? FilledButton.icon(onPressed: _busy ? null : onTap, icon: Icon(icon), label: Text(label))
          : OutlinedButton.icon(style: style, onPressed: _busy ? null : onTap, icon: Icon(icon), label: Text(label)));
    }

    if (b.can(BookingAction.approve)) {
      add('Approve', Icons.check, () async {
        if (await confirm(context, title: 'Approve this request?',
            message: 'The renter gets a payment deadline. Other requests for these dates are declined.', okLabel: 'Approve')) {
          await _run(() => api.bookings.approve(b.id), 'Approved. The renter has been asked to pay.');
        }
      });
    }
    if (b.can(BookingAction.reject)) {
      add('Reject', Icons.close, () async {
        final reason = await askText(context, title: 'Reject request', label: 'Reason', okLabel: 'Reject', required: true);
        if (reason != null) await _run(() => api.bookings.reject(b.id, reason), 'Request rejected.');
      }, primary: false, danger: true);
    }
    if (b.can(BookingAction.pay)) add('Pay ${money(b.total)}', Icons.credit_card, _pay);
    if (b.can(BookingAction.handOver)) {
      add('Hand over', Icons.outbox_outlined, () => _condition(
            title: 'Hand over',
            hint: 'Condition at pickup: marks, missing parts, accessories included...',
            notesRequired: true,
            send: (n, p) => api.bookings.handOver(b.id, n, p),
            done: 'Pickup report saved. The renter now confirms the pickup.',
          ));
    }
    if (b.can(BookingAction.confirmPickup)) {
      add('Confirm pickup', Icons.inventory_2_outlined, () => _condition(
            title: 'Confirm pickup',
            hint: 'Optional: anything you see differently from the owner\'s report',
            notesRequired: false,
            send: (n, p) => api.bookings.confirmPickup(b.id, n, p),
            done: 'Pickup confirmed. Enjoy!',
          ));
    }
    if (b.can(BookingAction.confirmReturn)) {
      add('Confirm return', Icons.assignment_return_outlined, () => _condition(
            title: 'Confirm return',
            hint: 'Condition at return: same as pickup? any damage or missing parts?',
            notesRequired: true,
            send: (n, p) => api.bookings.confirmReturn(b.id, n, p),
            done: 'Return recorded. The deposit is refunded after the dispute window.',
          ));
    }
    if (b.can(BookingAction.dispute)) {
      add('Raise dispute', Icons.gavel_outlined, () => _condition(
            title: 'Raise dispute',
            hint: 'What went wrong? Add photos as proof.',
            notesRequired: true,
            send: (n, p) => api.bookings.dispute(b.id, n, p),
            done: 'Dispute raised. The admin will decide; the deposit is held until then.',
          ), primary: false, danger: true);
    }
    if (b.can(BookingAction.review)) add('Write a review', Icons.star_outline, _review);
    if (b.can(BookingAction.cancel)) add('Cancel booking', Icons.event_busy, _cancel, primary: false, danger: true);

    if (buttons.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(spacing: 8, runSpacing: 8, children: buttons),
    );
  }
}

class _NotesPhotosSheet extends StatefulWidget {
  const _NotesPhotosSheet({required this.title, required this.hint, required this.notesRequired, required this.button});

  final String title;
  final String hint;
  final bool notesRequired;
  final String button;

  @override
  State<_NotesPhotosSheet> createState() => _NotesPhotosSheetState();
}

class _NotesPhotosSheetState extends State<_NotesPhotosSheet> {
  final _notes = TextEditingController();
  var _photos = <UploadFile>[];
  String? _error;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          TextField(
            controller: _notes,
            maxLines: 4,
            decoration: InputDecoration(labelText: 'Notes', hintText: widget.hint, errorText: _error),
          ),
          const SizedBox(height: 12),
          PhotoPicker(photos: _photos, onChanged: (p) => setState(() => _photos = p)),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () {
              if (widget.notesRequired && _notes.text.trim().isEmpty) {
                setState(() => _error = 'Please write a few words.');
                return;
              }
              Navigator.pop(context, (_notes.text.trim(), _photos));
            },
            child: Text(widget.button),
          ),
        ]),
      );
}

class _ReviewDialog extends StatefulWidget {
  const _ReviewDialog({required this.name});

  final String name;

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  int _rating = 5;
  final _comment = TextEditingController();

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Review ${widget.name}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                onPressed: () => setState(() => _rating = i),
                icon: Icon(i <= _rating ? Icons.star_rounded : Icons.star_outline_rounded, color: kpiAmber, size: 34),
              ),
          ]),
          TextField(controller: _comment, maxLines: 3, decoration: const InputDecoration(labelText: 'Comment (optional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, (_rating, _comment.text.trim())), child: const Text('Submit')),
        ],
      );
}

/// The sandbox payment provider's checkout (UC-13). No real card data is
/// entered or stored: the renter picks a test result.
class SandboxCheckoutScreen extends StatefulWidget {
  const SandboxCheckoutScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  State<SandboxCheckoutScreen> createState() => _SandboxCheckoutScreenState();
}

class _SandboxCheckoutScreenState extends State<SandboxCheckoutScreen> {
  bool _busy = false;

  Future<void> _finish(bool success) async {
    setState(() => _busy = true);
    final api = apiOf(context);
    final p = await guard(context, () => api.bookings.completeCheckout(widget.sessionId, success));
    if (!mounted) return;
    setState(() => _busy = false);
    if (p != null) Navigator.pop(context, p.status == PaymentStatus.succeeded);
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Sandbox checkout')),
      body: AsyncView<CheckoutSession>(
        load: () => api.bookings.checkout(widget.sessionId),
        builder: (context, s, _) => ContentWidth(
          maxWidth: 480,
          child: ListView(padding: const EdgeInsets.all(20), children: [
            const Icon(Icons.lock_outline, size: 40),
            const SizedBox(height: 8),
            Text('Test payment', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(s.description, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Text(money(s.amount), textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text('This is the payment provider\'s sandbox: no money moves and no card details are '
                    'entered. Test card for success: ${s.testCards['success'] ?? ''}, for a failure: ${s.testCards['fail'] ?? ''}.'),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : () => _finish(true),
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Pay with test card'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _finish(false),
              icon: const Icon(Icons.error_outline),
              label: const Text('Simulate a failed payment'),
            ),
          ]),
        ),
      ),
    );
  }
}

// Bookings: request, list, details with all actions, and sandbox payment (UC-09 to UC-15).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../layout.dart';
import '../providers.dart';
import '../widgets.dart';

// ---------- Bookings tab ----------

class BookingsTab extends StatelessWidget {
  const BookingsTab({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          centerTitle: false,
          titleSpacing: sides(context, max: 720),
          title: const Text('Bookings'),
          bottom: const TabBar(tabs: [Tab(text: 'I am renting'), Tab(text: 'Requests for my items')]),
        ),
        body: const TabBarView(children: [_BookingList('renter'), _BookingList('owner')]),
      ),
    );
  }
}

class _BookingList extends ConsumerWidget {
  final String role;
  const _BookingList(this.role);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(myBookingsProvider(role));
    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(myBookingsProvider(role)),
      child: list.when(
        loading: () => const Loading(),
        error: (e, _) => ErrorBox(e, () => ref.invalidate(myBookingsProvider(role))),
        data: (bookings) => bookings.isEmpty
            ? ListView(children: [EmptyText(role == 'renter' ? 'You have not rented anything yet.' : 'No requests for your items yet.')])
            : ListView(padding: pagePadding(context), children: [
                for (final b in bookings)
                  ItemRow(
                    b.listing,
                    status: b.status,
                    onTap: () => context.push('/booking/${b.id}'),
                    lines: [
                      Text('${niceDate(b.startDate)} - ${niceDate(b.endDate)}', style: const TextStyle(color: muted)),
                      Text(role == 'owner' ? 'Renter: ${b.renterName}' : 'Total ${pkr(b.total)}',
                          style: const TextStyle(fontWeight: FontWeight.w600, color: ink)),
                    ],
                  ),
              ]),
      ),
    );
  }
}

// ---------- choose dates and send a request ----------

class BookScreen extends ConsumerStatefulWidget {
  final String listingId;
  const BookScreen(this.listingId, {super.key});
  @override
  ConsumerState<BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends ConsumerState<BookScreen> {
  DateTimeRange? dates;
  Map? price;
  String? problem;
  bool busy = false;

  Future<void> pickDates() async {
    final picked = await showDateRangePicker(
        context: context, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)));
    if (picked == null) return;
    setState(() {
      dates = picked;
      price = null;
      problem = null;
    });
    try {
      final q = await api.quote(widget.listingId, isoDate(picked.start), isoDate(picked.end));
      setState(() => price = q);
    } catch (e) {
      setState(() => problem = errorText(e));
    }
  }

  Future<void> send() async {
    setState(() => busy = true);
    try {
      final booking = await api.requestBooking(widget.listingId, isoDate(dates!.start), isoDate(dates!.end));
      ref.invalidate(myBookingsProvider);
      if (mounted) {
        showMessage(context, 'Request sent. The owner will answer soon.');
        context.pushReplacement('/booking/${booking.id}');
      }
    } catch (e) {
      if (mounted) showMessage(context, errorText(e));
    }
    if (mounted) setState(() => busy = false);
  }

  Widget row(String label, num value, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Text(label, style: TextStyle(fontWeight: bold ? FontWeight.bold : null)),
          const Spacer(),
          Text(pkr(value), style: TextStyle(fontWeight: bold ? FontWeight.bold : null)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final item = ref.watch(listingProvider(widget.listingId)).value;
    return Scaffold(
      appBar: AppBar(title: Text(item == null ? 'Book' : 'Book ${item.title}')),
      body: ListView(padding: pagePadding(context), children: [
        if (item != null) ...[
          Row(children: [
            ClipRRect(borderRadius: BorderRadius.circular(8), child: Photo(item.images.isEmpty ? null : item.images.first, width: 84, height: 84)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item.title, style: const TextStyle(fontSize: 16, color: ink)),
                const SizedBox(height: 4),
                PriceText(item.dailyRate, size: 18),
              ]),
            ),
          ]),
          const SizedBox(height: 16),
        ],
        OutlinedButton.icon(
          onPressed: pickDates,
          icon: const Icon(Icons.date_range),
          label: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(dates == null ? 'Choose rental dates' : '${niceDate(isoDate(dates!.start))} - ${niceDate(isoDate(dates!.end))}'),
          ),
        ),
        if (problem != null) Padding(padding: const EdgeInsets.all(12), child: Text(problem!, style: const TextStyle(color: Colors.red))),
        if (price != null) ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                row('${pkr(price!['daily_rate'])} x ${price!['days']} days', price!['rental_fee']),
                row('Service fee', price!['service_fee']),
                row('Refundable deposit', price!['deposit']),
                const Divider(),
                row('Total to pay', price!['total_amount'], bold: true),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          const Text('Rules', style: TextStyle(fontWeight: FontWeight.bold)),
          Text(price!['policy'], style: const TextStyle(color: Colors.black87)),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: busy ? null : send,
            child: const Padding(padding: EdgeInsets.all(12), child: Text('I agree, send request')),
          ),
          const Text('You pay only after the owner approves.', textAlign: TextAlign.center, style: TextStyle(color: muted)),
        ],
      ]),
    );
  }
}

// ---------- one booking ----------

class BookingScreen extends ConsumerWidget {
  final String id;
  const BookingScreen(this.id, {super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(bookingProvider(id));

    Future<void> act(String action, {String reason = '', String? done}) async {
      final ok = await tryCall(context, () => api.bookingAction(id, action, reason: reason), done: done);
      if (ok) {
        ref.invalidate(bookingProvider(id));
        ref.invalidate(myBookingsProvider);
      }
    }

    Future<void> withReason(String action, String title) async {
      final reason = await askText(context, title, 'Reason (optional)');
      if (reason != null) await act(action, reason: reason);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Booking')),
      body: data.when(
        loading: () => const Loading(),
        error: (e, _) => ErrorBox(e, () => ref.invalidate(bookingProvider(id))),
        data: (b) {
          final owner = b.iAmOwner;
          final s = b.status;
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(bookingProvider(id)),
            child: ListView(padding: pagePadding(context), children: [
              Row(children: [
                Photo(b.listing.images.isEmpty ? null : b.listing.images.first, width: 70, height: 70),
                const SizedBox(width: 12),
                Expanded(child: Text(b.listing.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
                StatusChip(s),
              ]),
              const SizedBox(height: 12),
              Text('${niceDate(b.startDate)} to ${niceDate(b.endDate)} (${b.days} days)'),
              Text(owner ? 'Renter: ${b.renterName}' : 'Owner: ${b.listing.ownerName}'),
              if (b.note != null) Text(b.note!, style: const TextStyle(color: Colors.red)),
              if (b.isLate) const Text('Returned late', style: TextStyle(color: Colors.red)),
              const Divider(height: 24),
              _money('Rental fee', b.rentalFee),
              _money('Service fee', b.serviceFee),
              _money('Deposit (refundable)', b.deposit),
              _money('Total', b.total, bold: true),
              const Divider(height: 24),

              // contact and exact place only after payment
              if (b.ownerPhone != null) ...[
                Text(owner ? 'Renter phone: ${b.renterPhone}' : 'Owner phone: ${b.ownerPhone}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const Text('Exact pickup point:'),
                AreaMap(b.listing.lat, b.listing.lng, exact: true),
                const SizedBox(height: 12),
              ],

              // ----- buttons for what can be done now -----
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
              if (owner && s == 'requested') ...[
                FilledButton(onPressed: () => act('approve', done: 'Approved. The renter will pay now.'), child: const Text('Approve')),
                OutlinedButton(onPressed: () => withReason('reject', 'Reject request'), child: const Text('Reject')),
              ],
              if (!owner && s == 'approved')
                FilledButton(onPressed: () => context.push('/booking/$id/pay'), child: Text('Pay ${pkr(b.total)} now')),
              if (s == 'confirmed') ...[
                FilledButton(onPressed: () => act('pickup', done: 'Pickup confirmed.'), child: const Text('Confirm pickup (item handed over)')),
                OutlinedButton(onPressed: () => conditionReport(context, ref, 'pickup'), child: const Text('Add pickup condition report')),
              ],
              if (s == 'active') ...[
                if (owner) FilledButton(onPressed: () => act('return', done: 'Return confirmed.'), child: const Text('Confirm return (item is back)')),
                OutlinedButton(onPressed: () => conditionReport(context, ref, 'return'), child: const Text('Add return condition report')),
              ],
              if (s == 'active' || s == 'returned')
                TextButton(onPressed: () => raiseDispute(context, ref), child: const Text('Report a problem (dispute)')),
              if (s == 'completed' && b.myReview == null)
                FilledButton(onPressed: () => writeReview(context, ref), child: Text('Review the ${owner ? 'renter' : 'owner'}')),
              if (b.myReview != null) Text('Your review: ${b.myReview!['rating']}★ ${b.myReview!['comment'] ?? ''}'),
              if (['requested', 'approved', 'confirmed'].contains(s))
                TextButton(onPressed: () => withReason('cancel', 'Cancel booking'),
                    child: const Text('Cancel booking', style: TextStyle(color: Colors.red))),
              ]),

              if (b.dispute != null) ...[
                const Divider(height: 24),
                Text('Dispute: ${b.dispute!['status']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(b.dispute!['description']),
                if (b.dispute!['decision'] != null)
                  Text('Decision: ${b.dispute!['decision']}, kept from deposit: ${pkr(b.dispute!['deduction_amount'] ?? 0)}'),
              ],
              if (b.conditionReports.isNotEmpty) ...[
                const Divider(height: 24),
                const Text('Condition reports', style: TextStyle(fontWeight: FontWeight.bold)),
                for (final r in b.conditionReports)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${r['stage']} · by ${r['by']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                        Text(r['notes']),
                        Wrap(spacing: 4, children: [for (final p in r['photos']) Photo(p, width: 70, height: 70)]),
                      ]),
                    ),
                  ),
              ],
              const Divider(height: 24),
              Text(b.policy, style: const TextStyle(color: muted, fontSize: 12)),
            ]),
          );
        },
      ),
    );
  }

  Widget _money(String label, double value, {bool bold = false}) => Row(children: [
        Text(label, style: TextStyle(fontWeight: bold ? FontWeight.bold : null)),
        const Spacer(),
        Text(pkr(value), style: TextStyle(fontWeight: bold ? FontWeight.bold : null)),
      ]);

  Future<void> conditionReport(BuildContext context, WidgetRef ref, String stage) async {
    final result = await Navigator.push<(String, List<XFile>)>(
        context, MaterialPageRoute(builder: (_) => NotesWithPhotos(title: '${stage[0].toUpperCase()}${stage.substring(1)} condition')));
    if (result == null || !context.mounted) return;
    await tryCall(context, () => api.conditionReport(id, stage, result.$1, result.$2), done: 'Condition report saved.');
    ref.invalidate(bookingProvider(id));
  }

  Future<void> raiseDispute(BuildContext context, WidgetRef ref) async {
    final result = await Navigator.push<(String, List<XFile>)>(
        context, MaterialPageRoute(builder: (_) => const NotesWithPhotos(title: 'What went wrong?')));
    if (result == null || !context.mounted) return;
    await tryCall(context, () => api.dispute(id, result.$1, result.$2), done: 'Dispute sent to the admin.');
    ref.invalidate(bookingProvider(id));
  }

  Future<void> writeReview(BuildContext context, WidgetRef ref) async {
    int stars = 5;
    final comment = TextEditingController();
    final send = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Your review'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  icon: Icon(i <= stars ? Icons.star : Icons.star_border, color: Colors.amber),
                  onPressed: () => update(() => stars = i),
                ),
            ]),
            TextField(controller: comment, maxLines: 3, decoration: const InputDecoration(hintText: 'Comment (optional)')),
          ]),
          actions: [FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Send'))],
        ),
      ),
    );
    if (send == true && context.mounted) {
      await tryCall(context, () => api.review(id, stars, comment.text), done: 'Thank you for your review.');
      ref.invalidate(bookingProvider(id));
    }
  }
}

/// Ask for one line of text. Returns null if the user pressed Back.
Future<String?> askText(BuildContext context, String title, String hint) {
  final box = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(controller: box, decoration: InputDecoration(hintText: hint)),
      actions: [FilledButton(onPressed: () => Navigator.pop(context, box.text), child: const Text('OK'))],
    ),
  );
}

/// Screen to write notes and add up to 6 photos (condition reports and disputes).
class NotesWithPhotos extends StatefulWidget {
  final String title;
  const NotesWithPhotos({required this.title, super.key});
  @override
  State<NotesWithPhotos> createState() => _NotesWithPhotosState();
}

class _NotesWithPhotosState extends State<NotesWithPhotos> {
  final notes = TextEditingController();
  final photos = <XFile>[];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListView(padding: pagePadding(context), children: [
        TextField(controller: notes, maxLines: 5, decoration: const InputDecoration(hintText: 'Write the details here')),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final p in photos) Chip(label: Text(p.name), onDeleted: () => setState(() => photos.remove(p))),
          if (photos.length < 6)
            ActionChip(
              avatar: const Icon(Icons.add_a_photo),
              label: const Text('Add photo'),
              onPressed: () async {
                final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80);
                if (picked != null) setState(() => photos.add(picked));
              },
            ),
        ]),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () {
            if (notes.text.trim().isEmpty) return showMessage(context, 'Please write something first.');
            Navigator.pop(context, (notes.text.trim(), photos));
          },
          child: const Text('Save'),
        ),
      ]),
    );
  }
}

// ---------- sandbox payment ----------

class PayScreen extends ConsumerStatefulWidget {
  final String bookingId;
  const PayScreen(this.bookingId, {super.key});
  @override
  ConsumerState<PayScreen> createState() => _PayScreenState();
}

class _PayScreenState extends ConsumerState<PayScreen> {
  late final Future<Map> checkout = api.checkout(widget.bookingId);
  bool busy = false;

  Future<void> pay(String paymentId, bool success) async {
    setState(() => busy = true);
    try {
      final result = await api.sandboxPay(paymentId, success);
      ref.invalidate(bookingProvider(widget.bookingId));
      ref.invalidate(myBookingsProvider);
      if (!mounted) return;
      if (result['status'] == 'succeeded') {
        showMessage(context, 'Payment done. Receipt ${result['receipt_no']}');
        context.pop();
      } else {
        showMessage(context, 'Payment failed. You can try again.');
      }
    } catch (e) {
      if (mounted) showMessage(context, errorText(e));
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Payment')),
      body: FutureBuilder<Map>(
        future: checkout,
        builder: (context, snap) {
          if (snap.hasError) return ErrorBox(snap.error!, () => context.pop());
          if (!snap.hasData) return const Loading();
          final payment = snap.data!;
          return ListView(padding: pagePadding(context, max: 480), children: [
            Container(
              padding: const EdgeInsets.all(12),
              color: Colors.amber.shade100,
              child: const Text('TEST MODE (sandbox). No real money is charged.', textAlign: TextAlign.center),
            ),
            const SizedBox(height: 24),
            Text(payment['item'], style: const TextStyle(fontSize: 18), textAlign: TextAlign.center),
            Text(pkr(payment['amount']), textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: green)),
            const SizedBox(height: 24),
            const TextField(decoration: InputDecoration(labelText: 'Card number', hintText: '4242 4242 4242 4242 (test card)'),
                enabled: false),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: busy ? null : () => pay(payment['payment_id'], true),
              child: const Padding(padding: EdgeInsets.all(12), child: Text('Pay (test success)')),
            ),
            TextButton(
              onPressed: busy ? null : () => pay(payment['payment_id'], false),
              child: const Text('Try a failed payment'),
            ),
          ]);
        },
      ),
    );
  }
}

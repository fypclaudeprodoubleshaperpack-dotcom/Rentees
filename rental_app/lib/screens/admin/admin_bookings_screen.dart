import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../shared/booking_detail_screen.dart';

/// UC-25: all bookings and payment records.
class AdminBookingsScreen extends StatelessWidget {
  const AdminBookingsScreen({super.key});

  @override
  Widget build(BuildContext context) => const DefaultTabController(
        length: 2,
        child: Column(children: [
          TabBar(tabs: [Tab(text: 'Bookings'), Tab(text: 'Payments')]),
          Expanded(child: TabBarView(children: [_Bookings(), _Payments()])),
        ]),
      );
}

class _Bookings extends StatefulWidget {
  const _Bookings();

  @override
  State<_Bookings> createState() => _BookingsState();
}

class _BookingsState extends State<_Bookings> {
  BookingStatus? _status;
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: TextField(
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search item or email'),
          onSubmitted: (v) => setState(() => _search = v.trim()),
        ),
      ),
      FilterChips<BookingStatus>(
        options: {null: 'All', for (final s in BookingStatus.values) s: bookingStatusLabel(s)},
        selected: _status,
        onSelected: (s) => setState(() => _status = s),
      ),
      Expanded(
        child: PagedList<Booking>(
          key: ValueKey('$_status$_search'),
          load: (page) => api.admin.bookings(statuses: _status == null ? null : [_status!], search: _search, page: page),
          emptyMessage: 'No bookings.',
          itemBuilder: (c, b, _) => BookingTile(
            booking: b,
            onTap: () => Navigator.push(
                c, MaterialPageRoute(builder: (_) => BookingDetailScreen(bookingId: b.id, adminView: true))),
          ),
        ),
      ),
    ]);
  }
}

class _Payments extends StatefulWidget {
  const _Payments();

  @override
  State<_Payments> createState() => _PaymentsState();
}

class _PaymentsState extends State<_Payments> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: TextField(
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Receipt number, item or email'),
          onSubmitted: (v) => setState(() => _search = v.trim()),
        ),
      ),
      Expanded(
        child: PagedList<Payment>(
          key: ValueKey(_search),
          load: (page) => api.admin.payments(search: _search, page: page),
          emptyMessage: 'No payment records.',
          itemBuilder: (c, p, _) => ListTile(
            leading: Icon(p.isRefund ? Icons.undo : Icons.credit_card),
            title: Text('${paymentKindLabel(p.kind)} · ${p.listingTitle}'),
            subtitle: Text('${p.receiptNo ?? p.providerRef} · ${p.bookingReference} · ${dateTime(p.createdAt)}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              StatusPill(paymentStatusLabel(p.status), p.status == PaymentStatus.succeeded ? kpiGreen : kpiAmber),
              const SizedBox(width: 10),
              Text(money(p.amount), style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
            onTap: () => Navigator.push(
                c, MaterialPageRoute(builder: (_) => BookingDetailScreen(bookingId: p.bookingId, adminView: true))),
          ),
        ),
      ),
    ]);
  }
}

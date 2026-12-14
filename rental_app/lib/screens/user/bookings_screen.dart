import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../shared/booking_detail_screen.dart';

/// Bookings tab: what I rent, and the requests on my items.
class BookingsScreen extends StatelessWidget {
  const BookingsScreen({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Bookings'),
            actions: const [NotificationBell()],
            bottom: const TabBar(tabs: [Tab(text: 'I am renting'), Tab(text: 'Requests on my items')]),
          ),
          body: const TabBarView(children: [_BookingList(role: 'renter'), _BookingList(role: 'owner')]),
        ),
      );
}

class _BookingList extends StatefulWidget {
  const _BookingList({required this.role});

  final String role;

  @override
  State<_BookingList> createState() => _BookingListState();
}

class _BookingListState extends State<_BookingList> with AutomaticKeepAliveClientMixin {
  bool _open = true;

  static const _openStatuses = [
    BookingStatus.requested, BookingStatus.approved, BookingStatus.confirmed,
    BookingStatus.active, BookingStatus.returned, BookingStatus.disputed,
  ];
  static const _pastStatuses = [
    BookingStatus.completed, BookingStatus.rejected, BookingStatus.cancelled, BookingStatus.expired,
  ];

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final api = apiOf(context);
    return Column(children: [
      FilterChips<bool>(
        options: const {true: 'Current', false: 'Past'},
        selected: _open,
        onSelected: (v) => setState(() => _open = v ?? true),
      ),
      Expanded(
        child: PagedList<Booking>(
          key: ValueKey(_open),
          load: (page) => api.bookings.list(role: widget.role, statuses: _open ? _openStatuses : _pastStatuses, page: page),
          emptyMessage: widget.role == 'renter'
              ? 'No bookings here. Find something on the Home tab.'
              : 'No requests here yet.',
          emptyIcon: Icons.event_note_outlined,
          itemBuilder: (c, b, reload) => BookingTile(
            booking: b,
            onTap: () async {
              await Navigator.push(c, MaterialPageRoute(builder: (_) => BookingDetailScreen(bookingId: b.id)));
              reload();
            },
          ),
        ),
      ),
    ]);
  }
}

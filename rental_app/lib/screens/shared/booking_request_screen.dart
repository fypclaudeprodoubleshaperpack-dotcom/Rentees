import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/common.dart';
import 'booking_detail_screen.dart';

/// UC-10: pick the pickup time and how long (by the hour or by the day),
/// see the rental fee, service fee, deposit and total with the
/// cancellation, damage and deposit policy, then send the request.
class BookingRequestScreen extends StatefulWidget {
  const BookingRequestScreen({super.key, required this.listing});

  final Listing listing;

  @override
  State<BookingRequestScreen> createState() => _BookingRequestScreenState();
}

/// Quick lengths to pick from.
const _lengths = [
  ('1 hour', Duration(hours: 1)),
  ('2 hours', Duration(hours: 2)),
  ('3 hours', Duration(hours: 3)),
  ('5 hours', Duration(hours: 5)),
  ('1 day', Duration(days: 1)),
  ('2 days', Duration(days: 2)),
  ('3 days', Duration(days: 3)),
  ('1 week', Duration(days: 7)),
];

class _BookingRequestScreenState extends State<BookingRequestScreen> {
  Availability? _availability;
  late DateTime _start = _nextHour();
  DateTime? _end;
  Quote? _quote;
  Object? _error;
  bool _busy = false;
  bool _agreed = false;
  final _message = TextEditingController();

  @override
  void initState() {
    super.initState();
    apiOf(context).listings.availability(widget.listing.id).then((a) {
      if (!mounted) return;
      setState(() {
        _availability = a;
        // not bookable yet today: start on its first free day at 10:00
        if (!a.dayHasRoom(_start) || _start.isBefore(a.availableFrom)) {
          var d = a.availableFrom.isAfter(_today) ? a.availableFrom : _today.add(const Duration(days: 1));
          for (var i = 0; i < 180 && !a.dayHasRoom(d); i++) {
            d = d.add(const Duration(days: 1));
          }
          _start = DateTime(d.year, d.month, d.day, 10);
        }
      });
    }, onError: (e) {
      if (mounted) setState(() => _error = e);
    });
  }

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  static DateTime _nextHour() {
    final n = DateTime.now().add(const Duration(hours: 1));
    return DateTime(n.year, n.month, n.day, n.hour);
  }

  DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

  Future<void> _pickStartDay() async {
    final a = _availability!;
    final first = a.availableFrom.isAfter(_today) ? a.availableFrom : _today;
    final d = await showDatePicker(
      context: context,
      firstDate: first,
      lastDate: a.availableTo ?? _today.add(const Duration(days: 180)),
      initialDate: _day(_start).isBefore(first) ? first : _day(_start),
      selectableDayPredicate: a.dayHasRoom,
      helpText: 'Pickup day',
    );
    if (d == null) return;
    final length = _end?.difference(_start);
    _setTimes(DateTime(d.year, d.month, d.day, _start.hour), length);
  }

  Future<void> _pickStartTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _start.hour, minute: 0),
      helpText: 'Pickup time',
    );
    if (t == null) return;
    final length = _end?.difference(_start);
    _setTimes(DateTime(_start.year, _start.month, _start.day, t.hour, t.minute), length);
  }

  /// Exact return day and time, for lengths not in the list.
  Future<void> _pickReturn() async {
    final a = _availability!;
    final d = await showDatePicker(
      context: context,
      firstDate: _day(_start),
      lastDate: a.availableTo ?? _day(_start).add(const Duration(days: 60)),
      initialDate: _day(_end ?? _start),
      helpText: 'Return day',
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: (_end ?? _start).hour, minute: 0),
      helpText: 'Return time',
    );
    if (t == null) return;
    final end = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    if (!end.isAfter(_start)) {
      if (mounted) showMessage(context, 'The return must be after the pickup.');
      return;
    }
    _setTimes(_start, end.difference(_start));
  }

  Future<void> _setTimes(DateTime start, Duration? length) async {
    setState(() {
      _start = start;
      _end = length == null ? null : start.add(length);
      _quote = null;
    });
    final end = _end;
    if (end == null) return;
    if (start.isBefore(DateTime.now().subtract(const Duration(minutes: 5)))) {
      showMessage(context, 'The pickup time has already passed. Pick a later time.');
      return;
    }
    final a = _availability;
    if (a != null && !a.isFree(start, end)) {
      showMessage(context, 'The item is not free for all of that time. Pick another time or a shorter length.');
    }
    final api = apiOf(context);
    final q = await guard(context, () => api.bookings.quote(widget.listing.id, start, end));
    if (mounted && _end == end && _start == start) setState(() => _quote = q);
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    final api = apiOf(context);
    final b = await guard(context,
        () => api.bookings.request(widget.listing.id, _start, _end!, message: _message.text.trim()));
    if (!mounted) return;
    setState(() => _busy = false);
    if (b != null) {
      showMessage(context, 'Request sent. The owner will answer soon.');
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => BookingDetailScreen(bookingId: b.id)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.listing;
    final q = _quote;
    final a = _availability;
    final taken = a?.on(_start) ?? const <UnavailableRange>[];
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Request booking')),
      body: _error != null
          ? ErrorView(error: _error!)
          : ContentWidth(
              maxWidth: 640,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: NetImage(l.cover, width: 56, height: 56),
                  title: Text(l.title),
                  subtitle: Text('${ratesLabel(l)} · ${l.areaText}'),
                ),
                const SizedBox(height: 8),
                Text('Pickup', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: a == null ? null : _pickStartDay,
                      icon: const Icon(Icons.event),
                      label: Text(date(_start)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: a == null ? null : _pickStartTime,
                      icon: const Icon(Icons.schedule),
                      label: Text(clock(_start)),
                    ),
                  ),
                ]),
                if (taken.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('Already taken that day: ${taken.map((r) => '${clock(r.start)}–${clock(r.end)}').join(', ')}',
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
                ],
                const SizedBox(height: 16),
                Text('How long?', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final (label, length) in _lengths)
                    ChoiceChip(
                      label: Text(label),
                      selected: _end != null && _end!.difference(_start) == length,
                      onSelected: a == null ? null : (_) => _setTimes(_start, length),
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.edit_calendar, size: 18),
                    label: const Text('Other return time'),
                    onPressed: a == null ? null : _pickReturn,
                  ),
                ]),
                if (_end != null) ...[
                  const SizedBox(height: 10),
                  Text('Return by ${dayClock(_end)}', style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                ],
                if (q != null) ...[
                  const SizedBox(height: 16),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(children: [
                        if (q.days > 0) _line('${money(q.dailyRate)} × ${duration(q.days, 0)}', money(q.days * q.dailyRate)),
                        if (q.hours > 0) _line('${money(q.hourlyRate)} × ${duration(0, q.hours)}', money(q.hours * q.hourlyRate)),
                        if (q.days > 0 && q.totalHours != q.days * 24 + q.hours)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text('${q.totalHours} hours are charged as ${duration(q.days, q.hours)}, which is cheaper.',
                                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary)),
                          ),
                        _line('Service fee (${(q.serviceFeeRate * 100).round()}%)', money(q.serviceFee)),
                        _line('Refundable deposit', money(q.deposit)),
                        const Divider(),
                        _line('Total', money(q.total), bold: true),
                        if (!q.isAvailable)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text('The item is not free at that time.', style: TextStyle(color: theme.colorScheme.error)),
                          ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _message,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Message to the owner (optional)'),
                  ),
                  const SizedBox(height: 12),
                  _policy('Cancellation', q.policy.cancellation),
                  _policy('Damage', q.policy.damage),
                  _policy('Deposit', q.policy.deposit),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _agreed,
                    onChanged: (v) => setState(() => _agreed = v ?? false),
                    title: const Text('I have read the cancellation, damage and deposit policy.'),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: !_busy && _agreed && q.isAvailable && !q.isOwnListing ? _send : null,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    child: const Text('Send request'),
                  ),
                  const SizedBox(height: 6),
                  Text('You pay only after the owner approves.', textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall),
                ],
              ]),
            ),
    );
  }

  Widget _line(String a, String b, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(a, style: bold ? const TextStyle(fontWeight: FontWeight.w800) : null)),
          Text(b, style: bold ? const TextStyle(fontWeight: FontWeight.w800) : null),
        ]),
      );

  Widget _policy(String title, String text) => ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text('$title policy'),
        childrenPadding: const EdgeInsets.only(bottom: 8),
        children: [Text(text)],
      );
}

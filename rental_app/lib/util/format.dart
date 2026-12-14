import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../api/models.dart';

/// Currency shown before prices. Change here, or build with
/// `--dart-define=CURRENCY=USD`.
const currency = String.fromEnvironment('CURRENCY', defaultValue: 'PKR');

final _money = NumberFormat('#,##0.00');
final _moneyWhole = NumberFormat('#,##0');
final _dateTime = DateFormat('d MMM yyyy, h:mm a');
final _date = DateFormat('d MMM yyyy');
final _shortDate = DateFormat('d MMM');
final _clock = DateFormat('h:mm a');
final _dayClock = DateFormat('EEE d MMM, h:mm a');

/// "1,234" for counts.
final countFormat = NumberFormat('#,##0');

/// "PKR 1,500" for whole amounts, "PKR 1,500.50" otherwise.
String money(num? v) {
  if (v == null) return '—';
  final f = v == v.roundToDouble() ? _moneyWhole : _money;
  return '$currency ${f.format(v)}';
}

String dateTime(DateTime? d) => d == null ? '—' : _dateTime.format(d.toLocal());
String date(DateTime? d) => d == null ? '—' : _date.format(d.toLocal());
String shortDate(DateTime? d) => d == null ? '—' : _shortDate.format(d.toLocal());
String clock(DateTime? d) => d == null ? '—' : _clock.format(d.toLocal());
String dayClock(DateTime? d) => d == null ? '—' : _dayClock.format(d.toLocal());

/// "Mon 3 Mar, 10:00 AM – 6:00 PM" on one day, otherwise both dates.
String timeRange(DateTime start, DateTime end) {
  final s = start.toLocal(), e = end.toLocal();
  final sameDay = s.year == e.year && s.month == e.month && s.day == e.day;
  return sameDay ? '${dayClock(s)} – ${clock(e)}' : '${dayClock(s)} – ${dayClock(e)}';
}

/// "2 days 3 hours", "1 day", "5 hours".
String duration(int days, int hours) {
  final parts = [
    if (days > 0) '$days day${days == 1 ? '' : 's'}',
    if (hours > 0) '$hours hour${hours == 1 ? '' : 's'}',
  ];
  return parts.isEmpty ? '0 hours' : parts.join(' ');
}

/// "4.5 (12)" or "New".
String rating(double? avg, int count) => avg == null || count == 0 ? 'New' : '${avg.toStringAsFixed(1)} ($count)';

/// "PKR 100/hour · PKR 500/day"
String ratesLabel(Listing l) => '${money(l.hourlyRate)}/hour · ${money(l.dailyRate)}/day';

/// "pending_review" → "Pending review"
String humanize(String s) {
  final t = s.replaceAll('_', ' ').replaceAll('-', ' ').trim();
  return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
}

String roleLabel(UserRole r) => switch (r) {
      UserRole.admin => 'Admin',
      UserRole.user => 'Owner & renter',
    };

String conditionLabel(ItemCondition c) => switch (c) {
      ItemCondition.newItem => 'New',
      ItemCondition.good => 'Good',
      ItemCondition.fair => 'Fair',
    };

String listingStatusLabel(ListingStatus s) => switch (s) {
      ListingStatus.draft => 'Draft',
      ListingStatus.pendingReview => 'Pending review',
      ListingStatus.active => 'Active',
      ListingStatus.paused => 'Paused',
      ListingStatus.rejected => 'Rejected',
      ListingStatus.deleted => 'Removed',
    };

Color listingStatusColor(ListingStatus s) => switch (s) {
      ListingStatus.draft => Colors.blueGrey,
      ListingStatus.pendingReview => Colors.orange,
      ListingStatus.active => Colors.green,
      ListingStatus.paused => Colors.grey,
      ListingStatus.rejected => Colors.red,
      ListingStatus.deleted => Colors.red,
    };

String bookingStatusLabel(BookingStatus s) => switch (s) {
      BookingStatus.requested => 'Requested',
      BookingStatus.approved => 'Awaiting payment',
      BookingStatus.confirmed => 'Confirmed',
      BookingStatus.active => 'In use',
      BookingStatus.returned => 'Returned',
      BookingStatus.disputed => 'Disputed',
      BookingStatus.completed => 'Completed',
      BookingStatus.rejected => 'Rejected',
      BookingStatus.cancelled => 'Cancelled',
      BookingStatus.expired => 'Expired',
    };

Color bookingStatusColor(BookingStatus s) => switch (s) {
      BookingStatus.requested => Colors.orange,
      BookingStatus.approved => Colors.amber.shade800,
      BookingStatus.confirmed => Colors.blue,
      BookingStatus.active => Colors.teal,
      BookingStatus.returned => Colors.indigo,
      BookingStatus.disputed => Colors.deepOrange,
      BookingStatus.completed => Colors.green,
      BookingStatus.rejected => Colors.red,
      BookingStatus.cancelled => Colors.grey,
      BookingStatus.expired => Colors.grey,
    };

String paymentKindLabel(PaymentKind k) => switch (k) {
      PaymentKind.charge => 'Payment',
      PaymentKind.rentalRefund => 'Rental refund',
      PaymentKind.depositRefund => 'Deposit refund',
    };

String paymentStatusLabel(PaymentStatus s) => switch (s) {
      PaymentStatus.pending => 'Pending',
      PaymentStatus.succeeded => 'Succeeded',
      PaymentStatus.failed => 'Failed',
      PaymentStatus.expired => 'Expired',
    };

String reportStatusLabel(ReportStatus s) => switch (s) {
      ReportStatus.open => 'Open',
      ReportStatus.actionTaken => 'Action taken',
      ReportStatus.dismissed => 'Dismissed',
    };

String disputeStatusLabel(DisputeStatus s) => switch (s) {
      DisputeStatus.open => 'Open',
      DisputeStatus.underReview => 'Under review',
      DisputeStatus.resolved => 'Resolved',
    };

String disputeDecisionLabel(DisputeDecision d) => switch (d) {
      DisputeDecision.fullRefund => 'Full deposit refund',
      DisputeDecision.partialDeduction => 'Partial deduction',
      DisputeDecision.fullDeduction => 'Full deduction',
    };

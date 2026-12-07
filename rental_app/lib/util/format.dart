import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../api/models.dart';

/// Currency shown before prices. Change here, or build with
/// `--dart-define=CURRENCY=USD`.
const currency = String.fromEnvironment('CURRENCY', defaultValue: 'PKR');

final _money = NumberFormat('#,##0.00');
final _moneyWhole = NumberFormat('#,##0');
final _dateTime = DateFormat('d MMM yyyy, h:mm a');
final _date = DateFormat('d MMM yyyy');

/// "PKR 1,500" for whole amounts, "PKR 1,500.50" otherwise.
String money(num? v) {
  if (v == null) return '—';
  final f = v == v.roundToDouble() ? _moneyWhole : _money;
  return '$currency ${f.format(v)}';
}
String dateTime(DateTime? d) => d == null ? '—' : _dateTime.format(d);
String date(DateTime? d) => d == null ? '—' : _date.format(d);

/// "3 × 1 day (72 h)"
String planLabel(RentalPlan plan, int quantity) {
  final hours = plan.hours * quantity;
  return quantity == 1 ? plan.label : '$quantity × ${plan.label} ($hours h)';
}

Color orderStatusColor(OrderStatus s) => switch (s) {
      OrderStatus.pending => Colors.orange,
      OrderStatus.accepted => Colors.blue,
      OrderStatus.active => Colors.teal,
      OrderStatus.completed => Colors.green,
      OrderStatus.rejected => Colors.red,
      OrderStatus.cancelled => Colors.grey,
    };

String orderStatusLabel(OrderStatus s) => switch (s) {
      OrderStatus.pending => 'Pending',
      OrderStatus.accepted => 'Accepted',
      OrderStatus.active => 'Active',
      OrderStatus.completed => 'Completed',
      OrderStatus.rejected => 'Rejected',
      OrderStatus.cancelled => 'Cancelled',
    };

Color productStatusColor(ProductStatus s) => switch (s) {
      ProductStatus.pending => Colors.orange,
      ProductStatus.approved => Colors.green,
      ProductStatus.rejected => Colors.red,
    };

String productStatusLabel(ProductStatus s) => switch (s) {
      ProductStatus.pending => 'Waiting approval',
      ProductStatus.approved => 'Approved',
      ProductStatus.rejected => 'Rejected',
    };

String roleLabel(UserRole r) => switch (r) {
      UserRole.admin => 'Admin',
      UserRole.renter => 'Renter',
      UserRole.customer => 'Customer',
    };

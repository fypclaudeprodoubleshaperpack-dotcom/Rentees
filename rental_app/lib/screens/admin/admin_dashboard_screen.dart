import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/common.dart';

/// UC-25: platform statistics with shortcuts to the work waiting.
class AdminDashboardScreen extends StatelessWidget {
  const AdminDashboardScreen({super.key, required this.open});

  /// Opens a tab of the admin shell.
  final ValueChanged<int> open;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return AsyncView<AdminStats>(
      load: api.admin.stats,
      builder: (context, s, reload) {
        final pending = s.listings['pending_review'] ?? 0;
        final columns = (MediaQuery.sizeOf(context).width / 280).floor().clamp(1, 4);
        return RefreshIndicator(
          onRefresh: reload,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            if (pending > 0 || s.openReports > 0 || s.openDisputes > 0) ...[
              ActionBanner(
                icon: Icons.pending_actions,
                title: 'Waiting for you',
                message: '$pending listing(s) to review · ${s.openReports} open report(s) · ${s.openDisputes} dispute(s)',
                buttonLabel: pending > 0 ? 'Review listings' : (s.openDisputes > 0 ? 'Open disputes' : 'Open reports'),
                onPressed: () => open(pending > 0 ? 1 : (s.openDisputes > 0 ? 5 : 4)),
              ),
              const SizedBox(height: 16),
            ],
            DashGrid(columns: columns, children: [
              KpiTile(label: 'Active users', value: countFormat.format(s.users['active'] ?? 0), icon: Icons.people,
                  accent: kpiGreen, note: '${s.newUsers7d} new this week', onTap: () => open(2)),
              KpiTile(label: 'Active listings', value: countFormat.format(s.listings['active'] ?? 0), icon: Icons.inventory_2,
                  accent: kpiBlue, note: '$pending pending review', onTap: () => open(1)),
              KpiTile(label: 'Bookings', value: countFormat.format(s.bookings.values.fold(0, (a, b) => a + b)),
                  icon: Icons.event_note, accent: kpiPurple, note: '${s.newBookings7d} this week', onTap: () => open(3)),
              KpiTile(label: 'Payments', value: money(s.paymentsTotal), icon: Icons.payments, accent: kpiAmber,
                  note: 'Refunds ${money(s.refundsTotal)}', onTap: () => open(3)),
              KpiTile(label: 'Service fees', value: money(s.serviceFeesTotal), icon: Icons.percent, accent: kpiDeepGreen),
              KpiTile(label: 'Owner earnings', value: money(s.ownerEarningsTotal), icon: Icons.account_balance_wallet,
                  accent: kpiOrange),
              KpiTile(label: 'Open reports', value: '${s.openReports}', icon: Icons.flag, accent: kpiViolet, onTap: () => open(4)),
              KpiTile(label: 'Open disputes', value: '${s.openDisputes}', icon: Icons.gavel, accent: const Color(0xFFE5484D),
                  onTap: () => open(5)),
            ]),
            const SizedBox(height: 16),
            DashGrid(columns: columns >= 3 ? 3 : 1, children: [
              SectionCard(icon: Icons.event_note, title: 'Bookings by status', child: _Counts({
                for (final st in BookingStatus.values) bookingStatusLabel(st): s.bookings[st.wire] ?? 0,
              })),
              SectionCard(icon: Icons.inventory_2, title: 'Listings by status', child: _Counts({
                for (final st in ListingStatus.values) listingStatusLabel(st): s.listings[st.wire] ?? 0,
              })),
              SectionCard(icon: Icons.category, title: 'Top categories', child: _Counts({
                for (final (name, n) in s.topCategories) name: n,
              })),
            ]),
          ]),
        );
      },
    );
  }
}

class _Counts extends StatelessWidget {
  const _Counts(this.counts);

  final Map<String, int> counts;

  @override
  Widget build(BuildContext context) {
    final max = counts.values.fold(1, (a, b) => a > b ? a : b);
    if (counts.isEmpty) return const Text('Nothing yet.');
    return Column(children: [
      for (final e in counts.entries)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            SizedBox(width: 150, child: Text(e.key, overflow: TextOverflow.ellipsis)),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: e.value / max, minHeight: 8),
              ),
            ),
            SizedBox(width: 40, child: Text('${e.value}', textAlign: TextAlign.right)),
          ]),
        ),
    ]);
  }
}

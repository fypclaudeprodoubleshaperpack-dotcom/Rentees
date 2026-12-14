import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/common.dart';
import '../shared/order_detail_screen.dart';
import 'product_form_screen.dart';
import 'renter_shell.dart';

class RenterDashboardScreen extends StatelessWidget {
  const RenterDashboardScreen({super.key, required this.onOpenTab});

  /// Switch the bottom tab (1 = items, 2 = orders).
  final ValueChanged<int> onOpenTab;

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AppState>().user;
    final name = firstName(user?.fullName);
    final approved = user?.isApproved ?? false;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        body: AsyncView<RenterDashboard>(
          load: () async {
            final d = await apiOf(context).renter.dashboard();
            if (context.mounted && d.isApproved != context.read<AppState>().user?.isApproved) {
              context.read<AppState>().refreshUser();
            }
            return d;
          },
          builder: (context, d, reload) => LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final wide = width >= 1000;
              final pad = wide ? 32.0 : 16.0;
              final newRequests = d.orders[OrderStatus.pending] ?? 0;
              final live = d.productsByStatus[ProductStatus.approved] ?? 0;
              final waiting = d.productsByStatus[ProductStatus.pending] ?? 0;

              final pipeline = SectionCard(
                icon: Icons.inbox_rounded,
                title: 'Order Requests',
                onViewAll: () => onOpenTab(2),
                child: OrderPipeline(
                  counts: d.orders,
                  pendingLabel: 'New',
                  onOpen: (_) => onOpenTab(2),
                  footer: newRequests == 0
                      ? 'No requests waiting for your reply.'
                      : '$newRequests new request${newRequests == 1 ? '' : 's'} waiting for your reply.',
                ),
              );

              final recent = SectionCard(
                icon: Icons.receipt_long_rounded,
                title: 'Recent Orders',
                onViewAll: () => onOpenTab(2),
                child: OrderRows(
                  orders: d.recentOrders,
                  detail: (o) => '${o.customer.fullName} · ${o.product.title}',
                  onOpen: (o) async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => OrderDetailScreen(orderId: o.id, viewer: UserRole.renter),
                      ),
                    );
                    reload();
                  },
                ),
              );

              return RefreshIndicator(
                onRefresh: reload,
                edgeOffset: MediaQuery.paddingOf(context).top,
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    BrandHeader(
                      panel: 'Renter Panel',
                      title: name.isEmpty ? '${timeGreeting()}!' : '${timeGreeting()}, $name!',
                      subtitle: "Here's how your rental business is doing today.",
                      horizontalPadding: pad,
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(pad, 18, pad, 28),
                      child: ContentWidth(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!approved) ...[
                              const ApprovalBanner(margin: EdgeInsets.zero),
                              const SizedBox(height: 14),
                            ],
                            DashGrid(
                              columns: width >= 900 ? 4 : 2,
                              children: [
                                KpiTile(
                                  label: 'This Month',
                                  value: money(d.earningsThisMonth),
                                  icon: Icons.trending_up_rounded,
                                  accent: kpiGreen,
                                  note: 'Earned so far',
                                  noteIcon: Icons.calendar_month_rounded,
                                ),
                                KpiTile(
                                  label: 'Total Earnings',
                                  value: money(d.earningsTotal),
                                  icon: Icons.account_balance_wallet_rounded,
                                  accent: kpiDeepGreen,
                                  note: 'All completed rentals',
                                  noteIcon: Icons.check_circle_rounded,
                                ),
                                KpiTile(
                                  label: 'Not Paid Yet',
                                  value: money(d.unpaidAmount),
                                  icon: Icons.pending_actions_rounded,
                                  accent: kpiAmber,
                                  note: 'To collect',
                                  noteIcon: Icons.schedule_rounded,
                                  onTap: () => onOpenTab(2),
                                ),
                                KpiTile(
                                  label: 'My Items',
                                  value: countFormat.format(d.productsTotal),
                                  icon: Icons.view_in_ar_rounded,
                                  accent: kpiPurple,
                                  note: waiting > 0 ? '$waiting waiting approval' : '$live live',
                                  noteIcon: waiting > 0 ? Icons.hourglass_top_rounded : Icons.storefront_rounded,
                                  onTap: () => onOpenTab(1),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            if (wide)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(flex: 5, child: pipeline),
                                  const SizedBox(width: 14),
                                  Expanded(flex: 6, child: recent),
                                ],
                              )
                            else ...[
                              pipeline,
                              const SizedBox(height: 14),
                              recent,
                            ],
                            const SizedBox(height: 14),
                            ActionBanner(
                              icon: Icons.add_business_rounded,
                              title: 'Grow your earnings',
                              message: approved
                                  ? 'More listings mean more bookings. Add photos and prices in a minute.'
                                  : 'You can list items as soon as an admin approves your account.',
                              buttonLabel: 'List a new item',
                              onPressed: approved
                                  ? () async {
                                      await Navigator.push(
                                        context,
                                        MaterialPageRoute(builder: (_) => const ProductFormScreen()),
                                      );
                                      reload();
                                    }
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/common.dart';
import '../shared/order_detail_screen.dart';
import 'admin_reviews_screen.dart';

class AdminDashboardScreen extends StatelessWidget {
  const AdminDashboardScreen({
    super.key,
    required this.openUsersWaiting,
    required this.openProducts,
    required this.openOrders,
  });

  final VoidCallback openUsersWaiting;
  final ValueChanged<ProductStatus?> openProducts;
  final ValueChanged<OrderStatus?> openOrders;

  @override
  Widget build(BuildContext context) {
    final name = firstName(context.watch<AppState>().user?.fullName);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        body: AsyncView<AdminDashboard>(
          load: () => apiOf(context).admin.dashboard(),
          builder: (context, d, reload) => LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final wide = width >= 1000;
              final pad = wide ? 32.0 : 16.0;

              final overview = SectionCard(
                icon: Icons.assignment_rounded,
                title: 'Order Overview',
                onViewAll: () => openOrders(null),
                child: OrderPipeline(
                  counts: d.orders,
                  onOpen: openOrders,
                  footer: '${countFormat.format(d.ordersTotal)} orders in total · '
                      '${countFormat.format(d.ordersToday)} placed today',
                ),
              );

              final latest = SectionCard(
                icon: Icons.shopping_cart_rounded,
                title: 'Latest Orders',
                onViewAll: () => openOrders(null),
                child: OrderRows(
                  orders: d.recentOrders,
                  detail: (o) => '${o.customer.fullName} · ${money(o.totalAmount)}',
                  onOpen: (o) async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => OrderDetailScreen(orderId: o.id, viewer: UserRole.admin),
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
                      panel: 'Admin Panel',
                      title: name.isEmpty ? '${timeGreeting()}!' : '${timeGreeting()}, $name!',
                      subtitle: "Here's what's happening across your rental marketplace.",
                      horizontalPadding: pad,
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(pad, 18, pad, 28),
                      child: ContentWidth(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            DashGrid(
                              columns: width >= 900 ? 4 : 2,
                              children: [
                                KpiTile(
                                  label: 'Total Users',
                                  value: countFormat.format(d.users['total'] ?? 0),
                                  icon: Icons.people_alt_rounded,
                                  accent: kpiGreen,
                                  note: '+${d.users['new_last_7_days'] ?? 0} this week',
                                ),
                                KpiTile(
                                  label: 'Total Products',
                                  value: countFormat.format(d.productsTotal),
                                  icon: Icons.view_in_ar_rounded,
                                  accent: kpiPurple,
                                  note: '${d.productsByStatus[ProductStatus.approved] ?? 0} live',
                                  noteIcon: Icons.check_circle_rounded,
                                  onTap: () => openProducts(null),
                                ),
                                KpiTile(
                                  label: 'Total Orders',
                                  value: countFormat.format(d.ordersTotal),
                                  icon: Icons.shopping_cart_rounded,
                                  accent: kpiAmber,
                                  note: '${d.ordersToday} today',
                                  onTap: () => openOrders(null),
                                ),
                                KpiTile(
                                  label: 'Total Revenue',
                                  value: money(d.revenueTotal),
                                  icon: Icons.attach_money_rounded,
                                  accent: kpiDeepGreen,
                                  note: '${money(d.revenueToday)} today',
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            DashGrid(
                              columns: 2,
                              children: [
                                _ApprovalCard(
                                  label: 'Accounts Waiting Approval',
                                  count: d.accountsWaitingApproval,
                                  icon: Icons.person_add_alt_1_rounded,
                                  accent: kpiOrange,
                                  onTap: openUsersWaiting,
                                ),
                                _ApprovalCard(
                                  label: 'Products Waiting Approval',
                                  count: d.productsWaitingApproval,
                                  icon: Icons.view_in_ar_rounded,
                                  accent: kpiViolet,
                                  onTap: () => openProducts(ProductStatus.pending),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            if (wide)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(flex: 5, child: overview),
                                  const SizedBox(width: 14),
                                  Expanded(flex: 6, child: latest),
                                ],
                              )
                            else ...[
                              overview,
                              const SizedBox(height: 14),
                              latest,
                            ],
                            const SizedBox(height: 14),
                            ActionBanner(
                              icon: Icons.verified_user_rounded,
                              title: 'Keep your marketplace safe and trusted!',
                              message: 'Review pending items and customer feedback regularly.',
                              buttonLabel: 'Go to Reviews',
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(builder: (_) => const AdminReviewsScreen()),
                              ),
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

class _ApprovalCard extends StatelessWidget {
  const _ApprovalCard({
    required this.label,
    required this.count,
    required this.icon,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final int count;
  final IconData icon;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final clear = count == 0;

    return TintCard(
      accent: accent,
      strength: 1.8,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(shape: BoxShape.circle, color: accent.withValues(alpha: .16)),
                child: Icon(icon, color: accent, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.2),
                ),
              ),
            ],
          ),
          const Spacer(),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      countFormat.format(count),
                      style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, height: 1),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      clear ? 'All caught up' : 'Needs review',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: clear ? colors.onSurfaceVariant : accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(shape: BoxShape.circle, color: accent.withValues(alpha: .16)),
                child: Icon(Icons.chevron_right_rounded, color: colors.onSurface),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

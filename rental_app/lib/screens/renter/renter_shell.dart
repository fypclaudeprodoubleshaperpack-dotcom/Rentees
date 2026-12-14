import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../shared/profile_screen.dart';
import 'renter_dashboard_screen.dart';
import 'renter_orders_screen.dart';
import 'renter_products_screen.dart';

class RenterShell extends StatefulWidget {
  const RenterShell({super.key});

  @override
  State<RenterShell> createState() => _RenterShellState();
}

class _RenterShellState extends State<RenterShell> {
  int _tab = 0;
  int _visit = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      RenterDashboardScreen(key: ValueKey('dash$_visit'), onOpenTab: (i) => setState(() => _tab = i)),
      RenterProductsScreen(key: ValueKey('prod$_visit')),
      RenterOrdersScreen(key: ValueKey('ord$_visit')),
      const ProfileScreen(),
    ];
    return Scaffold(
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() {
          if (i != _tab) _visit++;
          _tab = i;
        }),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Dashboard'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'My items'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Orders'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
        ],
      ),
    );
  }
}

/// Shown to renters and customers an admin hasn't approved yet.
class ApprovalBanner extends StatelessWidget {
  const ApprovalBanner({super.key, this.margin = const EdgeInsets.fromLTRB(12, 8, 12, 4)});

  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AppState>().user;
    if (user == null || user.isApproved) return const SizedBox.shrink();
    final theme = Theme.of(context);
    const accent = Color(0xFFF28C38);

    return Padding(
      padding: margin,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: theme.brightness == Brightness.dark ? .16 : .10),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: accent.withValues(alpha: .35)),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(shape: BoxShape.circle, color: accent.withValues(alpha: .18)),
              child: const Icon(Icons.hourglass_top_rounded, color: accent, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user.isRenter
                        ? 'Your account is waiting for admin approval. You can add products once approved.'
                        : 'We are checking your ID card. You can browse now and order once approved.',
                    style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600, height: 1.35),
                  ),
                  InkWell(
                    onTap: () => context.read<AppState>().refreshUser(),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        'Check again',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

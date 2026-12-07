import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../app_theme.dart';
import '../../widgets/common.dart';
import '../shared/profile_screen.dart';
import 'admin_categories_screen.dart';
import 'admin_dashboard_screen.dart';
import 'admin_orders_screen.dart';
import 'admin_products_screen.dart';
import 'admin_reviews_screen.dart';
import 'admin_users_screen.dart';

class AdminShell extends StatefulWidget {
  const AdminShell({super.key});

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _tab = 0;
  int _visit = 0;
  bool _usersWaiting = false;

  ProductStatus? _productStatus = ProductStatus.pending;
  OrderStatus? _orderStatus;

  void _open(
    int tab, {
    bool usersWaiting = false,
    ProductStatus? productStatus,
    OrderStatus? orderStatus,
  }) {
    setState(() {
      _visit++;
      _tab = tab;
      _usersWaiting = usersWaiting;

      if (tab == 2) {
        _productStatus = productStatus;
      }

      if (tab == 3) {
        _orderStatus = orderStatus;
      }
    });
  }

  List<Widget> _pages() => [
        AdminDashboardScreen(
          key: ValueKey('d$_visit'),
          openUsersWaiting: () =>
              _open(1, usersWaiting: true),
          openProducts: (s) =>
              _open(2, productStatus: s),
          openOrders: (s) =>
              _open(3, orderStatus: s),
        ),

        AdminUsersScreen(
          key: ValueKey('u$_visit'),
          initialWaitingOnly: _usersWaiting,
        ),

        AdminProductsScreen(
          key: ValueKey('p$_visit'),
          initialStatus: _productStatus,
        ),

        AdminOrdersScreen(
          key: ValueKey('o$_visit'),
          initialStatus: _orderStatus,
        ),

        const _MoreScreen(),
      ];

  @override
  Widget build(BuildContext context) {
    final pages = _pages();

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 980) {
            return Row(
              children: [
                const _AdminSidebar(),

                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant,
                ),

                Expanded(
                  child: IndexedStack(
                    index: _tab,
                    children: pages,
                  ),
                ),
              ],
            );
          }

          return IndexedStack(
            index: _tab,
            children: pages,
          );
        },
      ),

      // Mobile navigation
      bottomNavigationBar:
          MediaQuery.sizeOf(context).width < 980
              ? NavigationBar(
                  selectedIndex: _tab,
                  onDestinationSelected: (i) {
                    setState(() {
                      if (i != _tab) _visit++;

                      _usersWaiting = false;
                      _tab = i;
                    });
                  },
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.space_dashboard_outlined),
                      selectedIcon: Icon(Icons.space_dashboard),
                      label: 'Dashboard',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.people_outline),
                      selectedIcon: Icon(Icons.people),
                      label: 'Users',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.inventory_2_outlined),
                      selectedIcon: Icon(Icons.inventory_2),
                      label: 'Products',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.receipt_long_outlined),
                      selectedIcon: Icon(Icons.receipt_long),
                      label: 'Orders',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.grid_view_rounded),
                      label: 'More',
                    ),
                  ],
                )
              : null,
    );
  }
}

// DESKTOP SIDEBAR

class _AdminSidebar extends StatelessWidget {
  const _AdminSidebar();

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AppState>().user;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final selected =
        context.findAncestorStateOfType<_AdminShellState>()?._tab ?? 0;

    void navigate(int index) {
      final shell =
          context.findAncestorStateOfType<_AdminShellState>();

      if (shell != null) {
        shell.setState(() {
          if (shell._tab != index) {
            shell._visit++;
          }

          shell._usersWaiting = false;
          shell._tab = index;
        });
      }
    }

    final items = const [
      (
        Icons.space_dashboard_rounded,
        Icons.space_dashboard_outlined,
        'Dashboard'
      ),
      (
        Icons.people_alt_rounded,
        Icons.people_outline,
        'Users'
      ),
      (
        Icons.inventory_2_rounded,
        Icons.inventory_2_outlined,
        'Products'
      ),
      (
        Icons.receipt_long_rounded,
        Icons.receipt_long_outlined,
        'Orders'
      ),
      (
        Icons.grid_view_rounded,
        Icons.grid_view_outlined,
        'More tools'
      ),
    ];

    return Container(
      width: 252,

      color: theme.brightness == Brightness.dark
          ? const Color(0xFF141E19)
          : Colors.white,

      padding: const EdgeInsets.fromLTRB(
        18,
        26,
        18,
        18,
      ),

      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // BRAND LOGO

          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  Icons.home_work_rounded,
                  color: colors.onPrimary,
                ),
              ),

              const SizedBox(width: 11),

              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'RentEase',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),

                  Text(
                    'ADMIN WORKSPACE',
                    style: theme.textTheme.labelSmall?.copyWith(
                      letterSpacing: 1.2,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 38),

          Text(
            'WORKSPACE',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
              letterSpacing: 1.4,
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 12),

          // SIDEBAR NAVIGATION

          for (var i = 0; i < items.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _SidebarItem(
                icon: selected == i
                    ? items[i].$1
                    : items[i].$2,
                label: items[i].$3,
                selected: selected == i,
                onTap: () => navigate(i),
              ),
            ),

          const Spacer(),

          // ADMIN PROFILE

          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest
                  .withValues(alpha: .55),
              borderRadius: BorderRadius.circular(16),
            ),

            child: Row(
              children: [
                CircleAvatar(
                  radius: 19,
                  backgroundColor: colors.primaryContainer,
                  child: Icon(
                    Icons.admin_panel_settings_outlined,
                    color: colors.onPrimaryContainer,
                  ),
                ),

                const SizedBox(width: 10),

                Expanded(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Text(
                        user?.fullName ?? 'Administrator',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge
                            ?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      Text(
                        'Administrator',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // THEME SWITCH

          _SidebarItem(
            icon: theme.brightness == Brightness.dark
                ? Icons.light_mode_outlined
                : Icons.dark_mode_outlined,
            label: theme.brightness == Brightness.dark
                ? 'Switch to light mode'
                : 'Switch to dark mode',
            selected: false,
            onTap: () {
              context.read<ThemeModeController>().toggle();
            },
          ),

          // PROFILE

          _SidebarItem(
            icon: Icons.person_outline_rounded,
            label: 'My profile',
            selected: false,
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const ProfileScreen(),
                ),
              );
            },
          ),

          // LOGOUT

          _SidebarItem(
            icon: Icons.logout_rounded,
            label: 'Sign out',
            selected: false,
            onTap: () async {
              final ok = await confirm(
                context,
                title: 'Sign out?',
                message: 'You will need to log in again.',
              );

              if (ok && context.mounted) {
                await context.read<AppState>().logout();
              }
            },
          ),
        ],
      ),
    );
  }
}

// SIDEBAR ITEM

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Material(
      color: selected
          ? colors.primaryContainer.withValues(alpha: .75)
          : Colors.transparent,

      borderRadius: BorderRadius.circular(12),

      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,

        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 12,
          ),

          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected
                    ? colors.onPrimaryContainer
                    : colors.onSurfaceVariant,
              ),

              const SizedBox(width: 12),

              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontWeight: selected
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: selected
                        ? colors.onPrimaryContainer
                        : colors.onSurface,
                  ),
                ),
              ),

              if (selected)
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: colors.onPrimaryContainer,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// MORE SCREEN

class _MoreScreen extends StatelessWidget {
  const _MoreScreen();

  @override
  Widget build(BuildContext context) {
    void go(Widget w) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => w),
      );
    }

    final isDark =
        Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('More tools'),
        actions: const [NotificationBell()],
      ),

      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _MoreTile(
            icon: Icons.category_outlined,
            title: 'Categories',
            subtitle: 'Manage product categories',
            onTap: () => go(const AdminCategoriesScreen()),
          ),

          _MoreTile(
            icon: Icons.reviews_outlined,
            title: 'Reviews',
            subtitle: 'Manage customer reviews',
            onTap: () => go(const AdminReviewsScreen()),
          ),

          _MoreTile(
            icon: Icons.person_outline,
            title: 'My profile',
            subtitle: 'Manage administrator profile',
            onTap: () => go(const ProfileScreen()),
          ),

          _MoreTile(
            icon: isDark
                ? Icons.light_mode_outlined
                : Icons.dark_mode_outlined,
            title: isDark
                ? 'Light appearance'
                : 'Dark appearance',
            subtitle: 'Switch application theme',
            onTap: () {
              context.read<ThemeModeController>().toggle();
            },
          ),

          _MoreTile(
            icon: Icons.logout_rounded,
            title: 'Sign out',
            subtitle: 'End your administrator session',
            onTap: () async {
              final ok = await confirm(
                context,
                title: 'Sign out?',
                message: 'You will need to log in again.',
              );

              if (ok && context.mounted) {
                await context.read<AppState>().logout();
              }
            },
          ),
        ],
      ),
    );
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),

      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 7,
        ),

        leading: CircleAvatar(
          child: Icon(icon),
        ),

        title: Text(
          title,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
          ),
        ),

        subtitle: Text(subtitle),

        trailing: const Icon(Icons.chevron_right),

        onTap: onTap,
      ),
    );
  }
}
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../app_theme.dart';
import '../../widgets/brand.dart';
import 'admin_bookings_screen.dart';
import 'admin_catalog_screen.dart';
import 'admin_dashboard_screen.dart';
import 'admin_listings_screen.dart';
import 'admin_moderation_screen.dart';
import 'admin_settings_screen.dart';
import 'admin_users_screen.dart';

/// The admin dashboard (FR-14): a side rail on wide screens, a drawer on phones.
class AdminShell extends StatefulWidget {
  const AdminShell({super.key});

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _tab = 0;
  int _visit = 0;

  static const _items = [
    (Icons.dashboard_outlined, 'Dashboard'),
    (Icons.fact_check_outlined, 'Listings'),
    (Icons.people_outline, 'Users'),
    (Icons.event_note_outlined, 'Bookings & payments'),
    (Icons.flag_outlined, 'Reports'),
    (Icons.gavel_outlined, 'Disputes'),
    (Icons.category_outlined, 'Categories & rules'),
    (Icons.settings_outlined, 'Settings & audit log'),
  ];

  void _open(int i) => setState(() {
        _tab = i;
        _visit++;
      });

  Widget _page() => switch (_tab) {
        0 => AdminDashboardScreen(key: ValueKey('d$_visit'), open: _open),
        1 => AdminListingsScreen(key: ValueKey('l$_visit')),
        2 => AdminUsersScreen(key: ValueKey('u$_visit')),
        3 => AdminBookingsScreen(key: ValueKey('b$_visit')),
        4 => AdminReportsScreen(key: ValueKey('r$_visit')),
        5 => AdminDisputesScreen(key: ValueKey('x$_visit')),
        6 => AdminCatalogScreen(key: ValueKey('c$_visit')),
        _ => AdminSettingsScreen(key: ValueKey('s$_visit')),
      };

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final title = Text(_items[_tab].$2);
    final actions = [
      const ThemeToggleDark(),
      IconButton(
        tooltip: 'Log out',
        icon: const Icon(Icons.logout),
        onPressed: () => context.read<AppState>().logout(),
      ),
    ];
    if (!wide) {
      return Scaffold(
        appBar: AppBar(title: title, actions: actions),
        drawer: NavigationDrawer(
          selectedIndex: _tab,
          onDestinationSelected: (i) {
            Navigator.pop(context);
            _open(i);
          },
          children: [
            const Padding(padding: EdgeInsets.all(20), child: RentEaseWordmark(panel: 'Admin')),
            for (final (icon, label) in _items) NavigationDrawerDestination(icon: Icon(icon), label: Text(label)),
          ],
        ),
        body: _page(),
      );
    }
    return Scaffold(
      body: Row(children: [
        NavigationRail(
          extended: MediaQuery.sizeOf(context).width >= 1200,
          selectedIndex: _tab,
          onDestinationSelected: _open,
          leading: const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: RentEaseLogo(size: 40)),
          destinations: [
            for (final (icon, label) in _items) NavigationRailDestination(icon: Icon(icon), label: Text(label)),
          ],
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: Scaffold(
            appBar: AppBar(title: title, actions: actions),
            body: _page(),
          ),
        ),
      ]),
    );
  }
}

/// Light / dark switch for ordinary (non-green) app bars.
class ThemeToggleDark extends StatelessWidget {
  const ThemeToggleDark({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      tooltip: dark ? 'Light mode' : 'Dark mode',
      icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
      onPressed: () => context.read<ThemeModeController>().setMode(dark ? ThemeMode.light : ThemeMode.dark),
    );
  }
}

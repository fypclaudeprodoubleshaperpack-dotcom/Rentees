import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../renter/renter_shell.dart' show ApprovalBanner;

import '../shared/profile_screen.dart';
import 'browse_screen.dart';
import 'favorites_screen.dart';
import 'my_orders_screen.dart';

class CustomerShell extends StatefulWidget {
  const CustomerShell({super.key});

  @override
  State<CustomerShell> createState() => _CustomerShellState();
}

class _CustomerShellState extends State<CustomerShell> {
  int _tab = 0;
  // rebuilt each time a tab is opened so lists are fresh
  int _visit = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      const BrowseScreen(),
      MyOrdersScreen(key: ValueKey('orders$_visit')),
      FavoritesScreen(key: ValueKey('fav$_visit')),
      const ProfileScreen(),
    ];
    // The home tab shows the notice under its own header.
    final waiting = _tab != 0 && !(context.watch<AppState>().user?.isApproved ?? true);
    final stack = IndexedStack(index: _tab, children: pages);
    return Scaffold(
      // Until an admin approves the account, a banner explains why
      // ordering is not possible yet.
      body: waiting
          ? Column(children: [
              const SafeArea(bottom: false, child: ApprovalBanner()),
              Expanded(
                child: MediaQuery.removePadding(context: context, removeTop: true, child: stack),
              ),
            ])
          : stack,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() {
          if (i != _tab) _visit++;
          _tab = i;
        }),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.search), label: 'Browse'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'My rentals'),
          NavigationDestination(icon: Icon(Icons.favorite_border), selectedIcon: Icon(Icons.favorite), label: 'Saved'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
        ],
      ),
    );
  }
}

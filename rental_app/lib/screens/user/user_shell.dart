import 'package:material_ui/material_ui.dart';

import 'bookings_screen.dart';
import 'home_screen.dart';
import 'my_items_screen.dart';
import 'profile_screen.dart';
import 'saved_screen.dart';

/// The app for owners and renters: five bottom tabs (NFR-04). One account
/// rents items (Home, Saved, Bookings) and lists its own (My Items).
class UserShell extends StatefulWidget {
  const UserShell({super.key});

  @override
  State<UserShell> createState() => _UserShellState();
}

class _UserShellState extends State<UserShell> {
  int _tab = 0;

  // rebuilt when a tab is opened again, so lists are fresh
  final _versions = List.filled(5, 0);

  void _open(int i) => setState(() {
        if (i == _tab) return;
        _tab = i;
        _versions[i]++;
      });

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(key: const ValueKey('home')),
      SavedScreen(key: ValueKey('saved${_versions[1]}')),
      MyItemsScreen(key: ValueKey('items${_versions[2]}')),
      BookingsScreen(key: ValueKey('bookings${_versions[3]}')),
      ProfileScreen(key: ValueKey('profile${_versions[4]}')),
    ];
    return Scaffold(
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: _open,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.favorite_border), selectedIcon: Icon(Icons.favorite), label: 'Saved'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'My Items'),
          NavigationDestination(icon: Icon(Icons.event_note_outlined), selectedIcon: Icon(Icons.event_note), label: 'Bookings'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
        ],
      ),
    );
  }
}

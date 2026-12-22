// Main screen with the five tabs: Home, Search, Bookings, Alerts, Profile.
// On a wide window the tabs are in the header instead of at the bottom.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../layout.dart';
import '../providers.dart';
import '../widgets.dart';
import 'booking_screens.dart';
import 'listing_screens.dart';
import 'profile_screens.dart';

class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(tabProvider);
    final unread = ref.watch(unreadProvider).value ?? 0;
    final wide = isWide(context);
    const pages = [HomeTab(), SearchTab(), BookingsTab(), AlertsTab(), ProfileTab()];
    return Scaffold(
      body: Column(children: [
        if (wide) SiteHeader(tab: tab),
        Expanded(key: const ValueKey('tabs'), child: IndexedStack(index: tab, children: pages)),
      ]),
      bottomNavigationBar: wide
          ? null
          : DecoratedBox(
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: line))),
              child: NavigationBar(
                height: 66,
                backgroundColor: Colors.white,
                indicatorColor: tint,
                selectedIndex: tab,
                onDestinationSelected: (i) => openTab(context, ref, i),
                destinations: [
                  const NavigationDestination(
                      icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home, color: green), label: 'Home'),
                  const NavigationDestination(
                      icon: Icon(Icons.search), selectedIcon: Icon(Icons.search, color: green), label: 'Search'),
                  const NavigationDestination(
                      icon: Icon(Icons.event_note_outlined), selectedIcon: Icon(Icons.event_note, color: green), label: 'Bookings'),
                  NavigationDestination(
                      icon: Badge(isLabelVisible: unread > 0, label: Text('$unread'), child: const Icon(Icons.notifications_none)),
                      selectedIcon: const Icon(Icons.notifications, color: green),
                      label: 'Alerts'),
                  const NavigationDestination(
                      icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person, color: green), label: 'Profile'),
                ],
              ),
            ),
    );
  }
}

// ---------- Home tab: categories, recommendations, recently viewed, newest by category ----------

class HomeTab extends ConsumerWidget {
  const HomeTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recommended = ref.watch(recommendationsProvider);
    final recent = ref.watch(recentProvider).value ?? [];
    final newest = ref.watch(newestProvider).value ?? [];
    final categories = ref.watch(categoriesProvider).value ?? [];
    final wide = isWide(context);
    return Scaffold(
      floatingActionButton: wide
          ? null
          : FloatingActionButton.extended(
              backgroundColor: green,
              foregroundColor: Colors.white,
              onPressed: () => context.push('/sell'),
              icon: const Icon(Icons.add),
              label: const Text('List an item'),
            ),
      body: Column(children: [
        if (!wide) const _PhoneHeader(),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(categoriesProvider);
              ref.invalidate(recommendationsProvider);
              ref.invalidate(recentProvider);
              ref.invalidate(newestProvider);
            },
            child: ListView(padding: const EdgeInsets.only(top: 16, bottom: 90), children: [
             // Padding(padding: EdgeInsets.symmetric(horizontal: sides(context)), child: const CategoryTiles()),
              recommended.when(
                loading: () => const Loading(),
                error: (e, _) => ErrorBox(e, () => ref.invalidate(recommendationsProvider)),
                data: (items) => items.isEmpty ? const SizedBox() : ListingShelf('Recommended for you', items),
              ),
             if (recent.isNotEmpty) ListingShelf('Recently viewed', recent, onMore: () => context.push('/recent')),
            for (final c in categories)
                if (newest.any((l) => l.categoryId == c['category_id']))
                  ListingShelf(c['name'], newest.where((l) => l.categoryId == c['category_id']).toList(),
                      onMore: () => openSearch(context, ref, category: c['category_id'])),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Brand, place and search box on top of the home page (phone).
class _PhoneHeader extends ConsumerWidget {
  const _PhoneHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      color: tint,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(sides(context), 8, sides(context), 12),
          child: Column(children: [
            const Row(children: [
              Brand(),
              SizedBox(width: 8),
              Expanded(child: Align(alignment: Alignment.centerRight, child: PlaceButton())),
            ]),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(
                child: TextField(
                  readOnly: true,
                  onTap: () => openSearch(context, ref),
                  decoration: searchDecoration('What do you want to rent?'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: 'Favourites',
                style: IconButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: ink,
                    fixedSize: const Size(48, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                onPressed: () => context.push('/favourites'),
                icon: const Icon(Icons.favorite_border),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

// ---------- Alerts tab: notifications ----------

class AlertsTab extends ConsumerWidget {
  const AlertsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(notificationsProvider);
    return Scaffold(
      appBar: AppBar(centerTitle: false, titleSpacing: sides(context, max: 720), title: const Text('Notifications'), actions: [
        TextButton(
          onPressed: () async {
            await api.readAll();
            ref.invalidate(notificationsProvider);
            ref.invalidate(unreadProvider);
          },
          child: const Text('Mark all read'),
        ),
        SizedBox(width: sides(context, max: 720) - 12),
      ]),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(notificationsProvider),
        child: list.when(
          loading: () => const Loading(),
          error: (e, _) => ErrorBox(e, () => ref.invalidate(notificationsProvider)),
          data: (items) => items.isEmpty
              ? ListView(children: const [EmptyText('No notifications yet.')])
              : ListView(padding: pagePadding(context), children: [
                  for (final n in items)
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      shape: const Border(bottom: BorderSide(color: line)),
                      leading: Icon(n['is_read'] ? Icons.notifications_none : Icons.notifications_active,
                          color: n['is_read'] ? Colors.grey : green),
                      title: Text(n['message'],
                          style: TextStyle(fontWeight: n['is_read'] ? FontWeight.normal : FontWeight.bold)),
                      subtitle: Text(niceDate(n['date'])),
                    ),
                ]),
        ),
      ),
    );
  }
}

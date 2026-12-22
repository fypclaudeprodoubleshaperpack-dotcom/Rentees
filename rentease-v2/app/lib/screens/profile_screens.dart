// Profile tab and the small screens opened from it (UC-03, UC-04).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../layout.dart';
import '../providers.dart';
import '../widgets.dart';

class ProfileTab extends ConsumerWidget {
  const ProfileTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider);
    if (user == null) return const SizedBox();

    Future<void> deleteAccount() async {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Delete account?'),
          content: const Text('Your listings will be removed. This can\'t be undone.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
          ],
        ),
      );
      if (sure == true && context.mounted) {
        final ok = await tryCall(context, api.deleteAccount);
        if (ok) ref.read(sessionProvider.notifier).logout();
      }
    }

    Widget item(IconData icon, String text, String route) =>
        ListTile(leading: Icon(icon), title: Text(text), trailing: const Icon(Icons.chevron_right), onTap: () => context.push(route));

    return Scaffold(
      appBar: AppBar(centerTitle: false, titleSpacing: sides(context, max: 720), title: const Text('Profile')),
      body: ListView(padding: pagePadding(context), children: [
        ListTile(
          tileColor: tint,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          leading: CircleAvatar(
            radius: 28,
            backgroundImage: user.photoUrl != null ? NetworkImage(api.photo(user.photoUrl!)) : null,
            child: user.photoUrl == null ? const Icon(Icons.person) : null,
          ),
          title: Text(user.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          subtitle: Text('${user.email}\n${user.phone}'),
          isThreeLine: true,
          trailing: Stars(user.rating),
        ),
        const SizedBox(height: 12),
        item(Icons.inventory_2_outlined, 'My listings', '/my-listings'),
        item(Icons.favorite_border, 'Favourites', '/favourites'),
        item(Icons.history, 'Recently viewed', '/recent'),
        item(Icons.receipt_long_outlined, 'Payments and receipts', '/payments'),
        item(Icons.account_balance_wallet_outlined, 'My earnings', '/earnings'),
        item(Icons.place_outlined, 'Saved addresses', '/addresses'),
        item(Icons.edit_outlined, 'Edit profile', '/profile/edit'),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('Log out'),
          onTap: () => ref.read(sessionProvider.notifier).logout(),
        ),
        ListTile(
          leading: const Icon(Icons.delete_outline, color: Colors.red),
          title: const Text('Delete account', style: TextStyle(color: Colors.red)),
          onTap: deleteAccount,
        ),
      ]),
    );
  }
}

// ---------- edit profile ----------

class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});
  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  late final user = ref.read(sessionProvider)!;
  late final name = TextEditingController(text: user.name);
  late final phone = TextEditingController(text: user.phone);

  Future<void> save() async {
    await tryCall(context, () async {
      final updated = await api.updateProfile(name.text.trim(), phone.text.trim());
      ref.read(sessionProvider.notifier).loggedIn(updated);
    }, done: 'Profile saved.');
  }

  Future<void> changePhoto() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80);
    if (picked == null || !mounted) return;
    await tryCall(context, () async {
      final updated = await api.updatePhoto(picked);
      ref.read(sessionProvider.notifier).loggedIn(updated);
    }, done: 'Photo changed.');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Edit profile')),
      body: ListView(padding: pagePadding(context), children: [
        OutlinedButton.icon(onPressed: changePhoto, icon: const Icon(Icons.photo_camera), label: const Text('Change photo')),
        const SizedBox(height: 16),
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Full name')),
        const SizedBox(height: 12),
        TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Phone')),
        const SizedBox(height: 20),
        FilledButton(onPressed: save, child: const Text('Save')),
      ]),
    );
  }
}

// ---------- saved addresses ----------

class AddressesScreen extends ConsumerWidget {
  const AddressesScreen({super.key});

  Future<void> add(BuildContext context, WidgetRef ref) async {
    final place = await ref.read(myPlaceProvider.future);
    if (!context.mounted) return;
    final point = await Navigator.push<LatLng>(context, MaterialPageRoute(builder: (_) => MapPicker(LatLng(place.$1, place.$2))));
    if (point == null || !context.mounted) return;
    final label = TextEditingController(text: 'Home');
    final text = TextEditingController();
    bool isDefault = true;
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('New address'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: label, decoration: const InputDecoration(labelText: 'Name, e.g. Home')),
            const SizedBox(height: 8),
            TextField(controller: text, decoration: const InputDecoration(labelText: 'Full address')),
            CheckboxListTile(value: isDefault, onChanged: (v) => update(() => isDefault = v!),
                title: const Text('Use as my main address')),
          ]),
          actions: [FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save'))],
        ),
      ),
    );
    if (save == true && context.mounted) {
      await tryCall(context, () => api.addAddress({
            'label': label.text, 'address_text': text.text,
            'lat': point.latitude, 'lng': point.longitude, 'is_default': isDefault,
          }));
      ref.invalidate(addressesProvider);
      ref.invalidate(myPlaceProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(addressesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Saved addresses')),
      floatingActionButton: FloatingActionButton(onPressed: () => add(context, ref), child: const Icon(Icons.add)),
      body: list.when(
        loading: () => const Loading(),
        error: (e, _) => ErrorBox(e, () => ref.invalidate(addressesProvider)),
        data: (items) => items.isEmpty
            ? const EmptyText('No addresses yet. Your main address is used to find items near you.')
            : ListView(padding: pagePadding(context), children: [
                for (final a in items)
                  ListTile(
                    leading: Icon(a['is_default'] ? Icons.home : Icons.place_outlined),
                    title: Text(a['label'] + (a['is_default'] ? ' (main)' : '')),
                    subtitle: Text(a['address_text']),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await tryCall(context, () => api.deleteAddress(a['address_id']));
                        ref.invalidate(addressesProvider);
                        ref.invalidate(myPlaceProvider);
                      },
                    ),
                  ),
              ]),
      ),
    );
  }
}

// ---------- favourites and recently viewed ----------

class SavedListScreen extends ConsumerWidget {
  final bool favourites;
  const SavedListScreen({required this.favourites, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = favourites ? favouritesProvider : recentProvider;
    final list = ref.watch(provider);
    return Scaffold(
      appBar: AppBar(title: Text(favourites ? 'Favourites' : 'Recently viewed')),
      body: list.when(
        loading: () => const Loading(),
        error: (e, _) => ErrorBox(e, () => ref.invalidate(provider)),
        data: (items) => items.isEmpty
            ? const EmptyText('Nothing here yet.')
            : ListView(padding: pagePadding(context, max: 1200), children: [ListingGrid(items)]),
      ),
    );
  }
}

// ---------- payments and earnings ----------

class PaymentsScreen extends StatelessWidget {
  const PaymentsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Payments and receipts')),
      body: FutureBuilder<List>(
        future: api.payments(),
        builder: (context, snap) {
          if (snap.hasError) return ErrorBox(snap.error!, () {});
          if (!snap.hasData) return const Loading();
          if (snap.data!.isEmpty) return const EmptyText('No payments yet.');
          return ListView(padding: pagePadding(context), children: [
            for (final p in snap.data!)
              ListTile(
                leading: Icon(p['kind'] == 'charge' ? Icons.arrow_upward : Icons.arrow_downward,
                    color: p['kind'] == 'charge' ? Colors.red : green),
                title: Text('${p['item']} - ${p['kind'] == 'charge' ? 'payment' : p['kind'].replaceAll('_', ' ')}'),
                subtitle: Text('${niceDate(p['date'])} · ${p['status']}${p['receipt_no'] != null ? ' · ${p['receipt_no']}' : ''}'),
                trailing: Text(pkr(p['amount'])),
              ),
          ]);
        },
      ),
    );
  }
}

class EarningsScreen extends StatelessWidget {
  const EarningsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My earnings')),
      body: FutureBuilder<Map>(
        future: api.earnings(),
        builder: (context, snap) {
          if (snap.hasError) return ErrorBox(snap.error!, () {});
          if (!snap.hasData) return const Loading();
          final data = snap.data!;
          return ListView(padding: pagePadding(context), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(children: [
                  const Text('Total earned'),
                  Text(pkr(data['total']), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold, color: green)),
                  const Text('Sandbox only - no real payouts.', style: TextStyle(color: muted)),
                ]),
              ),
            ),
            for (final e in data['entries'])
              ListTile(title: Text(e['item']), subtitle: Text(niceDate(e['date'])), trailing: Text(pkr(e['amount']))),
          ]);
        },
      ),
    );
  }
}

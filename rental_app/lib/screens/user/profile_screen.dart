import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../app_theme.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../shared/booking_detail_screen.dart';
import '../../widgets/map_view.dart';

/// Profile tab (UC-03, UC-04, UC-19): profile, addresses, payments and
/// receipts, earnings, policies, password, account deletion and log out.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  void _go(BuildContext context, Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final u = state.user!;
    return Scaffold(
      appBar: AppBar(title: const Text('Profile'), actions: const [NotificationBell()]),
      body: ContentWidth(
        maxWidth: 720,
        child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          ListTile(
            contentPadding: const EdgeInsets.all(16),
            leading: Avatar(name: u.fullName, url: u.photo, radius: 30),
            title: Text(u.fullName, style: Theme.of(context).textTheme.titleLarge),
            subtitle: Text('${u.email}\n${u.phone}\n${rating(u.avgRating, u.reviewCount)}'),
            isThreeLine: true,
            trailing: IconButton(icon: const Icon(Icons.edit_outlined), onPressed: () => _go(context, const EditProfileScreen())),
          ),
          const Divider(),
          ListTile(leading: const Icon(Icons.place_outlined), title: const Text('Pickup addresses'),
              onTap: () => _go(context, const AddressesScreen())),
          ListTile(leading: const Icon(Icons.receipt_long_outlined), title: const Text('Payments and receipts'),
              onTap: () => _go(context, const PaymentsScreen())),
          ListTile(leading: const Icon(Icons.account_balance_wallet_outlined), title: const Text('Earnings'),
              subtitle: const Text('What your items have earned'), onTap: () => _go(context, const EarningsScreen())),
          ListTile(leading: const Icon(Icons.star_outline), title: const Text('Reviews about me'),
              onTap: () => _go(context, MyReviewsScreen(userId: u.id))),
          ListTile(leading: const Icon(Icons.policy_outlined), title: const Text('Policies and prohibited items'),
              onTap: () => _go(context, const PoliciesScreen())),
          const Divider(),
          ListTile(leading: const Icon(Icons.lock_outline), title: const Text('Change password'),
              onTap: () => _go(context, const ChangePasswordScreen())),
          ListTile(
            leading: const Icon(Icons.dark_mode_outlined),
            title: const Text('Dark mode'),
            trailing: Builder(builder: (c) {
              final dark = Theme.of(c).brightness == Brightness.dark;
              return Switch(
                value: dark,
                onChanged: (v) => c.read<ThemeModeController>().setMode(v ? ThemeMode.dark : ThemeMode.light),
              );
            }),
          ),
          ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('Log out'),
            onTap: () => context.read<AppState>().logout(),
          ),
          ListTile(
            leading: Icon(Icons.delete_forever_outlined, color: Theme.of(context).colorScheme.error),
            title: Text('Delete account', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () => _delete(context),
          ),
        ]),
      ),
    );
  }

  Future<void> _delete(BuildContext context) async {
    final password = await askText(
      context,
      title: 'Delete your account?',
      message: 'Your listings are removed and your personal data is erased. Booking and payment records are kept '
          'without your name. This cannot be undone. Not possible while a booking is in progress.',
      label: 'Your password',
      okLabel: 'Delete account',
      required: true,
    );
    if (password == null || !context.mounted) return;
    final state = context.read<AppState>();
    final ok = await guard(context, () async {
      await state.api.auth.deleteAccount(password);
      return true;
    });
    if (ok == true) state.signedOut();
  }
}

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: context.read<AppState>().user!.fullName);
  late final _phone = TextEditingController(text: context.read<AppState>().user!.phone);
  UploadFile? _photo;
  bool _busy = false;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final state = context.read<AppState>();
    final u = await guard(context, () => state.api.auth.updateProfile(fullName: _name.text, phone: _phone.text, photo: _photo));
    if (!mounted) return;
    setState(() => _busy = false);
    if (u != null) {
      state.setUser(u);
      showMessage(context, 'Profile saved.');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = context.read<AppState>().user!;
    return Scaffold(
      appBar: AppBar(title: const Text('Edit profile')),
      body: Form(
        key: _form,
        child: ContentWidth(
          maxWidth: 520,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Center(
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () async {
                  final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 800);
                  if (f != null) {
                    final file = UploadFile(await f.readAsBytes(), f.name);
                    setState(() => _photo = file);
                  }
                },
                child: _photo != null
                    ? CircleAvatar(radius: 44, backgroundImage: MemoryImage(Uint8List.fromList(_photo!.bytes)))
                    : Avatar(name: u.fullName, url: u.photo, radius: 44),
              ),
            ),
            const SizedBox(height: 4),
            const Center(child: Text('Tap to change the photo')),
            const SizedBox(height: 16),
            TextFormField(controller: _name, decoration: const InputDecoration(labelText: 'Full name'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null),
            const SizedBox(height: 12),
            TextFormField(controller: _phone, keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Phone'),
                validator: (v) => (v ?? '').replaceAll(RegExp(r'\D'), '').length < 10 ? 'Enter a valid phone number' : null),
            const SizedBox(height: 20),
            FilledButton(onPressed: _busy ? null : _save, child: const Text('Save')),
          ]),
        ),
      ),
    );
  }
}

class AddressesScreen extends StatefulWidget {
  const AddressesScreen({super.key});

  @override
  State<AddressesScreen> createState() => _AddressesScreenState();
}

class _AddressesScreenState extends State<AddressesScreen> {
  int _version = 0;

  Future<void> _edit([Address? a]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AddressSheet(address: a),
    );
    if (saved == true) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Pickup addresses')),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('Add address')),
      body: AsyncView<List<Address>>(
        key: ValueKey(_version),
        load: api.auth.addresses,
        builder: (c, list, reload) => list.isEmpty
            ? const EmptyView(message: 'Save the places where renters can pick up your items.', icon: Icons.place_outlined)
            : ListView(children: [
                for (final a in list)
                  ListTile(
                    leading: Icon(a.isDefault ? Icons.star : Icons.place_outlined),
                    title: Text(a.label + (a.isDefault ? '  (default)' : '')),
                    subtitle: Text([a.addressText, if (a.areaText.isNotEmpty) 'Shown publicly as: ${a.areaText}'].join('\n')),
                    onTap: () => _edit(a),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await guard(c, () => api.auth.deleteAddress(a.id));
                        reload();
                      },
                    ),
                  ),
              ]),
      ),
    );
  }
}

class _AddressSheet extends StatefulWidget {
  const _AddressSheet({this.address});

  final Address? address;

  @override
  State<_AddressSheet> createState() => _AddressSheetState();
}

class _AddressSheetState extends State<_AddressSheet> {
  late final _label = TextEditingController(text: widget.address?.label ?? 'Home');
  late final _text = TextEditingController(text: widget.address?.addressText ?? '');
  late final _area = TextEditingController(text: widget.address?.areaText ?? '');
  late final _lat = TextEditingController(text: widget.address?.latitude?.toString() ?? '');
  late final _lng = TextEditingController(text: widget.address?.longitude?.toString() ?? '');
  late bool _default = widget.address?.isDefault ?? true;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.address == null ? 'New address' : 'Edit address', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(controller: _label, decoration: const InputDecoration(labelText: 'Label (e.g. Home, Shop)')),
            const SizedBox(height: 10),
            TextField(controller: _text, maxLines: 2, decoration: const InputDecoration(labelText: 'Full address (private)')),
            const SizedBox(height: 10),
            TextField(controller: _area, decoration: const InputDecoration(labelText: 'Area shown publicly (e.g. Model Town, Gujrat)')),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: TextField(controller: _lat, decoration: const InputDecoration(labelText: 'Latitude (optional)'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _lng, decoration: const InputDecoration(labelText: 'Longitude (optional)'))),
            ]),
            PickOnMapButton(latitude: _lat, longitude: _lng),
            const Text('Coordinates let you search by distance.', style: TextStyle(fontSize: 12)),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _default, onChanged: (v) => setState(() => _default = v),
                title: const Text('Default address')),
            FilledButton(
              onPressed: () async {
                if (_label.text.trim().isEmpty || _text.text.trim().isEmpty) {
                  showMessage(context, 'Enter a label and the address.');
                  return;
                }
                final api = apiOf(context);
                final saved = await guard(context, () => api.auth.saveAddress(
                      id: widget.address?.id,
                      label: _label.text.trim(),
                      addressText: _text.text.trim(),
                      areaText: _area.text.trim(),
                      latitude: double.tryParse(_lat.text.trim()),
                      longitude: double.tryParse(_lng.text.trim()),
                      isDefault: _default,
                    ));
                if (saved != null && context.mounted) Navigator.pop(context, true);
              },
              child: const Text('Save'),
            ),
          ]),
        ),
      );
}

class PaymentsScreen extends StatelessWidget {
  const PaymentsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Payments and receipts')),
      body: PagedList<Payment>(
        load: (page) => api.money.payments(page: page),
        emptyMessage: 'Your payments and refunds will appear here.',
        emptyIcon: Icons.receipt_long_outlined,
        itemBuilder: (c, p, _) => ListTile(
          leading: Icon(p.isRefund ? Icons.undo : Icons.credit_card,
              color: p.status == PaymentStatus.succeeded ? kpiGreen : Theme.of(c).colorScheme.outline),
          title: Text('${paymentKindLabel(p.kind)} · ${p.listingTitle}'),
          subtitle: Text([
            paymentStatusLabel(p.status),
            if (p.receiptNo != null) 'Receipt ${p.receiptNo}',
            '${p.bookingReference} · ${dateTime(p.createdAt)}',
          ].join(' · ')),
          trailing: Text('${p.isRefund ? '+' : ''}${money(p.amount)}', style: const TextStyle(fontWeight: FontWeight.w700)),
          onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => BookingDetailScreen(bookingId: p.bookingId))),
        ),
      ),
    );
  }
}

class EarningsScreen extends StatelessWidget {
  const EarningsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Earnings')),
      body: AsyncView<Earnings>(
        load: api.money.earnings,
        builder: (c, e, reload) => RefreshIndicator(
          onRefresh: reload,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Row(children: [
              Expanded(child: KpiTile(label: 'Earned', value: money(e.total), icon: Icons.account_balance_wallet, accent: kpiGreen)),
              const SizedBox(width: 10),
              Expanded(child: KpiTile(label: 'Upcoming', value: money(e.upcoming), icon: Icons.schedule, accent: kpiBlue)),
            ]),
            const SizedBox(height: 8),
            const Text('Rental fees are credited when a booking is completed. Payouts are not part of this version.'),
            const SizedBox(height: 8),
            if (e.entries.isEmpty)
              const EmptyView(message: 'No earnings yet.', icon: Icons.savings_outlined)
            else
              for (final x in e.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.add_circle_outline, color: kpiGreen),
                  title: Text(x.listingTitle),
                  subtitle: Text('${x.note} · ${x.bookingReference} · ${date(x.createdAt)}'),
                  trailing: Text(money(x.amount), style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
          ]),
        ),
      ),
    );
  }
}

class MyReviewsScreen extends StatelessWidget {
  const MyReviewsScreen({super.key, required this.userId});

  final String userId;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Reviews about me')),
      body: AsyncView<List<Review>>(
        load: () => api.listings.userReviews(userId),
        builder: (c, list, _) => list.isEmpty
            ? const EmptyView(message: 'No reviews yet.', icon: Icons.star_outline)
            : ListView(children: [for (final r in list) ReviewTile(r)]),
      ),
    );
  }
}

class PoliciesScreen extends StatelessWidget {
  const PoliciesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Policies')),
      body: AsyncView<ProhibitedList>(
        load: api.listings.prohibitedItems,
        builder: (c, rules, _) => ListView(padding: const EdgeInsets.all(16), children: [
          Text('Prohibited and restricted items', style: Theme.of(c).textTheme.titleMedium),
          const SizedBox(height: 6),
          if (rules.categories.isNotEmpty) Text('Not allowed categories: ${rules.categories.join(', ')}'),
          for (final r in rules.rules)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(r.restricted ? Icons.warning_amber : Icons.block),
              title: Text('${r.keyword} (${r.restricted ? 'restricted' : 'prohibited'})'),
              subtitle: r.note.isEmpty ? null : Text(r.note),
            ),
          const Divider(height: 32),
          Text('Cancellation, damage and deposit', style: Theme.of(c).textTheme.titleMedium),
          const SizedBox(height: 6),
          const Text(
            'Either party can cancel before the item is handed over. Cancelled before the start date: everything paid '
            'is refunded. If the renter cancels on or after the start date, the deposit and part of the rental fee are '
            'refunded. If the owner cancels, everything is refunded.\n\n'
            'The owner records the condition with notes and photos at pickup and at return. Problems can be raised as a '
            'dispute within the dispute window; the admin decides and can keep at most the deposit.\n\n'
            'Without a dispute the full deposit is refunded automatically after the window.',
          ),
          const Divider(height: 32),
          Text('Privacy', style: Theme.of(c).textTheme.titleMedium),
          const SizedBox(height: 6),
          const Text(
            'Your exact address and phone number are only shared with the other party of a paid booking. Passwords are '
            'stored hashed and card details are never stored: payments run through the provider\'s checkout. You can '
            'delete your account at any time from the Profile tab when no booking is in progress.',
          ),
        ]),
      ),
    );
  }
}

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  bool _busy = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Change password')),
        body: ContentWidth(
          maxWidth: 520,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            TextField(controller: _old, obscureText: true, decoration: const InputDecoration(labelText: 'Current password')),
            const SizedBox(height: 12),
            TextField(controller: _new, obscureText: true,
                decoration: const InputDecoration(labelText: 'New password', helperText: 'At least 8 characters')),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      final state = context.read<AppState>();
                      final u = await guard(context, () => state.api.auth.changePassword(_old.text, _new.text));
                      if (!context.mounted) return;
                      setState(() => _busy = false);
                      if (u != null) {
                        showMessage(context, 'Password changed. Other devices were logged out.');
                        Navigator.pop(context);
                      }
                    },
              child: const Text('Change password'),
            ),
          ]),
        ),
      );
}

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/common.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.extraTiles = const []});

  /// Role-specific menu entries shown above "Log out".
  final List<Widget> extraTiles;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: _user.fullName);
  late final _phone = TextEditingController(text: _user.phone);
  late final _address = TextEditingController(text: _user.address);
  late final _city = TextEditingController(text: _user.city);
  bool _saving = false;

  User get _user => context.read<AppState>().user!;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final u = await guard(context, () => apiOf(context).auth.updateProfile(
          fullName: _name.text.trim(),
          phone: _phone.text.trim(),
          address: _address.text.trim(),
          city: _city.text.trim(),
        ));
    if (!mounted) return;
    setState(() => _saving = false);
    if (u != null) {
      context.read<AppState>().setUser(u);
      showMessage(context, 'Profile saved');
    }
  }

  Future<void> _pickAvatar() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 800, imageQuality: 85);
    if (x == null || !mounted) return;
    final file = UploadFile(await x.readAsBytes(), x.name);
    if (!mounted) return;
    final u = await guard(context, () => apiOf(context).auth.updateProfile(avatar: file));
    if (u != null && mounted) context.read<AppState>().setUser(u);
  }

  Future<void> _changePassword() async {
    final oldCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Change password'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: oldCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Current password')),
          const SizedBox(height: 12),
          TextField(controller: newCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'New password')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Change')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await apiOf(context).auth.changePassword(oldCtrl.text, newCtrl.text);
      if (mounted) showMessage(context, 'Password changed');
    } on ApiException catch (e) {
      if (mounted) {
        showError(context, ApiException(e.statusCode,
            e.fieldError('old_password') ?? e.fieldError('new_password') ?? e.message));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AppState>().user;
    if (user == null) return const Scaffold(); // logging out; screen is about to close
    return Scaffold(
      appBar: AppBar(title: const Text('Profile'), actions: const [NotificationBell()]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Center(
          child: Stack(children: [
            Avatar(name: user.fullName, url: user.avatar, radius: 44),
            Positioned(
              right: 0,
              bottom: 0,
              child: IconButton.filledTonal(
                tooltip: 'Change photo',
                icon: const Icon(Icons.camera_alt_outlined, size: 18),
                onPressed: _pickAvatar,
              ),
            ),
          ]),
        ),
        const SizedBox(height: 8),
        Center(child: Text(user.email)),
        const SizedBox(height: 4),
        Center(
          child: Wrap(spacing: 6, children: [
            StatusChip(roleLabel(user.role), Theme.of(context).colorScheme.primary),
            if (!user.isAdmin && !user.isApproved) const StatusChip('Waiting approval', Colors.orange),
            if (!user.isAdmin && user.hasIdCard) const StatusChip('ID card on file', Colors.teal),
          ]),
        ),
        const SizedBox(height: 20),
        Form(
          key: _form,
          child: Column(children: [
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Full name'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Phone')),
            const SizedBox(height: 12),
            TextFormField(controller: _address, decoration: const InputDecoration(labelText: 'Address')),
            const SizedBox(height: 12),
            TextFormField(controller: _city, decoration: const InputDecoration(labelText: 'City')),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              child: const Text('Save changes'),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        ...widget.extraTiles,
        ListTile(leading: const Icon(Icons.password), title: const Text('Change password'), onTap: _changePassword),
        ListTile(
          leading: Icon(Icons.logout, color: Theme.of(context).colorScheme.error),
          title: Text('Log out', style: TextStyle(color: Theme.of(context).colorScheme.error)),
          onTap: () async {
            if (await confirm(context, title: 'Log out?') && context.mounted) {
              context.read<AppState>().logout();
            }
          },
        ),
      ]),
    );
  }
}

// Log in and Sign up (UC-01, UC-02).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../layout.dart';
import '../providers.dart';
import '../widgets.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});
  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool busy = false;

  Future<void> logIn() async {
    setState(() => busy = true);
    try {
      final user = await api.login(email.text.trim(), password.text);
      ref.read(sessionProvider.notifier).loggedIn(user);
    } catch (e) {
      if (mounted) showMessage(context, errorText(e));
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> changeServer() async {
    final box = TextEditingController(text: api.server);
    final address = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Server address'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: box),
          const SizedBox(height: 8),
          const Text('Emulator: 10.0.2.2:8000\nPhone on USB: 127.0.0.1:8000\nPhone on Wi-Fi: your PC\'s IP, e.g. 192.168.1.5:8000',
              style: TextStyle(fontSize: 12)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(context, box.text), child: const Text('Save'))],
      ),
    );
    if (address != null && address.isNotEmpty) {
      await api.setServer(address);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: pagePadding(context, max: 420), children: [
          const SizedBox(height: 40),
          Image.asset('assets/logo.png', height: 90),
          const SizedBox(height: 12),
          const Text('RentEase', textAlign: TextAlign.center, style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold)),
          const Text('Rent anything from people near you', textAlign: TextAlign.center, style: TextStyle(color: muted)),
          const SizedBox(height: 32),
          TextField(controller: email, keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.email_outlined))),
          const SizedBox(height: 12),
          TextField(controller: password, obscureText: true,
              decoration: const InputDecoration(labelText: 'Password', prefixIcon: Icon(Icons.lock_outline))),
          const SizedBox(height: 20),
          FilledButton(onPressed: busy ? null : logIn,
              child: Padding(padding: const EdgeInsets.all(12), child: Text(busy ? 'Please wait...' : 'Log in'))),
          TextButton(onPressed: () => context.go('/register'), child: const Text('No account? Sign up')),
          const SizedBox(height: 24),
          TextButton.icon(onPressed: changeServer, icon: const Icon(Icons.dns_outlined),
              label: Text('Server: ${api.server.replaceFirst('http://', '')}')),
          const Text('Sample login: renter@demo.test / Demo@1234',
              textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)),
        ]),
      ),
    );
  }
}

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});
  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final name = TextEditingController();
  final email = TextEditingController();
  final phone = TextEditingController();
  final password = TextEditingController();
  bool agreed = false;
  bool busy = false;

  Future<void> signUp() async {
    if (!agreed) return showMessage(context, 'Please accept the terms first.');
    if (password.text.length < 8) return showMessage(context, 'Password needs at least 8 characters.');
    setState(() => busy = true);
    try {
      final user = await api.register(name.text.trim(), email.text.trim(), phone.text.trim(), password.text);
      ref.read(sessionProvider.notifier).loggedIn(user);
    } catch (e) {
      if (mounted) showMessage(context, errorText(e));
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create account'),
          leading: BackButton(onPressed: () => context.go('/login'))),
      body: ListView(padding: pagePadding(context, max: 420), children: [
        const Text('One account to rent items and to list your own.', style: TextStyle(color: muted)),
        const SizedBox(height: 20),
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Full name')),
        const SizedBox(height: 12),
        TextField(controller: email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email')),
        const SizedBox(height: 12),
        TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Phone number')),
        const SizedBox(height: 12),
        TextField(controller: password, obscureText: true,
            decoration: const InputDecoration(labelText: 'Password', helperText: 'At least 8 characters, not only numbers')),
        CheckboxListTile(
          value: agreed,
          onChanged: (v) => setState(() => agreed = v!),
          contentPadding: EdgeInsets.zero,
          title: const Text('I accept the terms of service and privacy policy, and I will not list prohibited items.'),
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: busy ? null : signUp,
            child: Padding(padding: const EdgeInsets.all(12), child: Text(busy ? 'Please wait...' : 'Create account'))),
      ]),
    );
  }
}

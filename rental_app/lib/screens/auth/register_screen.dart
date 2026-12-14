import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../widgets/brand.dart';

/// UC-01: register with name, email, phone and password. The same account
/// can rent items and list its own.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _hide = true;
  bool _agreed = false;
  ApiException? _error;

  Future<void> _submit() async {
    _error = null; // so old server errors don't block a retry
    if (!_form.currentState!.validate()) return setState(() {});
    if (!_agreed) {
      setState(() => _error = ApiException(400, 'Please accept the terms and privacy policy.'));
      return;
    }
    setState(() => _busy = true);
    try {
      await context.read<AppState>().register(
            email: _email.text,
            password: _password.text,
            fullName: _name.text,
            phone: _phone.text,
          );
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } on ApiException catch (e) {
      setState(() => _error = e);
      _form.currentState!.validate();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _server(String field) => _error?.fieldError(field);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Create account')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Form(
              key: _form,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Center(child: RentEaseLogo(size: 64)),
                const SizedBox(height: 12),
                Text('One account to rent items and to list your own.',
                    textAlign: TextAlign.center, style: TextStyle(color: scheme.outline)),
                const SizedBox(height: 24),
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Full name', prefixIcon: Icon(Icons.person_outline)),
                  validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your name' : _server('full_name'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.email_outlined)),
                  validator: (v) => !(v ?? '').contains('@') ? 'Enter a valid email' : _server('email'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Phone number', hintText: '03xx xxxxxxx',
                      prefixIcon: Icon(Icons.phone_outlined)),
                  validator: (v) => (v ?? '').replaceAll(RegExp(r'\D'), '').length < 10
                      ? 'Enter a valid phone number'
                      : _server('phone'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  obscureText: _hide,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    helperText: 'At least 8 characters, not only numbers',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(_hide ? Icons.visibility : Icons.visibility_off),
                      onPressed: () => setState(() => _hide = !_hide),
                    ),
                  ),
                  validator: (v) => (v ?? '').length < 8 ? 'At least 8 characters' : _server('password'),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _agreed,
                  onChanged: (v) => setState(() => _agreed = v ?? false),
                  title: const Text('I accept the terms of service and the privacy policy, and I will not list '
                      'prohibited items.'),
                ),
                if (_error != null && _error!.fieldErrors.isEmpty) ...[
                  const SizedBox(height: 4),
                  Text(_error!.message, style: TextStyle(color: scheme.error)),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Create account'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

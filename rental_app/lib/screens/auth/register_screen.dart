import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/portal.dart';
import '../../widgets/brand.dart';
import '../../widgets/id_card_picker.dart';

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
  final _city = TextEditingController();
  final _password = TextEditingController();
  UserRole _role = portal == Portal.renter
      ? UserRole.renter
      : UserRole.customer;
  bool _busy = false;
  bool _hide = true;
  ApiException? _error;
  UploadFile? _idFront;
  UploadFile? _idBack;

  Future<void> _submit() async {
    _error = null; // so old server errors don't block a retry
    if (!_form.currentState!.validate()) return setState(() {});
    setState(() => _busy = true);
    try {
      await context.read<AppState>().register(
        email: _email.text,
        password: _password.text,
        fullName: _name.text,
        role: _role,
        idCardFront: _idFront!,
        idCardBack: _idBack!,
        phone: _phone.text.trim(),
        city: _city.text.trim(),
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
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: RentEaseWordmark(panel: 'Create your account')),
                    const SizedBox(height: 24),
                    Text(
                      'I want to',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    SegmentedButton<UserRole>(
                      segments: const [
                        ButtonSegment(
                          value: UserRole.customer,
                          icon: Icon(Icons.shopping_bag_outlined),
                          label: Text('Rent items'),
                        ),
                        ButtonSegment(
                          value: UserRole.renter,
                          icon: Icon(Icons.storefront_outlined),
                          label: Text('Rent out items'),
                        ),
                      ],
                      selected: {_role},
                      onSelectionChanged: (s) =>
                          setState(() => _role = s.first),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _role == UserRole.renter
                            ? 'An admin checks your ID card before you can list products.'
                            : 'An admin checks your ID card before you can place orders. You can browse right away.',
                        style: TextStyle(color: scheme.outline, fontSize: 12),
                      ),
                    ),
                    const SizedBox(height: 20),
                    TextFormField(
                      controller: _name,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Full name'),
                      validator: (v) => (v ?? '').trim().isEmpty
                          ? 'Enter your name'
                          : _server('full_name'),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(labelText: 'Email'),
                      validator: (v) => !(v ?? '').contains('@')
                          ? 'Enter a valid email'
                          : _server('email'),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(labelText: 'Phone'),
                      validator: (_) => _server('phone'),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _city,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'City'),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _password,
                      obscureText: _hide,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        helperText: 'At least 8 characters, not only numbers',
                        suffixIcon: IconButton(
                          icon: Icon(
                            _hide ? Icons.visibility : Icons.visibility_off,
                          ),
                          onPressed: () => setState(() => _hide = !_hide),
                        ),
                      ),
                      validator: (v) => (v ?? '').length < 8
                          ? 'At least 8 characters'
                          : _server('password'),
                    ),
                    const SizedBox(height: 24),
                    IdCardSection(
                      front: _idFront,
                      back: _idBack,
                      onFront: (f) => setState(() => _idFront = f),
                      onBack: (f) => setState(() => _idBack = f),
                      serverError: _server,
                    ),
                    if (_error != null && _error!.fieldErrors.isEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!.message,
                        style: TextStyle(color: scheme.error),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Create account'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

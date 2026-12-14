import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../widgets/brand.dart';
import '../../widgets/common.dart';
import '../../widgets/id_card_picker.dart';

/// Shown after login to renters and customers who have no ID card on file
/// (accounts made before ID cards were required). They must upload one to
/// continue; an admin then reviews the account.
class IdCardRequiredScreen extends StatefulWidget {
  const IdCardRequiredScreen({super.key});

  @override
  State<IdCardRequiredScreen> createState() => _IdCardRequiredScreenState();
}

class _IdCardRequiredScreenState extends State<IdCardRequiredScreen> {
  final _form = GlobalKey<FormState>();
  UploadFile? _front;
  UploadFile? _back;
  bool _busy = false;
  ApiException? _error;

  Future<void> _submit() async {
    _error = null;
    if (!_form.currentState!.validate()) return setState(() {});
    setState(() => _busy = true);
    try {
      // On success the user now has an ID card, so the app moves on by itself.
      await context.read<AppState>().uploadIdCard(_front!, _back!);
    } on ApiException catch (e) {
      setState(() => _error = e);
      _form.currentState!.validate();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    final ok = await confirm(
      context,
      title: 'Sign out?',
      message: 'You can upload your ID card the next time you log in.',
    );
    if (ok && mounted) await context.read<AppState>().logout();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final user = context.watch<AppState>().user;
    final isRenter = user?.isRenter ?? false;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Verify your identity'),
        automaticallyImplyLeading: false,
        actions: [
          TextButton.icon(
            onPressed: _busy ? null : _logout,
            icon: const Icon(Icons.logout_rounded, size: 18),
            label: const Text('Sign out'),
          ),
        ],
      ),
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
                    const Center(child: RentEaseLogo(size: 64)),
                    const SizedBox(height: 12),
                    Text(
                      'One more step${user == null ? '' : ', ${user.fullName.split(' ').first}'}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'To keep the marketplace reliable, every account now needs a '
                      'government-issued ID card. Upload yours to continue. An admin '
                      'checks it before you can ${isRenter ? 'list products' : 'place orders'}.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 20),
                    IdCardSection(
                      front: _front,
                      back: _back,
                      onFront: (f) => setState(() => _front = f),
                      onBack: (f) => setState(() => _back = f),
                      serverError: (field) => _error?.fieldError(field),
                    ),
                    if (_error != null && _error!.fieldErrors.isEmpty) ...[
                      const SizedBox(height: 12),
                      Text(_error!.message, style: TextStyle(color: scheme.error)),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Submit ID card'),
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

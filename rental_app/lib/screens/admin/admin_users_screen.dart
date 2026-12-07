import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';

class AdminUsersScreen extends StatefulWidget {
  const AdminUsersScreen({super.key, this.initialWaitingOnly = false});

  final bool initialWaitingOnly;

  @override
  State<AdminUsersScreen> createState() => _AdminUsersScreenState();
}

class _AdminUsersScreenState extends State<AdminUsersScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  UserRole? _role;
  late bool _waitingOnly = widget.initialWaitingOnly;
  bool? _blocked;
  int _version = 0;

  void _reload() => setState(() => _version++);

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _act(Future<User> Function() action, String done, VoidCallback reload) async {
    final u = await guard(context, action);
    if (u != null && mounted) {
      showMessage(context, done);
      reload();
    }
  }

  Future<void> _createUser() async {
    final created = await showDialog<bool>(context: context, builder: (_) => const _CreateUserDialog());
    if (created == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final myId = context.read<AppState>().user?.id;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Users'),
        actions: const [NotificationBell()],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SearchBar(
              controller: _search,
              hintText: 'Search name, email, phone',
              leading: const Icon(Icons.search),
              elevation: const WidgetStatePropertyAll(0),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 400), _reload);
              },
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add user',
        onPressed: _createUser,
        child: const Icon(Icons.person_add_alt_1),
      ),
      body: Column(children: [
        // Wrap, not a scrolling row: on a phone every filter stays visible,
        // so "Waiting approval" set from the dashboard is never hidden off-screen.
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
          child: Wrap(spacing: 6, runSpacing: 4, children: [
            for (final e in {null: 'All', UserRole.customer: 'Customers', UserRole.renter: 'Renters', UserRole.admin: 'Admins'}.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: _role == e.key,
                onSelected: (_) => setState(() {
                  _role = e.key;
                  if (_role == UserRole.admin) _waitingOnly = false;
                  _version++;
                }),
              ),
            FilterChip(
              label: const Text('Waiting approval'),
              selected: _waitingOnly,
              onSelected: (v) => setState(() {
                _waitingOnly = v;
                if (v && _role == UserRole.admin) _role = null;
                _version++;
              }),
            ),
            FilterChip(
              label: const Text('Blocked'),
              selected: _blocked == true,
              onSelected: (v) => setState(() {
                _blocked = v ? true : null;
                _version++;
              }),
            ),
          ]),
        ),
        Expanded(
          child: PagedList<User>(
            key: ValueKey('$_version'),
            load: (page) => api.admin.users(
              role: _role,
              isApproved: _waitingOnly ? false : null,
              isActive: _blocked == true ? false : null,
              search: _search.text.trim().isEmpty ? null : _search.text.trim(),
              page: page,
            ),
            emptyMessage: 'No users found.',
            emptyIcon: Icons.people_outline,
            itemBuilder: (c, u, reload) => ListTile(
              leading: Avatar(name: u.fullName, url: u.avatar),
              title: Text(u.fullName),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([u.email, if (u.phone.isNotEmpty) u.phone].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  StatusChip(roleLabel(u.role), Theme.of(c).colorScheme.primary),
                  if (!u.isAdmin)
                    u.hasIdCard
                        ? const StatusChip('ID provided', Colors.teal)
                        : const StatusChip('No ID card', Colors.red),
                  if (!u.isAdmin && !u.isApproved)
                    StatusChip(u.hasIdCard ? 'Waiting approval' : 'Waiting for ID card', Colors.orange),
                  if (!u.isActive) const StatusChip('Blocked', Colors.red),
                  if (u.isRenter) StatusChip('${u.productCount ?? 0} items', Colors.blueGrey),
                  StatusChip('${u.orderCount ?? 0} orders', Colors.blueGrey),
                ]),
              ]),
              isThreeLine: true,
              trailing: u.id == myId
                  ? const Text('You')
                  : PopupMenuButton<String>(
                      onSelected: (a) async {
                        switch (a) {
                          case 'id':
                            if (!c.mounted) return;
                            final approve = await showDialog<bool>(
                              context: c,
                              builder: (_) => _IdCardDialog(user: u),
                            );
                            if (approve == true) {
                              await _act(() => api.admin.approveUser(u.id), '${u.fullName} approved', reload);
                            }
                          case 'approve':
                            await _act(() => api.admin.approveUser(u.id), '${u.fullName} approved', reload);
                          case 'unapprove':
                            await _act(() => api.admin.unapproveUser(u.id), 'Approval removed', reload);
                          case 'block':
                            if (!c.mounted) return;
                            if (await confirm(c, title: 'Block ${u.fullName}?', message: 'They will not be able to log in.', danger: true, okLabel: 'Block')) {
                              await _act(() => api.admin.blockUser(u.id), 'User blocked', reload);
                            }
                          case 'unblock':
                            await _act(() => api.admin.unblockUser(u.id), 'User unblocked', reload);
                          case 'delete':
                            if (!c.mounted) return;
                            if (await confirm(c,
                                title: 'Delete ${u.fullName}?',
                                message: 'This cannot be undone. Users with orders cannot be deleted — block them instead.',
                                danger: true,
                                okLabel: 'Delete')) {
                              if (!c.mounted) return;
                              final ok = await guard(c, () async {
                                await api.admin.deleteUser(u.id);
                                return true;
                              });
                              if (ok == true) reload();
                            }
                        }
                      },
                      itemBuilder: (_) => [
                        if (u.hasIdCard) const PopupMenuItem(value: 'id', child: Text('View ID card')),
                        if (!u.isAdmin && !u.isApproved && u.hasIdCard)
                          PopupMenuItem(value: 'approve', child: Text('Approve ${roleLabel(u.role).toLowerCase()}')),
                        if (!u.isAdmin && u.isApproved) const PopupMenuItem(value: 'unapprove', child: Text('Remove approval')),
                        if (u.isActive) const PopupMenuItem(value: 'block', child: Text('Block')),
                        if (!u.isActive) const PopupMenuItem(value: 'unblock', child: Text('Unblock')),
                        const PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _CreateUserDialog extends StatefulWidget {
  const _CreateUserDialog();

  @override
  State<_CreateUserDialog> createState() => _CreateUserDialogState();
}

class _CreateUserDialogState extends State<_CreateUserDialog> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  UserRole _role = UserRole.customer;
  bool _busy = false;
  ApiException? _error;

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await apiOf(context).admin.createUser(
            email: _email.text.trim(),
            password: _password.text,
            fullName: _name.text.trim(),
            role: _role,
            phone: _phone.text.trim(),
          );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add user'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<UserRole>(
            initialValue: _role,
            decoration: const InputDecoration(labelText: 'Role'),
            items: [for (final r in UserRole.values) DropdownMenuItem(value: r, child: Text(roleLabel(r)))],
            onChanged: (v) => setState(() => _role = v ?? _role),
          ),
          const SizedBox(height: 10),
          TextField(controller: _name, decoration: InputDecoration(labelText: 'Full name', errorText: _error?.fieldError('full_name'))),
          const SizedBox(height: 10),
          TextField(controller: _email, decoration: InputDecoration(labelText: 'Email', errorText: _error?.fieldError('email'))),
          const SizedBox(height: 10),
          TextField(controller: _phone, decoration: const InputDecoration(labelText: 'Phone')),
          const SizedBox(height: 10),
          TextField(
            controller: _password,
            obscureText: true,
            decoration: InputDecoration(labelText: 'Password', errorText: _error?.fieldError('password')),
          ),
          if (_error != null && _error!.fieldErrors.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!.message, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('Create')),
      ],
    );
  }
}

/// Shows both sides of a user's ID card so an admin can check it.
class _IdCardDialog extends StatefulWidget {
  const _IdCardDialog({required this.user});

  final User user;

  @override
  State<_IdCardDialog> createState() => _IdCardDialogState();
}

class _IdCardDialogState extends State<_IdCardDialog> {
  late final Future<List<Uint8List>> _images = Future.wait([
    apiOf(context).admin.idCard(widget.user.id, IdCardSide.front),
    apiOf(context).admin.idCard(widget.user.id, IdCardSide.back),
  ]);

  @override
  Widget build(BuildContext context) {
    final u = widget.user;
    final canApprove = !u.isAdmin && !u.isApproved;

    return AlertDialog(
      title: Text('ID card · ${u.fullName}'),
      content: SizedBox(
        width: 520,
        child: FutureBuilder<List<Uint8List>>(
          future: _images,
          builder: (context, snap) {
            if (snap.hasError) {
              return Text(
                snap.error is ApiException
                    ? (snap.error as ApiException).message
                    : 'Could not load the ID card.',
              );
            }
            if (!snap.hasData) {
              return const SizedBox(
                height: 160,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    [u.email, if (u.phone.isNotEmpty) u.phone, if (u.city.isNotEmpty) u.city].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  for (final (i, label) in const ['Front', 'Back'].indexed) ...[
                    const SizedBox(height: 14),
                    Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: InteractiveViewer(
                        maxScale: 5,
                        child: Image.memory(
                          snap.data![i],
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('This file is not a viewable image.'),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    'Pinch or scroll to zoom. Check that the name matches the account.',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        if (canApprove)
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.verified_rounded),
            label: Text('Approve ${roleLabel(u.role).toLowerCase()}'),
          ),
      ],
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';

/// System settings used by the business rules, and the audit log of
/// every admin action.
class AdminSettingsScreen extends StatelessWidget {
  const AdminSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => const DefaultTabController(
        length: 2,
        child: Column(children: [
          TabBar(tabs: [Tab(text: 'Settings'), Tab(text: 'Audit log')]),
          Expanded(child: TabBarView(children: [_Settings(), _AuditLog()])),
        ]),
      );
}

class _Settings extends StatefulWidget {
  const _Settings();

  @override
  State<_Settings> createState() => _SettingsState();
}

class _SettingsState extends State<_Settings> {
  final _controllers = <String, TextEditingController>{};

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return AsyncView<List<SystemSetting>>(
      load: api.admin.settings,
      builder: (c, list, reload) {
        for (final s in list) {
          _controllers.putIfAbsent(s.key, () => TextEditingController(text: s.value));
        }
        return ListView(padding: const EdgeInsets.all(16), children: [
          for (final s in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: _controllers[s.key],
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: humanize(s.key), helperText: s.description),
              ),
            ),
          FilledButton(
            onPressed: () async {
              final values = {for (final s in list) s.key: _controllers[s.key]!.text.trim()};
              final changed = {for (final e in values.entries) if (list.firstWhere((s) => s.key == e.key).value != e.value) e.key: e.value};
              if (changed.isEmpty) return;
              final ok = await guard(c, () => api.admin.updateSettings(changed));
              if (ok != null && c.mounted) {
                showMessage(c, 'Settings saved.');
                reload();
              }
            },
            child: const Text('Save settings'),
          ),
        ]);
      },
    );
  }
}

class _AuditLog extends StatelessWidget {
  const _AuditLog();

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return PagedList<AuditEntry>(
      load: (page) => api.admin.auditLog(page: page),
      emptyMessage: 'No admin actions yet.',
      emptyIcon: Icons.history,
      itemBuilder: (c, e, _) => ListTile(
        leading: const Icon(Icons.history),
        title: Text('${humanize(e.action)} · ${e.targetType}'),
        subtitle: Text([
          '${e.adminName} · ${dateTime(e.createdAt)}',
          if (e.details.isNotEmpty) e.details.entries.map((x) => '${x.key}: ${x.value}').join(', '),
        ].join('\n')),
      ),
    );
  }
}

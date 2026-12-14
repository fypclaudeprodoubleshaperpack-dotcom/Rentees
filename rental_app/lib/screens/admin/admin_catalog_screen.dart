import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../widgets/brand.dart';
import '../../widgets/common.dart';

/// UC-24: categories and the list of prohibited and restricted items.
class AdminCatalogScreen extends StatelessWidget {
  const AdminCatalogScreen({super.key});

  @override
  Widget build(BuildContext context) => const DefaultTabController(
        length: 2,
        child: Column(children: [
          TabBar(tabs: [Tab(text: 'Categories'), Tab(text: 'Prohibited items')]),
          Expanded(child: TabBarView(children: [_Categories(), _Rules()])),
        ]),
      );
}

class _Categories extends StatefulWidget {
  const _Categories();

  @override
  State<_Categories> createState() => _CategoriesState();
}

class _CategoriesState extends State<_Categories> {
  int _version = 0;

  Future<void> _edit([Category? c]) async {
    final saved = await showDialog<bool>(context: context, builder: (_) => _CategoryDialog(category: c));
    if (saved == true) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('Category')),
      body: AsyncView<List<Category>>(
        key: ValueKey(_version),
        load: api.admin.categories,
        builder: (c, list, reload) => ListView(padding: const EdgeInsets.only(bottom: 88), children: [
          for (final cat in list)
            ListTile(
              leading: Icon(cat.isProhibited ? Icons.block : Icons.category_outlined,
                  color: cat.isProhibited ? Theme.of(c).colorScheme.error : null),
              title: Text(cat.name),
              subtitle: Text('${cat.listingCount ?? 0} listings${cat.description.isNotEmpty ? ' · ${cat.description}' : ''}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (cat.isProhibited) const StatusPill('Prohibited', Color(0xFFE5484D)),
                if (!cat.isActive) const StatusPill('Hidden', Color(0xFF7A869A)),
                IconButton(icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(cat)),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    if (await confirm(c, title: 'Delete ${cat.name}?', okLabel: 'Delete', danger: true) && c.mounted) {
                      await guard(c, () => api.admin.deleteCategory(cat.id));
                      reload();
                    }
                  },
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}

class _CategoryDialog extends StatefulWidget {
  const _CategoryDialog({this.category});

  final Category? category;

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  late final _name = TextEditingController(text: widget.category?.name);
  late final _desc = TextEditingController(text: widget.category?.description);
  late bool _prohibited = widget.category?.isProhibited ?? false;
  late bool _active = widget.category?.isActive ?? true;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.category == null ? 'New category' : 'Edit category'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
          const SizedBox(height: 8),
          TextField(controller: _desc, decoration: const InputDecoration(labelText: 'Description')),
          SwitchListTile(value: _active, onChanged: (v) => setState(() => _active = v), title: const Text('Visible')),
          SwitchListTile(value: _prohibited, onChanged: (v) => setState(() => _prohibited = v),
              title: const Text('Prohibited'), subtitle: const Text('No listings allowed in it')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              final api = apiOf(context);
              final saved = await guard(context, () => api.admin.saveCategory(
                    id: widget.category?.id,
                    name: _name.text.trim(),
                    description: _desc.text.trim(),
                    isProhibited: _prohibited,
                    isActive: _active,
                  ));
              if (saved != null && context.mounted) Navigator.pop(context, true);
            },
            child: const Text('Save'),
          ),
        ],
      );
}

class _Rules extends StatefulWidget {
  const _Rules();

  @override
  State<_Rules> createState() => _RulesState();
}

class _RulesState extends State<_Rules> {
  int _version = 0;
  final _keyword = TextEditingController();
  final _note = TextEditingController();
  bool _restricted = false;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return ListView(padding: const EdgeInsets.all(12), children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            Row(children: [
              Expanded(child: TextField(controller: _keyword, decoration: const InputDecoration(labelText: 'Word or item'))),
              const SizedBox(width: 8),
              DropdownButton<bool>(
                value: _restricted,
                items: const [
                  DropdownMenuItem(value: false, child: Text('Prohibited')),
                  DropdownMenuItem(value: true, child: Text('Restricted')),
                ],
                onChanged: (v) => setState(() => _restricted = v ?? false),
              ),
            ]),
            const SizedBox(height: 8),
            TextField(controller: _note, decoration: const InputDecoration(labelText: 'Explanation shown to owners')),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('Add rule'),
                onPressed: () async {
                  if (_keyword.text.trim().isEmpty) return;
                  final ok = await guard(context, () async {
                    await api.admin.addRule(_keyword.text.trim(), _restricted, _note.text.trim());
                    return true;
                  });
                  if (ok == true) {
                    _keyword.clear();
                    _note.clear();
                    setState(() => _version++);
                  }
                },
              ),
            ),
          ]),
        ),
      ),
      const Padding(
        padding: EdgeInsets.all(8),
        child: Text('Prohibited words block a listing. Restricted words are allowed but flagged for your review.'),
      ),
      AsyncView<List<ProhibitedRule>>(
        key: ValueKey(_version),
        load: api.admin.rules,
        builder: (c, rules, reload) => Column(children: [
          for (final r in rules)
            ListTile(
              leading: Icon(r.restricted ? Icons.warning_amber : Icons.block),
              title: Text(r.keyword),
              subtitle: Text('${r.restricted ? 'Restricted' : 'Prohibited'}${r.note.isNotEmpty ? ' · ${r.note}' : ''}'),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await guard(c, () => api.admin.deleteRule(r.id));
                  reload();
                },
              ),
            ),
        ]),
      ),
    ]);
  }
}

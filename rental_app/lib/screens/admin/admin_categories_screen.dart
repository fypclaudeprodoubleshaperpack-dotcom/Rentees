import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../../api/rental_api.dart';
import '../../widgets/common.dart';

class AdminCategoriesScreen extends StatefulWidget {
  const AdminCategoriesScreen({super.key});

  @override
  State<AdminCategoriesScreen> createState() => _AdminCategoriesScreenState();
}

class _AdminCategoriesScreenState extends State<AdminCategoriesScreen> {
  int _version = 0;

  Future<void> _edit([Category? c]) async {
    final saved = await showDialog<bool>(context: context, builder: (_) => _CategoryDialog(category: c));
    if (saved == true) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Categories')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _edit,
        icon: const Icon(Icons.add),
        label: const Text('Add category'),
      ),
      body: AsyncView<List<Category>>(
        key: ValueKey(_version),
        load: () => api.admin.categories(),
        builder: (context, cats, reload) => cats.isEmpty
            ? const EmptyView(message: 'No categories yet. Renters need at least one to list products.')
            : RefreshIndicator(
                onRefresh: reload,
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: cats.length,
                  itemBuilder: (c, i) {
                    final cat = cats[i];
                    return ListTile(
                      leading: NetImage(cat.icon, width: 44, height: 44, icon: Icons.category_outlined),
                      title: Text(cat.name),
                      subtitle: Text('${cat.productCount} products${cat.isActive ? '' : ' · hidden'}'),
                      onTap: () => _edit(cat),
                      trailing: IconButton(
                        tooltip: 'Delete',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          if (!await confirm(c, title: 'Delete "${cat.name}"?', danger: true, okLabel: 'Delete')) return;
                          if (!c.mounted) return;
                          final ok = await guard(c, () async {
                            await api.admin.deleteCategory(cat.id);
                            return true;
                          });
                          if (ok == true) setState(() => _version++);
                        },
                      ),
                    );
                  },
                ),
              ),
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
  late final _name = TextEditingController(text: widget.category?.name ?? '');
  late final _description = TextEditingController(text: widget.category?.description ?? '');
  late final _order = TextEditingController(text: '${widget.category?.sortOrder ?? 0}');
  late bool _active = widget.category?.isActive ?? true;
  UploadFile? _icon;
  bool _busy = false;
  ApiException? _error;

  Future<void> _pickIcon() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 512);
    if (x == null) return;
    final f = UploadFile(await x.readAsBytes(), x.name);
    if (mounted) setState(() => _icon = f);
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = apiOf(context);
    try {
      final c = widget.category;
      if (c == null) {
        await api.admin.createCategory(
          name: _name.text.trim(),
          description: _description.text.trim(),
          sortOrder: int.tryParse(_order.text) ?? 0,
          isActive: _active,
          icon: _icon,
        );
      } else {
        await api.admin.updateCategory(
          c.id,
          name: _name.text.trim(),
          description: _description.text.trim(),
          sortOrder: int.tryParse(_order.text) ?? 0,
          isActive: _active,
          icon: _icon,
        );
      }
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
      title: Text(widget.category == null ? 'New category' : 'Edit category'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: InputDecoration(labelText: 'Name', errorText: _error?.fieldError('name')),
          ),
          const SizedBox(height: 10),
          TextField(controller: _description, maxLines: 2, decoration: const InputDecoration(labelText: 'Description')),
          const SizedBox(height: 10),
          TextField(
            controller: _order,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Sort order', helperText: 'Lower numbers show first'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Visible'),
            value: _active,
            onChanged: (v) => setState(() => _active = v),
          ),
          OutlinedButton.icon(
            onPressed: _pickIcon,
            icon: const Icon(Icons.image_outlined),
            label: Text(_icon?.filename ?? (widget.category?.icon != null ? 'Change icon' : 'Add icon')),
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
        FilledButton(onPressed: _busy ? null : _save, child: const Text('Save')),
      ],
    );
  }
}

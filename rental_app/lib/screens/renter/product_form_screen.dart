import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/common.dart';

/// Create (product == null) or edit a renter's product.
/// Pops `true` when something was saved or deleted.
class ProductFormScreen extends StatefulWidget {
  const ProductFormScreen({super.key, this.product});

  final Product? product;

  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _PickedImage {
  _PickedImage(this.bytes, this.name);
  final Uint8List bytes;
  final String name;
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  final _form = GlobalKey<FormState>();
  late final Product? _p = widget.product;
  late final _title = TextEditingController(text: _p?.title ?? '');
  late final _description = TextEditingController(text: _p?.description ?? '');
  late final _city = TextEditingController(text: _p?.city ?? '');
  late final _address = TextEditingController(text: _p?.address ?? '');
  late final _stock = TextEditingController(text: '${_p?.stock ?? 1}');
  late final _deposit = TextEditingController(text: _p == null ? '0' : _plain(_p.securityDeposit));
  late final Map<RentalPlan, TextEditingController> _prices = {
    for (final plan in RentalPlan.values)
      plan: TextEditingController(text: _p?.priceFor(plan) == null ? '' : _plain(_p!.priceFor(plan)!)),
  };

  /// 1500.0 -> "1500", 1500.5 -> "1500.50"
  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  late bool _available = _p?.isAvailable ?? true;
  int? _categoryId;
  List<Category> _categories = [];
  late List<ProductImage> _existing = [...?_p?.images];
  final _newImages = <_PickedImage>[];
  bool _saving = false;
  ApiException? _serverError;

  bool get _editing => _p != null;
  RentalApi get _api => apiOf(context);

  @override
  void initState() {
    super.initState();
    _categoryId = _p?.categoryId;
    _loadCategories();
  }

  Future<void> _loadCategories() async {
    final c = await guard(context, () => _api.catalog.categories());
    if (c != null && mounted) setState(() => _categories = c);
  }

  Future<void> _pickImages() async {
    final picked = await ImagePicker().pickMultiImage(maxWidth: 1600, imageQuality: 85);
    for (final x in picked) {
      _newImages.add(_PickedImage(await x.readAsBytes(), x.name));
    }
    if (mounted) setState(() {});
  }

  Future<void> _takePhoto() async {
    final x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
    if (x == null) return;
    _newImages.add(_PickedImage(await x.readAsBytes(), x.name));
    if (mounted) setState(() {});
  }

  Future<void> _deleteExisting(ProductImage img) async {
    if (!await confirm(context, title: 'Delete this photo?', danger: true, okLabel: 'Delete')) return;
    if (!mounted) return;
    final ok = await guard(context, () async {
      await _api.renter.deleteImage(_p!.id, img.id);
      return true;
    });
    if (ok == true && mounted) {
      final p = await guard(context, () => _api.renter.product(_p!.id));
      if (p != null && mounted) setState(() => _existing = p.images);
    }
  }

  Future<void> _makePrimary(ProductImage img) async {
    final ok = await guard(context, () => _api.renter.setPrimaryImage(_p!.id, img.id));
    if (ok != null && mounted) {
      setState(() => _existing = [
            for (final i in _existing) ProductImage(id: i.id, image: i.image, isPrimary: i.id == img.id),
          ]);
    }
  }

  double? _num(TextEditingController c) => double.tryParse(c.text.trim().replaceAll(',', '.'));

  Future<void> _save() async {
    _serverError = null;
    if (!_form.currentState!.validate()) return setState(() {});
    if (RentalPlan.values.every((p) => _num(_prices[p]!) == null)) {
      showMessage(context, 'Set a price for at least one rental period.');
      return;
    }
    setState(() => _saving = true);
    final input = ProductInput(
      title: _title.text.trim(),
      description: _description.text.trim(),
      categoryId: _categoryId,
      city: _city.text.trim(),
      address: _address.text.trim(),
      stock: int.tryParse(_stock.text.trim()) ?? 1,
      securityDeposit: _num(_deposit) ?? 0,
      isAvailable: _available,
      // send all four: empty field = plan not offered
      prices: {for (final plan in RentalPlan.values) plan: _num(_prices[plan]!)},
    );
    final files = [for (final i in _newImages) UploadFile(i.bytes, i.name)];
    try {
      final saved = _editing
          ? await _api.renter.updateProduct(_p!.id, input, newImages: files)
          : await _api.renter.createProduct(input, images: files);
      if (!mounted) return;
      showMessage(
        context,
        saved.status == ProductStatus.pending
            ? 'Saved. An admin will review it before customers can see it.'
            : 'Saved',
      );
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _serverError = e);
      _form.currentState!.validate();
      if (e.fieldErrors.isEmpty || e.fieldErrors.keys.every((k) => k == 'uploaded_images')) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    if (!await confirm(context,
        title: 'Delete this item?',
        message: 'Items with orders cannot be deleted — hide them instead.',
        danger: true,
        okLabel: 'Delete')) {
      return;
    }
    if (!mounted) return;
    final ok = await guard(context, () async {
      await _api.renter.deleteProduct(_p!.id);
      return true;
    });
    if (ok == true && mounted) {
      Navigator.of(context)
        ..pop(true)
        ..pop(true);
    }
  }

  String? _srv(String field) => _serverError?.fieldError(field);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? 'Edit item' : 'New item'),
        actions: [
          if (_editing)
            IconButton(
              tooltip: 'Delete',
              icon: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
              onPressed: _saving ? null : _delete,
            ),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Photos', style: t.titleSmall),
          const SizedBox(height: 8),
          SizedBox(
            height: 104,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final img in _existing)
                _thumb(
                  NetImage(img.image, width: 96, height: 96),
                  primary: img.isPrimary,
                  onDelete: () => _deleteExisting(img),
                  onPrimary: img.isPrimary ? null : () => _makePrimary(img),
                ),
              for (final img in _newImages)
                _thumb(
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(img.bytes, width: 96, height: 96, fit: BoxFit.cover),
                  ),
                  primary: _existing.isEmpty && img == _newImages.first,
                  onDelete: () => setState(() => _newImages.remove(img)),
                ),
              _addTile(Icons.add_photo_alternate_outlined, 'Gallery', _pickImages),
              _addTile(Icons.photo_camera_outlined, 'Camera', _takePhoto),
            ]),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Title'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : _srv('title'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: _categories.any((c) => c.id == _categoryId) ? _categoryId : null,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [for (final c in _categories) DropdownMenuItem(value: c.id, child: Text(c.name))],
            onChanged: (v) => setState(() => _categoryId = v),
            validator: (v) => v == null ? 'Choose a category' : _srv('category'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _description,
            maxLines: 4,
            minLines: 2,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Description', alignLabelWithHint: true),
          ),
          const SizedBox(height: 20),
          Text('Prices ($currency)', style: t.titleSmall),
          const SizedBox(height: 4),
          Text('Leave a box empty if you do not rent for that period.', style: t.bodySmall),
          const SizedBox(height: 10),
          LayoutBuilder(builder: (context, c) {
            final w = (c.maxWidth - 12) / 2;
            return Wrap(spacing: 12, runSpacing: 12, children: [
              for (final plan in RentalPlan.values)
                SizedBox(
                  width: w,
                  child: TextFormField(
                    controller: _prices[plan],
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: plan.label, prefixText: '$currency '),
                    validator: (v) {
                      final s = (v ?? '').trim();
                      if (s.isNotEmpty && (_num(_prices[plan]!) == null || _num(_prices[plan]!)! < 0)) return 'Invalid';
                      return _srv(plan.priceField);
                    },
                  ),
                ),
            ]);
          }),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextFormField(
                controller: _deposit,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: 'Deposit per item', prefixText: '$currency '),
                validator: (v) => _num(_deposit) == null ? 'Enter 0 for none' : _srv('security_deposit'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                controller: _stock,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'How many you have'),
                validator: (v) => (int.tryParse(v ?? '') ?? 0) < 1 ? 'At least 1' : _srv('stock'),
              ),
            ),
          ]),
          const SizedBox(height: 20),
          Text('Location', style: t.titleSmall),
          const SizedBox(height: 10),
          TextFormField(controller: _city, decoration: const InputDecoration(labelText: 'City')),
          const SizedBox(height: 12),
          TextFormField(controller: _address, decoration: const InputDecoration(labelText: 'Pickup address')),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Show to customers'),
            subtitle: const Text('Turn off to pause this listing'),
            value: _available,
            onChanged: (v) => setState(() => _available = v),
          ),
          if (_editing && _p!.status == ProductStatus.approved)
            Text('Changing the title, description, prices or location sends the item back for admin approval.',
                style: t.bodySmall?.copyWith(color: Colors.orange.shade800)),
          const SizedBox(height: 80),
        ]),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(_editing ? 'Save changes' : 'Submit for approval'),
          ),
        ),
      ),
    );
  }

  Widget _thumb(Widget image, {required bool primary, VoidCallback? onDelete, VoidCallback? onPrimary}) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Stack(children: [
          GestureDetector(onLongPress: onPrimary, child: image),
          if (primary)
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
                child: const Text('Cover', style: TextStyle(color: Colors.white, fontSize: 11)),
              ),
            ),
          Positioned(
            right: 0,
            top: 0,
            child: Row(children: [
              if (onPrimary != null)
                _miniButton(Icons.star_outline, 'Make cover photo', onPrimary),
              if (onDelete != null) _miniButton(Icons.close, 'Remove', onDelete),
            ]),
          ),
        ]),
      );

  Widget _miniButton(IconData icon, String tip, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          color: Colors.black54,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Tooltip(message: tip, child: Padding(padding: const EdgeInsets.all(4), child: Icon(icon, size: 16, color: Colors.white))),
          ),
        ),
      );

  Widget _addTile(IconData icon, String label, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(icon), Text(label)]),
          ),
        ),
      );
}

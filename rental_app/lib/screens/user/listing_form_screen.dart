import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/common.dart';
import '../../widgets/photo_picker.dart';
import '../../widgets/map_view.dart';

/// UC-05: add or edit a listing. New and changed listings wait for the
/// admin's review. Also manages blocked dates and photos.
class ListingFormScreen extends StatefulWidget {
  const ListingFormScreen({super.key, this.listingId});

  final String? listingId;

  @override
  State<ListingFormScreen> createState() => _ListingFormScreenState();
}

class _ListingFormScreenState extends State<ListingFormScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _hourly = TextEditingController();
  final _rate = TextEditingController();
  final _deposit = TextEditingController();
  final _pickup = TextEditingController();
  final _area = TextEditingController();
  final _lat = TextEditingController();
  final _lng = TextEditingController();

  List<Category> _categories = [];
  ProhibitedList? _rules;
  List<Address> _addresses = [];
  Listing? _existing;
  int? _categoryId;
  ItemCondition _condition = ItemCondition.good;
  late DateTime _from;
  DateTime? _to;
  var _photos = <UploadFile>[];
  bool _loading = true;
  bool _busy = false;
  Object? _error;
  Map<String, List<String>> _fieldErrors = {};

  bool get _isNew => widget.listingId == null;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    _from = DateTime(n.year, n.month, n.day);
    _load();
  }

  Future<void> _load() async {
    final api = apiOf(context);
    try {
      final results = await Future.wait([
        api.listings.categories(),
        api.listings.prohibitedItems(),
        api.auth.addresses(),
        if (!_isNew) api.myListings.get(widget.listingId!),
      ]);
      _categories = (results[0] as List<Category>).where((c) => !c.isProhibited).toList();
      _rules = results[1] as ProhibitedList;
      _addresses = results[2] as List<Address>;
      if (!_isNew) _fill(results[3] as Listing);
      if (_isNew && _addresses.isNotEmpty) _useAddress(_addresses.firstWhere((a) => a.isDefault, orElse: () => _addresses.first));
    } catch (e) {
      _error = e;
    }
    if (mounted) setState(() => _loading = false);
  }

  void _fill(Listing l) {
    _existing = l;
    _title.text = l.title;
    _description.text = l.description;
    _hourly.text = l.hourlyRate.toStringAsFixed(0);
    _rate.text = l.dailyRate.toStringAsFixed(0);
    _deposit.text = l.deposit.toStringAsFixed(0);
    _pickup.text = l.pickupAddress ?? '';
    _area.text = l.areaText;
    _categoryId = l.categoryId;
    _condition = l.condition;
    _from = l.availableFrom ?? _from;
    _to = l.availableTo;
  }

  void _useAddress(Address a) {
    _pickup.text = a.addressText;
    if (a.areaText.isNotEmpty) _area.text = a.areaText;
    _lat.text = a.latitude?.toStringAsFixed(6) ?? '';
    _lng.text = a.longitude?.toStringAsFixed(6) ?? '';
  }

  String? _err(String field) => _fieldErrors[field]?.first;

  Future<void> _save({required bool submit}) async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _fieldErrors = {};
    });
    final api = apiOf(context);
    final input = ListingInput(
      categoryId: _categoryId,
      title: _title.text.trim(),
      description: _description.text.trim(),
      condition: _condition,
      hourlyRate: double.parse(_hourly.text.trim()),
      dailyRate: double.parse(_rate.text.trim()),
      deposit: double.parse(_deposit.text.trim()),
      pickupAddress: _pickup.text.trim(),
      areaText: _area.text.trim(),
      latitude: double.tryParse(_lat.text.trim()),
      longitude: double.tryParse(_lng.text.trim()),
      availableFrom: _from,
      availableTo: _to,
      clearAvailableTo: _to == null,
      submit: submit,
    );
    try {
      final saved = _isNew
          ? await api.myListings.create(input, photos: _photos)
          : await api.myListings.update(widget.listingId!, input, photos: _photos);
      if (!mounted) return;
      showMessage(
        context,
        saved.status == ListingStatus.pendingReview
            ? 'Saved. The admin will review it before it goes live.'
            : saved.status == ListingStatus.draft
                ? 'Saved as a draft.'
                : 'Saved.',
      );
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      setState(() => _fieldErrors = e.fieldErrors);
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDate({required bool from}) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
      initialDate: from ? _from : (_to ?? _from),
    );
    if (d != null) setState(() => from ? _from = d : _to = d);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_error != null) return Scaffold(appBar: AppBar(), body: ErrorView(error: _error!));
    final l = _existing;
    final willReview = l != null && l.status != ListingStatus.draft;

    String? required(String? v) => (v ?? '').trim().isEmpty ? 'Required' : null;
    String? number(String? v) {
      final n = double.tryParse((v ?? '').trim());
      if (n == null) return 'Enter a number';
      if (n < 0) return 'Cannot be negative';
      return null;
    }

    return Scaffold(
      appBar: AppBar(title: Text(_isNew ? 'Add item' : 'Edit item')),
      body: Form(
        key: _form,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(padding: const EdgeInsets.all(16), children: [
              if (l != null && l.status == ListingStatus.rejected && l.rejectReason.isNotEmpty)
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: ListTile(leading: const Icon(Icons.info_outline), title: Text('Rejected: ${l.rejectReason}')),
                ),
              if (willReview)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text('Changes are checked by the admin again before the item is live.'),
                ),
              Text('Photos', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              if (l != null && l.images.isNotEmpty) ...[
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final img in l.images)
                    Stack(children: [
                      NetImage(img.url, width: 76, height: 76, radius: 10),
                      Positioned(
                        top: 0,
                        right: 0,
                        child: InkWell(
                          onTap: () async {
                            final api = apiOf(context);
                            final updated = await guard(context, () => api.myListings.deletePhoto(l.id, img.id));
                            if (updated != null) setState(() => _existing = updated);
                          },
                          child: const CircleAvatar(radius: 11, backgroundColor: Colors.black54,
                              child: Icon(Icons.close, size: 14, color: Colors.white)),
                        ),
                      ),
                    ]),
                ]),
                const SizedBox(height: 8),
              ],
              PhotoPicker(photos: _photos, onChanged: (p) => setState(() => _photos = p),
                  max: 8 - (l?.images.length ?? 0)),
              if (_err('photos') != null) Text(_err('photos')!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 16),
              TextFormField(
                controller: _title,
                decoration: InputDecoration(labelText: 'Title', hintText: 'e.g. Bosch hammer drill', errorText: _err('title')),
                validator: required,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: _categoryId,
                decoration: InputDecoration(labelText: 'Category', errorText: _err('category')),
                items: [for (final c in _categories) DropdownMenuItem(value: c.id, child: Text(c.name))],
                onChanged: (v) => setState(() => _categoryId = v),
                validator: (v) => v == null ? 'Choose a category' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _description,
                minLines: 3,
                maxLines: 6,
                decoration: InputDecoration(labelText: 'Description', hintText: 'What is included, how to use it, rules…',
                    errorText: _err('description')),
                validator: required,
              ),
              const SizedBox(height: 12),
              Text('Condition', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 4),
              SegmentedButton<ItemCondition>(
                segments: [for (final c in ItemCondition.values) ButtonSegment(value: c, label: Text(conditionLabel(c)))],
                selected: {_condition},
                onSelectionChanged: (s) => setState(() => _condition = s.first),
              ),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: TextFormField(
                    controller: _hourly,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: 'Price per hour', prefixText: '$currency ', errorText: _err('hourly_rate')),
                    validator: (v) {
                      final bad = number(v) ?? ((double.tryParse(v!.trim()) ?? 0) <= 0 ? 'Must be more than 0' : null);
                      if (bad != null) return bad;
                      final daily = double.tryParse(_rate.text.trim());
                      return daily != null && double.parse(v!.trim()) > daily ? 'More than a whole day' : null;
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _rate,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: 'Price per day', prefixText: '$currency ', errorText: _err('daily_rate')),
                    validator: (v) => number(v) ?? ((double.tryParse(v!.trim()) ?? 0) <= 0 ? 'Must be more than 0' : null),
                  ),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                child: Text('Renters pay by the hour, and never more than the day price for each 24 hours.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.outline)),
              ),
              TextFormField(
                controller: _deposit,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: 'Refundable deposit', prefixText: '$currency ', errorText: _err('deposit')),
                validator: number,
              ),
              const SizedBox(height: 16),
              Text('Pickup', style: Theme.of(context).textTheme.titleSmall),
              if (_addresses.isNotEmpty)
                Wrap(spacing: 6, children: [
                  for (final a in _addresses)
                    ActionChip(avatar: const Icon(Icons.place_outlined, size: 18), label: Text(a.label),
                        onPressed: () => setState(() => _useAddress(a))),
                ]),
              const SizedBox(height: 8),
              TextFormField(
                controller: _pickup,
                maxLines: 2,
                decoration: InputDecoration(labelText: 'Exact pickup address',
                    helperText: 'Only shown to the renter after the booking is paid', errorText: _err('pickup_address')),
                validator: required,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _area,
                decoration: InputDecoration(labelText: 'Area shown publicly', hintText: 'e.g. Model Town, Gujrat',
                    errorText: _err('area_text')),
                validator: required,
              ),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: TextFormField(controller: _lat, decoration: const InputDecoration(labelText: 'Latitude (optional)'))),
                const SizedBox(width: 10),
                Expanded(child: TextFormField(controller: _lng, decoration: const InputDecoration(labelText: 'Longitude (optional)'))),
              ]),
              PickOnMapButton(latitude: _lat, longitude: _lng),
              if (_err('latitude') != null) Text(_err('latitude')!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 16),
              Text('Availability', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(
                  child: OutlinedButton(onPressed: () => _pickDate(from: true), child: Text('From ${date(_from)}')),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _pickDate(from: false),
                    child: Text(_to == null ? 'Until: open-ended' : 'Until ${date(_to)}'),
                  ),
                ),
                if (_to != null) IconButton(onPressed: () => setState(() => _to = null), icon: const Icon(Icons.clear)),
              ]),
              if (_err('available_to') != null) Text(_err('available_to')!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              if (l != null) _Blocks(listing: l, onChanged: (blocks) => setState(() {})),
              const SizedBox(height: 16),
              if (_rules != null) _RulesNote(_rules!),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : () => _save(submit: true),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: Text(l == null || l.status == ListingStatus.draft ? 'Send for review' : 'Save changes'),
              ),
              if (l == null || l.status == ListingStatus.draft) ...[
                const SizedBox(height: 8),
                OutlinedButton(onPressed: _busy ? null : () => _save(submit: false), child: const Text('Save as draft')),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _RulesNote extends StatelessWidget {
  const _RulesNote(this.rules);

  final ProhibitedList rules;

  @override
  Widget build(BuildContext context) {
    final prohibited = rules.rules.where((r) => !r.restricted).map((r) => r.keyword);
    final restricted = rules.rules.where((r) => r.restricted).map((r) => r.keyword);
    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.block),
        title: const Text('Prohibited and restricted items'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (rules.categories.isNotEmpty) Text('Not allowed categories: ${rules.categories.join(', ')}'),
          if (prohibited.isNotEmpty) Text('Prohibited: ${prohibited.join(', ')}'),
          if (restricted.isNotEmpty) Text('Restricted (checked by the admin): ${restricted.join(', ')}'),
        ],
      ),
    );
  }
}

/// Dates the owner blocks (not available), on an existing listing.
class _Blocks extends StatefulWidget {
  const _Blocks({required this.listing, required this.onChanged});

  final Listing listing;
  final ValueChanged<List<DateBlock>> onChanged;

  @override
  State<_Blocks> createState() => _BlocksState();
}

class _BlocksState extends State<_Blocks> {
  late List<DateBlock> _blocks = widget.listing.blocks;

  Future<void> _add() async {
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
      helpText: 'Dates the item is not available',
    );
    if (r == null || !mounted) return;
    final api = apiOf(context);
    final b = await guard(context, () => api.myListings.addBlock(widget.listing.id, r.start, r.end));
    if (b != null) setState(() => _blocks = b);
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 8),
        Row(children: [
          const Expanded(child: Text('Blocked dates')),
          TextButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Block dates')),
        ]),
        for (final b in _blocks)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_busy),
            title: Text('${date(b.startDate)} – ${date(b.endDate)}'),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                final api = apiOf(context);
                final list = await guard(context, () => api.myListings.deleteBlock(widget.listing.id, b.id));
                if (list != null) setState(() => _blocks = list);
              },
            ),
          ),
      ]);
}

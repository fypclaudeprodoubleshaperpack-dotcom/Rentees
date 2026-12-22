// Owner screens: my listings and the add / edit listing form (UC-05).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../layout.dart';
import '../models.dart';
import '../providers.dart';
import '../widgets.dart';

class MyListingsScreen extends ConsumerWidget {
  const MyListingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(myListingsProvider);

    Future<void> run(Future Function() action, String done) async {
      await tryCall(context, action, done: done);
      ref.invalidate(myListingsProvider);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('My listings')),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: () => context.push('/sell'), icon: const Icon(Icons.add), label: const Text('New')),
      body: list.when(
        loading: () => const Loading(),
        error: (e, _) => ErrorBox(e, () => ref.invalidate(myListingsProvider)),
        data: (items) => items.isEmpty
            ? const EmptyText('You have no listings yet. Tap "New" to rent out an item.')
            : ListView(padding: pagePadding(context).copyWith(bottom: 90), children: [
                for (final item in items)
                  ItemRow(
                    item,
                    status: item.status,
                    onTap: () => context.push('/sell/${item.id}'),
                    lines: [
                      PriceText(item.dailyRate, size: 15),
                      if (item.rejectReason != null)
                        Text('Rejected: ${item.rejectReason}', style: const TextStyle(color: Colors.red)),
                    ],
                    actions: [
                      if (item.status == 'active')
                        TextButton(onPressed: () => run(() => api.pauseListing(item.id), 'Paused.'), child: const Text('Pause')),
                      if (item.status == 'paused')
                        TextButton(onPressed: () => run(() => api.resumeListing(item.id), 'Active again.'), child: const Text('Resume')),
                      TextButton(onPressed: () => context.push('/sell/${item.id}'), child: const Text('Edit')),
                      TextButton(
                        onPressed: () => run(() => api.deleteListing(item.id), 'Deleted.'),
                        child: const Text('Delete', style: TextStyle(color: Colors.red)),
                      ),
                    ],
                  ),
              ]),
      ),
    );
  }
}

class ListingFormScreen extends ConsumerStatefulWidget {
  final String? listingId;   // null = new listing
  const ListingFormScreen(this.listingId, {super.key});
  @override
  ConsumerState<ListingFormScreen> createState() => _ListingFormScreenState();
}

class _ListingFormScreenState extends ConsumerState<ListingFormScreen> {
  final title = TextEditingController();
  final description = TextEditingController();
  final rate = TextEditingController();
  final deposit = TextEditingController();
  final area = TextEditingController();
  int? categoryId;
  String condition = 'good';
  LatLng? place;
  DateTime availableFrom = DateTime.now();
  DateTime? availableTo;

  String? id;
  Listing? saved;        // the listing as saved on the server (for photos and blocks)
  bool busy = false;

  @override
  void initState() {
    super.initState();
    id = widget.listingId;
    if (id != null) load();
  }

  Future<void> load() async {
    final mine = await api.myListings();
    final item = mine.firstWhere((l) => l.id == id);
    final full = await api.listing(id!);
    setState(() {
      saved = full;
      title.text = item.title;
      description.text = item.description;
      rate.text = item.dailyRate.toStringAsFixed(0);
      deposit.text = item.deposit.toStringAsFixed(0);
      area.text = item.areaText;
      categoryId = item.categoryId;
      condition = item.condition;
      place = LatLng(item.lat, item.lng);    // my own listing: exact place
      availableFrom = DateTime.parse(item.availableFrom);
      availableTo = item.availableTo == null ? null : DateTime.parse(item.availableTo!);
    });
  }

  Future<void> choosePlace() async {
    final start = place ?? LatLng((await ref.read(myPlaceProvider.future)).$1, (await ref.read(myPlaceProvider.future)).$2);
    if (!mounted) return;
    final picked = await Navigator.push<LatLng>(context, MaterialPageRoute(builder: (_) => MapPicker(start)));
    if (picked != null) setState(() => place = picked);
  }

  Future<void> save() async {
    if (categoryId == null || place == null) {
      return showMessage(context, 'Please choose a category and the pickup place.');
    }
    setState(() => busy = true);
    try {
      final listing = await api.saveListing(id, {
        'title': title.text.trim(),
        'description': description.text.trim(),
        'category_id': categoryId,
        'condition': condition,
        'daily_rate': double.tryParse(rate.text) ?? 0,
        'deposit': double.tryParse(deposit.text) ?? 0,
        'pickup_lat': place!.latitude,
        'pickup_lng': place!.longitude,
        'area_text': area.text.trim(),
        'available_from': isoDate(availableFrom),
        'available_to': availableTo == null ? null : isoDate(availableTo!),
      });
      ref.invalidate(myListingsProvider);
      id = listing.id;
      await load();
      if (mounted) showMessage(context, 'Saved. The admin will check it before it goes live. Now add photos.');
    } catch (e) {
      if (mounted) showMessage(context, errorText(e));
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> addPhoto() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (picked == null || !mounted) return;
    await tryCall(context, () => api.addListingPhoto(id!, picked), done: 'Photo added.');
    await load();
  }

  Future<void> addBlock() async {
    final range = await showDateRangePicker(
        context: context, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)));
    if (range == null || !mounted) return;
    await tryCall(context, () => api.addBlock(id!, isoDate(range.start), isoDate(range.end)), done: 'Dates closed.');
    await load();
  }

  Future<void> pickDate(bool from) async {
    final picked = await showDatePicker(
        context: context,
        initialDate: from ? availableFrom : (availableTo ?? availableFrom),
        firstDate: DateTime.now().subtract(const Duration(days: 365)),
        lastDate: DateTime.now().add(const Duration(days: 730)));
    if (picked != null) setState(() => from ? availableFrom = picked : availableTo = picked);
  }

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(categoriesProvider).value ?? [];
    return Scaffold(
      appBar: AppBar(title: Text(id == null ? 'New listing' : 'Edit listing')),
      body: ListView(padding: pagePadding(context), children: [
        TextField(controller: title, decoration: const InputDecoration(labelText: 'Title, e.g. Bosch hammer drill')),
        const SizedBox(height: 12),
        TextField(controller: description, maxLines: 4,
            decoration: const InputDecoration(labelText: 'Description (what is included, how to use it)')),
        const SizedBox(height: 12),
        DropdownButtonFormField<int>(
          initialValue: categoryId,
          decoration: const InputDecoration(labelText: 'Category'),
          items: [for (final c in categories) DropdownMenuItem(value: c['category_id'] as int, child: Text(c['name']))],
          onChanged: (v) => setState(() => categoryId = v),
        ),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'new', label: Text('New')),
            ButtonSegment(value: 'good', label: Text('Good')),
            ButtonSegment(value: 'fair', label: Text('Fair')),
          ],
          selected: {condition},
          onSelectionChanged: (v) => setState(() => condition = v.first),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(controller: rate, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Rent per day (PKR)'))),
          const SizedBox(width: 12),
          Expanded(child: TextField(controller: deposit, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Deposit (PKR)'))),
        ]),
        const SizedBox(height: 12),
        TextField(controller: area, decoration: const InputDecoration(labelText: 'Area shown to people, e.g. Civil Lines, Gujrat')),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: choosePlace,
          icon: const Icon(Icons.place_outlined),
          label: Text(place == null ? 'Choose exact pickup place on map' : 'Pickup place chosen (tap to change)'),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: () => pickDate(true), child: Text('From ${niceDate(isoDate(availableFrom))}'))),
          const SizedBox(width: 8),
          Expanded(child: OutlinedButton(onPressed: () => pickDate(false),
              child: Text(availableTo == null ? 'No end date' : 'To ${niceDate(isoDate(availableTo!))}'))),
        ]),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: busy ? null : save,
          child: Padding(padding: const EdgeInsets.all(12), child: Text(busy ? 'Saving...' : 'Save listing')),
        ),

        // photos and closed dates can be added after the first save
        if (saved != null) ...[
          const Divider(height: 32),
          const Text('Photos', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < saved!.images.length; i++)
              Stack(children: [
                Photo(saved!.images[i], width: 90, height: 90),
                Positioned(
                  right: 0,
                  child: IconButton.filledTonal(
                    icon: const Icon(Icons.close, size: 16),
                    onPressed: () async {
                      await tryCall(context, () => api.deleteListingPhoto(id!, i));
                      await load();
                    },
                  ),
                ),
              ]),
            if (saved!.images.length < 8)
              InkWell(
                onTap: addPhoto,
                child: Container(width: 90, height: 90, color: Colors.grey.shade200, child: const Icon(Icons.add_a_photo)),
              ),
          ]),
          const Divider(height: 32),
          Row(children: [
            const Expanded(child: Text('Closed dates', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
            TextButton.icon(onPressed: addBlock, icon: const Icon(Icons.block), label: const Text('Close dates')),
          ]),
          if (saved!.blocks.isEmpty) const Text('The item is free on all dates in the range above.'),
          for (final b in saved!.blocks)
            ListTile(
              title: Text('${niceDate(b['start'])} - ${niceDate(b['end'])}'),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await tryCall(context, () => api.deleteBlock(b['block_id']));
                  await load();
                },
              ),
            ),
        ],
        const SizedBox(height: 40),
      ]),
    );
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/rental_api.dart';
import '../../app_state.dart';
import '../../util/format.dart';
import '../../widgets/common.dart';
import '../shared/order_detail_screen.dart';

/// Pick plan, how long, how many, when — see the live price — place the order.
class BookingScreen extends StatefulWidget {
  const BookingScreen({super.key, required this.product});

  final Product product;

  @override
  State<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends State<BookingScreen> {
  late RentalPlan _plan = widget.product.offeredPlans.first;
  int _quantity = 1;
  int _units = 1;
  late DateTime _start = _roundUp(DateTime.now().add(const Duration(hours: 1)));
  PaymentMethod _payment = PaymentMethod.cash;
  late final _address = TextEditingController(text: context.read<AppState>().user?.address ?? '');
  late final _phone = TextEditingController(text: context.read<AppState>().user?.phone ?? '');
  final _note = TextEditingController();

  Quote? _quote;
  Object? _quoteError;
  bool _quoting = false;
  bool _placing = false;
  Timer? _debounce;
  int _quoteSeq = 0;

  static DateTime _roundUp(DateTime d) {
    final m = d.minute == 0 ? 0 : (d.minute <= 30 ? 30 : 60);
    return DateTime(d.year, d.month, d.day, d.hour).add(Duration(minutes: m));
  }

  @override
  void initState() {
    super.initState();
    _requote();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _changed(VoidCallback fn) {
    setState(fn);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _requote);
  }

  Future<void> _requote() async {
    final seq = ++_quoteSeq;
    setState(() => _quoting = true);
    try {
      final q = await apiOf(context).catalog.quote(widget.product.id,
          plan: _plan, planQuantity: _quantity, units: _units, startTime: _start);
      if (mounted && seq == _quoteSeq) {
        setState(() {
        _quote = q;
        _quoteError = null;
      });
      }
    } catch (e) {
      if (mounted && seq == _quoteSeq) {
        setState(() {
        _quote = null;
        _quoteError = e;
      });
      }
    } finally {
      if (mounted && seq == _quoteSeq) setState(() => _quoting = false);
    }
  }

  Future<void> _pickStart() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
      initialDate: _start,
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_start));
    if (t == null) return;
    final picked = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    if (picked.isBefore(now)) {
      if (mounted) showMessage(context, 'Pick a time in the future.');
      return;
    }
    _changed(() => _start = picked);
  }

  Future<void> _place() async {
    setState(() => _placing = true);
    final order = await guard(
      context,
      () => apiOf(context).customer.placeOrder(OrderInput(
            productId: widget.product.id,
            plan: _plan,
            planQuantity: _quantity,
            units: _units,
            startTime: _start,
            paymentMethod: _payment,
            deliveryAddress: _address.text.trim(),
            contactPhone: _phone.text.trim(),
            customerNote: _note.text.trim(),
          )),
    );
    if (!mounted) return;
    setState(() => _placing = false);
    if (order == null) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.check_circle, color: Colors.green, size: 48),
        title: const Text('Request sent'),
        content: Text('Order ${order.orderNumber} is waiting for the renter to accept it. '
            "You'll get a notification when they reply."),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('View order'))],
      ),
    );
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => OrderDetailScreen(orderId: order.id, viewer: UserRole.customer)),
    );
  }

  Widget _stepper(String label, int value, int min, int max, ValueChanged<int> onChanged) => Row(children: [
        Expanded(child: Text(label)),
        IconButton.outlined(
          icon: const Icon(Icons.remove),
          onPressed: value > min ? () => _changed(() => onChanged(value - 1)) : null,
        ),
        SizedBox(width: 40, child: Text('$value', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium)),
        IconButton.outlined(
          icon: const Icon(Icons.add),
          onPressed: value < max ? () => _changed(() => onChanged(value + 1)) : null,
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    final t = Theme.of(context).textTheme;
    final q = _quote;
    final approved = context.watch<AppState>().user?.isApproved ?? false;
    final canPlace = approved && q != null && q.isAvailable && !_quoting && !_placing;
    return Scaffold(
      appBar: AppBar(title: const Text('Book rental')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(p.title, style: t.titleLarge),
        const SizedBox(height: 16),
        Text('Rental period', style: t.titleSmall),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final plan in p.offeredPlans)
            ChoiceChip(
              label: Text('${plan.label} · ${money(p.priceFor(plan))}'),
              selected: plan == _plan,
              onSelected: (_) => _changed(() => _plan = plan),
            ),
        ]),
        const SizedBox(height: 16),
        _stepper('How many × ${_plan.label}', _quantity, 1, 365, (v) => _quantity = v),
        if (p.stock > 1) _stepper('Number of items', _units, 1, p.stock, (v) => _units = v),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event),
          title: const Text('Start'),
          subtitle: Text(dateTime(_start)),
          trailing: const Icon(Icons.edit_calendar_outlined),
          onTap: _pickStart,
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_busy),
          title: const Text('Return by'),
          subtitle: Text(dateTime(q?.endTime ?? _start.add(Duration(hours: _plan.hours * _quantity)))),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<PaymentMethod>(
          initialValue: _payment,
          decoration: const InputDecoration(labelText: 'Payment method'),
          items: const [
            DropdownMenuItem(value: PaymentMethod.cash, child: Text('Cash on pickup')),
            DropdownMenuItem(value: PaymentMethod.card, child: Text('Card on pickup')),
            DropdownMenuItem(value: PaymentMethod.online, child: Text('Online transfer')),
          ],
          onChanged: (v) => setState(() => _payment = v ?? _payment),
        ),
        const SizedBox(height: 12),
        TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Contact phone')),
        const SizedBox(height: 12),
        TextField(controller: _address, decoration: const InputDecoration(labelText: 'Delivery address (optional)')),
        const SizedBox(height: 12),
        TextField(controller: _note, maxLines: 2, decoration: const InputDecoration(labelText: 'Note to renter (optional)')),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: _quoting && q == null
                ? const Center(child: CircularProgressIndicator())
                : _quoteError != null
                    ? Text(errorText(_quoteError!), style: TextStyle(color: Theme.of(context).colorScheme.error))
                    : q == null
                        ? const SizedBox()
                        : Column(children: [
                            _line('${money(q.unitPrice)} × ${q.planQuantity}${q.units > 1 ? ' × ${q.units} items' : ''}', money(q.subtotal)),
                            _line('Refundable deposit', money(q.securityDeposit)),
                            const Divider(),
                            _line('Total', money(q.totalAmount), bold: true),
                            if (!q.isAvailable)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  q.availableUnits == 0
                                      ? 'Already booked for this time. Try another start time.'
                                      : 'Only ${q.availableUnits} item(s) free for this time.',
                                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                                ),
                              ),
                          ]),
          ),
        ),
        const SizedBox(height: 80),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: canPlace ? _place : null,
            child: _placing
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(!approved
                    ? 'Waiting for account approval'
                    : q == null
                        ? 'Place order'
                        : 'Send request · ${money(q.totalAmount)}'),
          ),
        ),
      ),
    );
  }

  Widget _line(String a, String b, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(a)),
          Text(b, style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
        ]),
      );
}

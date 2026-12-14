import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../../widgets/photo_picker.dart';
import '../shared/booking_detail_screen.dart';

/// UC-23: reports about listings and users.
class AdminReportsScreen extends StatefulWidget {
  const AdminReportsScreen({super.key});

  @override
  State<AdminReportsScreen> createState() => _AdminReportsScreenState();
}

class _AdminReportsScreenState extends State<AdminReportsScreen> {
  ReportStatus? _status = ReportStatus.open;

  Future<void> _resolve(AdminReport r, VoidCallback reload) async {
    final result = await showDialog<(bool, String, String)>(context: context, builder: (_) => _ResolveReport(report: r));
    if (result == null || !mounted) return;
    final api = apiOf(context);
    final ok = await guard(context, () => api.admin.resolveReport(r.id, actionTaken: result.$1, action: result.$2, note: result.$3));
    if (ok != null && mounted) showMessage(context, 'Report closed.');
    reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Column(children: [
      FilterChips<ReportStatus>(
        options: {null: 'All', for (final s in ReportStatus.values) s: reportStatusLabel(s)},
        selected: _status,
        onSelected: (s) => setState(() => _status = s),
      ),
      Expanded(
        child: PagedList<AdminReport>(
          key: ValueKey(_status),
          load: (page) => api.admin.reports(status: _status, page: page),
          emptyMessage: 'No reports.',
          emptyIcon: Icons.flag_outlined,
          itemBuilder: (c, r, reload) => Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: ListTile(
              leading: Icon(r.isListing ? Icons.inventory_2_outlined : Icons.person_outline),
              title: Text('${r.isListing ? 'Listing' : 'User'}: ${r.targetName}'),
              subtitle: Text('"${r.reason}"\nBy ${r.reporter.fullName} · ${dateTime(r.createdAt)}'
                  '${r.targetStatus != null ? ' · target is ${humanize(r.targetStatus!)}' : ''}'
                  '${r.adminNote.isNotEmpty ? '\nNote: ${r.adminNote}' : ''}'),
              isThreeLine: true,
              trailing: r.status == ReportStatus.open
                  ? FilledButton(onPressed: () => _resolve(r, reload), child: const Text('Decide'))
                  : StatusPill(reportStatusLabel(r.status), r.status == ReportStatus.actionTaken ? kpiGreen : kpiBlue),
            ),
          ),
        ),
      ),
    ]);
  }
}

class _ResolveReport extends StatefulWidget {
  const _ResolveReport({required this.report});

  final AdminReport report;

  @override
  State<_ResolveReport> createState() => _ResolveReportState();
}

class _ResolveReportState extends State<_ResolveReport> {
  String _action = 'none';
  final _note = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final r = widget.report;
    return AlertDialog(
      title: const Text('Decide report'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${r.isListing ? 'Listing' : 'User'}: ${r.targetName}\nReason: ${r.reason}'),
        const SizedBox(height: 12),
        RadioGroup<String>(
          groupValue: _action,
          onChanged: (v) => setState(() => _action = v ?? 'none'),
          child: Column(children: [
            const RadioListTile(value: 'none', title: Text('Warn only / no change')),
            if (r.isListing) const RadioListTile(value: 'remove_listing', title: Text('Remove the listing')),
            RadioListTile(value: 'suspend_user', title: Text(r.isListing ? 'Suspend the owner' : 'Suspend the user')),
          ]),
        ),
        TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note (optional)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        OutlinedButton(onPressed: () => Navigator.pop(context, (false, 'none', _note.text.trim())), child: const Text('Dismiss')),
        FilledButton(onPressed: () => Navigator.pop(context, (true, _action, _note.text.trim())), child: const Text('Take action')),
      ],
    );
  }
}

/// Disputes about bookings: decide how much of the deposit to keep.
class AdminDisputesScreen extends StatefulWidget {
  const AdminDisputesScreen({super.key});

  @override
  State<AdminDisputesScreen> createState() => _AdminDisputesScreenState();
}

class _AdminDisputesScreenState extends State<AdminDisputesScreen> {
  DisputeStatus? _status = DisputeStatus.open;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Column(children: [
      FilterChips<DisputeStatus>(
        options: {null: 'All', for (final s in DisputeStatus.values) s: disputeStatusLabel(s)},
        selected: _status,
        onSelected: (s) => setState(() => _status = s),
      ),
      Expanded(
        child: PagedList<Dispute>(
          key: ValueKey(_status),
          load: (page) => api.admin.disputes(status: _status, page: page),
          emptyMessage: 'No disputes.',
          emptyIcon: Icons.gavel_outlined,
          itemBuilder: (c, d, reload) => Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(d.booking?.listing.title ?? 'Booking',
                        style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  StatusPill(disputeStatusLabel(d.status), d.status == DisputeStatus.resolved ? kpiGreen : const Color(0xFFE5484D)),
                ]),
                if (d.booking != null)
                  Text('${d.booking!.reference} · renter ${d.booking!.renter.fullName} · owner ${d.booking!.owner.fullName}'
                      ' · deposit ${money(d.deposit)}${d.booking!.isLate ? ' · returned late' : ''}'),
                const SizedBox(height: 6),
                Text('Raised by ${d.raisedByName}: ${d.description}'),
                const SizedBox(height: 6),
                PhotoStrip(d.evidence),
                if (d.booking != null)
                  for (final r in d.booking!.conditionReports)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('${r.isPickup ? 'Pickup' : 'Return'} report (${r.createdByName}): ${r.notes}',
                          style: Theme.of(c).textTheme.bodySmall),
                    ),
                if (d.decision != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('Decision: ${disputeDecisionLabel(d.decision!)}'
                        '${(d.deductionAmount ?? 0) > 0 ? ' (${money(d.deductionAmount)} kept)' : ''}'),
                  ),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  OutlinedButton(
                    onPressed: () => Navigator.push(
                        c, MaterialPageRoute(builder: (_) => BookingDetailScreen(bookingId: d.bookingId, adminView: true))),
                    child: const Text('Open booking'),
                  ),
                  if (d.status == DisputeStatus.open)
                    OutlinedButton(
                      onPressed: () async {
                        await guard(c, () => api.admin.reviewDispute(d.id));
                        reload();
                      },
                      child: const Text('Mark under review'),
                    ),
                  if (d.status != DisputeStatus.resolved)
                    FilledButton(
                      onPressed: () async {
                        final done = await showDialog<bool>(context: c, builder: (_) => _ResolveDispute(dispute: d));
                        if (done == true) reload();
                      },
                      child: const Text('Decide'),
                    ),
                ]),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}

class _ResolveDispute extends StatefulWidget {
  const _ResolveDispute({required this.dispute});

  final Dispute dispute;

  @override
  State<_ResolveDispute> createState() => _ResolveDisputeState();
}

class _ResolveDisputeState extends State<_ResolveDispute> {
  DisputeDecision _decision = DisputeDecision.fullRefund;
  final _amount = TextEditingController();
  final _note = TextEditingController();
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final deposit = widget.dispute.deposit;
    return AlertDialog(
      title: const Text('Decide dispute'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Deposit: ${money(deposit)}. You can never keep more than the deposit.'),
          RadioGroup<DisputeDecision>(
            groupValue: _decision,
            onChanged: (v) => setState(() => _decision = v ?? _decision),
            child: Column(children: [
              for (final d in DisputeDecision.values) RadioListTile(value: d, title: Text(disputeDecisionLabel(d))),
            ]),
          ),
          if (_decision == DisputeDecision.partialDeduction)
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: 'Amount to keep for the owner', prefixText: '$currency '),
            ),
          TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note to both parties')),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  final api = apiOf(context);
                  final r = await guard(context, () => api.admin.resolveDispute(
                        widget.dispute.id,
                        _decision,
                        deduction: _decision == DisputeDecision.partialDeduction ? double.tryParse(_amount.text.trim()) : null,
                        note: _note.text.trim(),
                      ));
                  if (!context.mounted) return;
                  setState(() => _busy = false);
                  if (r != null) {
                    showMessage(context, 'Dispute resolved. The deposit was settled and the booking completed.');
                    Navigator.pop(context, true);
                  }
                },
          child: const Text('Resolve'),
        ),
      ],
    );
  }
}

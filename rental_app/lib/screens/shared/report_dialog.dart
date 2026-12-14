import 'package:material_ui/material_ui.dart';

import '../../widgets/common.dart';

/// UC-17: report a listing or a user to the admin.
Future<void> showReportDialog(BuildContext context,
    {required bool isListing, required String targetId, required String name}) async {
  final reason = await askText(
    context,
    title: isListing ? 'Report this listing' : 'Report $name',
    message: isListing
        ? 'Tell the admin what is wrong, e.g. a prohibited item, fake photos or a scam.'
        : 'Tell the admin what happened, e.g. no-show, abuse or fraud.',
    label: 'Reason',
    okLabel: 'Send report',
    required: true,
  );
  if (reason == null || !context.mounted) return;
  final api = apiOf(context);
  final ok = await guard(context, () async {
    await api.reports.report(isListing: isListing, targetId: targetId, reason: reason);
    return true;
  });
  if (ok == true && context.mounted) showMessage(context, 'Thank you. The admin will look at it.');
}

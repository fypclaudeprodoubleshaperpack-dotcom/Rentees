import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/brand.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';

/// UC-22: view, suspend and reactivate users.
class AdminUsersScreen extends StatefulWidget {
  const AdminUsersScreen({super.key});

  @override
  State<AdminUsersScreen> createState() => _AdminUsersScreenState();
}

class _AdminUsersScreenState extends State<AdminUsersScreen> {
  UserStatus? _status;
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: TextField(
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search name, email or phone'),
          onSubmitted: (v) => setState(() => _search = v.trim()),
        ),
      ),
      FilterChips<UserStatus>(
        options: const {null: 'All', UserStatus.active: 'Active', UserStatus.suspended: 'Suspended', UserStatus.deleted: 'Deleted'},
        selected: _status,
        onSelected: (s) => setState(() => _status = s),
      ),
      Expanded(
        child: PagedList<User>(
          key: ValueKey('$_status$_search'),
          load: (page) => api.admin.users(search: _search, status: _status, page: page),
          emptyMessage: 'No users found.',
          emptyIcon: Icons.people_outline,
          itemBuilder: (c, u, reload) => Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: ListTile(
              leading: Avatar(name: u.fullName, url: u.photo),
              title: Text(u.fullName),
              subtitle: Text('${u.email} · ${u.phone}\n'
                  '${u.listingCount ?? 0} listings · ${u.bookingCount ?? 0} bookings · ${rating(u.avgRating, u.reviewCount)}'
                  ' · joined ${date(u.dateJoined)}'),
              isThreeLine: true,
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                StatusPill(humanize(u.status.wire),
                    u.status == UserStatus.active ? kpiGreen : const Color(0xFFE5484D)),
                if (u.status == UserStatus.active)
                  IconButton(
                    tooltip: 'Suspend',
                    icon: const Icon(Icons.block),
                    onPressed: () async {
                      final reason = await askText(c, title: 'Suspend ${u.fullName}?',
                          message: 'They are logged out and cannot log in until reactivated.',
                          label: 'Reason', okLabel: 'Suspend', required: true);
                      if (reason == null || !c.mounted) return;
                      await guard(c, () => api.admin.suspendUser(u.id, reason));
                      reload();
                    },
                  ),
                if (u.status == UserStatus.suspended)
                  IconButton(
                    tooltip: 'Reactivate',
                    icon: const Icon(Icons.lock_open),
                    onPressed: () async {
                      await guard(c, () => api.admin.reactivateUser(u.id));
                      reload();
                    },
                  ),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}

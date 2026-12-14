import 'package:material_ui/material_ui.dart';

import '../../api/rental_api.dart';
import '../../util/format.dart';
import '../../widgets/common.dart';
import '../../widgets/paged_list.dart';
import '../shared/product_detail_screen.dart';

class AdminReviewsScreen extends StatefulWidget {
  const AdminReviewsScreen({super.key});

  @override
  State<AdminReviewsScreen> createState() => _AdminReviewsScreenState();
}

class _AdminReviewsScreenState extends State<AdminReviewsScreen> {
  int? _rating;

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Reviews')),
      body: Column(children: [
        FilterChips<int>(
          options: {null: 'All', for (var i = 1; i <= 5; i++) i: '$i ★'},
          selected: _rating,
          onSelected: (r) => setState(() => _rating = r),
        ),
        Expanded(
          child: PagedList<Review>(
            key: ValueKey(_rating),
            load: (page) => api.admin.reviews(rating: _rating, page: page),
            emptyMessage: 'No reviews yet.',
            emptyIcon: Icons.reviews_outlined,
            itemBuilder: (c, r, reload) => ListTile(
              leading: Avatar(name: r.customer?.fullName ?? '?', url: r.customer?.avatar),
              title: Row(children: [
                for (var i = 1; i <= 5; i++)
                  Icon(i <= r.rating ? Icons.star : Icons.star_border, color: Colors.amber, size: 16),
                const SizedBox(width: 8),
                Flexible(child: Text(r.customer?.fullName ?? '', overflow: TextOverflow.ellipsis)),
              ]),
              subtitle: Text('${r.comment.isEmpty ? '(no comment)' : r.comment}\n${date(r.createdAt)} · ${r.productTitle.isEmpty ? 'product #${r.productId}' : r.productTitle}'),
              isThreeLine: true,
              onTap: () => Navigator.push(
                  c, MaterialPageRoute(builder: (_) => ProductDetailScreen(productId: r.productId, viewer: UserRole.admin))),
              trailing: IconButton(
                tooltip: 'Delete review',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (!await confirm(c, title: 'Delete this review?', danger: true, okLabel: 'Delete')) return;
                  if (!c.mounted) return;
                  final ok = await guard(c, () async {
                    await api.admin.deleteReview(r.id);
                    return true;
                  });
                  if (ok == true) reload();
                },
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

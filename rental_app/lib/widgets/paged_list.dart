import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import 'common.dart';

/// Infinite-scrolling list (or grid) over a paginated endpoint, with
/// pull-to-refresh. Give it a new `key` to reload from page 1 when
/// filters change.
class PagedList<T> extends StatefulWidget {
  const PagedList({
    super.key,
    required this.load,
    required this.itemBuilder,
    this.emptyMessage = 'Nothing here yet.',
    this.emptyIcon = Icons.inbox_outlined,
    this.header,
    this.reloadKey,
    this.gridItemWidth,
    this.padding = const EdgeInsets.only(bottom: 88),
  });

  final Future<Paginated<T>> Function(int page) load;
  final Widget Function(BuildContext context, T item, VoidCallback reload) itemBuilder;
  final String emptyMessage;
  final IconData emptyIcon;
  final Widget? header;

  /// Change it to reload from page 1 while keeping this widget (and the
  /// [header], e.g. a search field with focus) alive.
  final Object? reloadKey;

  /// Set to show a grid with cards about this wide.
  final double? gridItemWidth;
  final EdgeInsets padding;

  @override
  State<PagedList<T>> createState() => _PagedListState<T>();
}

class _PagedListState<T> extends State<PagedList<T>> {
  final _items = <T>[];
  final _scroll = ScrollController();
  int _page = 0;
  bool _hasMore = true;
  bool _loading = false;
  Object? _error;

  /// Bumped on refresh so a slow, older page can't land in the new list.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _loadMore();
    });
    _loadMore();
  }

  @override
  void didUpdateWidget(covariant PagedList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadKey != widget.reloadKey) {
      // not during build: _refresh calls setState
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refresh();
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    _generation++;
    _page = 0;
    _hasMore = true;
    _error = null;
    _items.clear();
    await _loadMore(force: true);
  }

  Future<void> _loadMore({bool force = false}) async {
    if ((_loading && !force) || !_hasMore) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final generation = _generation;
    try {
      final p = await widget.load(_page + 1);
      if (!mounted || generation != _generation) return;
      setState(() {
        _page++;
        _items.addAll(p.results);
        _hasMore = p.hasMore;
      });
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = e);
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_items.isEmpty && _loading) {
      body = const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()));
    } else if (_items.isEmpty && _error != null) {
      body = SliverFillRemaining(hasScrollBody: false, child: ErrorView(error: _error!, onRetry: _refresh));
    } else if (_items.isEmpty) {
      body = SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyView(message: widget.emptyMessage, icon: widget.emptyIcon),
      );
    } else if (widget.gridItemWidth != null) {
      body = SliverPadding(
        padding: const EdgeInsets.all(12),
        sliver: SliverGrid(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: widget.gridItemWidth!,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 0.68,
          ),
          delegate: SliverChildBuilderDelegate(
            (c, i) => widget.itemBuilder(c, _items[i], _refresh),
            childCount: _items.length,
          ),
        ),
      );
    } else {
      body = SliverList.builder(
        itemCount: _items.length,
        itemBuilder: (c, i) => widget.itemBuilder(c, _items[i], _refresh),
      );
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (widget.header != null) SliverToBoxAdapter(child: widget.header),
          body,
          if (_items.isNotEmpty && (_loading || _error != null))
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: _error != null
                      ? TextButton(onPressed: _loadMore, child: const Text('Load more failed — tap to retry'))
                      : const CircularProgressIndicator(),
                ),
              ),
            ),
          SliverPadding(padding: widget.padding),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../api/rental_api.dart';
import '../app_theme.dart';
import '../util/format.dart';
import 'common.dart';

/// Shared look for the admin, renter and customer panels: the RentEase
/// logo, the curved brand header and the dashboard building blocks.

final countFormat = NumberFormat('#,##0');

// Brand palette
const brandDark = Color(0xFF0B5A44);
const brandMid = Color(0xFF127A5D);
const brandMint = Color(0xFF5EE6B0);
const kpiGreen = Color(0xFF12A37A);
const kpiPurple = Color(0xFF8B5CF6);
const kpiAmber = Color(0xFFF5A524);
const kpiDeepGreen = Color(0xFF0E7A5B);
const kpiOrange = Color(0xFFF28C38);
const kpiViolet = Color(0xFF6D3FE0);
const kpiBlue = Color(0xFF3B82F6);

String timeGreeting([DateTime? now]) {
  final h = (now ?? DateTime.now()).hour;
  if (h < 12) return 'Good morning';
  if (h < 17) return 'Good afternoon';
  return 'Good evening';
}

String firstName(String? fullName) =>
    (fullName ?? '').trim().split(RegExp(r'\s+')).first;

// ───────────────────────── LOGO ─────────────────────────

/// The RentEase mark: a house with a key badge on a mint-to-green tile.
class RentEaseLogo extends StatelessWidget {
  const RentEaseLogo({super.key, this.size = 48});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'RentEase logo',
      image: true,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(size * .3),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF34D399), kpiDeepGreen],
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .18),
                    blurRadius: size * .2,
                    offset: Offset(0, size * .06),
                  ),
                ],
              ),
              child: Icon(Icons.home_rounded, color: Colors.white, size: size * .66),
            ),
            Positioned(
              right: -size * .1,
              bottom: -size * .1,
              child: Container(
                width: size * .44,
                height: size * .44,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFC94D),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: size * .045),
                ),
                child: Icon(Icons.vpn_key_rounded, size: size * .24, color: brandDark),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Logo plus the "RentEase" name and the panel it belongs to.
class RentEaseWordmark extends StatelessWidget {
  const RentEaseWordmark({
    super.key,
    this.panel,
    this.onDark = false,
    this.logoSize = 46,
  });

  final String? panel;
  final bool onDark;
  final double logoSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final main = onDark ? Colors.white : theme.colorScheme.onSurface;
    final sub = onDark ? Colors.white.withValues(alpha: .8) : theme.colorScheme.onSurfaceVariant;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        RentEaseLogo(size: logoSize),
        SizedBox(width: logoSize * .3),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'RentEase',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: main,
                  fontWeight: FontWeight.w800,
                  height: 1.1,
                  letterSpacing: -.2,
                ),
              ),
              if (panel != null)
                Text(
                  panel!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(color: sub),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── HEADER ─────────────────────────

/// Curved green header: logo, bell, light/dark switch, a headline and an
/// optional [bottom] (e.g. a search bar).
class BrandHeader extends StatelessWidget {
  const BrandHeader({
    super.key,
    required this.panel,
    required this.title,
    this.subtitle,
    this.bottom,
    this.horizontalPadding = 16,
  });

  final String panel;
  final String title;
  final String? subtitle;
  final Widget? bottom;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final top = MediaQuery.paddingOf(context).top;

    return ClipPath(
      clipper: _CurveClipper(),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? const [Color(0xFF0A3B2E), Color(0xFF0F5644)]
                : const [brandDark, brandMid],
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              top: -90,
              left: MediaQuery.sizeOf(context).width * .38,
              child: Container(
                width: 180,
                height: 180,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: .06),
                ),
              ),
            ),
            Positioned(
              right: -18,
              bottom: 6,
              child: Icon(
                Icons.home_work_rounded,
                size: 150,
                color: Colors.white.withValues(alpha: .06),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding + 4,
                top + 16,
                horizontalPadding,
                bottom == null ? 54 : 46,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1240),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: RentEaseWordmark(panel: panel, onDark: true)),
                          Theme(
                            data: theme.copyWith(
                              iconButtonTheme: IconButtonThemeData(
                                style: IconButton.styleFrom(foregroundColor: Colors.white),
                              ),
                            ),
                            child: const NotificationBell(),
                          ),
                          const SizedBox(width: 8),
                          const ThemeToggle(),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Text(
                        title,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          subtitle!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: Colors.white.withValues(alpha: .85),
                            height: 1.35,
                          ),
                        ),
                      ],
                      if (bottom != null) ...[
                        const SizedBox(height: 16),
                        bottom!,
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CurveClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    const dip = 30.0;
    return Path()
      ..lineTo(0, size.height - dip)
      ..quadraticBezierTo(size.width * .5, size.height + dip * .6, size.width, size.height - dip)
      ..lineTo(size.width, 0)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

/// Sun / moon pill that flips between light and dark mode.
class ThemeToggle extends StatelessWidget {
  const ThemeToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dim = Colors.white.withValues(alpha: .7);

    return Semantics(
      button: true,
      label: isDark ? 'Switch to light mode' : 'Switch to dark mode',
      child: GestureDetector(
        onTap: () => context
            .read<ThemeModeController>()
            .setMode(isDark ? ThemeMode.light : ThemeMode.dark),
        child: Container(
          width: 66,
          height: 34,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: .45)),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(Icons.light_mode_rounded, size: 16, color: dim),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(Icons.dark_mode_rounded, size: 16, color: dim),
                  ),
                ],
              ),
              AnimatedAlign(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: isDark ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: Icon(
                    isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                    size: 17,
                    color: isDark ? brandDark : kpiAmber,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── LAYOUT ─────────────────────────

/// Equal-height grid: every row's cells stretch to the tallest one.
/// Children must not contain a LayoutBuilder (it can't report intrinsic sizes).
class DashGrid extends StatelessWidget {
  const DashGrid({super.key, required this.columns, required this.children});

  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    const gap = 12.0;
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      final cells = <Widget>[];
      for (var j = 0; j < columns; j++) {
        if (j > 0) cells.add(const SizedBox(width: gap));
        final k = i + j;
        cells.add(Expanded(child: k < children.length ? children[k] : const SizedBox()));
      }
      if (rows.isNotEmpty) rows.add(const SizedBox(height: gap));
      rows.add(IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: cells),
      ));
    }
    return Column(children: rows);
  }
}

/// Soft card tinted with [accent].
class TintCard extends StatelessWidget {
  const TintCard({
    super.key,
    required this.accent,
    required this.child,
    this.onTap,
    this.strength = 1,
    this.padding = const EdgeInsets.all(14),
  });

  final Color accent;
  final Widget child;
  final VoidCallback? onTap;
  final double strength;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final base = theme.cardTheme.color ?? theme.colorScheme.surface;
    final radius = BorderRadius.circular(20);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(accent.withValues(alpha: (isDark ? .10 : .04) * strength), base),
            Color.alphaBlend(accent.withValues(alpha: (isDark ? .18 : .10) * strength), base),
          ],
        ),
        border: Border.all(color: accent.withValues(alpha: isDark ? .22 : .14)),
        boxShadow: isDark
            ? null
            : [BoxShadow(color: accent.withValues(alpha: .08), blurRadius: 18, offset: const Offset(0, 6))],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Card with an icon + title row and an optional "View all".
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    this.onViewAll,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final VoidCallback? onViewAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, size: 20, color: colors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                if (onViewAll != null)
                  TextButton.icon(
                    onPressed: onViewAll,
                    iconAlignment: IconAlignment.end,
                    icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                    label: const Text('View all'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Padding(padding: const EdgeInsets.only(right: 8), child: child),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── KPI TILE ─────────────────────────

class KpiTile extends StatelessWidget {
  const KpiTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
    this.note,
    this.noteIcon = Icons.trending_up_rounded,
    this.onTap,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color accent;
  final String? note;
  final IconData noteIcon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final noteColor = theme.brightness == Brightness.dark ? brandMint : const Color(0xFF128A63);
    // Two tiles per row on phones; shrink the icon on narrow screens.
    final compact = MediaQuery.sizeOf(context).width < 384;
    final bubble = compact ? 40.0 : 52.0;

    return TintCard(
      accent: accent,
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: bubble,
            height: bubble,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.lerp(accent, Colors.white, .15)!, accent],
              ),
              boxShadow: [
                BoxShadow(color: accent.withValues(alpha: .35), blurRadius: 12, offset: const Offset(0, 4)),
              ],
            ),
            child: Icon(icon, color: Colors.white, size: bubble * .5),
          ),
          SizedBox(width: compact ? 10 : 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.3,
                    ),
                  ),
                ),
                if (note != null) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(noteIcon, size: 14, color: noteColor),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          note!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: noteColor,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── ORDERS ─────────────────────────

IconData orderStatusIcon(OrderStatus s) => switch (s) {
      OrderStatus.pending => Icons.hourglass_top_rounded,
      OrderStatus.accepted => Icons.check_circle_rounded,
      OrderStatus.active => Icons.autorenew_rounded,
      OrderStatus.completed => Icons.task_alt_rounded,
      OrderStatus.rejected => Icons.block_rounded,
      OrderStatus.cancelled => Icons.cancel_outlined,
    };

/// Pending → accepted → active → completed counts, each tappable, with a
/// distribution bar and a footer line.
class OrderPipeline extends StatelessWidget {
  const OrderPipeline({
    super.key,
    required this.counts,
    required this.onOpen,
    this.footer,
    this.pendingLabel,
  });

  final Map<OrderStatus, int> counts;
  final ValueChanged<OrderStatus> onOpen;
  final String? footer;

  /// e.g. "New requests" for renters.
  final String? pendingLabel;

  static const statuses = [
    OrderStatus.pending,
    OrderStatus.accepted,
    OrderStatus.active,
    OrderStatus.completed,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final values = [for (final s in statuses) counts[s] ?? 0];
    final sum = values.fold<int>(0, (a, b) => a + b);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < statuses.length; i++) ...[
                  if (i > 0)
                    VerticalDivider(
                      width: 1,
                      thickness: 1,
                      indent: 14,
                      endIndent: 14,
                      color: colors.outlineVariant.withValues(alpha: .7),
                    ),
                  Expanded(
                    child: Material(
                      color: orderStatusColor(statuses[i]).withValues(alpha: isDark ? .12 : .07),
                      child: InkWell(
                        onTap: () => onOpen(statuses[i]),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
                          child: Column(
                            children: [
                              Icon(orderStatusIcon(statuses[i]), color: orderStatusColor(statuses[i]), size: 26),
                              const SizedBox(height: 6),
                              Text(
                                i == 0 && pendingLabel != null ? pendingLabel! : orderStatusLabel(statuses[i]),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                countFormat.format(values[i]),
                                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 8,
            child: sum == 0
                ? ColoredBox(color: colors.surfaceContainerHighest)
                : Row(
                    children: [
                      for (var i = 0; i < statuses.length; i++)
                        if (values[i] > 0)
                          Expanded(
                            flex: values[i],
                            child: ColoredBox(color: orderStatusColor(statuses[i])),
                          ),
                    ],
                  ),
          ),
        ),
        if (footer != null) ...[
          const SizedBox(height: 8),
          Text(
            footer!,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

/// Compact order line: photo, number, a detail line, status and date.
class OrderRow extends StatelessWidget {
  const OrderRow({
    super.key,
    required this.order,
    required this.detail,
    required this.onTap,
  });

  final Order order;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            NetImage(order.product.image, width: 46, height: 46, radius: 12),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    order.orderNumber,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                StatusPill(order.status),
                const SizedBox(height: 4),
                Text(
                  date(order.createdAt),
                  style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A list of [OrderRow]s with dividers, or an empty message.
class OrderRows extends StatelessWidget {
  const OrderRows({
    super.key,
    required this.orders,
    required this.detail,
    required this.onOpen,
    this.max = 5,
  });

  final List<Order> orders;
  final String Function(Order) detail;
  final ValueChanged<Order> onOpen;
  final int max;

  @override
  Widget build(BuildContext context) {
    if (orders.isEmpty) {
      return const EmptyView(message: 'No orders yet.', icon: Icons.receipt_long_outlined);
    }
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        for (var i = 0; i < orders.length && i < max; i++) ...[
          if (i > 0) Divider(height: 1, indent: 58, color: colors.outlineVariant.withValues(alpha: .5)),
          OrderRow(order: orders[i], detail: detail(orders[i]), onTap: () => onOpen(orders[i])),
        ],
      ],
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.status, {super.key});

  final OrderStatus status;

  @override
  Widget build(BuildContext context) {
    final color = orderStatusColor(status);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? .22 : .13),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        orderStatusLabel(status),
        style: TextStyle(
          color: isDark ? Color.lerp(color, Colors.white, .35) : color,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// ───────────────────────── ACTION BANNER ─────────────────────────

/// Mint call-to-action strip with an icon, a message and a button.
class ActionBanner extends StatelessWidget {
  const ActionBanner({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    required this.buttonLabel,
    required this.onPressed,
    this.accent = kpiGreen,
  });

  final IconData icon;
  final String title;
  final String message;
  final String buttonLabel;
  final VoidCallback? onPressed;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final button = FilledButton.icon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: brandDark,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      ),
      iconAlignment: IconAlignment.end,
      icon: const Icon(Icons.arrow_forward_rounded, size: 18),
      label: Text(buttonLabel),
    );

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 3),
        Text(message, style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
      ],
    );

    return TintCard(
      accent: accent,
      strength: 2,
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, c) {
          final badge = Icon(icon, size: 46, color: colors.primary);
          if (c.maxWidth < 520) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [badge, const SizedBox(width: 14), Expanded(child: text)]),
                const SizedBox(height: 14),
                button,
              ],
            );
          }
          return Row(children: [
            badge,
            const SizedBox(width: 16),
            Expanded(child: text),
            const SizedBox(width: 16),
            button,
          ]);
        },
      ),
    );
  }
}

/// Max-width wrapper so wide screens don't stretch content edge to edge.
class ContentWidth extends StatelessWidget {
  const ContentWidth({super.key, required this.child, this.maxWidth = 1240});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
      );
}

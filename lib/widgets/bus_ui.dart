import 'package:material_ui/material_ui.dart';

import '../haptics.dart';
import '../models.dart';
import '../theme.dart';

/// Warning banner used to surface stale-cache or home-storage notices.
class DataNotice extends StatelessWidget {
  const DataNotice({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.freshnessWarm.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.freshnessWarm.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: tokens.freshnessWarm),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(color: tokens.textPrimary)),
          ),
        ],
      ),
    );
  }
}

/// Full-pane error state with a retry button.
class DataError extends StatelessWidget {
  const DataError({super.key, required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off, size: 40, color: tokens.textSecondary),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: tokens.textPrimary),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('重試'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Colored pill displaying a bus route number.
class RouteBadge extends StatelessWidget {
  const RouteBadge({
    super.key,
    required this.number,
    this.accent,
    this.compact = false,
  });

  final String number;
  final Color? accent;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: compact ? 3 : 4),
      decoration: BoxDecoration(
        color: accent ?? tokens.kmbAccent,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        number,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          color: tokens.onOperatorAccent,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
          height: compact ? 1.2 : null,
        ),
      ),
    );
  }
}

/// Subtle bordered chip for route direction and service variant labels.
class MetaChip extends StatelessWidget {
  const MetaChip({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tokens.subtleSurface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: tokens.cardBorder),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: tokens.textSecondary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Compact pill displaying a bus stop's trailing pole code.
class StopCodeBadge extends StatelessWidget {
  const StopCodeBadge({super.key, required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: tokens.stopCodeBg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        code,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: tokens.stopCodeText,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// Highlight badge marking the selected stop on a route details list.
class SelectedStopBadge extends StatelessWidget {
  const SelectedStopBadge({super.key, this.accent});

  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: accent ?? tokens.kmbAccent,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '所選站點',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: tokens.onOperatorAccent,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Highlight badge marking the closest stop to the user on a route details list.
class ClosestStopBadge extends StatelessWidget {
  const ClosestStopBadge({super.key, this.distanceLabel, this.accent});

  final String? distanceLabel;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final color = accent ?? tokens.locationAccent;
    final label = distanceLabel == null ? '最近站點' : '最近站點 · $distanceLabel';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.20 : 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.55 : 0.40),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.near_me, size: 11, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Section header displaying a collection title and optional trailing action.
class CollectionSectionHeader extends StatelessWidget {
  const CollectionSectionHeader({
    super.key,
    required this.title,
    this.trailing,
  });

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (trailing case final Widget trailingWidget) trailingWidget,
      ],
    );
  }
}

/// Rounded card presenting a [BusRoute] with an optional trailing action.
class RouteInfoCard extends StatelessWidget {
  const RouteInfoCard({
    super.key,
    required this.route,
    this.onTap,
    this.trailing,
  });

  final BusRoute route;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    return Card(
      color: tokens.cardSurface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: tokens.cardBorder),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  RouteBadge(number: route.number),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '往 ${route.destination}',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (trailing case final Widget trailingWidget) trailingWidget,
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${route.origin} → ${route.destination}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  MetaChip(label: route.direction.label),
                  MetaChip(label: route.serviceLabel),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Swipe-to-remove wrapper shared by collection items.
class DismissibleCollectionItem extends StatelessWidget {
  const DismissibleCollectionItem({
    super.key,
    required this.dismissKey,
    required this.onDismissed,
    required this.child,
  });

  final Key dismissKey;
  final VoidCallback onDismissed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Dismissible(
        key: dismissKey,
        direction: DismissDirection.endToStart,
        background: const SizedBox.shrink(),
        secondaryBackground: Container(
          decoration: BoxDecoration(
            color: tokens.freshnessStale,
            borderRadius: BorderRadius.circular(18),
          ),
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.delete_outline, color: tokens.onOperatorAccent),
              const SizedBox(width: 6),
              Text(
                '移除',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: tokens.onOperatorAccent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        onUpdate: (details) {
          if (details.reached != details.previousReached) {
            AppHaptics.swipeThreshold();
          }
        },
        onDismissed: (_) => onDismissed(),
        child: child,
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../theme.dart';
import 'bus_ui.dart';

/// Lightweight placeholder matching `EtaCard` (with `showRoute: false`) for
/// non-visible route stops while positioning the list at an initial stop.
///
/// Performs no network requests, polling, or timers.
class StopEtaPlaceholder extends StatelessWidget {
  const StopEtaPlaceholder({
    super.key,
    required this.stop,
    required this.stopName,
    this.displayName,
    this.stopCode,
    this.highlighted = false,
    this.isClosest = false,
    this.closestDistanceLabel,
    this.hasTrailing = false,
    this.trailingWidth = 36,
    this.reserveSecondRow = false,
    this.maxContentWidth,
  });

  final RouteStop stop;
  final String stopName;
  final String? displayName;
  final String? stopCode;
  final bool highlighted;
  final bool isClosest;
  final String? closestDistanceLabel;
  final bool hasTrailing;
  final double trailingWidth;
  final bool reserveSecondRow;
  final double? maxContentWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final Color? highlightColor = highlighted
        ? tokens.kmbAccent
        : isClosest
        ? tokens.locationAccent
        : null;
    final double highlightAlpha = highlighted
        ? (isDark ? 0.14 : 0.06)
        : (isDark ? 0.16 : 0.07);
    final String name;
    final String? code;
    if (displayName != null) {
      name = displayName!;
      code = stopCode;
    } else {
      final parsed = BusStop.splitStopName(stopName);
      name = parsed.name;
      code = parsed.code;
    }

    final primaryEtaStyle = theme.textTheme.titleLarge?.copyWith(
      fontSize: 20,
      color: tokens.textPrimary,
      fontWeight: FontWeight.bold,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final primaryEtaStrut = StrutStyle(
      fontSize: 20,
      height: primaryEtaStyle?.height,
      fontWeight: FontWeight.bold,
    );
    final secondaryStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 13,
      color: tokens.textSecondary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    Widget buildContent(double contentWidth) {
      final double rightWidthFactor = !hasTrailing
          ? 0.55
          : trailingWidth > 44
          ? 0.36
          : 0.44;
      final maxRightWidth = contentWidth.isFinite
          ? contentWidth * rightWidthFactor
          : double.infinity;
      final row1 = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${stop.sequence}. $name',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (code != null) StopCodeBadge(code: code),
                if (highlighted) const SelectedStopBadge(),
                if (isClosest)
                  ClosestStopBadge(distanceLabel: closestDistanceLabel),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxRightWidth),
            child: Container(
              key: const ValueKey('stop-placeholder-pill'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: tokens.subtleSurface,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tokens.freshnessPending.withValues(alpha: 0.45),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Opacity(
                          opacity: 0,
                          child: ExcludeSemantics(
                            child: Text(
                              '00 分鐘',
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              style: primaryEtaStyle,
                              strutStyle: primaryEtaStrut,
                            ),
                          ),
                        ),
                        Container(
                          width: 56,
                          height: 14,
                          decoration: BoxDecoration(
                            color: tokens.cardBorder,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (hasTrailing) ...[
            const SizedBox(width: 4),
            SizedBox(width: trailingWidth, height: 36),
          ],
        ],
      );

      if (!reserveSecondRow) return row1;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          row1,
          const SizedBox(height: 8),
          Opacity(
            opacity: 0,
            child: ExcludeSemantics(
              child: Text(
                '之後：0 分鐘',
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: secondaryStyle,
              ),
            ),
          ),
        ],
      );
    }

    return Card(
      color: highlightColor != null
          ? Color.alphaBlend(
              highlightColor.withValues(alpha: highlightAlpha),
              tokens.cardSurface,
            )
          : tokens.cardSurface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: highlightColor != null
            ? BorderSide(color: highlightColor, width: 1.5)
            : BorderSide(color: tokens.cardBorder),
      ),
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: highlightColor != null ? 7 : 5,
            child: Container(
              key: const ValueKey('stop-placeholder-accent-strip'),
              color: highlightColor ?? tokens.kmbAccent,
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(19, 14, hasTrailing ? 10 : 16, 14),
            child: maxContentWidth != null
                ? buildContent(maxContentWidth!)
                : LayoutBuilder(
                    builder: (context, constraints) =>
                        buildContent(constraints.maxWidth),
                  ),
          ),
        ],
      ),
    );
  }
}

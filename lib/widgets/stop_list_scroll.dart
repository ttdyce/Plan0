import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Returns the viewport reveal offset for [key], or `null` if unmounted or
/// not attached to a [RenderAbstractViewport].
double? revealOffsetForKey(GlobalKey key) {
  final ro = key.currentContext?.findRenderObject();
  if (ro == null || !ro.attached) return null;
  final viewport = RenderAbstractViewport.maybeOf(ro);
  if (viewport == null) return null;
  final offset = viewport.getOffsetToReveal(ro, 0.0).offset;
  return offset.isFinite ? offset : null;
}

/// Computes the clamped scroll offset that reveals a target stop along with up
/// to two preceding context stops when they fit comfortably above it.
double computeStopListRevealOffset({
  required double targetRaw,
  double? prev1Raw,
  double? prev2Raw,
  required double viewportDimension,
  required double maxScrollExtent,
  required double listPadding,
}) {
  final double desiredOffset;
  if (viewportDimension > 0 && targetRaw <= viewportDimension * 0.35) {
    desiredOffset = 0.0;
  } else if (prev2Raw != null &&
      (viewportDimension <= 0 ||
          targetRaw - prev2Raw <= viewportDimension * 0.42)) {
    desiredOffset = prev2Raw - listPadding;
  } else if (prev1Raw != null &&
      (viewportDimension <= 0 ||
          targetRaw - prev1Raw <= viewportDimension * 0.42)) {
    desiredOffset = prev1Raw - listPadding;
  } else {
    desiredOffset = targetRaw - listPadding;
  }
  final maxExtent = maxScrollExtent < 0.0 ? 0.0 : maxScrollExtent;
  return desiredOffset.clamp(0.0, maxExtent).toDouble();
}

/// Returns whether [notification] represents an active user-initiated scroll on
/// the outermost scrollable (`depth == 0`).
bool isUserScrollNotification(ScrollNotification notification) {
  return notification.depth == 0 &&
      ((notification is ScrollStartNotification &&
              notification.dragDetails != null) ||
          (notification is UserScrollNotification &&
              notification.direction != ScrollDirection.idle));
}

/// Scrolls [controller] to the stop identified by [liveTargetKey] (and optional
/// [measuredOffset] fallback while offscreen), aborting immediately if
/// [isCancelled] becomes true.
Future<void> scrollStopListToTarget({
  required ScrollController controller,
  required double? measuredOffset,
  required GlobalKey liveTargetKey,
  required GlobalKey livePrev1Key,
  required GlobalKey livePrev2Key,
  required int targetIndex,
  required double listPadding,
  required bool Function() isCancelled,
  bool animate = true,
}) async {
  const maxPasses = 3;
  const primaryDuration = Duration(milliseconds: 380);
  const refineDuration = Duration(milliseconds: 180);
  const curve = Curves.easeOutCubic;

  double? computeLiveOffset() {
    if (!controller.hasClients) return null;
    final targetRaw = revealOffsetForKey(liveTargetKey);
    if (targetRaw == null) return null;
    final prev1Raw = targetIndex >= 1 ? revealOffsetForKey(livePrev1Key) : null;
    final prev2Raw = targetIndex >= 2 ? revealOffsetForKey(livePrev2Key) : null;
    final position = controller.position;
    return computeStopListRevealOffset(
      targetRaw: targetRaw,
      prev1Raw: prev1Raw,
      prev2Raw: prev2Raw,
      viewportDimension: position.viewportDimension,
      maxScrollExtent: position.maxScrollExtent,
      listPadding: listPadding,
    );
  }

  Future<void> moveTo(double offset, Duration duration) async {
    if (isCancelled() || !controller.hasClients) return;
    final position = controller.position;
    final clamped = offset
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((position.pixels - clamped).abs() <= 0.5) return;
    if (animate) {
      await controller.animateTo(clamped, duration: duration, curve: curve);
    } else {
      controller.jumpTo(clamped);
    }
  }

  final directLive = computeLiveOffset();
  if (directLive != null) {
    await moveTo(directLive, primaryDuration);
    return;
  }
  if (measuredOffset == null) return;

  for (var pass = 0; pass < maxPasses; pass++) {
    if (isCancelled() || !controller.hasClients) return;
    final live = computeLiveOffset();
    if (live != null) {
      if ((controller.position.pixels - live).abs() > 2.0) {
        await moveTo(live, refineDuration);
      }
      return;
    }

    final position = controller.position;
    final beforePixels = position.pixels;
    final beforeMax = position.maxScrollExtent;
    final step = measuredOffset
        .clamp(position.minScrollExtent, beforeMax)
        .toDouble();
    if ((step - beforePixels).abs() <= 0.5 && measuredOffset > beforeMax) {
      return;
    }
    await moveTo(step, pass == 0 ? primaryDuration : refineDuration);
    if (isCancelled() || !controller.hasClients) return;
    await WidgetsBinding.instance.endOfFrame;
    if (isCancelled() || !controller.hasClients) return;
    final after = controller.position;
    if ((after.pixels - beforePixels).abs() <= 0.5 &&
        (after.maxScrollExtent - beforeMax).abs() <= 0.5) {
      break;
    }
  }

  if (isCancelled() || !controller.hasClients) return;
  final refined = computeLiveOffset();
  if (refined != null && (controller.position.pixels - refined).abs() > 2.0) {
    await moveTo(refined, refineDuration);
  }
}

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../bus_service.dart';
import '../models.dart';
import '../theme.dart';

/// Freshness bucket derived from the age of the last successful ETA snapshot.
enum EtaFreshnessStage { pending, fresh, warm, stale }

/// Single source of truth for ETA freshness color, tooltip copy, and auto-refetch gating.
@immutable
class EtaFreshnessState {
  const EtaFreshnessState({
    required this.stage,
    required this.ageSeconds,
    required this.refreshing,
    required this.hasError,
    required this.shouldAutoRefetch,
  });

  static const freshMaxAge = Duration(seconds: 9);
  static const warmMaxAge = Duration(seconds: 18);
  static const refreshInterval = BusService.refreshInterval;
  static const _clockJumpTolerance = Duration(seconds: -5);

  final EtaFreshnessStage stage;
  final int? ageSeconds;
  final bool refreshing;
  final bool hasError;
  final bool shouldAutoRefetch;

  factory EtaFreshnessState.evaluate({
    required DateTime now,
    required DateTime? updatedAt,
    DateTime? lastAttemptAt,
    required bool loading,
    required bool hasError,
  }) {
    final elapsed = updatedAt == null ? null : now.difference(updatedAt);
    final clockJumpedBack = elapsed != null && elapsed < _clockJumpTolerance;
    final ageSeconds = elapsed == null
        ? null
        : (elapsed.inSeconds < 0 ? 0 : elapsed.inSeconds);

    final EtaFreshnessStage stage;
    if (hasError || clockJumpedBack) {
      stage = EtaFreshnessStage.stale;
    } else if (ageSeconds == null) {
      stage = EtaFreshnessStage.pending;
    } else if (ageSeconds < freshMaxAge.inSeconds) {
      stage = EtaFreshnessStage.fresh;
    } else if (ageSeconds < warmMaxAge.inSeconds) {
      stage = EtaFreshnessStage.warm;
    } else {
      stage = EtaFreshnessStage.stale;
    }

    final bool shouldAutoRefetch;
    if (loading) {
      shouldAutoRefetch = false;
    } else if (stage != EtaFreshnessStage.pending &&
        stage != EtaFreshnessStage.stale) {
      shouldAutoRefetch = false;
    } else {
      final ref = lastAttemptAt ?? updatedAt;
      if (ref == null) {
        shouldAutoRefetch = true;
      } else {
        final sinceAttempt = now.difference(ref);
        shouldAutoRefetch =
            sinceAttempt >= refreshInterval ||
            sinceAttempt < _clockJumpTolerance;
      }
    }

    return EtaFreshnessState(
      stage: stage,
      ageSeconds: ageSeconds,
      refreshing: loading,
      hasError: hasError,
      shouldAutoRefetch: shouldAutoRefetch,
    );
  }

  Color dotColor(BusTrackerTheme tokens) {
    return switch (stage) {
      EtaFreshnessStage.pending => tokens.freshnessPending,
      EtaFreshnessStage.fresh => tokens.freshnessFresh,
      EtaFreshnessStage.warm => tokens.freshnessWarm,
      EtaFreshnessStage.stale => tokens.freshnessStale,
    };
  }

  String get tooltipMessage {
    final age = ageSeconds;
    if (refreshing) {
      return age == null ? '正在載入到站時間…' : '正在更新到站時間…（上次更新：$age 秒前）';
    }
    if (hasError) {
      return age == null
          ? '更新失敗；每 30 秒自動重試，或下拉重新整理'
          : '更新失敗（上次成功更新：$age 秒前）；每 30 秒自動重試，或下拉重新整理';
    }
    if (age == null) {
      return '尚未成功更新；每 30 秒更新';
    }
    return '上次成功更新：$age 秒前；每 30 秒更新';
  }
}

/// Returns the first timed [BusArrival], or the first entry if none have a timestamp.
BusArrival? primaryArrivalFor(List<BusArrival>? arrivals) {
  if (arrivals == null || arrivals.isEmpty) return null;
  for (final arrival in arrivals) {
    if (arrival.eta != null) return arrival;
  }
  return arrivals.first;
}

/// Returns the primary countdown in minutes, or `null` when unavailable/unloaded.
int? primaryEtaMinutes(List<BusArrival>? arrivals, DateTime now) {
  return primaryArrivalFor(arrivals)?.minutesUntil(now);
}

/// Fallback primary ETA text when [primaryEtaMinutes] returns `null`.
String primaryEtaFallbackText(List<BusArrival>? arrivals, String? error) {
  if (arrivals == null) {
    return error == null ? '載入中…' : '未能載入';
  }
  return '--';
}

/// Returns whether [arrivals] produces a secondary arrival line (either a
/// remark on the primary arrival or more than one timed arrival).
bool hasSecondaryArrivalText(List<BusArrival>? arrivals) {
  if (arrivals == null || arrivals.isEmpty) return false;
  BusArrival? firstTimed;
  var timedCount = 0;
  for (final arrival in arrivals) {
    if (arrival.eta != null) {
      firstTimed ??= arrival;
      timedCount++;
      if (timedCount > 1) return true;
    }
  }
  final primary = firstTimed ?? arrivals.first;
  return primary.remark.isNotEmpty;
}

/// Returns whether [arrivals] has at least two timed predictions that tick down over time.
bool hasMultipleTimedArrivals(List<BusArrival>? arrivals) {
  if (arrivals == null || arrivals.length < 2) return false;
  var timedCount = 0;
  for (final arrival in arrivals) {
    if (arrival.eta != null) {
      timedCount++;
      if (timedCount >= 2) return true;
    }
  }
  return false;
}

/// Extracts the primary remark and subsequent countdown minutes from [arrivals].
({String remark, List<int> subsequentMinutes}) secondaryArrivalData(
  List<BusArrival>? arrivals,
  DateTime now,
) {
  if (arrivals == null || arrivals.isEmpty) {
    return (remark: '', subsequentMinutes: const <int>[]);
  }
  final primary = primaryArrivalFor(arrivals)!;
  final subsequent = <int>[];
  var skippedFirstTimed = false;
  for (final arrival in arrivals) {
    if (arrival.eta == null) continue;
    if (!skippedFirstTimed) {
      skippedFirstTimed = true;
      continue;
    }
    final minutes = arrival.minutesUntil(now);
    if (minutes != null) {
      subsequent.add(minutes);
    }
  }
  return (remark: primary.remark, subsequentMinutes: subsequent);
}

/// Freshness indicator dot that pulses gently while a refresh is in-flight.
class EtaFreshnessLight extends StatefulWidget {
  const EtaFreshnessLight({super.key, required this.state});

  final EtaFreshnessState state;

  @override
  State<EtaFreshnessLight> createState() => _EtaFreshnessLightState();
}

class _EtaFreshnessLightState extends State<EtaFreshnessLight>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  bool _disableAnimations = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 750),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
    _syncPulse();
  }

  @override
  void didUpdateWidget(EtaFreshnessLight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.refreshing != widget.state.refreshing) {
      _syncPulse();
    }
  }

  void _syncPulse() {
    if (widget.state.refreshing && !_disableAnimations) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else {
      if (_pulseController.isAnimating) {
        _pulseController.stop();
      }
      _pulseController.value = 0.0;
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    final dotColor = widget.state.dotColor(tokens);
    final Widget dot;
    if (widget.state.refreshing) {
      if (_disableAnimations) {
        dot = Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(shape: BoxShape.circle, color: dotColor),
        );
      } else {
        dot = AnimatedBuilder(
          animation: _pulseController,
          builder: (context, _) {
            final t = Curves.easeInOut.transform(_pulseController.value);
            final opacity = 0.35 + (0.65 * t);
            final scale = 0.85 + (0.25 * t);
            return Transform.scale(
              scale: scale,
              child: Opacity(
                opacity: opacity,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dotColor,
                  ),
                ),
              ),
            );
          },
        );
      }
    } else {
      dot = AnimatedContainer(
        duration: _disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 200),
        width: 10,
        height: 10,
        decoration: BoxDecoration(shape: BoxShape.circle, color: dotColor),
      );
    }
    return Tooltip(message: widget.state.tooltipMessage, child: dot);
  }
}

/// Displays an ETA minute integer with a per-digit iOS-style rolling transition.
///
/// Only changing digits animate; increases roll upward (`+1`) and decreases
/// roll downward (`-1`), with subtle scale, opacity, blur, and right-to-left
/// stagger modeled after SwiftUI's `.contentTransition(.numericText(...))`.
class AnimatedEtaMinutes extends StatefulWidget {
  const AnimatedEtaMinutes({
    super.key,
    required this.minutes,
    required this.style,
    this.strutStyle,
    this.animateSize = false,
  });

  final int minutes;
  final TextStyle? style;
  final StrutStyle? strutStyle;
  final bool animateSize;

  @override
  State<AnimatedEtaMinutes> createState() => _AnimatedEtaMinutesState();
}

class _AnimatedEtaMinutesState extends State<AnimatedEtaMinutes>
    with SingleTickerProviderStateMixin {
  static const _rollCurve = Cubic(0.2, 1.0, 0.32, 1.0);
  static const _staggerStep = 0.06;
  static const _maxStagger = 0.18;
  static const _columnDurationFraction = 0.82;

  late final AnimationController _controller;
  int? _previousMinutes;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 380),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() => _previousMinutes = null);
          }
        });
  }

  @override
  void didUpdateWidget(AnimatedEtaMinutes oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.minutes != widget.minutes) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _previousMinutes = null;
        _controller.value = 1.0;
      } else {
        _previousMinutes = oldWidget.minutes;
        _direction = widget.minutes > oldWidget.minutes ? 1 : -1;
        _controller.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildDigitText(String digit) {
    return Text(
      digit,
      style: widget.style,
      strutStyle: widget.strutStyle,
      maxLines: 1,
      softWrap: false,
    );
  }

  Widget _buildTransformedDigit({
    required String digit,
    required double offsetY,
    required double scale,
    required double opacity,
    required double blurSigma,
  }) {
    Widget child = FractionalTranslation(
      translation: Offset(0, offsetY),
      child: Transform.scale(scale: scale, child: _buildDigitText(digit)),
    );
    if (blurSigma > 0.05) {
      child = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: child,
      );
    }
    return Opacity(opacity: opacity.clamp(0.0, 1.0), child: child);
  }

  Widget _buildAnimatedColumn({
    required String? oldDigit,
    required String? newDigit,
    required double t,
  }) {
    if (oldDigit == newDigit) {
      return _buildDigitText(newDigit ?? '');
    }

    if (oldDigit != null && newDigit != null) {
      final incoming = _buildTransformedDigit(
        digit: newDigit,
        offsetY: _direction * 0.62 * (1.0 - t),
        scale: 0.72 + 0.28 * t,
        opacity: (t - 0.08) / 0.92,
        blurSigma: 2.0 * (1.0 - t),
      );
      final outgoing = _buildTransformedDigit(
        digit: oldDigit,
        offsetY: -_direction * 0.62 * t,
        scale: 1.0 - 0.28 * t,
        opacity: 1.0 - t * 1.15,
        blurSigma: 2.0 * t,
      );
      return ClipRect(
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            incoming,
            Positioned.fill(
              child: OverflowBox(
                maxWidth: double.infinity,
                alignment: Alignment.center,
                child: outgoing,
              ),
            ),
          ],
        ),
      );
    }

    final isEntering = oldDigit == null;
    final digitWidget = isEntering
        ? _buildTransformedDigit(
            digit: newDigit!,
            offsetY: _direction * 0.62 * (1.0 - t),
            scale: 0.72 + 0.28 * t,
            opacity: (t - 0.08) / 0.92,
            blurSigma: 2.0 * (1.0 - t),
          )
        : _buildTransformedDigit(
            digit: oldDigit,
            offsetY: -_direction * 0.62 * t,
            scale: 1.0 - 0.28 * t,
            opacity: 1.0 - t * 1.15,
            blurSigma: 2.0 * t,
          );

    if (!widget.animateSize) {
      return ClipRect(child: digitWidget);
    }

    final widthFactor = (isEntering ? t : 1.0 - t).clamp(0.0, 1.0);
    return ClipRect(
      child: Align(
        alignment: Alignment.center,
        widthFactor: widthFactor,
        child: digitWidget,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final previous = _previousMinutes;
    if (previous == null || !_controller.isAnimating) {
      return _buildDigitText('${widget.minutes}');
    }

    final oldText = '$previous';
    final newText = '${widget.minutes}';
    final maxLen = math.max(oldText.length, newText.length);
    final oldDigits = List<String?>.generate(maxLen, (i) {
      final index = i - (maxLen - oldText.length);
      return index >= 0 ? oldText[index] : null;
    });
    final newDigits = List<String?>.generate(maxLen, (i) {
      final index = i - (maxLen - newText.length);
      return index >= 0 ? newText[index] : null;
    });

    final staggerRanks = List<int>.filled(maxLen, 0);
    var rank = 0;
    for (var i = maxLen - 1; i >= 0; i--) {
      if (oldDigits[i] != newDigits[i]) {
        staggerRanks[i] = rank++;
      }
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final rawValue = _controller.value;
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            for (var i = 0; i < maxLen; i++)
              _buildAnimatedColumn(
                oldDigit: oldDigits[i],
                newDigit: newDigits[i],
                t: oldDigits[i] == newDigits[i]
                    ? 1.0
                    : Interval(
                        math.min(_maxStagger, staggerRanks[i] * _staggerStep),
                        math.min(
                          1.0,
                          math.min(
                                _maxStagger,
                                staggerRanks[i] * _staggerStep,
                              ) +
                              _columnDurationFraction,
                        ),
                        curve: _rollCurve,
                      ).transform(rawValue),
              ),
          ],
        );
      },
    );
  }
}

/// Pill displaying the freshness light and primary ETA with directional roll animation.
class EtaFreshnessPill extends StatelessWidget {
  const EtaFreshnessPill({
    super.key,
    required this.identityKey,
    required this.arrivals,
    required this.updatedAt,
    this.lastAttemptAt,
    required this.now,
    this.error,
    this.hasError = false,
    this.loading = false,
    this.clockListenable,
    this.primaryFontSize = 20,
    this.fallbackFontSize = 16,
  });

  final String identityKey;
  final List<BusArrival>? arrivals;
  final DateTime? updatedAt;
  final DateTime? lastAttemptAt;
  final DateTime Function() now;
  final String? error;
  final bool hasError;
  final bool loading;
  final Listenable? clockListenable;
  final double primaryFontSize;
  final double fallbackFontSize;

  @override
  Widget build(BuildContext context) {
    Widget buildPill() {
      final theme = Theme.of(context);
      final tokens = BusTrackerTheme.of(context);
      final currentTime = now();
      final effectiveHasError = hasError || error != null;
      final freshness = EtaFreshnessState.evaluate(
        now: currentTime,
        updatedAt: updatedAt,
        lastAttemptAt: lastAttemptAt,
        loading: loading,
        hasError: effectiveHasError,
      );

      final displayTime = updatedAt ?? currentTime;
      final minutes = primaryEtaMinutes(arrivals, displayTime);
      final fallbackText = primaryEtaFallbackText(arrivals, error);
      final showFreshnessLight = minutes != null || fallbackText != '--';

      final primaryEtaStyle = theme.textTheme.titleLarge?.copyWith(
        fontSize: primaryFontSize,
        color: tokens.textPrimary,
        fontWeight: FontWeight.bold,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
      final fallbackEtaStyle = theme.textTheme.titleLarge?.copyWith(
        fontSize: arrivals != null ? primaryFontSize : fallbackFontSize,
        color: tokens.textPrimary,
        fontWeight: FontWeight.bold,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
      final primaryEtaStrut = StrutStyle(
        fontSize: primaryFontSize,
        height: primaryEtaStyle?.height,
        fontWeight: FontWeight.bold,
      );

      return Container(
        key: const ValueKey('eta-freshness-pill'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: tokens.subtleSurface,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (showFreshnessLight) ...[
              EtaFreshnessLight(state: freshness),
              const SizedBox(width: 6),
            ],
            if (minutes != null)
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    AnimatedEtaMinutes(
                      key: ValueKey('eta-primary-$identityKey'),
                      minutes: minutes,
                      style: primaryEtaStyle,
                      strutStyle: primaryEtaStrut,
                      animateSize: true,
                    ),
                    Flexible(
                      child: Text(
                        ' 分鐘',
                        style: primaryEtaStyle,
                        strutStyle: primaryEtaStrut,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              )
            else
              Flexible(
                child: Text(
                  fallbackText,
                  style: fallbackEtaStyle,
                  strutStyle: primaryEtaStrut,
                  textAlign: TextAlign.end,
                ),
              ),
          ],
        ),
      );
    }

    final clock = clockListenable;
    if (clock == null) return buildPill();
    return ListenableBuilder(
      listenable: clock,
      builder: (context, _) => buildPill(),
    );
  }
}

/// Secondary ETA line showing primary remarks and animated subsequent arrivals.
class SecondaryArrivalLine extends StatelessWidget {
  const SecondaryArrivalLine({
    super.key,
    required this.identityKey,
    required this.arrivals,
    this.updatedAt,
    required this.now,
    this.clockListenable,
    this.textAlign = TextAlign.end,
  });

  final String identityKey;
  final List<BusArrival>? arrivals;
  final DateTime? updatedAt;
  final DateTime Function() now;
  final Listenable? clockListenable;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    Widget buildText() {
      final theme = Theme.of(context);
      final tokens = BusTrackerTheme.of(context);
      final secondaryStyle = theme.textTheme.bodySmall?.copyWith(
        fontSize: 13,
        color: tokens.textSecondary,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
      final data = secondaryArrivalData(arrivals, updatedAt ?? now());
      if (data.remark.isEmpty && data.subsequentMinutes.isEmpty) {
        return const SizedBox.shrink();
      }

      final spans = <InlineSpan>[];
      if (data.remark.isNotEmpty) {
        spans.add(TextSpan(text: data.remark));
      }
      if (data.subsequentMinutes.isNotEmpty) {
        if (data.remark.isNotEmpty) {
          spans.add(const TextSpan(text: ' · '));
        }
        spans.add(const TextSpan(text: '之後：'));
        for (var i = 0; i < data.subsequentMinutes.length; i++) {
          if (i > 0) {
            spans.add(const TextSpan(text: '、'));
          }
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: AnimatedEtaMinutes(
                key: ValueKey('eta-secondary-$identityKey-$i'),
                minutes: data.subsequentMinutes[i],
                style: secondaryStyle,
                animateSize: true,
              ),
            ),
          );
          spans.add(const TextSpan(text: ' 分鐘'));
        }
      }

      return Text.rich(
        TextSpan(children: spans),
        textAlign: textAlign,
        style: secondaryStyle,
      );
    }

    final clock = clockListenable;
    if (updatedAt == null &&
        clock != null &&
        hasMultipleTimedArrivals(arrivals)) {
      return ListenableBuilder(
        listenable: clock,
        builder: (context, _) => buildText(),
      );
    }
    return buildText();
  }
}

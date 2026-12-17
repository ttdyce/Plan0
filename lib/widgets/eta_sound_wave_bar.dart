import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../haptics.dart';
import '../theme.dart';

class _WaveSeed {
  const _WaveSeed({
    required this.phase1,
    required this.phase2,
    required this.phase3,
    required this.breathPhase,
    required this.freq1,
    required this.freq2,
    required this.freq3,
    required this.amp1,
    required this.amp2,
    required this.amp3,
    required this.centerShift,
  });

  factory _WaveSeed.random(math.Random random) {
    double range(double min, double max) =>
        min + random.nextDouble() * (max - min);
    const twoPi = math.pi * 2;
    return _WaveSeed(
      phase1: range(0, twoPi),
      phase2: range(0, twoPi),
      phase3: range(0, twoPi),
      breathPhase: range(0, twoPi),
      freq1: range(1.3, 1.9),
      freq2: range(2.0, 2.8),
      freq3: range(1.2, 1.7),
      amp1: range(0.85, 1.15),
      amp2: range(0.85, 1.15),
      amp3: range(0.85, 1.15),
      centerShift: range(-0.12, 0.12),
    );
  }

  final double phase1;
  final double phase2;
  final double phase3;
  final double breathPhase;
  final double freq1;
  final double freq2;
  final double freq3;
  final double amp1;
  final double amp2;
  final double amp3;
  final double centerShift;
}

/// Flowing harmonic sound-wave indicator displayed below the app bar while fetching ETAs.
class EtaSoundWaveBar extends StatefulWidget {
  const EtaSoundWaveBar({
    super.key,
    required this.active,
    this.color,
    this.height = 14,
  });

  final bool active;
  final Color? color;
  final double height;

  @override
  State<EtaSoundWaveBar> createState() => _EtaSoundWaveBarState();
}

class _EtaSoundWaveBarState extends State<EtaSoundWaveBar>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const _fadeInDuration = Duration(milliseconds: 520);
  static const _fadeOutDuration = Duration(milliseconds: 700);
  static const _minVisibleDuration = Duration(milliseconds: 650);
  static const _heartbeatLeadDelay = Duration(milliseconds: 180);
  static const _heartbeatInterval = Duration(milliseconds: 920);

  final math.Random _random = math.Random();
  late _WaveSeed _seed = _WaveSeed.random(_random);
  late final AnimationController _waveController;
  late final AnimationController _visibilityController;
  int _waveCycles = 0;
  double _lastWaveValue = 0.0;
  DateTime? _activatedAt;
  Timer? _minHoldTimer;
  Timer? _heartbeatTimer;
  bool _foreground = true;
  bool _tickersEnabled = true;
  bool _disableAnimations = false;
  bool _hasBeatenThisCycle = false;

  bool get _canBeat => mounted && _foreground && _tickersEnabled;

  bool get _wavePresent => _disableAnimations
      ? widget.active
      : (widget.active || _visibilityController.value >= 0.25);

  bool get _shouldBeat =>
      widget.active || (!_hasBeatenThisCycle && _wavePresent);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _waveController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 2800),
        )..addListener(() {
          final value = _waveController.value;
          if (value < _lastWaveValue) {
            _waveCycles++;
          }
          _lastWaveValue = value;
        });
    _visibilityController =
        AnimationController(
          vsync: this,
          duration: _fadeInDuration,
          reverseDuration: _fadeOutDuration,
        )..addStatusListener((status) {
          if (status == AnimationStatus.dismissed) {
            if (_waveController.isAnimating) {
              _waveController.stop();
            }
            _waveCycles = 0;
            _lastWaveValue = 0.0;
            _waveController.value = 0.0;
            _activatedAt = null;
            _hasBeatenThisCycle = false;
            _stopHeartbeat();
          }
        });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
    _tickersEnabled = TickerMode.valuesOf(context).enabled;
    _syncAnimations();
  }

  @override
  void didUpdateWidget(EtaSoundWaveBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      if (!oldWidget.active && widget.active) {
        _hasBeatenThisCycle = false;
      }
      _syncAnimations();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (!_canBeat) {
      _stopHeartbeat();
    } else if (_shouldBeat) {
      _startHeartbeat();
    }
  }

  void _syncAnimations() {
    if (_disableAnimations) {
      _minHoldTimer?.cancel();
      _minHoldTimer = null;
      _waveController.stop();
      _visibilityController.stop();
      _waveCycles = 0;
      _lastWaveValue = 0.0;
      _waveController.value = 0.0;
      _activatedAt = null;
      _hasBeatenThisCycle = false;
      _visibilityController.value = widget.active ? 1.0 : 0.0;
      if (_canBeat && _shouldBeat) {
        _startHeartbeat();
      } else {
        _stopHeartbeat();
      }
      return;
    }
    if (widget.active) {
      _minHoldTimer?.cancel();
      _minHoldTimer = null;
      if (_visibilityController.isDismissed) {
        _seed = _WaveSeed.random(_random);
        _activatedAt = DateTime.now();
      } else {
        _activatedAt ??= DateTime.now();
      }
      if (!_waveController.isAnimating) {
        _waveController.repeat();
      }
      _visibilityController.forward();
      if (_canBeat && _shouldBeat) {
        _startHeartbeat();
      } else {
        _stopHeartbeat();
      }
    } else {
      if (_hasBeatenThisCycle) {
        _stopHeartbeat();
      }
      if (_visibilityController.isDismissed) {
        _stopHeartbeat();
        return;
      }
      final activatedAt = _activatedAt;
      if (activatedAt != null) {
        final elapsed = DateTime.now().difference(activatedAt);
        final remaining = _minVisibleDuration - elapsed;
        if (remaining > Duration.zero) {
          _minHoldTimer ??= Timer(remaining, _beginFadeOut);
          if (!_canBeat) _stopHeartbeat();
          return;
        }
      }
      _beginFadeOut();
    }
  }

  void _beginFadeOut() {
    _minHoldTimer?.cancel();
    _minHoldTimer = null;
    if (!mounted || widget.active) return;
    _visibilityController.reverse();
  }

  void _startHeartbeat() {
    if (_heartbeatTimer != null || !_canBeat || !_shouldBeat) return;
    _heartbeatTimer = Timer(_heartbeatLeadDelay, _onHeartbeatTick);
  }

  void _onHeartbeatTick() {
    _heartbeatTimer = null;
    if (!_canBeat || !_shouldBeat) return;
    _hasBeatenThisCycle = true;
    AppHaptics.heartbeat();
    if (widget.active) {
      _heartbeatTimer = Timer(_heartbeatInterval, _onHeartbeatTick);
    }
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  @override
  void dispose() {
    _minHoldTimer?.cancel();
    _minHoldTimer = null;
    _stopHeartbeat();
    WidgetsBinding.instance.removeObserver(this);
    _waveController.dispose();
    _visibilityController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    final waveColor = widget.color ?? tokens.textSecondary;

    if (_disableAnimations) {
      if (!widget.active) return const SizedBox.shrink();
      return IgnorePointer(
        child: ExcludeSemantics(
          child: Container(
            width: double.infinity,
            height: 2.0,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                stops: const [0.0, 0.16, 0.84, 1.0],
                colors: [
                  waveColor.withValues(alpha: 0),
                  waveColor.withValues(alpha: 0.55),
                  waveColor.withValues(alpha: 0.55),
                  waveColor.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (!widget.active && _visibilityController.isDismissed) {
      return const SizedBox.shrink();
    }

    return IgnorePointer(
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: Listenable.merge([_waveController, _visibilityController]),
          builder: (context, _) {
            final visibility = Curves.easeInOutSine.transform(
              _visibilityController.value,
            );
            if (!widget.active && visibility <= 0.0) {
              return const SizedBox.shrink();
            }
            return SizedBox(
              width: double.infinity,
              height: widget.height,
              child: CustomPaint(
                painter: _SoundWavePainter(
                  phase: _waveCycles + _waveController.value,
                  visibility: visibility,
                  entering: widget.active,
                  color: waveColor,
                  backdropColor: tokens.cardSurface,
                  seed: _seed,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SoundWavePainter extends CustomPainter {
  const _SoundWavePainter({
    required this.phase,
    required this.visibility,
    required this.entering,
    required this.color,
    required this.backdropColor,
    required this.seed,
  });

  final double phase;
  final double visibility;
  final bool entering;
  final Color color;
  final Color backdropColor;
  final _WaveSeed seed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || visibility <= 0) return;

    final rect = Offset.zero & size;
    final backdropPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          backdropColor.withValues(alpha: 0.55 * visibility),
          backdropColor.withValues(alpha: 0),
        ],
      ).createShader(rect);
    canvas.drawRect(rect, backdropPaint);

    final centerY = size.height / 2;
    final maxAmp = math.max(0.0, centerY - 3.2) * visibility;
    const twoPi = math.pi * 2;
    final width = size.width;

    final breath1 =
        seed.amp1 *
        (0.88 + 0.12 * math.sin(twoPi * phase * 0.618 + seed.breathPhase));
    final breath2 =
        seed.amp2 *
        (0.86 + 0.14 * math.sin(twoPi * phase * 0.73 + seed.breathPhase + 1.1));
    final breath3 =
        seed.amp3 *
        (0.90 + 0.10 * math.sin(twoPi * phase * 1.37 + seed.breathPhase + 2.3));

    double localVis(double u) {
      return entering
          ? (visibility * 1.28 - u * 0.28).clamp(0.0, 1.0)
          : (visibility * 1.28 - (1.0 - u) * 0.28).clamp(0.0, 1.0);
    }

    Color stopColor(double u, double opacity) {
      final shimmer = 0.86 + 0.14 * math.sin(u * twoPi - twoPi * phase * 0.5);
      final alpha = (opacity * localVis(u) * shimmer).clamp(0.0, 1.0);
      return color.withValues(alpha: alpha);
    }

    void drawWave({
      required double strokeWidth,
      required double opacity,
      required double Function(double u) sample,
    }) {
      final path = Path();
      const step = 3.0;
      var x = 0.0;
      while (true) {
        final clampedX = x >= width ? width : x;
        final u = clampedX / width;
        final envelope =
            math.pow(math.sin(math.pi * u).clamp(0.0, 1.0), 1.3).toDouble() *
            (0.85 + 0.15 * math.sin(math.pi * u + seed.centerShift * 4));
        final y = centerY + sample(u) * envelope * maxAmp;
        if (clampedX == 0.0) {
          path.moveTo(clampedX, y);
        } else {
          path.lineTo(clampedX, y);
        }
        if (clampedX >= width) break;
        x += step;
      }

      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..shader = LinearGradient(
          stops: const [0.0, 0.16, 0.38, 0.62, 0.84, 1.0],
          colors: [
            color.withValues(alpha: 0),
            stopColor(0.16, opacity),
            stopColor(0.38, opacity),
            stopColor(0.62, opacity),
            stopColor(0.84, opacity),
            color.withValues(alpha: 0),
          ],
        ).createShader(rect);
      canvas.drawPath(path, paint);
    }

    drawWave(
      strokeWidth: 3.0,
      opacity: 0.12,
      sample: (u) =>
          breath1 *
          0.65 *
          math.sin(u * twoPi * seed.freq3 + twoPi * phase * 0.8 + seed.phase3),
    );
    drawWave(
      strokeWidth: 1.5,
      opacity: 0.28,
      sample: (u) =>
          breath2 *
          0.75 *
          (0.65 *
                  math.sin(
                    u * twoPi * seed.freq2 - twoPi * phase + seed.phase2,
                  ) +
              0.35 *
                  math.sin(
                    u * twoPi * (seed.freq2 + 1.0) +
                        twoPi * phase * 1.37 +
                        seed.phase1,
                  )),
    );
    drawWave(
      strokeWidth: 1.6,
      opacity: 0.58,
      sample: (u) =>
          breath3 *
          (0.70 *
                  math.sin(
                    u * twoPi * seed.freq1 - twoPi * phase + seed.phase1,
                  ) +
              0.30 *
                  math.sin(
                    u * twoPi * (seed.freq1 + 1.1) -
                        twoPi * phase * 1.618 +
                        seed.phase2,
                  )),
    );
  }

  @override
  bool shouldRepaint(_SoundWavePainter oldDelegate) {
    return phase != oldDelegate.phase ||
        visibility != oldDelegate.visibility ||
        entering != oldDelegate.entering ||
        color != oldDelegate.color ||
        backdropColor != oldDelegate.backdropColor ||
        seed != oldDelegate.seed;
  }
}

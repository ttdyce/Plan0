import 'package:material_ui/material_ui.dart';

/// "Transit Signal" color tokens for light and dark themes.
@immutable
class BusTrackerTheme extends ThemeExtension<BusTrackerTheme> {
  const BusTrackerTheme({
    required this.canvas,
    required this.cardSurface,
    required this.cardBorder,
    required this.subtleSurface,
    required this.kmbAccent,
    required this.lwbAccent,
    required this.onOperatorAccent,
    required this.locationAccent,
    required this.textPrimary,
    required this.textSecondary,
    required this.stopCodeBg,
    required this.stopCodeText,
    required this.freshnessFresh,
    required this.freshnessWarm,
    required this.freshnessStale,
    required this.freshnessPending,
  });

  final Color canvas;
  final Color cardSurface;
  final Color cardBorder;
  final Color subtleSurface;
  final Color kmbAccent;
  final Color lwbAccent;
  final Color onOperatorAccent;
  final Color locationAccent;
  final Color textPrimary;
  final Color textSecondary;
  final Color stopCodeBg;
  final Color stopCodeText;
  final Color freshnessFresh;
  final Color freshnessWarm;
  final Color freshnessStale;
  final Color freshnessPending;

  static const light = BusTrackerTheme(
    canvas: Color(0xFFF3F4F6),
    cardSurface: Color(0xFFFFFFFF),
    cardBorder: Color(0xFFE5E7EB),
    subtleSurface: Color(0xFFF3F4F6),
    kmbAccent: Color(0xFFD62828),
    lwbAccent: Color(0xFFD9480F),
    onOperatorAccent: Color(0xFFFFFFFF),
    locationAccent: Color(0xFF2563EB),
    textPrimary: Color(0xFF111827),
    textSecondary: Color(0xFF6B7280),
    stopCodeBg: Color(0xFFEFF2F6),
    stopCodeText: Color(0xFF374151),
    freshnessFresh: Color(0xFF16A34A),
    freshnessWarm: Color(0xFFD97706),
    freshnessStale: Color(0xFFDC2626),
    freshnessPending: Color(0xFF9CA3AF),
  );

  static const dark = BusTrackerTheme(
    canvas: Color(0xFF0F1115),
    cardSurface: Color(0xFF181B21),
    cardBorder: Color(0xFF262A34),
    subtleSurface: Color(0xFF222630),
    kmbAccent: Color(0xFFDC2626),
    lwbAccent: Color(0xFFEA580C),
    onOperatorAccent: Color(0xFFFFFFFF),
    locationAccent: Color(0xFF60A5FA),
    textPrimary: Color(0xFFF3F4F6),
    textSecondary: Color(0xFF9CA3AF),
    stopCodeBg: Color(0xFF252A34),
    stopCodeText: Color(0xFFD1D5DB),
    freshnessFresh: Color(0xFF22C55E),
    freshnessWarm: Color(0xFFFBBF24),
    freshnessStale: Color(0xFFF87171),
    freshnessPending: Color(0xFF6B7280),
  );

  static BusTrackerTheme of(BuildContext context) {
    return Theme.of(context).extension<BusTrackerTheme>() ?? light;
  }

  @override
  BusTrackerTheme copyWith({
    Color? canvas,
    Color? cardSurface,
    Color? cardBorder,
    Color? subtleSurface,
    Color? kmbAccent,
    Color? lwbAccent,
    Color? onOperatorAccent,
    Color? locationAccent,
    Color? textPrimary,
    Color? textSecondary,
    Color? stopCodeBg,
    Color? stopCodeText,
    Color? freshnessFresh,
    Color? freshnessWarm,
    Color? freshnessStale,
    Color? freshnessPending,
  }) {
    return BusTrackerTheme(
      canvas: canvas ?? this.canvas,
      cardSurface: cardSurface ?? this.cardSurface,
      cardBorder: cardBorder ?? this.cardBorder,
      subtleSurface: subtleSurface ?? this.subtleSurface,
      kmbAccent: kmbAccent ?? this.kmbAccent,
      lwbAccent: lwbAccent ?? this.lwbAccent,
      onOperatorAccent: onOperatorAccent ?? this.onOperatorAccent,
      locationAccent: locationAccent ?? this.locationAccent,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      stopCodeBg: stopCodeBg ?? this.stopCodeBg,
      stopCodeText: stopCodeText ?? this.stopCodeText,
      freshnessFresh: freshnessFresh ?? this.freshnessFresh,
      freshnessWarm: freshnessWarm ?? this.freshnessWarm,
      freshnessStale: freshnessStale ?? this.freshnessStale,
      freshnessPending: freshnessPending ?? this.freshnessPending,
    );
  }

  @override
  BusTrackerTheme lerp(covariant BusTrackerTheme? other, double t) {
    if (other is! BusTrackerTheme) return this;
    return BusTrackerTheme(
      canvas: Color.lerp(canvas, other.canvas, t) ?? canvas,
      cardSurface: Color.lerp(cardSurface, other.cardSurface, t) ?? cardSurface,
      cardBorder: Color.lerp(cardBorder, other.cardBorder, t) ?? cardBorder,
      subtleSurface:
          Color.lerp(subtleSurface, other.subtleSurface, t) ?? subtleSurface,
      kmbAccent: Color.lerp(kmbAccent, other.kmbAccent, t) ?? kmbAccent,
      lwbAccent: Color.lerp(lwbAccent, other.lwbAccent, t) ?? lwbAccent,
      onOperatorAccent:
          Color.lerp(onOperatorAccent, other.onOperatorAccent, t) ??
          onOperatorAccent,
      locationAccent:
          Color.lerp(locationAccent, other.locationAccent, t) ?? locationAccent,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t) ?? textPrimary,
      textSecondary:
          Color.lerp(textSecondary, other.textSecondary, t) ?? textSecondary,
      stopCodeBg: Color.lerp(stopCodeBg, other.stopCodeBg, t) ?? stopCodeBg,
      stopCodeText:
          Color.lerp(stopCodeText, other.stopCodeText, t) ?? stopCodeText,
      freshnessFresh:
          Color.lerp(freshnessFresh, other.freshnessFresh, t) ?? freshnessFresh,
      freshnessWarm:
          Color.lerp(freshnessWarm, other.freshnessWarm, t) ?? freshnessWarm,
      freshnessStale:
          Color.lerp(freshnessStale, other.freshnessStale, t) ?? freshnessStale,
      freshnessPending:
          Color.lerp(freshnessPending, other.freshnessPending, t) ??
          freshnessPending,
    );
  }
}

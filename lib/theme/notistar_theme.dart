import 'package:flutter/material.dart';

@immutable
class NotiStarColors extends ThemeExtension<NotiStarColors> {
  const NotiStarColors({
    required this.isDark,
    required this.accentPrimary,
    required this.accentPrimaryEnd,
    required this.accentPillFill,
    required this.accentPrimarySoft,
    required this.accentGlow,
    required this.canvasBg,
    required this.surfaceCard,
    required this.surfaceElevated,
    required this.surfaceInput,
    required this.borderHairline,
    required this.borderHighlight,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkTertiary,
    required this.greenBg,
    required this.greenInk,
    required this.greenBorder,
    required this.redBg,
    required this.redInk,
    required this.redBorder,
    required this.amberBg,
    required this.amberInk,
    required this.amberBorder,
    required this.cardShadow,
  });

  final bool isDark;
  final Color accentPrimary;
  final Color accentPrimaryEnd;
  final Color accentPillFill;
  final Color accentPrimarySoft;
  final Color accentGlow;
  final Color canvasBg;
  final Color surfaceCard;
  final Color surfaceElevated;
  final Color surfaceInput;
  final Color borderHairline;
  final Color borderHighlight;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkTertiary;
  final Color greenBg;
  final Color greenInk;
  final Color greenBorder;
  final Color redBg;
  final Color redInk;
  final Color redBorder;
  final Color amberBg;
  final Color amberInk;
  final Color amberBorder;
  final List<BoxShadow> cardShadow;

  static const light = NotiStarColors(
    isDark: false,
    accentPrimary: Color(0xFF3646D8),
    accentPrimaryEnd: Color(0xFF4F5FF0),
    accentPillFill: Color(0xFF3646D8),
    accentPrimarySoft: Color(0xFFEEF0FF),
    accentGlow: Color(0x293646D8),
    canvasBg: Color(0xFFF6F7FA),
    surfaceCard: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFFFFFFF),
    surfaceInput: Color(0xFFEFF1F6),
    borderHairline: Color(0xFFE6E8F0),
    borderHighlight: Color(0xFFD8DCEB),
    inkPrimary: Color(0xFF111827),
    inkSecondary: Color(0xFF64748B),
    inkTertiary: Color(0xFF94A3B8),
    greenBg: Color(0xFFE7F6EC),
    greenInk: Color(0xFF16794A),
    greenBorder: Color(0xFFBCE6CC),
    redBg: Color(0xFFFDECEC),
    redInk: Color(0xFFDC2626),
    redBorder: Color(0xFFF8C4C4),
    amberBg: Color(0xFFFFFBEB),
    amberInk: Color(0xFFD97706),
    amberBorder: Color(0xFFF59E0B),
    cardShadow: [
      BoxShadow(
        color: Color(0x0A0F172A),
        blurRadius: 20,
        offset: Offset(0, 6),
      ),
    ],
  );

  static const dark = NotiStarColors(
    isDark: true,
    accentPrimary: Color(0xFF38BDF8),
    accentPrimaryEnd: Color(0xFF6366F1),
    accentPillFill: Color(0xFF3B5BDB),
    accentPrimarySoft: Color(0x2438BDF8),
    accentGlow: Color(0x5938BDF8),
    canvasBg: Color(0xFF090D14),
    surfaceCard: Color(0xD1151B26),
    surfaceElevated: Color(0xFF161E2B),
    surfaceInput: Color(0x0FFFFFFF),
    borderHairline: Color(0x1AFFFFFF),
    borderHighlight: Color(0x4D38BDF8),
    inkPrimary: Color(0xFFF3F6FC),
    inkSecondary: Color(0xFF94A3B8),
    inkTertiary: Color(0xFF64748B),
    greenBg: Color(0x2422C55E),
    greenInk: Color(0xFF4ADE80),
    greenBorder: Color(0x664ADE80),
    redBg: Color(0x29EF4444),
    redInk: Color(0xFFF87171),
    redBorder: Color(0x73F87171),
    amberBg: Color(0x1AF59E0B),
    amberInk: Color(0xFFFBBF24),
    amberBorder: Color(0x8CFBBF24),
    cardShadow: [],
  );

  LinearGradient get primaryCtaGradient => LinearGradient(
        colors: isDark
            ? const [Color(0xFF2563EB), Color(0xFF6366F1)]
            : const [Color(0xFF3646D8), Color(0xFF4F5FF0)],
      );

  BoxDecoration cardDecoration({
    double radius = 20,
    bool highlighted = false,
    bool starred = false,
    Color? fillColor,
  }) {
    final borderColor = starred
        ? amberBorder.withValues(alpha: isDark ? 0.72 : 0.85)
        : (highlighted ? borderHighlight : borderHairline);
    final shadows = starred
        ? [
            BoxShadow(
              color: amberBorder.withValues(alpha: isDark ? 0.14 : 0.12),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ]
        : cardShadow;
    return BoxDecoration(
      color: fillColor ?? surfaceCard,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: borderColor,
        width: starred ? 1.2 : 1.0,
      ),
      boxShadow: shadows,
    );
  }

  @override
  NotiStarColors copyWith({
    bool? isDark,
    Color? accentPrimary,
    Color? accentPrimaryEnd,
    Color? accentPillFill,
    Color? accentPrimarySoft,
    Color? accentGlow,
    Color? canvasBg,
    Color? surfaceCard,
    Color? surfaceElevated,
    Color? surfaceInput,
    Color? borderHairline,
    Color? borderHighlight,
    Color? inkPrimary,
    Color? inkSecondary,
    Color? inkTertiary,
    Color? greenBg,
    Color? greenInk,
    Color? greenBorder,
    Color? redBg,
    Color? redInk,
    Color? redBorder,
    Color? amberBg,
    Color? amberInk,
    Color? amberBorder,
    List<BoxShadow>? cardShadow,
  }) {
    return NotiStarColors(
      isDark: isDark ?? this.isDark,
      accentPrimary: accentPrimary ?? this.accentPrimary,
      accentPrimaryEnd: accentPrimaryEnd ?? this.accentPrimaryEnd,
      accentPillFill: accentPillFill ?? this.accentPillFill,
      accentPrimarySoft: accentPrimarySoft ?? this.accentPrimarySoft,
      accentGlow: accentGlow ?? this.accentGlow,
      canvasBg: canvasBg ?? this.canvasBg,
      surfaceCard: surfaceCard ?? this.surfaceCard,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceInput: surfaceInput ?? this.surfaceInput,
      borderHairline: borderHairline ?? this.borderHairline,
      borderHighlight: borderHighlight ?? this.borderHighlight,
      inkPrimary: inkPrimary ?? this.inkPrimary,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkTertiary: inkTertiary ?? this.inkTertiary,
      greenBg: greenBg ?? this.greenBg,
      greenInk: greenInk ?? this.greenInk,
      greenBorder: greenBorder ?? this.greenBorder,
      redBg: redBg ?? this.redBg,
      redInk: redInk ?? this.redInk,
      redBorder: redBorder ?? this.redBorder,
      amberBg: amberBg ?? this.amberBg,
      amberInk: amberInk ?? this.amberInk,
      amberBorder: amberBorder ?? this.amberBorder,
      cardShadow: cardShadow ?? this.cardShadow,
    );
  }

  @override
  NotiStarColors lerp(ThemeExtension<NotiStarColors>? other, double t) {
    if (other is! NotiStarColors) return this;
    return t < 0.5 ? this : other;
  }
}

extension NotiStarThemeContext on BuildContext {
  NotiStarColors get nsColors =>
      Theme.of(this).extension<NotiStarColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? NotiStarColors.dark
          : NotiStarColors.light);
}

import 'package:flutter/material.dart';

/// Kinetic v9 Design System Tokens — 1:1 with the Figma `Kinetic Tokens` collection.
class KineticTokens {
  static const Color amberDark = Color(0xFFFFB800);
  static const Color amberLight = Color(0xFFD99600);
  static const Color amberMutedDark = Color(0xFF29210A);
  static const Color amberMutedLight = Color(0xFFFFF4D6);

  static const Color successDark = Color(0xFF10B981);
  static const Color successLight = Color(0xFF059669);
  static const Color dangerDark = Color(0xFFEF4444);
  static const Color dangerLight = Color(0xFFDC2626);

  static Color canvas(bool isDark) =>
      isDark ? const Color(0xFF070708) : const Color(0xFFF6F6F4);

  static Color surface(bool isDark) =>
      isDark ? const Color(0xFF111114) : const Color(0xFFFFFFFF);

  static Color surfaceElevated(bool isDark) =>
      isDark ? const Color(0xFF18181D) : const Color(0xFFF0F0EC);

  static Color surfaceSubtle(bool isDark) =>
      isDark ? const Color(0xFF0D0D10) : const Color(0xFFEBEBE6);

  static Color borderSubtle(bool isDark) =>
      isDark ? const Color(0xFF222228) : const Color(0xFFE2E2DC);

  static Color borderStrong(bool isDark) =>
      isDark ? const Color(0xFF34343E) : const Color(0xFFC6C6BE);

  static Color textPrimary(bool isDark) =>
      isDark ? const Color(0xFFF5F5F7) : const Color(0xFF111114);

  static Color textSecondary(bool isDark) =>
      isDark ? const Color(0xFF9B9BA6) : const Color(0xFF5A5A64);

  static Color textMuted(bool isDark) =>
      isDark ? const Color(0xFF63636E) : const Color(0xFF8A8A94);

  static Color amber(bool isDark) => isDark ? amberDark : amberLight;
  static Color amberMuted(bool isDark) => isDark ? amberMutedDark : amberMutedLight;
  static Color success(bool isDark) => isDark ? successDark : successLight;
  static Color danger(bool isDark) => isDark ? dangerDark : dangerLight;

  static const double radiusSm = 6.0;
  static const double radiusMd = 12.0;
  static const double radiusLg = 16.0;
}

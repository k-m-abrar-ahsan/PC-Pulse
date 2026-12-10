import 'package:flutter/material.dart';

import '../state/app_settings.dart';
import '../state/thresholds.dart';

/// Dashboard look: colours, glow and effects. Read with `PulseTheme.of(context)`.
@immutable
class PulseTheme extends ThemeExtension<PulseTheme> {
  const PulseTheme({
    required this.id,
    required this.background,
    required this.card,
    required this.cardBorder,
    required this.accent,
    required this.accent2,
    required this.text,
    required this.textDim,
    required this.track,
    required this.levels,
    required this.glow,
    required this.scanlines,
    this.fontFamily,
  });

  final ThemeId id;
  final Color background;
  final Color card;
  final Color cardBorder;

  /// Primary accent (user-adjustable) and the secondary accent (second series, upload).
  final Color accent;
  final Color accent2;
  final Color text;
  final Color textDim;

  /// The unfilled part of gauges and bars.
  final Color track;
  final LevelColors levels;

  /// Soft neon glow around gauges and lines.
  final bool glow;

  /// CRT scanline overlay (Retro Terminal).
  final bool scanlines;
  final String? fontFamily;

  static PulseTheme of(BuildContext context) => Theme.of(context).extension<PulseTheme>()!;

  /// Default accent of each theme, before user overrides.
  static Color defaultAccent(ThemeId id) => switch (id) {
        ThemeId.neon => const Color(0xFF00E5FF),
        ThemeId.minimal => const Color(0xFF8AB4F8),
        ThemeId.retro => const Color(0xFF33FF66),
      };

  /// Swatches offered by the accent picker.
  static const List<Color> accentChoices = [
    Color(0xFF00E5FF),
    Color(0xFFFF2BD6),
    Color(0xFF8AB4F8),
    Color(0xFF7C4DFF),
    Color(0xFF33FF66),
    Color(0xFFFFB000),
    Color(0xFFFF5252),
    Color(0xFFFFFFFF),
  ];

  factory PulseTheme.build(ThemeId id, {Color? accent}) {
    switch (id) {
      case ThemeId.neon:
        return PulseTheme(
          id: id,
          background: const Color(0xFF070A14),
          card: const Color(0xFF10162A),
          cardBorder: const Color(0xFF1E2A4A),
          accent: accent ?? defaultAccent(id),
          accent2: const Color(0xFFFF2BD6),
          text: const Color(0xFFE8F1FF),
          textDim: const Color(0xFF8391B5),
          track: const Color(0xFF1B2440),
          levels: const LevelColors(
            ok: Color(0xFF00F5A0),
            warn: Color(0xFFFFC400),
            crit: Color(0xFFFF3B5C),
          ),
          glow: true,
          scanlines: false,
        );
      case ThemeId.minimal:
        return PulseTheme(
          id: id,
          background: const Color(0xFF121212),
          card: const Color(0xFF1E1E1E),
          cardBorder: const Color(0xFF2A2A2A),
          accent: accent ?? defaultAccent(id),
          accent2: const Color(0xFFF6AEA9),
          text: const Color(0xFFEDEDED),
          textDim: const Color(0xFF9E9E9E),
          track: const Color(0xFF2C2C2C),
          levels: const LevelColors(
            ok: Color(0xFF81C995),
            warn: Color(0xFFFDD663),
            crit: Color(0xFFF28B82),
          ),
          glow: false,
          scanlines: false,
        );
      case ThemeId.retro:
        final green = accent ?? defaultAccent(id);
        return PulseTheme(
          id: id,
          background: const Color(0xFF030803),
          card: const Color(0xFF071207),
          cardBorder: green.withValues(alpha: 0.35),
          accent: green,
          accent2: const Color(0xFFB6FF3B),
          text: green,
          textDim: green.withValues(alpha: 0.6),
          track: green.withValues(alpha: 0.12),
          levels: LevelColors(
            ok: green,
            warn: const Color(0xFFFFD23F),
            crit: const Color(0xFFFF4136),
          ),
          glow: true,
          scanlines: true,
          fontFamily: 'monospace',
        );
    }
  }

  ThemeData toThemeData() {
    final base = ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      fontFamily: fontFamily,
      colorScheme: ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.dark,
        surface: card,
      ).copyWith(primary: accent, secondary: accent2, surface: card),
      scaffoldBackgroundColor: background,
      extensions: [this],
    );
    return base.copyWith(
      appBarTheme: AppBarTheme(backgroundColor: background, foregroundColor: text, elevation: 0),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(id == ThemeId.retro ? 4 : 18),
          side: BorderSide(color: cardBorder),
        ),
      ),
      textTheme: base.textTheme.apply(bodyColor: text, displayColor: text),
    );
  }

  @override
  PulseTheme copyWith({Color? accent}) => PulseTheme(
        id: id,
        background: background,
        card: card,
        cardBorder: cardBorder,
        accent: accent ?? this.accent,
        accent2: accent2,
        text: text,
        textDim: textDim,
        track: track,
        levels: levels,
        glow: glow,
        scanlines: scanlines,
        fontFamily: fontFamily,
      );

  @override
  PulseTheme lerp(ThemeExtension<PulseTheme>? other, double t) => t < 0.5 ? this : (other as PulseTheme);
}

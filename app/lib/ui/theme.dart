import 'package:flutter/material.dart';

import '../core/levels.dart';

/// Same shades as Palette.swift in the Mac app.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette._(this._dark);
  final bool _dark;

  static Palette of(BuildContext context) => Theme.of(context).extension<Palette>()!;

  Color _pick(int light, int dark) => Color(0xff000000 | (_dark ? dark : light));

  Color get background => _pick(0xeceef2, 0x17181a);
  Color get surface => _pick(0xfcfcfd, 0x222326);
  Color get track => _pick(0xe2e3e7, 0x393a3f);
  Color get primary => _pick(0x1c1d20, 0xececef);
  Color get secondary => _pick(0x62646b, 0x9fa1a8);
  Color get cpu => _pick(0x006bc4, 0x38a6ff);
  Color get ram => _pick(0x6046c3, 0x9785ff);
  Color get temperature => _pick(0x007874, 0x54c9c4);
  Color get download => _pick(0x00689c, 0x57c7ff);
  Color get upload => _pick(0x6444b2, 0xb5a2ff);
  Color get clock => _pick(0xd97800, 0xff9f2e);
  Color get online => _pick(0x24933f, 0x62cc62);

  // Separate foreground and fill shades keep small digits legible.
  Color text(ReadingLevel level, [Color? normal]) => switch (level) {
    ReadingLevel.elevated => _pick(0x795300, 0xffd05c),
    ReadingLevel.high => _pick(0x994200, 0xff9f50),
    ReadingLevel.critical => _pick(0xb4162e, 0xff686f),
    ReadingLevel.normal => normal ?? primary,
    ReadingLevel.missing => secondary,
  };

  Color fill(ReadingLevel level, Color normal) => switch (level) {
    ReadingLevel.elevated => _pick(0x936500, 0xffca40),
    ReadingLevel.high => _pick(0xb04a00, 0xff9235),
    ReadingLevel.critical => _pick(0xcc1634, 0xff535d),
    ReadingLevel.normal => normal,
    ReadingLevel.missing => secondary,
  };

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) => t < 0.5 ? this : other ?? this;
}

ThemeData buildTheme(Brightness brightness) {
  final palette = Palette._(brightness == Brightness.dark);
  final base = ThemeData(
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xff205fd9),
      brightness: brightness,
      primary: palette.cpu,
      surface: palette.background,
      onSurface: palette.primary,
      onSurfaceVariant: palette.secondary,
      outlineVariant: palette.track,
    ),
    extensions: [palette],
  );
  return base.copyWith(
    scaffoldBackgroundColor: palette.background,
    appBarTheme: AppBarTheme(backgroundColor: palette.background, scrolledUnderElevation: 0),
    dividerTheme: DividerThemeData(color: palette.track, space: 1, thickness: 1),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: palette.surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
    textTheme: base.textTheme.apply(bodyColor: palette.primary, displayColor: palette.primary),
  );
}

const digits = [FontFeature.tabularFigures()];

TextStyle reading(double size, {Color? color, FontWeight weight = FontWeight.w600}) =>
    TextStyle(fontSize: size, fontWeight: weight, color: color, fontFeatures: digits);

/// For text that is compared or copied character by character.
const code = TextStyle(fontFamily: 'Menlo', fontFamilyFallback: ['monospace'], fontSize: 12);

/// Lists scroll behind the system's bottom bar but never end under it.
EdgeInsets listPadding(BuildContext context) =>
    EdgeInsets.fromLTRB(12, 8, 12, 16 + MediaQuery.viewPaddingOf(context).bottom);

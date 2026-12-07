// Generiert aus docs/tokens.json (OKLCH nach sRGB umgerechnet). Nicht von Hand ändern.
import 'package:flutter/material.dart';

enum KpTheme { nacht, tag, swDunkel, swHell }

enum Level { ruhe, wenig, kurz, gut, crash }

class KpColors {
  const KpColors({
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.ink,
    required this.ink2,
    required this.line,
    required this.focus,
    required this.status,
    required this.statusBg,
  });
  final Brightness brightness;
  final Color bg, surface, surface2, ink, ink2, line, focus;
  final Map<Level, Color> status, statusBg;

  /// Text auf gefüllten Statusflächen und Primärknöpfen.
  Color get onInk => bg;
}

const kpNacht = KpColors(
  brightness: Brightness.dark,
  bg: Color(0xFF121110),
  surface: Color(0xFF1B1A18),
  surface2: Color(0xFF262421),
  ink: Color(0xFFEBE6DD),
  ink2: Color(0xFFB5AFA5),
  line: Color(0xFF3B3833),
  focus: Color(0xFF9DB8FF),
  status: {Level.ruhe: Color(0xFFC1B4EC), Level.wenig: Color(0xFFE7BC81), Level.kurz: Color(0xFF8CC8E0), Level.gut: Color(0xFF94CF9F), Level.crash: Color(0xFFF98F84)},
  statusBg: {Level.ruhe: Color(0xFF282336), Level.wenig: Color(0xFF332615), Level.kurz: Color(0xFF152A32), Level.gut: Color(0xFF1A2B1D), Level.crash: Color(0xFF4B1E1A)},
);
const kpTag = KpColors(
  brightness: Brightness.light,
  bg: Color(0xFFE9E4DA),
  surface: Color(0xFFF1EDE5),
  surface2: Color(0xFFDFD8CC),
  ink: Color(0xFF1C1A17),
  ink2: Color(0xFF514C44),
  line: Color(0xFFBDB4A5),
  focus: Color(0xFF1A47C9),
  status: {Level.ruhe: Color(0xFF5C4295), Level.wenig: Color(0xFF804D0C), Level.kurz: Color(0xFF005D84), Level.gut: Color(0xFF196632), Level.crash: Color(0xFFB02B27)},
  statusBg: {Level.ruhe: Color(0xFFEFEBFF), Level.wenig: Color(0xFFFDECD1), Level.kurz: Color(0xFFDAF3FE), Level.gut: Color(0xFFDCF7E1), Level.crash: Color(0xFFFFE2DD)},
);
const kpSwDunkel = KpColors(
  brightness: Brightness.dark,
  bg: Color(0xFF121110),
  surface: Color(0xFF1B1A18),
  surface2: Color(0xFF262421),
  ink: Color(0xFFEBE6DD),
  ink2: Color(0xFFB5AFA5),
  line: Color(0xFF3B3833),
  focus: Color(0xFFEBE6DD),
  status: {Level.ruhe: Color(0xFFEBE6DD), Level.wenig: Color(0xFFEBE6DD), Level.kurz: Color(0xFFEBE6DD), Level.gut: Color(0xFFEBE6DD), Level.crash: Color(0xFFEBE6DD)},
  statusBg: {Level.ruhe: Color(0xFF262421), Level.wenig: Color(0xFF262421), Level.kurz: Color(0xFF262421), Level.gut: Color(0xFF262421), Level.crash: Color(0xFF262421)},
);
const kpSwHell = KpColors(
  brightness: Brightness.light,
  bg: Color(0xFFE9E4DA),
  surface: Color(0xFFF1EDE5),
  surface2: Color(0xFFDFD8CC),
  ink: Color(0xFF1C1A17),
  ink2: Color(0xFF514C44),
  line: Color(0xFFBDB4A5),
  focus: Color(0xFF1C1A17),
  status: {Level.ruhe: Color(0xFF1C1A17), Level.wenig: Color(0xFF1C1A17), Level.kurz: Color(0xFF1C1A17), Level.gut: Color(0xFF1C1A17), Level.crash: Color(0xFF1C1A17)},
  statusBg: {Level.ruhe: Color(0xFFDFD8CC), Level.wenig: Color(0xFFDFD8CC), Level.kurz: Color(0xFFDFD8CC), Level.gut: Color(0xFFDFD8CC), Level.crash: Color(0xFFDFD8CC)},
);

const Map<KpTheme, KpColors> kpThemes = {
  KpTheme.nacht: kpNacht,
  KpTheme.tag: kpTag,
  KpTheme.swDunkel: kpSwDunkel,
  KpTheme.swHell: kpSwHell,
};

/// Avatarfarben: jede Farbe nur einmal pro Kreis. Text darauf immer 0xFF121110.
const List<(String, Color)> kpAvatarColors = [
  ('Koralle', Color(0xFFF2897C)),
  ('Bernstein', Color(0xFFEBB25F)),
  ('Limette', Color(0xFFB1D372)),
  ('Grün', Color(0xFF6DC88F)),
  ('Türkis', Color(0xFF5ECBCB)),
  ('Blau', Color(0xFF65B2F1)),
  ('Violett', Color(0xFFB09BEE)),
  ('Rosa', Color(0xFFEA9BC7)),
];

/// Textstufen: Normal, Groß, Sehr groß, Maximal (Basis 18 px).
const List<double> kpTextScales = [1.0, 21 / 18, 24 / 18, 28 / 18];

const double kpMinTouch = 50;
const Duration kpSosHold = Duration(milliseconds: 2000);

/// So weit darf der Finger beim Halten des Notrufs wandern, bevor es als Scrollen gilt.
const double kpSosSlop = 32;
const Duration kpAckOverlay = Duration(milliseconds: 950);

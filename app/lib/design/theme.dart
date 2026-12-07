import 'package:flutter/material.dart';

import 'tokens.dart';

ThemeData buildTheme(KpColors c) {
  final base = ThemeData(
    useMaterial3: true,
    brightness: c.brightness,
    fontFamily: 'AtkinsonHyperlegibleNext',
    scaffoldBackgroundColor: c.bg,
    colorScheme: ColorScheme(
      brightness: c.brightness,
      primary: c.ink,
      onPrimary: c.bg,
      secondary: c.ink2,
      onSecondary: c.bg,
      error: c.status[Level.crash]!,
      onError: c.bg,
      surface: c.surface,
      onSurface: c.ink,
    ),
    extensions: [KpThemeExt(c)],
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: c.ink, displayColor: c.ink),
    dividerColor: c.line,
    focusColor: c.focus.withAlpha(80),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.ink,
        foregroundColor: c.bg,
        minimumSize: const Size.fromHeight(kpMinTouch + 8),
        textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        shape: shape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.ink,
        side: BorderSide(color: c.line, width: 2),
        minimumSize: const Size.fromHeight(kpMinTouch),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
        shape: shape,
      ),
    ),
  );
}

class KpThemeExt extends ThemeExtension<KpThemeExt> {
  const KpThemeExt(this.colors);

  final KpColors colors;

  @override
  KpThemeExt copyWith({KpColors? colors}) => KpThemeExt(colors ?? this.colors);

  @override
  KpThemeExt lerp(KpThemeExt? other, double t) => (other == null || t < 0.5) ? this : other;
}

extension KpContext on BuildContext {
  KpColors get kp => Theme.of(this).extension<KpThemeExt>()!.colors;
}

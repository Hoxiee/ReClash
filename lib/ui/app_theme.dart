import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/ui/prism_theme.dart';
import 'package:rainclash/ui/ui.dart';

const _pageTransitionsTheme = PageTransitionsTheme(
  builders: <TargetPlatform, PageTransitionsBuilder>{
    TargetPlatform.android: commonSharedXPageTransitions,
    TargetPlatform.windows: commonSharedXPageTransitions,
    TargetPlatform.linux: commonSharedXPageTransitions,
    TargetPlatform.macOS: commonSharedXPageTransitions,
  },
);

const _actionIconTheme = ActionIconThemeData(
  backButtonIconBuilder: _backButtonIcon,
  closeButtonIconBuilder: _closeButtonIcon,
);

Widget _backButtonIcon(BuildContext context) =>
    GlyphIcon(AppGlyphs.backFor(Theme.of(context).platform));

Widget _closeButtonIcon(BuildContext context) =>
    const GlyphIcon(AppGlyphs.close);

ThemeData buildAppTheme({
  required Brightness brightness,
  required ColorScheme colorScheme,
  required List<Locale> locales,
  String? fontFamily,
}) {
  final fallback = appFontFamilyFallback(
    platform: defaultTargetPlatform,
    locales: locales,
    fontFamily: fontFamily,
  );
  return ThemeData(
    useMaterial3: true,
    pageTransitionsTheme: _pageTransitionsTheme,
    actionIconTheme: _actionIconTheme,
    colorScheme: colorScheme,
    fontFamily: fontFamily,
    fontFamilyFallback: fallback,
    extensions: [
      PrismFont(family: fontFamily, fallback: fallback),
      if (brightness == Brightness.dark)
        ElevatedColorScheme(colorScheme.elevated),
    ],
  ).withAppShapes.withAppSurfaces.withAppTypography.withAppTooltips;
}

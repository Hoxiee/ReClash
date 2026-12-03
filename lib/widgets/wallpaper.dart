import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/page_background.dart';
import 'package:rainclash/features/seasonal/layer.dart';
import 'package:rainclash/providers/config.dart';
import 'package:rainclash/providers/wallpaper.dart';
import 'package:rainclash/widgets/wallpaper_backdrop.dart';

export 'package:rainclash/widgets/wallpaper_backdrop.dart';

class AppWallpaperScope extends ConsumerWidget {
  const AppWallpaperScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(
      themeSettingProvider.select((value) => value.wallpaper),
    );
    final image = ref.watch(effectiveWallpaperImageProvider);
    return PageBackgroundRegistration(
      builder: (context, baseColor, content) => WallpaperBackdrop(
        image: image,
        settings: settings,
        baseColor: baseColor,
        builder: (_, _) => SeasonalBackdrop(child: content),
      ),
      child: child,
    );
  }
}

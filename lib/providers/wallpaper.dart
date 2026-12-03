import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:rainclash/common/app_localizations.dart';
import 'package:rainclash/common/exception.dart';
import 'package:rainclash/common/path.dart';
import 'package:rainclash/common/picker.dart';
import 'package:rainclash/common/preferences.dart';
import 'package:rainclash/common/wallpaper_store.dart';
import 'package:rainclash/models/wallpaper.dart';
import 'package:rainclash/providers/config.dart';
import 'package:rainclash/ui/wallpaper_image.dart';

final wallpaperStoreProvider = Provider<WallpaperStore>(
  (_) => WallpaperStore(
    directory: () async => Directory(await appPath.wallpapersDirPath),
  ),
);

final wallpaperPickerProvider = Provider<Future<PlatformFile?> Function()>(
  (_) => picker.pickerImage,
);

final wallpaperSaveProvider = Provider<Future<bool> Function()>(
  (ref) =>
      () => preferences.saveConfig(ref.read(configProvider)),
);

final wallpaperThumbnailProvider = FutureProvider.autoDispose
    .family<WallpaperSource?, String>((ref, fileName) async {
      try {
        final bytes = await ref
            .watch(wallpaperStoreProvider)
            .readImage(fileName);
        if (bytes == null || !ref.mounted) return null;
        if (fileName.endsWith('.svg')) {
          final loader = SvgBytesLoader(bytes);
          ref.onDispose(() => svg.cache.evict(loader.cacheKey(null)));
          return SvgWallpaperSource(loader);
        }
        final image = MemoryImage(bytes);
        ref.onDispose(() => unawaited(image.evict()));
        return RasterWallpaperSource(image);
      } catch (_) {
        return null;
      }
    });

final wallpaperImageProvider = FutureProvider<WallpaperSource?>((ref) async {
  final fileName = ref.watch(
    themeSettingProvider.select((theme) => theme.wallpaper.fileName),
  );
  if (fileName == null) return null;
  return ref.watch(wallpaperThumbnailProvider(fileName).future);
});

final effectiveWallpaperImageProvider = Provider<WallpaperSource?>((ref) {
  final enabled = ref.watch(
    themeSettingProvider.select((theme) => theme.wallpaper.enabled),
  );
  return enabled ? ref.watch(wallpaperImageProvider).asData?.value : null;
});

final wallpaperActionProvider = NotifierProvider<WallpaperAction, bool>(
  WallpaperAction.new,
);

class WallpaperAction extends Notifier<bool> {
  @override
  bool build() => false;

  Future<void> chooseImage() async {
    if (state) return;
    state = true;
    final store = ref.read(wallpaperStoreProvider);
    final previous = ref.read(themeSettingProvider).wallpaper;
    String? imported;
    try {
      if (previous.library.length >= maxWallpaperLibrary) {
        throw MessageException(
          currentAppLocalizations.wallpaperLibraryFull(maxWallpaperLibrary),
        );
      }
      final source = await ref.read(wallpaperPickerProvider)();
      if (source == null || !ref.mounted) return;
      imported = await store.importImage(source);
      if (!ref.mounted) return;
      final current = ref.read(themeSettingProvider).wallpaper;
      if (current != previous) return;
      await _commit(
        current.copyWith(
          enabled: true,
          fileName: imported,
          library: [...current.library, imported],
        ),
      );
      imported = null;
    } on WallpaperImportException catch (error) {
      throw MessageException(switch (error.failure) {
        WallpaperImportFailure.invalidImage =>
          currentAppLocalizations.wallpaperImageError,
        WallpaperImportFailure.tooLarge =>
          currentAppLocalizations.wallpaperTooLarge,
      });
    } on MessageException {
      rethrow;
    } catch (_) {
      throw MessageException(currentAppLocalizations.wallpaperSaveError);
    } finally {
      if (imported != null) {
        final retained =
            ref.mounted &&
            ref.read(themeSettingProvider).wallpaper.library.contains(imported);
        if (!retained) await _removeQuietly(store, imported);
      }
      if (ref.mounted) state = false;
    }
  }

  Future<void> selectImage(String fileName) async {
    if (state) return;
    final current = ref.read(themeSettingProvider).wallpaper;
    if (!current.library.contains(fileName)) return;
    if (current.fileName == fileName && current.enabled) return;
    state = true;
    try {
      await _commit(current.copyWith(enabled: true, fileName: fileName));
    } finally {
      if (ref.mounted) state = false;
    }
  }

  Future<void> removeImage(String fileName) async {
    if (state) return;
    final current = ref.read(themeSettingProvider).wallpaper;
    if (!current.library.contains(fileName)) return;
    state = true;
    try {
      final removingActive = current.fileName == fileName;
      await _commit(
        current.copyWith(
          library: current.library.where((name) => name != fileName).toList(),
          fileName: removingActive ? null : current.fileName,
          enabled: removingActive ? false : current.enabled,
        ),
      );
      if (ref.mounted &&
          !ref
              .read(themeSettingProvider)
              .wallpaper
              .library
              .contains(fileName)) {
        await _removeQuietly(ref.read(wallpaperStoreProvider), fileName);
        ref.invalidate(wallpaperThumbnailProvider(fileName));
      }
    } finally {
      if (ref.mounted) state = false;
    }
  }

  Future<void> resetEffects() => _change(
    (current) =>
        current.copyWith(opacity: 0.35, dimming: 0, blur: 0, cardOpacity: 0.9),
  );

  Future<void> resetFraming() => _change(
    (current) => current.copyWith(
      fit: WallpaperFit.cover,
      scale: 1,
      positionX: 0,
      positionY: 0,
    ),
  );

  Future<void> _change(
    WallpaperProps Function(WallpaperProps current) update,
  ) async {
    if (state) return;
    state = true;
    try {
      await _commit(update(ref.read(themeSettingProvider).wallpaper));
    } finally {
      if (ref.mounted) state = false;
    }
  }

  Future<void> _commit(WallpaperProps next) async {
    final previous = ref.read(themeSettingProvider).wallpaper;
    final save = ref.read(wallpaperSaveProvider);
    ref
        .read(themeSettingProvider.notifier)
        .update((theme) => theme.copyWith(wallpaper: next));
    var saved = false;
    try {
      saved = await save();
    } catch (_) {
      saved = false;
    }
    if (!saved) {
      if (ref.mounted && ref.read(themeSettingProvider).wallpaper == next) {
        ref
            .read(themeSettingProvider.notifier)
            .update((theme) => theme.copyWith(wallpaper: previous));
      }
      throw MessageException(currentAppLocalizations.wallpaperSaveError);
    }
  }

  Future<void> _removeQuietly(WallpaperStore store, String fileName) async {
    try {
      await store.removeImage(fileName);
    } on FileSystemException {
      // Cleanup failure must not undo the saved selection.
    }
  }
}

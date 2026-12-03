import 'package:rainclash/common/tray.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:test/test.dart';

void main() {
  group('AppTray.getTrayIcon', () {
    final windows = AppTray.forPlatform(isMacOS: false, isWindows: true);
    final macOS = AppTray.forPlatform(isMacOS: true, isWindows: false);
    final linux = AppTray.forPlatform(isMacOS: false, isWindows: false);

    test('windows loads ico files from the windows directory', () {
      expect(
        windows.getTrayIcon(isStart: false, tunEnable: false, safeMode: false),
        'assets/images/tray/windows/status_1.ico',
      );
      expect(
        windows.getTrayIcon(isStart: true, tunEnable: false, safeMode: false),
        'assets/images/tray/windows/status_2.ico',
      );
      expect(
        windows.getTrayIcon(isStart: true, tunEnable: true, safeMode: false),
        'assets/images/tray/windows/status_3.ico',
      );
    });

    test('linux loads png files from the unix directory', () {
      expect(
        linux.getTrayIcon(isStart: false, tunEnable: false, safeMode: false),
        'assets/images/tray/unix/status_1.png',
      );
      expect(
        linux.getTrayIcon(isStart: true, tunEnable: false, safeMode: false),
        'assets/images/tray/unix/status_2.png',
      );
      expect(
        linux.getTrayIcon(isStart: true, tunEnable: true, safeMode: false),
        'assets/images/tray/unix/status_3.png',
      );
    });

    test('macOS keeps the template icon in every state', () {
      for (final (isStart, tunEnable) in [
        (false, false),
        (true, false),
        (true, true),
      ]) {
        expect(
          macOS.getTrayIcon(
            isStart: isStart,
            tunEnable: tunEnable,
            safeMode: false,
          ),
          'assets/images/tray/macos/status_1.png',
        );
      }
    });

    test('monochrome styles load from the style subdirectory', () {
      for (final (style, directory) in [
        (TrayIconStyle.light, 'light'),
        (TrayIconStyle.dark, 'dark'),
      ]) {
        expect(
          windows.getTrayIcon(
            isStart: true,
            tunEnable: true,
            safeMode: false,
            style: style,
          ),
          'assets/images/tray/windows/$directory/status_3.ico',
        );
        expect(
          linux.getTrayIcon(
            isStart: false,
            tunEnable: false,
            safeMode: false,
            style: style,
          ),
          'assets/images/tray/unix/$directory/status_1.png',
        );
        expect(
          linux.getTrayIcon(
            isStart: true,
            tunEnable: false,
            safeMode: true,
            style: style,
          ),
          'assets/images/tray/unix/$directory/status_4.png',
        );
      }
    });

    test('macOS ignores the style and keeps its template icons', () {
      for (final style in TrayIconStyle.values) {
        expect(
          macOS.getTrayIcon(
            isStart: true,
            tunEnable: true,
            safeMode: false,
            style: style,
          ),
          'assets/images/tray/macos/status_1.png',
        );
      }
    });

    test('safe mode shows its own icon whatever the core is doing', () {
      for (final (isStart, tunEnable) in [
        (false, false),
        (true, false),
        (true, true),
      ]) {
        expect(
          windows.getTrayIcon(
            isStart: isStart,
            tunEnable: tunEnable,
            safeMode: true,
          ),
          'assets/images/tray/windows/status_4.ico',
        );
        expect(
          linux.getTrayIcon(
            isStart: isStart,
            tunEnable: tunEnable,
            safeMode: true,
          ),
          'assets/images/tray/unix/status_4.png',
        );
        expect(
          macOS.getTrayIcon(
            isStart: isStart,
            tunEnable: tunEnable,
            safeMode: true,
          ),
          'assets/images/tray/macos/status_4.png',
        );
      }
    });
  });
}

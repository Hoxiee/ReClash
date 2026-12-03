import 'dart:io';

import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/manager/window_manager.dart';
import 'package:rainclash/pages/home.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/widgets/wallpaper.dart';

import 'mock.dart' as mock;

/// The whole app shell over [mock] data. `SNAPSHOT_PAGE` names the page,
/// `SNAPSHOT_PLATFORM` the layout (`android`, `macos` or `linux`) and
/// `SNAPSHOT_DASHBOARD` the dashboard style, and `SNAPSHOT_TAB=widgets` opens
/// the phone dashboard's widgets page; `tool/snapshots/render.sh` sets them.
final _env = Platform.environment;
final _page = PageLabel.values.byName(_env['SNAPSHOT_PAGE'] ?? 'dashboard');
final _platform = _env['SNAPSHOT_PLATFORM'] ?? 'linux';
final _widgetsTab = _env['SNAPSHOT_TAB'] == 'widgets';
final _dashboard = DashboardStyle.values.byName(
  _env['SNAPSHOT_DASHBOARD'] ?? 'detailed',
);

/// macOS draws its own window buttons over the sidebar, so the shell has no
/// header there; compose.py paints them. A provider wallpaper sits behind the
/// shell as it does in the app.
Widget preview() =>
    mock.branded ? AppWallpaperScope(child: _shell()) : _shell();

Widget _shell() => switch (_platform) {
  'android' => Builder(
    builder: (context) => Theme(
      data: Theme.of(context).copyWith(platform: TargetPlatform.android),
      child: const HomePage(),
    ),
  ),
  'macos' => Builder(
    builder: (context) => Theme(
      data: Theme.of(context).copyWith(platform: TargetPlatform.macOS),
      child: const HomePage(),
    ),
  ),
  _ => WindowHeaderLayout(
    height: kHeaderHeight,
    header: WindowHeaderBar(
      height: kHeaderHeight,
      onDragStart: () {},
      onDoubleTap: () {},
      leading: const WindowStatusIndicator(),
      actions: WindowHeaderActions(
        state: ValueNotifier(const WindowCaptionState()),
        onPin: () {},
        onMinimize: () {},
        onMaximize: () {},
        onClose: () {},
      ),
    ),
    child: const HomePage(),
  ),
};

List<Override> previewOverrides() => [
  ...mock.overrides(
    dashboard: _dashboard,
    // The proxies page shows a group's routing action only while the Core
    // reports the group scripted.
    routing: _page == PageLabel.proxies,
  ),
  currentPageLabelProvider.overrideWithBuild((_, _) => _page),
];

Future<void> previewSetUp() async {
  // ignore: invalid_use_of_visible_for_testing_member
  system.debugOperatingSystem = _platform;
  await mock.setUp();
}

/// A phone draws under its status and gesture bars.
Future<void> previewAct(WidgetTester tester) async {
  if (_platform != 'android') return;
  final ratio = tester.view.devicePixelRatio;
  tester.view.padding = FakeViewPadding(top: 36 * ratio, bottom: 16 * ratio);
  addTearDown(tester.view.resetPadding);
  await tester.pump();
  if (!_widgetsTab) return;
  final label = tester
      .element(find.byType(HomePage))
      .appLocalizations
      .simpleDashboardWidgets;
  await tester.tap(find.text(label).first);
}

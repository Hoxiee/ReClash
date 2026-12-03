import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/views/about.dart';

Widget preview() => const AboutView();

Future<void> previewSetUp() async {
  globalState.packageInfo = PackageInfo(
    appName: 'RainClash',
    packageName: 'com.rainclash',
    version: '1.0.0',
    buildNumber: '1',
  );
}

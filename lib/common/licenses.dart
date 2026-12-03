import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _appLicenses = {
  'RainClash': 'assets/data/licenses/RainClash-GPL3.txt',
  'mihomo (RainClash core)': 'assets/data/licenses/mihomo-GPL3.txt',
  'JetBrains Mono': 'assets/data/licenses/JetBrainsMono-OFL.txt',
  'Twemoji Mozilla': 'assets/data/licenses/Twemoji.Mozilla-LICENSE.txt',
  'circle-flags': 'assets/images/flags/LICENSE.md',
};

/// Hand-bundled licenses appear on the license page only via this registration.
Future<void> registerAppLicenses() async {
  await Future.wait([
    for (final entry in _appLicenses.entries)
      rootBundle.loadString(entry.value).then((text) {
        LicenseRegistry.addLicense(
          () => Stream.value(LicenseEntryWithLineBreaks([entry.key], text)),
        );
      }),
  ]);
}

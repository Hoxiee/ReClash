import 'dart:io';

const _generatedMaterialImport = "import 'package:flutter/material.dart';";
const _appMaterialImport = "import 'package:material_ui/material_ui.dart';";

/// Points generated localization files at the app's Material package.
int fixGeneratedL10nImports(Directory root) {
  final directory = Directory(
    '${root.path}${Platform.pathSeparator}lib${Platform.pathSeparator}l10n',
  );
  if (!directory.existsSync()) return 0;
  var changed = 0;
  for (final entity in directory.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final source = entity.readAsStringSync();
    if (!source.contains(_generatedMaterialImport)) continue;
    entity.writeAsStringSync(
      source.replaceAll(_generatedMaterialImport, _appMaterialImport),
    );
    changed++;
  }
  return changed;
}

Future<void> main() async {
  fixGeneratedL10nImports(Directory.current);
}

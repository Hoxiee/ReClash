import 'dart:io';

import 'package:drift/drift.dart';
import 'package:rainclash/common/app_data.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/common/web_dashboard/dashboard.dart';
import 'package:rainclash/database/database.dart' as db;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';

import '../helpers/app_paths.dart';
import '../helpers/preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;

  setUpAll(() async {
    home = Directory.systemTemp.createTempSync('rainclash-app-data-');
    await useAppPaths(home);
  });

  tearDownAll(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  test('clears what a startup failure left behind without the Core', () async {
    await mockPreferences();
    await preferences.setVersion(7);
    final databaseFile = File(await appPath.databasePath)
      ..writeAsStringSync('not a database');
    final profilesDir = Directory(join(await appPath.profilesPath, '1'))
      ..createSync(recursive: true);
    final broken = db.Database(
      LazyDatabase(() async => throw const FileSystemException('corrupt')),
    );
    final previous = db.database;
    db.database = broken;
    addTearDown(() => db.database = previous);
    await expectLater(broken.profilesDao.query().get(), throwsA(anything));

    final dashboard = Directory(join(home.path, webDashboardDirectoryName))
      ..createSync();
    File(join(dashboard.path, 'index.html')).writeAsStringSync('dashboard');
    final work = Directory(join(home.path, webDashboardWorkDirectoryName))
      ..createSync();
    File(join(work.path, 'download')).writeAsStringSync('partial');
    final unrelated = File(join(home.path, 'keep'))..writeAsStringSync('keep');

    await clearAppData();

    expect(dashboard.existsSync(), isFalse);
    expect(work.existsSync(), isFalse);
    expect(unrelated.readAsStringSync(), 'keep');

    expect(await preferences.getVersion(), 0);
    expect(
      databaseFile.existsSync(),
      isFalse,
      reason:
          'a database that failed to open rethrows from close, and it is '
          'the file most likely to be why startup failed',
    );
    expect(profilesDir.parent.existsSync(), isFalse);
  });
  test(
    'full reset removes local data but keeps nested backup archives',
    () async {
      await mockPreferences();
      final previous = db.database;
      db.database = db.Database(
        LazyDatabase(() async => throw const FileSystemException('corrupt')),
      );
      addTearDown(() => db.database = previous);
      final files = [
        'config.yaml',
        'database.sqlite-wal',
        'database.sqlite-shm',
        'scripts/1.js',
        'wallpapers/image.png',
        'providers/rules/cache',
        'inputs/temp',
        'dashboard/index.html',
        'identity.json',
      ];
      for (final path in files) {
        final file = File(join(home.path, path));
        await file.parent.create(recursive: true);
        await file.writeAsString('private data');
      }
      final backup = File(join(home.path, 'backups', 'RainClash_backup.ZIP'));
      await backup.parent.create(recursive: true);
      await backup.writeAsString('backup archive');
      final outside = await Directory.systemTemp.createTemp(
        'rainclash-reset-outside-',
      );
      addTearDown(() => outside.delete(recursive: true));
      final outsideFile = File(join(outside.path, 'untouched'));
      await outsideFile.writeAsString('keep');
      await Link(join(home.path, 'outside')).create(outside.path);

      await clearAppData(all: true);
      await preferences.setVersion(42);
      await preferences.savePinnedTools(['backup']);

      for (final path in files) {
        expect(File(join(home.path, path)).existsSync(), isFalse, reason: path);
      }
      expect(backup.readAsStringSync(), 'backup archive');
      expect(outsideFile.readAsStringSync(), 'keep');
      expect(await preferences.getVersion(), 0);
      expect(await preferences.getPinnedTools(), isEmpty);
    },
  );
}

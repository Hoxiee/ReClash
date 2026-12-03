import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:drift/native.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/common/migration.dart';
import 'package:rainclash/database/database.dart' as db;
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/subscriptions/compatibility/clients.dart';
import 'package:rainclash/subscriptions/metadata/metadata.dart';
import 'package:rainclash/subscriptions/metadata/preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../helpers/app_paths.dart';

/// The public entry points hand their work to a background isolate, which
/// cannot reach the mocked platform channels, so the tests drive the worker
/// functions the isolate calls. Those take every path as an argument, so each
/// test runs against its own temporary tree.
void main() {
  late Directory root;

  setUpAll(() async {
    root = Directory.systemTemp.createTempSync('backup_task_test');
    // File.copy does not create parent directories; in production these are the
    // already-existing temp and cache dirs the platform hands out.
    Directory(join(root.path, 'tmp')).createSync(recursive: true);
    Directory(join(root.path, 'archive')).createSync(recursive: true);
    await useAppPaths(root);
  });

  tearDownAll(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  Directory makeDir(String name) =>
      Directory(join(root.path, name, uniqueId))..createSync(recursive: true);

  File writeFile(String path, String content) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  group('shakeOrphanFiles', () {
    test('reports only the files whose name is not a live id', () {
      final profiles = makeDir('profiles');
      final scripts = makeDir('scripts');
      final providers = makeDir('providers');
      writeFile(join(profiles.path, '1.yaml'), 'keep');
      writeFile(join(profiles.path, '2.yaml'), 'drop');
      writeFile(join(scripts.path, '10.js'), 'keep');
      writeFile(join(scripts.path, '20.js'), 'drop');
      writeFile(join(providers.path, '1', 'proxies', 'abc'), 'keep');
      writeFile(join(providers.path, '2', 'proxies', 'abc'), 'drop');

      final orphans = shakeOrphanFiles(
        profileIds: [1],
        scriptIds: [10],
        profilesDirPath: profiles.path,
        providersDirPath: providers.path,
        scriptsDirPath: scripts.path,
        providerFileNames: const [],
        providerCacheDirPath: join(root.path, 'missing'),
      );

      expect(orphans.map(basename), unorderedEquals(['2.yaml', '20.js', '2']));
      expect(
        orphans.singleWhere((path) => basename(path) == '2'),
        join(providers.path, '2'),
      );
    });

    test('reports the whole provider directory a dead profile left behind', () {
      final providers = makeDir('providers');
      writeFile(join(providers.path, '3', 'proxies', 'abc'), 'drop');
      writeFile(join(providers.path, '3', 'rules', 'def'), 'drop');
      writeFile(join(providers.path, 'stray'), 'drop');

      final orphans = shakeOrphanFiles(
        profileIds: const [],
        scriptIds: const [],
        profilesDirPath: join(root.path, 'missing'),
        providersDirPath: providers.path,
        scriptsDirPath: join(root.path, 'missing'),
        providerFileNames: const [],
        providerCacheDirPath: join(root.path, 'missing'),
      );

      expect(
        orphans,
        unorderedEquals([
          join(providers.path, '3'),
          join(providers.path, 'stray'),
        ]),
      );
    });

    test('treats an unparsable file name as an orphan', () {
      final profiles = makeDir('profiles');
      writeFile(join(profiles.path, 'stray.yaml'), 'drop');

      final orphans = shakeOrphanFiles(
        profileIds: [1],
        scriptIds: const [],
        profilesDirPath: profiles.path,
        providersDirPath: join(root.path, 'missing'),
        scriptsDirPath: join(root.path, 'missing'),
        providerFileNames: const [],
        providerCacheDirPath: join(root.path, 'missing'),
      );

      expect(orphans.map(basename), ['stray.yaml']);
    });

    test('does not descend into the nested providers folder', () {
      final profiles = makeDir('profiles');
      final nested = Directory(join(profiles.path, 'providers'))
        ..createSync(recursive: true);
      writeFile(join(nested.path, '99.yaml'), 'not scanned here');

      final orphans = shakeOrphanFiles(
        profileIds: [1],
        scriptIds: const [],
        profilesDirPath: profiles.path,
        providersDirPath: join(root.path, 'missing'),
        scriptsDirPath: join(root.path, 'missing'),
        providerFileNames: const [],
        providerCacheDirPath: join(root.path, 'missing'),
      );

      expect(orphans, isEmpty);
    });

    test('reports a provider cache file no row names any more', () {
      final cache = makeDir('provider_cache');
      writeFile(join(cache.path, 'rules', 'live'), 'keep');
      writeFile(join(cache.path, 'rules', 'stale'), 'drop');

      final orphans = shakeOrphanFiles(
        profileIds: const [],
        scriptIds: const [],
        providerFileNames: const ['live'],
        profilesDirPath: join(root.path, 'missing'),
        providersDirPath: join(root.path, 'missing'),
        providerCacheDirPath: cache.path,
        scriptsDirPath: join(root.path, 'missing'),
      );

      expect(orphans, [join(cache.path, 'rules', 'stale')]);
    });

    test('ignores directories that do not exist', () {
      expect(
        shakeOrphanFiles(
          profileIds: const [],
          scriptIds: const [],
          profilesDirPath: join(root.path, 'nope'),
          providersDirPath: join(root.path, 'nope'),
          scriptsDirPath: join(root.path, 'nope'),
          providerFileNames: const [],
          providerCacheDirPath: join(root.path, 'missing'),
        ),
        isEmpty,
      );
    });
  });

  group('migrateLegacyConfig', () {
    late Directory source;
    late Directory target;

    setUp(() {
      source = makeDir('legacy_source');
      target = makeDir('legacy_target');
    });

    Map<String, Object?> legacyConfig({
      List<Object?> scripts = const [],
      List<Object?> rules = const [],
      List<Object?> profiles = const [],
      Map<String, Object?> extra = const {},
    }) => {'scripts': scripts, 'rules': rules, 'profiles': profiles, ...extra};

    test(
      'rewrites script ids and writes the content into the target',
      () async {
        final data = await migrateLegacyConfig(
          configMap: legacyConfig(
            scripts: [
              {'id': 'script-a', 'label': 'A', 'content': 'export default 1;'},
            ],
          ),
          sourcePath: source.path,
          targetPath: target.path,
        );

        final script = data.scripts.single;
        expect(script.label, 'A');
        expect(
          File(
            join(target.path, 'scripts', '${script.id}.js'),
          ).readAsStringSync(),
          'export default 1;',
        );
      },
    );

    test('mints the same ids when a failed migration reruns', () async {
      final configMap = legacyConfig(
        scripts: [
          {'id': 'same', 'label': 'S', 'content': 'body'},
        ],
        rules: [
          <String, Object?>{
            'id': 'same-rule',
            'value': 'DOMAIN,example.com,DIRECT',
          },
        ],
        profiles: [
          <String, Object?>{'id': 'same-profile', 'autoUpdateDuration': 0},
        ],
      );
      final first = await migrateLegacyConfig(
        configMap: configMap,
        sourcePath: source.path,
        targetPath: target.path,
      );
      final second = await migrateLegacyConfig(
        configMap: legacyConfig(
          scripts: [
            {'id': 'same', 'label': 'S', 'content': 'body'},
          ],
          rules: [
            <String, Object?>{
              'id': 'same-rule',
              'value': 'DOMAIN,example.com,DIRECT',
            },
          ],
          profiles: [
            <String, Object?>{'id': 'same-profile', 'autoUpdateDuration': 0},
          ],
        ),
        sourcePath: source.path,
        targetPath: target.path,
      );

      expect(second.scripts.single.id, first.scripts.single.id);
      expect(second.rules.single.id, first.rules.single.id);
      expect(second.profiles.single.id, first.profiles.single.id);
    });

    test('skips a script entry that is missing a required field', () async {
      final data = await migrateLegacyConfig(
        configMap: legacyConfig(
          scripts: [
            {'id': 'no-content', 'label': 'A'},
            {'id': 'ok', 'label': 'B', 'content': 'body'},
          ],
        ),
        sourcePath: source.path,
        targetPath: target.path,
      );

      expect(data.scripts.map((item) => item.label), ['B']);
    });

    test('falls back to scriptProps when the scripts list is empty', () async {
      final data = await migrateLegacyConfig(
        configMap: legacyConfig(
          extra: {
            'scriptProps': {
              'scripts': [
                {'id': 'nested', 'label': 'Nested', 'content': 'body'},
              ],
            },
          },
        ),
        sourcePath: source.path,
        targetPath: target.path,
      );

      expect(data.scripts.map((item) => item.label), ['Nested']);
    });

    test('copies the profile file under its new id', () async {
      writeFile(join(source.path, 'profiles', 'old-1.yaml'), 'proxies: []');

      final data = await migrateLegacyConfig(
        configMap: legacyConfig(
          profiles: [
            {'id': 'old-1', 'label': 'Legacy', 'autoUpdateDuration': 0},
          ],
        ),
        sourcePath: source.path,
        targetPath: target.path,
      );

      final profile = data.profiles.single;
      expect(profile.label, 'Legacy');
      expect(
        File(
          join(target.path, 'profiles', '${profile.id}.yaml'),
        ).readAsStringSync(),
        'proxies: []',
      );
    });

    test('links added rules to the profile that declared them', () async {
      writeFile(join(source.path, 'profiles', 'p1.yaml'), '');

      final data = await migrateLegacyConfig(
        configMap: legacyConfig(
          profiles: [
            {
              'id': 'p1',
              'autoUpdateDuration': 0,
              'overwrite': {
                'type': 'standard',
                'standardOverwrite': {
                  'addedRules': [
                    {'id': 'r1', 'value': 'DOMAIN,example.com,DIRECT'},
                  ],
                },
              },
            },
          ],
        ),
        sourcePath: source.path,
        targetPath: target.path,
      );

      final profile = data.profiles.single;
      final rule = data.rules.single;
      expect(rule.content, 'example.com');
      expect(rule.profileId, profile.id);
      expect(profile.type, ProfileType.file);
      expect(data.disabledRules, isEmpty);
    });

    test(
      'keeps a disabled rule only for a rule id it has already seen',
      () async {
        writeFile(join(source.path, 'profiles', 'p1.yaml'), '');

        final data = await migrateLegacyConfig(
          configMap: legacyConfig(
            profiles: [
              {
                'id': 'p1',
                'autoUpdateDuration': 0,
                'overwrite': {
                  'type': 'standard',
                  'standardOverwrite': {
                    'addedRules': [
                      {'id': 'r1', 'value': 'DOMAIN,example.com,DIRECT'},
                    ],
                    'disabledRuleIds': ['r1', 'never-seen'],
                  },
                },
              },
            ],
          ),
          sourcePath: source.path,
          targetPath: target.path,
        );

        expect(data.disabledRules, [
          DisabledRule(
            profileId: data.profiles.single.id,
            ruleId: data.rules.single.id,
          ),
        ]);
      },
    );

    test('gives a profile with a url the url type', () async {
      writeFile(join(source.path, 'profiles', 'p1.yaml'), '');

      final data = await migrateLegacyConfig(
        configMap: legacyConfig(
          profiles: [
            {
              'id': 'p1',
              'url': 'https://example.com/sub',
              'autoUpdateDuration': 0,
            },
          ],
        ),
        sourcePath: source.path,
        targetPath: target.path,
      );

      expect(data.profiles.single.type, ProfileType.url);
    });

    test('points the profile at its remapped script id', () async {
      writeFile(join(source.path, 'profiles', 'p1.yaml'), '');

      final data = await migrateLegacyConfig(
        configMap: legacyConfig(
          scripts: [
            {'id': 's1', 'label': 'S', 'content': 'body'},
          ],
          profiles: [
            {
              'id': 'p1',
              'autoUpdateDuration': 0,
              'overwrite': {
                'type': 'script',
                'scriptOverwrite': {'scriptId': 's1'},
              },
            },
          ],
        ),
        sourcePath: source.path,
        targetPath: target.path,
      );

      expect(data.profiles.single.scriptId, data.scripts.single.id);
      expect(data.profiles.single.extendType, ExtendType.script);
    });

    test('falls a custom overwrite back to a standard one', () async {
      writeFile(join(source.path, 'profiles', 'p1.yaml'), '');

      final data = await migrateLegacyConfig(
        configMap: legacyConfig(
          profiles: [
            {
              'id': 'p1',
              'autoUpdateDuration': 0,
              'overwrite': {'type': 'custom'},
            },
          ],
        ),
        sourcePath: source.path,
        targetPath: target.path,
      );

      expect(data.profiles.single.extendType, ExtendType.standard);
    });

    test('remaps currentProfileId and nulls it when there is none', () async {
      writeFile(join(source.path, 'profiles', 'p1.yaml'), '');
      final configMap = legacyConfig(
        profiles: [
          {'id': 'p1', 'autoUpdateDuration': 0},
        ],
        extra: {'currentProfileId': 'p1'},
      );

      final data = await migrateLegacyConfig(
        configMap: configMap,
        sourcePath: source.path,
        targetPath: target.path,
      );

      expect(data.configMap?['currentProfileId'], data.profiles.single.id);

      final without = await migrateLegacyConfig(
        configMap: legacyConfig(),
        sourcePath: source.path,
        targetPath: target.path,
      );
      expect(without.configMap?['currentProfileId'], isNull);
    });

    test('renames the config keys the current schema expects', () async {
      final data = await migrateLegacyConfig(
        configMap: legacyConfig(
          extra: {
            'accessControl': <String, Object?>{'acceptList': <String>[]},
            'isAccessControl': true,
            'vpnProps': <String, Object?>{},
            'dav': {'uri': 'https://dav.example'},
            'appSetting': {'recoveryStrategy': 'compatible'},
            'proxiesStyle': {'cardType': 'expand'},
          },
        ),
        sourcePath: source.path,
        targetPath: target.path,
      );

      final configMap = data.configMap!;
      final vpnProps = configMap['vpnProps']! as Map;
      expect((vpnProps['accessControl'] as Map)['enable'], isTrue);
      expect(vpnProps['accessControlProps'], vpnProps['accessControl']);
      expect((configMap['davProps'] as Map)['uri'], 'https://dav.example');
      expect(
        (configMap['appSettingProps'] as Map)['restoreStrategy'],
        'compatible',
      );
      expect(configMap['proxiesStyleProps'], configMap['proxiesStyle']);
    });

    test('skips a profile entry without an id', () async {
      final data = await migrateLegacyConfig(
        configMap: legacyConfig(
          profiles: [
            {'label': 'no id', 'autoUpdateDuration': 0},
          ],
        ),
        sourcePath: source.path,
        targetPath: target.path,
      );

      expect(data.profiles, isEmpty);
    });
  });

  group('backup and restore', () {
    const localProvider = ClashProvider(
      id: 4,
      label: 'Local rules',
      behavior: RuleProviderBehavior.classical,
      format: RuleProviderFormat.yaml,
    );
    late Directory home;
    late Directory staging;
    late String databasePath;

    setUp(() async {
      home = makeDir('home');
      staging = makeDir('staging');
      databasePath = join(home.path, 'database.sqlite');
    });

    Future<void> seedDatabase({
      Profile? profile,
      ClashProvider? provider,
    }) async {
      final database = db.Database(NativeDatabase(File(databasePath)));
      await database.profilesDao.putAll([
        (profile ??
                const Profile(
                  id: 1,
                  label: 'Backed up',
                  autoUpdateDuration: Duration.zero,
                ))
            .toCompanion(),
      ]);
      await database.scriptsDao.setAll([
        Script(id: 2, label: 'Script', lastUpdateTime: DateTime(2026)),
      ]);
      await database.rulesDao.putRule(
        const Rule(id: 3, content: 'example.com', order: 'a'),
        profileId: 1,
      );
      await database.clashProvidersDao.putAll([
        (provider ?? localProvider).toCompanion(),
      ]);
      await database.close();
    }

    Future<String> backup({
      Map<String, Object?> configMap = const {'version': 1},
      List<String>? entries,
    }) async {
      entries ??= BackupEntries.of(
        profileIds: const [1],
        scriptIds: const [2],
        providers: const [localProvider],
      );
      final archivePath = join(root.path, 'archive', '$uniqueId.zip');
      await writeBackupArchive(
        archivePath: archivePath,
        configMap: configMap,
        databaseSnapshotPath: databasePath,
        homeDirPath: home.path,
        entries: entries,
      );
      return archivePath;
    }

    Future<String> zipOf(Map<String, List<int>> files) async {
      final archivePath = join(root.path, 'archive', '$uniqueId.zip');
      final encoder = ZipFileEncoder()..create(archivePath);
      for (final MapEntry(:key, :value) in files.entries) {
        encoder.addArchiveFile(ArchiveFile.bytes(key, value));
      }
      await encoder.close();
      return archivePath;
    }

    Future<MigrationData> restore(String archivePath) {
      return readBackupArchive(
        archivePath: archivePath,
        stagingDirPath: staging.path,
      );
    }

    Matcher failsWith(BackupFailure failure) => throwsA(
      isA<BackupException>().having(
        (error) => error.failure,
        'failure',
        failure,
      ),
    );

    test('the archive carries the database, the config and only the listed '
        'files', () async {
      await seedDatabase();
      writeFile(join(home.path, 'profiles', '1.yaml'), 'proxies: []');
      writeFile(join(home.path, 'profiles', '9.yaml'), 'not listed');
      writeFile(join(home.path, 'scripts', '2.js'), 'body');

      final archivePath = await backup();

      final names = ZipDecoder()
          .decodeStream(InputFileStream(archivePath))
          .files
          .map((file) => file.name)
          .toSet();
      expect(names, {
        backupDatabaseName,
        configJsonName,
        'profiles/1.yaml',
        'scripts/2.js',
      });
    });

    test('restoring returns the rows and stages the files', () async {
      await seedDatabase();
      writeFile(join(home.path, 'profiles', '1.yaml'), 'proxies: []');
      writeFile(join(home.path, 'scripts', '2.js'), 'body');
      writeFile(
        join(home.path, 'providers', 'rules', localProvider.fileName),
        'payload: []',
      );
      final archivePath = await backup();

      final data = await restore(archivePath);

      expect(data.profiles.single.label, 'Backed up');
      expect(data.scripts.single.label, 'Script');
      expect(data.rules.single.content, 'example.com');
      expect(data.rules.single.profileId, 1);
      expect(data.clashProviders.single.label, 'Local rules');
      expect(data.configMap?['version'], 1);
      expect(
        BackupEntries.ofData(data)
            .map((entry) => File(BackupEntries.resolve(staging.path, entry)))
            .where((file) => file.existsSync())
            .map((file) => file.readAsStringSync()),
        ['proxies: []', 'body', 'payload: []'],
      );
    });

    test(
      'portable archives round-trip subscription data but omit device identity',
      () async {
        const provider = ClashProvider(
          id: 4,
          label: 'Remote rules',
          url: 'https://rules.example/list',
          headers: {'authorization': 'Bearer fake-rule-provider-header'},
          behavior: RuleProviderBehavior.classical,
          format: RuleProviderFormat.yaml,
        );
        const preferences = SubscriptionPreferences(
          headers: {'x-fake-subscription': 'fake-subscription-header'},
          intervalOverride: false,
          trustedOrigins: ['https://consent.example'],
          client: SubscriptionClientSettings(
            preset: SubscriptionClientPreset.custom,
            customUserAgent: 'FakePortableClient/1.0',
          ),
        );
        final snapshot = SubscriptionSnapshot(
          metadata: const SubscriptionMetadata({
            'account.title': 'Fake account',
            'subscription.total': 9000,
            'subscription.upload': 100,
            'subscription.download': 200,
            'subscription.unlimited': false,
          }),
          receivedAt: DateTime.utc(2026, 1, 2, 3, 4),
          stale: true,
          staleFields: const ['subscription.upload'],
          warnings: const ['fake snapshot warning'],
        );
        await seedDatabase(
          profile: Profile(
            id: 1,
            type: ProfileType.url,
            label: 'Portable subscription',
            url: 'https://subscription.example/fake',
            autoUpdateDuration: const Duration(hours: 6),
            subscriptionPreferences: preferences,
            subscriptionSnapshot: snapshot,
          ),
          provider: provider,
        );

        final identityFile = File(join(root.path, 'subscription-device.json'));
        await identityFile.writeAsString(
          json.encode({
            'version': 1,
            'identity': {
              'hwid': '0123456789abcdef0123456789abcdef',
              'source': 'fake-system-source-marker',
              'os': 'FakeOS',
              'osVersion': '0.0-test',
              'model': 'FakeModel',
            },
            'consents': [
              {
                'profileId': 1,
                'origin': 'https://consent.example',
                'sendDetails': true,
              },
            ],
          }),
        );

        final archivePath = await backup(
          configMap: const {
            'version': 1,
            'settings': {'portable': true},
          },
          entries: BackupEntries.of(
            profileIds: const [1],
            scriptIds: const [],
            providers: const [provider],
          ),
        );
        final archive = ZipDecoder().decodeStream(InputFileStream(archivePath));
        final names = archive.files.map((file) => file.name).toSet();
        expect(names, {backupDatabaseName, configJsonName});
        expect(names, isNot(contains('subscription-device.json')));
        final configContents = utf8.decode(
          archive.files
                  .singleWhere((file) => file.name == configJsonName)
                  .content
              as List<int>,
        );
        final databaseContents = utf8.decode(
          archive.files
                  .singleWhere((file) => file.name == backupDatabaseName)
                  .content
              as List<int>,
          allowMalformed: true,
        );
        expect(configContents, isNot(contains('fake-system-source-marker')));
        expect(
          configContents,
          isNot(contains('0123456789abcdef0123456789abcdef')),
        );
        expect(databaseContents, isNot(contains('fake-system-source-marker')));
        expect(
          databaseContents,
          isNot(contains('0123456789abcdef0123456789abcdef')),
        );
        expect(databaseContents, isNot(contains('FakeModel')));
        expect(databaseContents, isNot(contains('sendDetails')));

        final restored = await restore(archivePath);
        final restoredProfile = restored.profiles.single;
        expect(
          restoredProfile.subscriptionPreferences.toJson(),
          preferences.toJson(),
        );
        expect(
          restoredProfile.subscriptionSnapshot?.toJson(),
          snapshot.toJson(),
        );
        expect(restored.clashProviders.single.headers, provider.headers);
        expect(restored.configMap, {
          'version': 1,
          'settings': {'portable': true},
        });
        expect(
          identityFile.readAsStringSync(),
          contains('fake-system-source-marker'),
        );
        expect(
          File(join(staging.path, 'subscription-device.json')).existsSync(),
          isFalse,
        );
      },
    );

    test('a version 0 archive goes through the legacy migration', () async {
      await seedDatabase();
      writeFile(join(home.path, 'profiles', 'legacy.yaml'), 'proxies: []');
      final archivePath = await backup(
        configMap: {
          'version': 0,
          'profiles': [
            {'id': 'legacy', 'label': 'Old', 'autoUpdateDuration': 0},
          ],
        },
        entries: const ['profiles/legacy.yaml'],
      );

      final data = await restore(archivePath);

      final profile = data.profiles.single;
      expect(profile.label, 'Old');
      expect(
        profile.id,
        isNot(0),
        reason: 'the legacy string id must be replaced by a snowflake id',
      );
      expect(
        File(
          BackupEntries.resolve(
            staging.path,
            BackupEntries.profile(profile.id),
          ),
        ).readAsStringSync(),
        'proxies: []',
      );
    });

    for (final prefix in ['../../', '..\\..\\', '../..\\']) {
      for (final existing in [true, false]) {
        test(
          'rejects legacy traversal $prefix with existing target $existing',
          () async {
            final name = 'sensitive-$uniqueId';
            final outside = File(join(staging.parent.path, '$name.yaml'));
            if (existing) outside.writeAsStringSync('outside-secret');
            final archivePath = await zipOf({
              configJsonName: utf8.encode(
                jsonEncode({
                  'version': 0,
                  'profiles': [
                    {
                      'id': '$prefix$name',
                      'label': 'Untrusted',
                      'autoUpdateDuration': 0,
                    },
                  ],
                }),
              ),
              'profiles/placeholder.yaml': utf8.encode('proxies: []'),
            });

            await expectLater(
              restore(archivePath),
              failsWith(BackupFailure.invalid),
            );

            expect(outside.existsSync(), existing);
            if (existing) {
              expect(outside.readAsStringSync(), 'outside-secret');
            }
            expect(
              Directory(join(staging.path, 'profiles'))
                  .listSync()
                  .whereType<File>()
                  .map((file) => file.readAsStringSync()),
              ['proxies: []'],
            );
          },
        );
      }
    }

    test('ignores ZIP symlinks without decoding their payload', () async {
      final archive = Archive()
        ..addFile(
          ArchiveFile.string('profiles/link.yaml', '../../outside')
            ..mode = 0xa1ff,
        )
        ..addFile(ArchiveFile.string(configJsonName, '{"version":1}'))
        ..addFile(ArchiveFile.string('profiles/1.yaml', 'proxies: []'));
      final bytes = ZipEncoder().encodeBytes(archive);
      final directory = ZipDirectory()..read(InputMemoryStream(bytes));
      final data = ByteData.sublistView(bytes);
      data.setUint16(
        directory.centralDirectoryOffset + 4,
        (3 << 8) | 20,
        Endian.little,
      );
      final offset = directory.fileHeaders.first.localHeaderOffset;
      final contentOffset =
          offset +
          30 +
          data.getUint16(offset + 26, Endian.little) +
          data.getUint16(offset + 28, Endian.little);
      bytes[contentOffset] = 0x07;
      final archivePath = join(root.path, 'archive', '$uniqueId.zip');
      File(archivePath).writeAsBytesSync(bytes);

      final restored = await restore(archivePath);

      expect(restored.configMap?['version'], 1);
      expect(
        File(join(staging.path, 'profiles', '1.yaml')).readAsStringSync(),
        'proxies: []',
      );
      expect(
        FileSystemEntity.typeSync(
          join(staging.path, 'profiles', 'link.yaml'),
          followLinks: false,
        ),
        FileSystemEntityType.notFound,
      );
    });

    test('rejects corrupted stored ZIP data', () async {
      final payload = utf8.encode('proxies: []');
      final archive = Archive()
        ..addFile(ArchiveFile.string(configJsonName, '{"version":1}'))
        ..addFile(
          ArchiveFile.noCompress('profiles/1.yaml', payload.length, payload),
        );
      final bytes = ZipEncoder().encodeBytes(archive);
      final directory = ZipDirectory()..read(InputMemoryStream(bytes));
      final offset = directory.fileHeaders.last.localHeaderOffset;
      final data = ByteData.sublistView(bytes);
      final contentOffset =
          offset +
          30 +
          data.getUint16(offset + 26, Endian.little) +
          data.getUint16(offset + 28, Endian.little);
      bytes[contentOffset] ^= 1;
      final archivePath = join(root.path, 'archive', '$uniqueId.zip');
      File(archivePath).writeAsBytesSync(bytes);

      await expectLater(restore(archivePath), failsWith(BackupFailure.invalid));

      expect(File(archivePath).readAsBytesSync(), bytes);
    });

    for (final header in ['local', 'central']) {
      test('rejects a corrupt ZIP $header CRC', () async {
        final archive = Archive()
          ..addFile(ArchiveFile.string(configJsonName, '{"version":1}'));
        final bytes = ZipEncoder().encodeBytes(archive);
        final directory = ZipDirectory()..read(InputMemoryStream(bytes));
        final crcOffset = header == 'local'
            ? directory.fileHeaders.single.localHeaderOffset + 14
            : directory.centralDirectoryOffset + 16;
        final data = ByteData.sublistView(bytes);
        data.setUint32(
          crcOffset,
          data.getUint32(crcOffset, Endian.little) ^ 1,
          Endian.little,
        );
        final archivePath = join(root.path, 'archive', '$uniqueId.zip');
        File(archivePath).writeAsBytesSync(bytes);

        await expectLater(
          restore(archivePath),
          failsWith(BackupFailure.invalid),
        );
      });
    }

    test('validates stored and compressed CRC across output chunks', () async {
      final payload = Uint8List.fromList(
        List.generate(2 * 1024 * 1024 + 31, (index) => index % 251),
      );
      final archive = Archive()
        ..addFile(ArchiveFile.string(configJsonName, '{"version":1}'))
        ..addFile(ArchiveFile.bytes('profiles/1.yaml', payload))
        ..addFile(
          ArchiveFile.noCompress('profiles/2.yaml', payload.length, payload),
        );
      final archivePath = join(root.path, 'archive', '$uniqueId.zip');
      File(archivePath).writeAsBytesSync(ZipEncoder().encodeBytes(archive));

      await restore(archivePath);

      for (final id in [1, 2]) {
        expect(
          File(join(staging.path, 'profiles', '$id.yaml')).readAsBytesSync(),
          payload,
        );
      }
    });

    test(
      'an entry that climbs out of the staging directory is dropped',
      () async {
        final archivePath = await zipOf({
          configJsonName: utf8.encode(json.encode({'version': 1})),
          '../escaped.txt': utf8.encode('outside'),
        });

        await restore(archivePath);

        expect(
          File(join(staging.parent.path, 'escaped.txt')).existsSync(),
          isFalse,
        );
      },
    );

    test('an archive without a config document is rejected', () async {
      final archivePath = await zipOf({'unrelated.txt': utf8.encode('x')});

      await expectLater(restore(archivePath), failsWith(BackupFailure.invalid));
    });

    test('a file that is not a zip archive is rejected', () async {
      final archivePath = writeFile(
        join(root.path, 'archive', '$uniqueId.zip'),
        'not a zip',
      ).path;

      await expectLater(restore(archivePath), failsWith(BackupFailure.invalid));
    });

    test('a config from a newer data version is rejected', () async {
      final archivePath = await zipOf({
        configJsonName: utf8.encode(
          json.encode({'version': Migration.currentVersion + 1}),
        ),
      });

      await expectLater(
        restore(archivePath),
        failsWith(BackupFailure.newerVersion),
      );
    });

    test(
      'imports a FlClash v0.9.2 schema 21 archive without changing its source',
      () async {
        await seedDatabase();
        final source = sqlite.sqlite3.open(databasePath);
        source.execute(
          'ALTER TABLE profiles DROP COLUMN subscription_preferences',
        );
        source.execute(
          'ALTER TABLE profiles DROP COLUMN subscription_snapshot',
        );
        source.execute(
          'ALTER TABLE clash_providers DROP COLUMN request_headers',
        );
        source.execute('PRAGMA user_version = 21');
        source.close();
        final archivePath = await backup();
        final before = await File(archivePath).readAsBytes();
        final data = await restore(archivePath);
        expect(data.profiles.single.label, 'Backed up');
        expect(data.profiles.single.subscriptionSnapshot, isNull);
        expect(data.clashProviders.single.label, 'Local rules');
        expect(data.clashProviders.single.headers, isEmpty);
        expect(data.scripts.single.label, 'Script');
        expect(data.rules.single.content, 'example.com');
        expect(await File(archivePath).readAsBytes(), before);
        final original = sqlite.sqlite3.open(databasePath);
        expect(
          original.select('PRAGMA user_version').single['user_version'],
          21,
        );
        original.close();
      },
    );

    test('a database from a newer schema is rejected', () async {
      await seedDatabase();
      final raw = db.Database(NativeDatabase(File(databasePath)));
      await raw.customStatement(
        'PRAGMA user_version = ${raw.schemaVersion + 1}',
      );
      await raw.close();
      final archivePath = await backup();

      await expectLater(
        restore(archivePath),
        failsWith(BackupFailure.newerVersion),
      );
    });

    test('an archive without a database yields just the config', () async {
      final archivePath = await zipOf({
        configJsonName: utf8.encode(json.encode({'version': 1})),
      });

      final data = await restore(archivePath);

      expect(data.configMap?['version'], 1);
      expect(data.profiles, isEmpty);
      expect(data.scripts, isEmpty);
    });
  });
}

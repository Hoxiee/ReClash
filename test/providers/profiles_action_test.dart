import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/core/controller.dart';
import 'package:rainclash/core/desktop/model.dart';
import 'package:rainclash/core/interface.dart';
import 'package:rainclash/subscriptions/compatibility/clients.dart';
import 'package:rainclash/subscriptions/compatibility/import_review.dart';
import 'package:rainclash/subscriptions/transport/transport.dart';
import 'package:rainclash/subscriptions/external_link.dart';
import 'package:rainclash/database/database.dart' as db;
import 'package:drift/native.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/l10n/l10n.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/action.dart';
import 'package:rainclash/providers/app.dart';
import 'package:rainclash/providers/core.dart';
import 'package:rainclash/providers/config.dart';
import 'package:rainclash/providers/database.dart';
import 'package:rainclash/providers/profile_brand.dart';
import 'package:rainclash/providers/state.dart';
import 'package:rainclash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yaml/yaml.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

class _ImportCoreAction extends CoreAction {
  final started = Completer<void>();
  final launch = Completer<CoreLifecycleResult>();
  bool initialized = false;

  @override
  Future<CoreLifecycleResult> startLifecycle() {
    started.complete();
    return launch.future;
  }

  @override
  Future<void> initCore() async {
    initialized = true;
  }
}

final class _PickedProfileFile extends PlatformFile {
  _PickedProfileFile(this.file);

  final File file;

  @override
  String get name => file.uri.pathSegments.last;

  @override
  Uri get uri => file.uri;

  @override
  XFile get xFile => XFile(file.path);

  @override
  int lengthSync() => file.lengthSync();

  @override
  Future<int> length() => file.length();

  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() =>
      file.openRead().map(Uint8List.fromList);
}

class _ProfileFilePicker extends FilePickerPlatform {
  _ProfileFilePicker(this.file);

  final PlatformFile file;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => file;
}

class _ThrowingBrandAction extends ProfileBrandAction {
  @override
  Future<void> forget(int profileId) async {
    throw StateError('brand cleanup failed');
  }
}

class _ImportReviewObserver extends NavigatorObserver {
  final opened = Completer<void>();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null && !opened.isCompleted) opened.complete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late _MockCoreHandlerInterface core;
  late ProviderContainer container;

  setUpAll(() async {
    await AppLocalizations.load(const Locale('en'));
    globalState.packageInfo = PackageInfo(
      appName: 'RainClash',
      packageName: 'com.rainclash',
      version: '1.0.0',
      buildNumber: '1',
    );
    home = Directory.systemTemp.createTempSync('rainclash-profiles-action-');
    await useAppPaths(home);
  });

  tearDownAll(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  setUp(() {
    core = _MockCoreHandlerInterface();
    when(() => core.validateConfig(any())).thenAnswer((_) async => '');
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    addTearDown(container.dispose);
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    globalState.container = container;
  });

  test('deleting the current profile still selects the next one', () async {
    final first = Profile.normal(label: 'First').copyWith(id: 701);
    final second = Profile.normal(label: 'Second').copyWith(id: 702);
    final local = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([first, second])),
        profileBrandActionProvider.overrideWith(_ThrowingBrandAction.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    addTearDown(local.dispose);
    final selection = local.listen<int?>(
      currentProfileIdProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(selection.close);
    local.read(currentProfileIdProvider.notifier).value = first.id;

    await local.read(profilesActionProvider.notifier).deleteProfile(first.id);

    expect(local.read(profilesProvider), [second]);
    expect(local.read(currentProfileIdProvider), second.id);
  });

  void decodesTo(String link, List<Map<String, dynamic>> proxies) {
    when(
      () => core.decodeShareLinks([link]),
    ).thenAnswer((_) async => [proxies]);
  }

  Set<String> storedFiles() => {
    for (final entity in home.listSync(recursive: true, followLinks: false))
      if (entity is File) entity.path,
  };

  Future<void> pumpHost(
    WidgetTester tester, {
    Widget child = const SizedBox(),
  }) async {
    const size = Size(1200, 1000);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container.read(viewSizeProvider.notifier).value = size;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(withStatusManager: true, child: child),
      ),
    );
  }

  Future<List<Map>> savedProxies(Profile profile) async {
    final config = loadYaml(await (await profile.file).readAsString()) as Map;
    return [for (final proxy in config['proxies'] as List) proxy as Map];
  }

  group('imports while Core is stopped', () {
    late _ImportCoreAction startup;

    setUp(() {
      startup = _ImportCoreAction();
      container.dispose();
      container = ProviderContainer(
        overrides: [
          appSettingProvider.overrideWithBuild(
            (_, _) => const AppSettingProps(
              acceptedDisclaimerVersion: disclaimerVersion,
            ),
          ),
          profilesProvider.overrideWith(TestProfiles.new),
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          coreActionProvider.overrideWith(() => startup),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
    });

    void completeStartup() => startup.launch.complete(
      const CoreLifecycleResult(
        revision: 1,
        outcome: CoreLifecycleOutcome.applied,
      ),
    );

    test('subscription starts Core before download and validation', () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var downloads = 0;
      server.listen((request) async {
        downloads++;
        request.response.write(
          'proxies:\n  - name: Cold\n    type: ss\n'
          '    server: example.com\n    port: 443\n'
          '    cipher: aes-128-gcm\n    password: pass\n',
        );
        await request.response.close();
      });
      try {
        when(() => core.validateConfig(any())).thenAnswer((_) async {
          expect(startup.initialized, isTrue);
          return '';
        });
        final imported = container
            .read(profilesActionProvider.notifier)
            .importProfileFromLink(
              'http://127.0.0.1:${server.port}/profile.yaml',
              ageSecretKey: '',
            );
        await startup.started.future;
        expect(downloads, 0);
        verifyNever(() => core.validateConfig(any()));
        completeStartup();
        final profile = await imported;

        expect(downloads, 1);
        expect(profile.validationError, isEmpty);
        expect(container.read(profilesProvider).single, profile);
        expect(container.read(currentProfileIdProvider), profile.id);
        expect(container.read(isStartProvider), isFalse);
      } finally {
        await server.close(force: true);
        HttpOverrides.global = previousOverrides;
      }
    });

    test(
      'share link waits for initialization and selects its saved profile',
      () async {
        const link = 'ss://YWVzLTEyOC1nY206cGFzcw@example.com:443#Cold';
        decodesTo(link, [
          {
            'name': 'Cold',
            'type': 'ss',
            'server': 'example.com',
            'port': 443,
            'cipher': 'aes-128-gcm',
            'password': 'pass',
          },
        ]);
        when(() => core.validateConfig(any())).thenAnswer((_) async {
          expect(startup.initialized, isTrue);
          return '';
        });

        final imported = container
            .read(profilesActionProvider.notifier)
            .importProfileFromLink(link, ageSecretKey: '');
        await startup.started.future;
        expect(container.read(profilesProvider), isEmpty);
        verifyNever(() => core.decodeShareLinks(any()));
        completeStartup();
        final profile = await imported;

        expect(profile.validationError, isEmpty);
        expect(container.read(currentProfileIdProvider), profile.id);
        expect((await savedProxies(profile)).single['name'], 'Cold');
        expect(container.read(isStartProvider), isFalse);
      },
    );

    test('startup failure leaves no imported files or profile', () async {
      final before = storedFiles();
      final imported = container
          .read(profilesActionProvider.notifier)
          .importProfileData(utf8.encode('proxies: []'), name: 'Cold');
      final failed = expectLater(imported, throwsStateError);
      await startup.started.future;
      startup.launch.completeError(StateError('Core launch failed'));
      await failed;

      expect(container.read(profilesProvider), isEmpty);
      expect(storedFiles(), before);
      verifyNever(() => core.validateConfig(any()));
    });

    test('cancelling during startup prevents conversion and saving', () async {
      final before = storedFiles();
      final cancellation = SubscriptionCancellation();
      final imported = container
          .read(profilesActionProvider.notifier)
          .importProfileFromLink(
            'ss://YWVzLTEyOC1nY206cGFzcw@example.com:443#Cold',
            ageSecretKey: '',
            cancellation: cancellation,
          );
      final cancelled = expectLater(
        imported,
        throwsA(isA<SubscriptionUpdateCancelled>()),
      );
      await startup.started.future;
      cancellation.cancel();
      completeStartup();
      await cancelled;

      expect(container.read(profilesProvider), isEmpty);
      expect(storedFiles(), before);
      verifyNever(() => core.decodeShareLinks(any()));
      verifyNever(() => core.validateConfig(any()));
    });
  });

  group('addProfileFromLink with a share link', () {
    test('saves a file profile named after the proxy it holds', () async {
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(profile.url, isEmpty);
      expect(profile.label, 'HK');
      expect(await savedProxies(profile), [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);
      verify(() => core.validateConfig(any())).called(1);
    });

    test('names an unnamed proxy after its server', () async {
      const link = 'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388';
      decodesTo(link, [
        {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link, label: 'Mine');

      final profile = container.read(profilesProvider).single;
      expect(profile.label, 'Mine');
      expect((await savedProxies(profile)).single['name'], 'ss.example.com');
    });

    test('moves a proxy off a name mihomo reserves', () async {
      const link = 'trojan://pass@t.example.com:443#DIRECT';
      decodesTo(link, [
        {'name': 'DIRECT', 'type': 'trojan', 'server': 't.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect((await savedProxies(profile)).single['name'], 'DIRECT-01');
    });

    testWidgets('reports a link no proxy can be read from and adds nothing', (
      tester,
    ) async {
      const link = 'vmess://not-base64';
      decodesTo(link, const []);
      await pumpHost(tester);

      await tester.runAsync(
        () => container
            .read(profilesActionProvider.notifier)
            .addProfileFromLink(link),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      expect(find.text(currentAppLocalizations.shareLinksInvalid), findsOne);
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });
  });

  group('addProfileFromLink with a subscription link', () {
    testWidgets('refuses an existing URL with surrounding stored whitespace', (
      tester,
    ) async {
      const url = 'https://sub.example.com/clash.yaml';
      container
          .read(profilesProvider.notifier)
          .put(Profile.normal(label: 'Existing', url: '  $url  '));
      await pumpHost(tester);
      await tester.runAsync(
        () => container
            .read(profilesActionProvider.notifier)
            .addProfileFromLink(url),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(
        find.text(currentAppLocalizations.profileImportDuplicate),
        findsOne,
      );
      expect(container.read(profilesProvider), hasLength(1));
      verifyNever(() => core.validateConfig(any()));
    });

    testWidgets('disabled prevention permits another import of the same URL', (
      tester,
    ) async {
      await pumpHost(tester);
      final settingSubscription = container.listen(
        appSettingProvider,
        (_, _) {},
      );
      addTearDown(settingSubscription.close);
      await tester.runAsync(() async {
        final overrides = HttpOverrides.current;
        HttpOverrides.global = null;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        var downloads = 0;
        server.listen((request) async {
          downloads++;
          request.response.write(
            'proxies:\n  - name: test\n    type: ss\n    server: example.test\n    port: 443\n    cipher: aes-128-gcm\n    password: token\n',
          );
          await request.response.close();
        });
        try {
          final url = 'http://127.0.0.1:${server.port}/profile.yaml';
          container
              .read(profilesProvider.notifier)
              .put(Profile.normal(label: 'Existing', url: url));
          container
              .read(appSettingProvider.notifier)
              .update(
                (value) => value.copyWith(preventDuplicateProfiles: false),
              );
          await container
              .read(profilesActionProvider.notifier)
              .addProfileFromLink(url);
          expect(downloads, 1);
          expect(container.read(profilesProvider), hasLength(2));
          verify(() => core.validateConfig(any())).called(2);
        } finally {
          await server.close(force: true);
          HttpOverrides.global = overrides;
        }
      });
      await tester.pumpAndSettle();
    });

    testWidgets('fixed client preset reaches subscription request headers', (
      tester,
    ) async {
      await pumpHost(tester);
      await tester.runAsync(() async {
        final previousOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        String? userAgent;
        server.listen((request) async {
          userAgent = request.headers.value(HttpHeaders.userAgentHeader);
          request.response.write(
            'proxies:\n  - name: test\n    type: ss\n    server: example.test\n    port: 443\n    cipher: aes-128-gcm\n    password: token\n',
          );
          await request.response.close();
        });
        try {
          final selected = Profile.normal(label: 'Selected').copyWith(id: 991);
          container.read(profilesProvider.notifier).put(selected);
          final selection = container.listen<int?>(
            currentProfileIdProvider,
            (_, _) {},
          );
          addTearDown(selection.close);
          container.read(currentProfileIdProvider.notifier).value = selected.id;
          await container
              .read(profilesActionProvider.notifier)
              .importProfileFromLink(
                'http://127.0.0.1:${server.port}/profile.yaml',
                ageSecretKey: '',
                select: false,
                clientSettings: const SubscriptionClientSettings(
                  preset: SubscriptionClientPreset.clash,
                ),
              );
          expect(userAgent, 'ClashForAndroid/2.5.12');
          expect(container.read(profilesProvider), hasLength(2));
          expect(container.read(currentProfileIdProvider), selected.id);
        } finally {
          await server.close(force: true);
          HttpOverrides.global = previousOverrides;
        }
      });
    });

    testWidgets('refuses a URL an existing profile already tracks', (
      tester,
    ) async {
      const url = 'https://sub.example.com/clash.yaml';
      container
          .read(profilesProvider.notifier)
          .put(Profile.normal(label: 'Existing', url: url));
      await pumpHost(tester);

      await tester.runAsync(
        () => container
            .read(profilesActionProvider.notifier)
            .addProfileFromLink(url),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      expect(
        find.text(currentAppLocalizations.profileImportDuplicate),
        findsOne,
      );
      expect(container.read(profilesProvider), hasLength(1));
    });
  });

  group('addProfilesFromLinks with share links', () {
    const links = [
      'vless://id@hk.example.com:443#HK',
      'trojan://pass@hk2.example.com:443#HK',
      'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388',
    ];

    test('makes one profile of all their proxies', () async {
      when(() => core.decodeShareLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          [
            {'name': 'HK', 'type': 'trojan', 'server': 'hk2.example.com'},
          ],
          [
            {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
          ],
        ],
      );

      await container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks([
            for (final link in links) (label: '', url: link, ageSecretKey: ''),
          ]);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(
        profile.label,
        currentAppLocalizations.proxiesProfileLabel('HK', 3),
      );
      expect(
        [for (final proxy in await savedProxies(profile)) proxy['name']],
        ['HK', 'HK-01', 'ss.example.com'],
      );
      verify(() => core.decodeShareLinks(links)).called(1);
    });

    test(
      'repeating the first share link still imports one grouped profile',
      () async {
        final repeated = [links.first, links[1], links.first];
        when(() => core.decodeShareLinks(repeated)).thenAnswer(
          (_) async => [
            for (final link in repeated)
              [
                {
                  'name': 'HK',
                  'type': link.startsWith('vless:') ? 'vless' : 'trojan',
                  'server': 'example.test',
                },
              ],
          ],
        );
        final settings = container.listen(appSettingProvider, (_, _) {});
        addTearDown(settings.close);
        container
            .read(appSettingProvider.notifier)
            .update((value) => value.copyWith(preventDuplicateProfiles: false));

        await container
            .read(profilesActionProvider.notifier)
            .addProfilesFromLinks([
              for (final link in repeated)
                (label: '', url: link, ageSecretKey: ''),
            ]);

        expect(container.read(profilesProvider), hasLength(1));
        final proxies = await savedProxies(
          container.read(profilesProvider).single,
        );
        expect(
          [for (final proxy in proxies) proxy['type']],
          ['vless', 'trojan', 'vless'],
        );
        expect(
          [for (final proxy in proxies) proxy['name']],
          ['HK', 'HK-01', 'HK-02'],
        );
        verify(() => core.decodeShareLinks(repeated)).called(1);
      },
    );

    testWidgets('names the link no proxy can be read from and adds nothing', (
      tester,
    ) async {
      when(() => core.decodeShareLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          const [],
          [
            {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
          ],
        ],
      );
      await pumpHost(tester);

      await container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks([
            for (final link in links) (label: '', url: link, ageSecretKey: ''),
          ]);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      final l10n = currentAppLocalizations;
      expect(find.text(l10n.profileBatchResult(0, 0, 1)), findsOne);
      expect(find.text(l10n.view), findsOne);
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });
  });

  group('external profile link imports', () {
    for (final scheme in ['happ', 'incy']) {
      for (final selectedPreset in <SubscriptionClientPreset?>[
        null,
        SubscriptionClientPreset.auto,
        SubscriptionClientPreset.clash,
      ]) {
        testWidgets(
          '$scheme retains request metadata with selection=${selectedPreset?.name ?? 'source hint'}',
          (tester) async {
            await pumpHost(tester);
            await tester.runAsync(() async {
              final previousOverrides = HttpOverrides.current;
              HttpOverrides.global = null;
              final server = await HttpServer.bind(
                InternetAddress.loopbackIPv4,
                0,
              );
              final agents = <String?>[];
              server.listen((request) async {
                agents.add(request.headers.value(HttpHeaders.userAgentHeader));
                request.response.write(
                  'proxies:\n  - name: test\n    type: ss\n    server: example.test\n    port: 443\n    cipher: aes-128-gcm\n    password: token\nrules: [MATCH,DIRECT]',
                );
                await request.response.close();
              });
              try {
                final selected = Profile.normal(
                  label: 'Selected',
                ).copyWith(id: 994);
                container.read(profilesProvider.notifier).put(selected);
                final selection = container.listen<int?>(
                  currentProfileIdProvider,
                  (_, _) {},
                );
                addTearDown(selection.close);
                container.read(currentProfileIdProvider.notifier).value =
                    selected.id;
                final url =
                    'http://127.0.0.1:${server.port}/private?token=secret';
                final source = await resolveProfileLink(
                  '$scheme://add/${Uri.encodeComponent(url)}?name=Home',
                );
                final chosen =
                    selectedPreset ??
                    (scheme == 'happ'
                        ? SubscriptionClientPreset.happ
                        : SubscriptionClientPreset.incy);
                final profile = await container
                    .read(profilesActionProvider.notifier)
                    .importProfileLinkSource(
                      source,
                      select: false,
                      clientSettings: selectedPreset == null
                          ? null
                          : SubscriptionClientSettings(preset: selectedPreset),
                    );
                expect(agents, [
                  subscriptionClientRequestHeaders(
                    chosen,
                    defaultUserAgent: globalState.ua,
                  )['User-Agent'],
                ]);
                expect(profile.label, 'Home');
                expect(profile.url, url);
                expect(profile.subscriptionPreferences.client.preset, chosen);
                expect((await profile.file).existsSync(), isTrue);
                expect(container.read(profilesProvider), hasLength(2));
                expect(container.read(currentProfileIdProvider), selected.id);
              } finally {
                await server.close(force: true);
                HttpOverrides.global = previousOverrides;
              }
            });
          },
        );
      }
    }

    testWidgets(
      'page preview sends no client identity and import fetches after consent',
      (tester) async {
        await pumpHost(tester);
        await tester.runAsync(() async {
          final previousOverrides = HttpOverrides.current;
          HttpOverrides.global = null;
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          var requests = 0;
          server.listen((request) async {
            requests++;
            if (requests == 1) {
              expect(request.headers.value('accept'), contains('text/html'));
              expect(
                request.headers.value('user-agent'),
                startsWith('Mozilla/'),
              );
              for (final name in [
                'x-hwid',
                'x-device-os',
                'x-ver-os',
                'x-device-model',
                'x-device-locale',
              ]) {
                expect(request.headers.value(name), isNull);
              }
              request.response.headers.contentType = ContentType.html;
              request.response.write(
                '<html><head><title>Acme</title></head></html>',
              );
              await request.response.close();
              return;
            }
            expect(
              request.headers.value('user-agent'),
              isNot(startsWith('Mozilla/')),
            );
            request.response.write(
              'proxies:\n  - name: test\n    type: ss\n    server: example.test\n    port: 443\n    cipher: aes-128-gcm\n    password: token\nrules: [MATCH,DIRECT]',
            );
            await request.response.close();
          });
          try {
            final url = 'http://127.0.0.1:${server.port}/sub';
            final source = await resolveProfileLink(
              'happ://add/${Uri.encodeComponent(url)}',
            );
            final action = container.read(profilesActionProvider.notifier);
            final settings = const SubscriptionClientSettings.forNewProfile()
                .copyWith(preset: SubscriptionClientPreset.happ);
            final preview = await action.previewProfileLinkSource(source);
            expect(requests, 1);
            expect(preview.metadata.name, 'Acme');
            expect(container.read(profilesProvider), isEmpty);

            final profile = await action.importProfileLinkSource(
              source,
              label: 'Mine',
              select: false,
              clientSettings: settings,
            );
            expect(requests, 2);
            expect(profile.label, 'Mine');
            expect((await profile.file).existsSync(), isTrue);
          } finally {
            await server.close(force: true);
            HttpOverrides.global = previousOverrides;
          }
        });
      },
    );

    for (final explicitLabel in [false, true]) {
      test(
        'embedded imports preserve names with override=$explicitLabel',
        () async {
          const content = 'proxies: []\nrules: [MATCH,DIRECT]';
          final link = await buildUrlSchemeLink(
            RainClashCommand.importProfile,
            payload: content,
            name: 'Дом 🦊',
          );
          final profile = await container
              .read(profilesActionProvider.notifier)
              .importProfileFromLink(
                link,
                label: explicitLabel ? 'Mine' : null,
                ageSecretKey: '',
                select: false,
              );
          expect(profile.label, explicitLabel ? 'Mine' : 'Дом 🦊');
          expect(profile.type, ProfileType.file);
          expect(await (await profile.file).readAsString(), content);
          expect(container.read(profilesProvider).single, profile);
          verify(() => core.validateConfig(any())).called(1);
          verifyNever(() => core.decodeShareLinks(any()));
        },
      );
    }

    test('prepared opaque share payload reaches the Core unchanged', () async {
      const link = 'vmess://AbCdEFGh+/==';
      decodesTo(link, [
        {'name': 'Decoded', 'type': 'vmess', 'server': 'node.test'},
      ]);
      final source = await resolveProfileLink(link);
      final profile = await container
          .read(profilesActionProvider.notifier)
          .importProfileLinkSource(source, label: 'Mine', select: false);
      expect(profile.label, 'Mine');
      expect((await savedProxies(profile)).single['name'], 'Decoded');
      verify(() => core.decodeShareLinks([link])).called(1);
    });

    test('wrapped subscriptions reuse duplicate prevention', () async {
      const url = 'https://example.com/private?token=secret';
      container
          .read(profilesProvider.notifier)
          .put(Profile.normal(label: 'Existing', url: url));
      final source = await resolveProfileLink(
        'happ://add/${Uri.encodeComponent(url)}?name=Home',
      );
      await expectLater(
        container
            .read(profilesActionProvider.notifier)
            .importProfileLinkSource(source, select: false),
        throwsA(
          isA<MessageException>().having(
            (error) => error.message,
            'message',
            currentAppLocalizations.profileImportDuplicate,
          ),
        ),
      );
      expect(container.read(profilesProvider), hasLength(1));
      verifyNever(() => core.validateConfig(any()));
    });

    testWidgets('concurrent wrapped imports reserve the resolved URL', (
      tester,
    ) async {
      await pumpHost(tester);
      await tester.runAsync(() async {
        final previousOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final requestStarted = Completer<void>();
        final releaseResponse = Completer<void>();
        var requestCount = 0;
        server.listen((request) async {
          requestCount++;
          if (!requestStarted.isCompleted) requestStarted.complete();
          await releaseResponse.future;
          request.response.write(
            'proxies:\n  - name: test\n    type: ss\n    server: example.test\n    port: 443\n    cipher: aes-128-gcm\n    password: token\nrules: [MATCH,DIRECT]',
          );
          await request.response.close();
        });
        try {
          final source = ProfileLinkSource(
            url: 'http://127.0.0.1:${server.port}/sub?token=secret',
          );
          final first = container
              .read(profilesActionProvider.notifier)
              .importProfileLinkSource(source, select: false);
          await requestStarted.future;
          await expectLater(
            container
                .read(profilesActionProvider.notifier)
                .importProfileLinkSource(source, select: false),
            throwsA(
              isA<MessageException>().having(
                (error) => error.message,
                'message',
                currentAppLocalizations.profileImportDuplicate,
              ),
            ),
          );
          releaseResponse.complete();
          await first;
          expect(requestCount, 1);
          expect(container.read(profilesProvider), hasLength(1));
        } finally {
          if (!releaseResponse.isCompleted) releaseResponse.complete();
          await server.close(force: true);
          HttpOverrides.global = previousOverrides;
        }
      });
    });

    test('a cancelled prepared share source never reaches the Core', () async {
      final cancellation = SubscriptionCancellation()..cancel();
      await expectLater(
        container
            .read(profilesActionProvider.notifier)
            .importProfileLinkSource(
              const ProfileLinkSource(shareLink: 'vless://id@node.test:443'),
              cancellation: cancellation,
            ),
        throwsA(isA<SubscriptionUpdateCancelled>()),
      );
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.decodeShareLinks(any()));
      verifyNever(() => core.validateConfig(any()));
    });
  });

  group('addProfileFormFile durable storage', () {
    late db.Database testDatabase;

    setUp(() async {
      final previousDatabase = db.database;
      final previousPicker = FilePickerPlatform.instance;
      final previousContainer = container;
      testDatabase = db.Database(NativeDatabase.memory());
      db.database = testDatabase;
      final file = File('${home.path}/picked-profile.yaml');
      await file.writeAsString('proxies: []');
      FilePickerPlatform.instance = _ProfileFilePicker(
        _PickedProfileFile(file),
      );
      container = ProviderContainer(
        overrides: [
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        ],
      );
      final actionContainer = container;
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      globalState.container = actionContainer;
      addTearDown(() async {
        actionContainer.dispose();
        globalState.container = previousContainer;
        db.database = previousDatabase;
        FilePickerPlatform.instance = previousPicker;
        await testDatabase.close();
      });
      container.listen(profilesProvider, (_, _) {});
      container.listen(currentProfileIdProvider, (_, _) {});
      await container.read(profilesStreamProvider.future);
    });

    testWidgets('waits for the profile row before selecting or completing', (
      tester,
    ) async {
      await pumpHost(tester);
      await tester.runAsync(() async {
        final entered = Completer<void>();
        final release = Completer<void>();
        final transaction = testDatabase.transaction(() async {
          entered.complete();
          await release.future;
        });
        await entered.future;
        final validated = Completer<void>();
        when(() => core.validateConfig(any())).thenAnswer((_) async {
          validated.complete();
          return '';
        });
        var completed = false;
        final operation = container
            .read(profilesActionProvider.notifier)
            .addProfileFormFile()
            .then((_) => completed = true);
        try {
          await validated.future;
          await pumpEventQueue();
          expect(completed, isFalse);
          expect(container.read(currentProfileIdProvider), isNull);
        } finally {
          release.complete();
          await transaction;
          await operation;
        }
        final profile = (await testDatabase.profilesDao.query().get()).single;
        expect(container.read(profilesProvider), [profile]);
        expect(container.read(currentProfileIdProvider), profile.id);
        expect(await (await profile.file).readAsString(), 'proxies: []');
      });
      await tester.pumpAndSettle();
    });

    testWidgets('SQL failure removes the file and does not select a profile', (
      tester,
    ) async {
      await pumpHost(tester);
      await tester.runAsync(() async {
        await testDatabase.customStatement(
          'CREATE TRIGGER reject_profile_insert BEFORE INSERT ON profiles '
          "BEGIN SELECT RAISE(FAIL, 'profile table write rejected'); END",
        );
        final filesBefore = storedFiles();

        await container
            .read(profilesActionProvider.notifier)
            .addProfileFormFile();
        await pumpEventQueue();

        expect(storedFiles(), filesBefore);
        expect(container.read(profilesProvider), isEmpty);
        expect(await testDatabase.profilesDao.query().get(), isEmpty);
        expect(container.read(currentProfileIdProvider), isNull);
      });
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('invalid profile drafts', () {
    test('imports an invalid config as an unselected draft', () async {
      when(
        () => core.validateConfig(any()),
      ).thenAnswer((_) async => 'proxy 0: missing type');

      final profile = await container
          .read(profilesActionProvider.notifier)
          .importProfileData('proxies: []'.codeUnits, name: 'Broken');

      expect(profile, isNotNull);
      expect(profile!.validationError, 'proxy 0: missing type');
      expect(container.read(currentProfileIdProvider), isNull);
      expect(
        container
            .read(profilesProvider)
            .getProfile(profile.id)
            ?.validationError,
        'proxy 0: missing type',
      );
      expect(await (await profile.file).readAsString(), 'proxies: []');
    });
  });

  group('silent profile imports', () {
    test('imports data without selecting the profile', () async {
      final selected = Profile.normal(label: 'Selected').copyWith(id: 987);
      container.read(profilesProvider.notifier).put(selected);
      final selection = container.listen<int?>(
        currentProfileIdProvider,
        (_, _) {},
        fireImmediately: true,
      );
      addTearDown(selection.close);
      container.read(currentProfileIdProvider.notifier).value = selected.id;

      final profile = await container
          .read(profilesActionProvider.notifier)
          .importProfileData(
            'proxies: []'.codeUnits,
            name: 'Wizard import',
            select: false,
          );

      expect(profile, isNotNull);
      expect(container.read(profilesProvider).getProfile(profile!.id), profile);
      expect(container.read(currentProfileIdProvider), selected.id);
      verify(() => core.validateConfig(any())).called(1);
    });

    for (final accept in [false, true]) {
      testWidgets(
        accept
            ? 'accepted conversion saves on the wizard navigator without selecting'
            : 'rejected conversion preserves the wizard and stored files',
        (tester) async {
          const content =
              '{"inbounds":[{"port":1080}],"dns":{"servers":["1.1.1.1"]},'
              '"outbounds":[{"tag":"edge","protocol":"vless",'
              '"settings":{"vnext":[{"address":"edge.example","port":443,'
              '"users":[{"id":"11111111-1111-4111-8111-111111111111",'
              '"encryption":"none"}]}]},"streamSettings":{"network":"tcp"}}]}';
          final selected = Profile.normal(label: 'Selected').copyWith(id: 988);
          container.read(profilesProvider.notifier).put(selected);
          final selection = container.listen<int?>(
            currentProfileIdProvider,
            (_, _) {},
          );
          addTearDown(selection.close);
          container.read(currentProfileIdProvider.notifier).value = selected.id;
          final navigatorKey = GlobalKey<NavigatorState>();
          final observer = _ImportReviewObserver();
          late BuildContext reviewContext;
          await pumpHost(
            tester,
            child: Navigator(
              key: navigatorKey,
              observers: [observer],
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (context) {
                  reviewContext = context;
                  return const Scaffold(body: Text('Wizard import route'));
                },
              ),
            ),
          );
          final filesBefore = storedFiles();
          late Future<Profile?> pending;
          await tester.runAsync(() async {
            pending = container
                .read(profilesActionProvider.notifier)
                .importProfileLinkSource(
                  ProfileLinkSource(
                    bytes: Uint8List.fromList(utf8.encode(content)),
                    name: 'Converted import',
                  ),
                  select: false,
                  reviewContext: reviewContext,
                );
          });
          for (
            var attempt = 0;
            attempt < 100 && !observer.opened.isCompleted;
            attempt++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump();
          }
          expect(observer.opened.isCompleted, isTrue);
          await tester.pumpAndSettle();

          expect(find.byType(SubscriptionImportReviewPage), findsOneWidget);
          expect(navigatorKey.currentState!.canPop(), isTrue);
          expect(globalState.navigatorKey.currentState!.canPop(), isFalse);
          expect(container.read(profilesProvider), [selected]);
          expect(storedFiles(), filesBefore);
          final l10n = currentAppLocalizations;
          if (accept) {
            await tester.tap(
              find.widgetWithText(TextButton, l10n.subscriptionImportAdd(1)),
            );
          } else {
            await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
          }
          await tester.pumpAndSettle();
          await tester.runAsync(() async {
            if (accept) {
              final profile = await pending;
              expect(profile, isNotNull);
              expect(
                container.read(profilesProvider).getProfile(profile!.id),
                profile,
              );
              expect((await savedProxies(profile)).single['name'], 'edge');
              expect((await profile.file).existsSync(), isTrue);
              verify(() => core.validateConfig(any())).called(1);
            } else {
              await expectLater(
                pending,
                throwsA(isA<SubscriptionUpdateCancelled>()),
              );
              expect(container.read(profilesProvider), [selected]);
              expect(storedFiles(), filesBefore);
              verifyNever(() => core.validateConfig(any()));
            }
          });
          expect(container.read(currentProfileIdProvider), selected.id);
          expect(navigatorKey.currentState!.canPop(), isFalse);
          expect(find.text('Wizard import route'), findsOneWidget);
          expect(find.byType(SubscriptionImportReviewPage), findsNothing);
        },
      );
    }

    testWidgets('database write failure rolls back without a notifier', (
      tester,
    ) async {
      final previousDatabase = db.database;
      final brokenDatabase = db.Database(NativeDatabase.memory());
      db.database = brokenDatabase;
      await tester.runAsync(
        () => brokenDatabase.customStatement(
          'CREATE TRIGGER reject_profile_insert BEFORE INSERT ON profiles '
          "BEGIN SELECT RAISE(FAIL, 'profile table write rejected'); END",
        ),
      );
      container = ProviderContainer(
        overrides: [
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        ],
      );
      addTearDown(() async {
        container.dispose();
        db.database = previousDatabase;
        await tester.runAsync(() => brokenDatabase.close());
      });
      globalState.container = container;
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      final selection = container.listen<int?>(
        currentProfileIdProvider,
        (_, _) {},
      );
      container.read(currentProfileIdProvider.notifier).value = 987;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(withStatusManager: true, child: SizedBox()),
        ),
      );
      await tester.pump();
      final filesBefore = storedFiles();
      await tester.runAsync(
        () => expectLater(
          container
              .read(profilesActionProvider.notifier)
              .importProfileLinkSource(
                ProfileLinkSource(
                  bytes: Uint8List.fromList(utf8.encode('proxies: []')),
                  name: 'Wizard import',
                ),
                select: false,
              ),
          throwsA(anything),
        ),
      );
      await tester.pump();
      expect(container.read(profilesProvider), isEmpty);
      expect(storedFiles(), filesBefore);
      expect(container.read(currentProfileIdProvider), 987);
      expect(
        find.text(currentAppLocalizations.databaseWriteFailedTip),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      selection.close();
      await tester.pump();
    });

    test('cancellation during validation prevents profile commit', () async {
      final validation = Completer<String>();
      final validationStarted = Completer<void>();
      when(() => core.validateConfig(any())).thenAnswer((_) {
        validationStarted.complete();
        return validation.future;
      });
      final filesBefore = storedFiles();
      final cancellation = SubscriptionCancellation();
      final pending = container
          .read(profilesActionProvider.notifier)
          .importProfileLinkSource(
            ProfileLinkSource(
              bytes: Uint8List.fromList(utf8.encode('proxies: []')),
              name: 'Cancelled import',
            ),
            select: false,
            cancellation: cancellation,
          );
      await validationStarted.future;
      cancellation.cancel();
      validation.complete('');
      await expectLater(pending, throwsA(isA<SubscriptionUpdateSuperseded>()));
      expect(container.read(profilesProvider), isEmpty);
      expect(storedFiles(), filesBefore);
      verify(() => core.validateConfig(any())).called(1);
    });

    test('propagates encrypted-file age-key requests', () async {
      await expectLater(
        container
            .read(profilesActionProvider.notifier)
            .importProfileLinkSource(
              ProfileLinkSource(
                bytes: Uint8List.fromList(
                  utf8.encode('-----BEGIN AGE ENCRYPTED FILE-----'),
                ),
                name: 'Encrypted import',
              ),
              select: false,
            ),
        throwsA(isA<AgeSecretKeyRequiredException>()),
      );
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });

    test('returns and selects an imported share-link profile', () async {
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);

      final profile = await container
          .read(profilesActionProvider.notifier)
          .importProfileFromLink(link, ageSecretKey: '');

      expect(profile.label, 'HK');
      expect(container.read(profilesProvider).single, profile);
      expect(container.read(currentProfileIdProvider), profile.id);
      verify(() => core.validateConfig(any())).called(1);
    });

    test(
      'propagates duplicate subscription errors without adding a profile',
      () async {
        const url = 'https://sub.example.com/clash.yaml';
        container
            .read(profilesProvider.notifier)
            .put(Profile.normal(label: 'Existing', url: url));

        await expectLater(
          container
              .read(profilesActionProvider.notifier)
              .importProfileFromLink(url, ageSecretKey: ''),
          throwsA(
            isA<MessageException>().having(
              (error) => error.message,
              'message',
              currentAppLocalizations.profileImportDuplicate,
            ),
          ),
        );
        expect(container.read(profilesProvider), hasLength(1));
        verifyNever(() => core.validateConfig(any()));
      },
    );
  });
}

import 'dart:async';

import 'package:drift/native.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/core/controller.dart';
import 'package:rainclash/core/interface.dart';
import 'package:rainclash/core/method.dart';
import 'package:rainclash/database/database.dart' as db;
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/action.dart';
import 'package:rainclash/providers/app.dart';
import 'package:rainclash/providers/config.dart';
import 'package:rainclash/providers/core.dart';
import 'package:rainclash/providers/database.dart';
import 'package:rainclash/providers/state.dart';
import 'package:rainclash/l10n/l10n.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/test_profiles.dart';

class MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

class _PinSetupAction extends SetupAction {
  bool applied = true;
  bool pending = false;
  int revision = 0;
  Completer<bool>? applicationCheck;
  final inputCheckStarted = Completer<void>();

  @override
  int get profileApplyRevision => revision;

  @override
  bool get isProfileApplyPending => pending;

  @override
  Future<bool> inputsApplied() async {
    if (!inputCheckStarted.isCompleted) inputCheckStarted.complete();
    return await applicationCheck?.future ?? applied;
  }
}

ProxiesData _computedGroups({
  Map<String, String?> pins = const {'Proxy': ''},
  String type = 'Fallback',
}) => ProxiesData(
  all: pins.keys.toList(),
  proxies: {
    for (final entry in pins.entries)
      entry.key: {
        'name': entry.key,
        'type': type,
        'now': 'HK-02',
        'all': ['HK-01', 'HK-02'],
        if (entry.value != null) 'fixed': entry.value,
      },
    'HK-01': {'name': 'HK-01', 'type': 'ss'},
    'HK-02': {'name': 'HK-02', 'type': 'ss'},
  },
);

const _testUrl = 'http://delay.test';

Group _group(String name, List<Proxy> all) =>
    Group(type: GroupType.Selector, name: name, all: all);

const _proxy = Proxy(name: 'HK-01', type: 'ss');

Profile _selectedProfile(String proxyName) => Profile(
  id: 1,
  autoUpdateDuration: Duration.zero,
  selectedMap: {'Proxy': proxyName},
);

final _delayKey = delayTestKey(_testUrl, 'HK-01');

ProviderContainer _delayContainer(ProviderContainer Function() build) {
  final container = build();
  container.read(patchClashConfigProvider.notifier).value =
      const PatchClashConfig(testUrl: _testUrl);
  return container;
}

ExternalProvider _provider(String name, {int count = 1}) => ExternalProvider(
  name: name,
  type: 'Proxy',
  count: count,
  vehicleType: 'HTTP',
  updateAt: DateTime.utc(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockCoreHandlerInterface core;

  setUpAll(() async {
    registerFallbackValue(
      const ChangeProxyParams(groupName: 'G', proxyName: 'P'),
    );
    registerFallbackValue(Duration.zero);
    core = MockCoreHandlerInterface();
    await AppLocalizations.load(const Locale('en'));
  });

  setUp(() => reset(core));

  ProviderContainer buildContainer({
    Profile? profile,
    SetupAction Function()? setup,
  }) {
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        profilesProvider.overrideWith(() => TestProfiles([?profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile?.id),
        if (setup != null) setupActionProvider.overrideWith(setup),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  ProxiesAction actionOf(ProviderContainer container) =>
      container.read(proxiesActionProvider.notifier);

  ProviderContainer runningContainer() {
    final container = buildContainer();
    container.read(initProvider.notifier).value = true;
    container.read(runTimeProvider.notifier).value = 1;
    return container;
  }

  group('updateGroups', () {
    test('publishes the groups derived from core proxy data', () async {
      when(core.getProxies).thenAnswer(
        (_) async => ProxiesData(
          all: const ['Proxy', 'Direct'],
          proxies: Map<String, dynamic>.from({
            'Proxy': Map<String, dynamic>.from({
              'name': 'Proxy',
              'type': 'Selector',
              'now': 'HK-01',
              'all': ['HK-01'],
            }),
            'Direct': Map<String, dynamic>.from({
              'name': 'Direct',
              'type': 'Direct',
            }),
            'HK-01': Map<String, dynamic>.from({'name': 'HK-01', 'type': 'ss'}),
          }),
        ),
      );
      final container = buildContainer();

      await actionOf(container).updateGroups();

      final groups = container.read(groupsProvider);
      expect(groups.map((group) => group.name), ['Proxy']);
      expect(groups.single.all.map((proxy) => proxy.name), ['HK-01']);
    });

    test(
      'publishes the groups once a retry succeeds after core throws',
      () async {
        var attempt = 0;
        when(core.getProxies).thenAnswer((_) async {
          attempt++;
          if (attempt == 1) {
            throw StateError('core down');
          }
          return ProxiesData(
            all: const ['Proxy', 'Direct'],
            proxies: Map<String, dynamic>.from({
              'Proxy': Map<String, dynamic>.from({
                'name': 'Proxy',
                'type': 'Selector',
                'now': 'HK-01',
                'all': ['HK-01'],
              }),
              'Direct': Map<String, dynamic>.from({
                'name': 'Direct',
                'type': 'Direct',
              }),
              'HK-01': Map<String, dynamic>.from({
                'name': 'HK-01',
                'type': 'ss',
              }),
            }),
          );
        });
        final container = buildContainer();

        await actionOf(container).updateGroups();

        final groups = container.read(groupsProvider);
        expect(groups.map((group) => group.name), ['Proxy']);
        verify(core.getProxies).called(2);
      },
    );

    test(
      'clears the groups once retry is exhausted after core throws',
      () async {
        when(core.getProxies).thenThrow(StateError('core down'));
        final container = buildContainer();
        container.read(groupsProvider.notifier).value = [
          _group('Stale', const []),
        ];

        await actionOf(container).updateGroups();

        expect(container.read(groupsProvider), isEmpty);
        verify(core.getProxies).called(5);
      },
    );

    test(
      'retains groups after retries fail while the same core session runs',
      () async {
        when(
          core.getProxies,
        ).thenThrow(StateError('core temporarily unavailable'));
        final container = runningContainer();
        container.read(groupsProvider.notifier).value = [
          _group('Existing', const []),
        ];

        await actionOf(container).updateGroups();

        expect(container.read(groupsProvider).map((group) => group.name), [
          'Existing',
        ]);
        verify(core.getProxies).called(5);
      },
    );

    test('clears groups after retries fail while stopped', () async {
      when(core.getProxies).thenThrow(StateError('core down'));
      final container = buildContainer();
      container.read(groupsProvider.notifier).value = [
        _group('Stale', const []),
      ];

      await actionOf(container).updateGroups();

      expect(container.read(groupsProvider), isEmpty);
      verify(core.getProxies).called(5);
    });

    test(
      'clears groups after a successful empty response while stopped',
      () async {
        when(
          core.getProxies,
        ).thenAnswer((_) async => const ProxiesData(all: [], proxies: {}));
        final container = buildContainer();
        container.read(groupsProvider.notifier).value = [
          _group('Removed', const []),
        ];

        await actionOf(container).updateGroups();

        expect(container.read(groupsProvider), isEmpty);
        verify(core.getProxies).called(5);
      },
    );

    test('retains groups after an empty raw response while running', () async {
      when(
        core.getProxies,
      ).thenAnswer((_) async => const ProxiesData(all: [], proxies: {}));
      final container = runningContainer();
      container.read(groupsProvider.notifier).value = [
        _group('Existing', const []),
      ];

      await actionOf(container).updateGroups();

      expect(container.read(groupsProvider).map((group) => group.name), [
        'Existing',
      ]);
      verify(core.getProxies).called(5);
    });

    test('clears groups for a valid direct-only response', () async {
      when(core.getProxies).thenAnswer(
        (_) async => const ProxiesData(
          all: ['DIRECT'],
          proxies: {
            'DIRECT': {'name': 'DIRECT', 'type': 'Direct'},
          },
        ),
      );
      final container = runningContainer();
      container.read(groupsProvider.notifier).value = [
        _group('Removed', const []),
      ];

      await actionOf(container).updateGroups();

      expect(container.read(groupsProvider), isEmpty);
      verify(core.getProxies).called(5);
    });

    test('a successful refresh replaces the previous groups', () async {
      when(core.getProxies).thenAnswer(
        (_) async => ProxiesData(
          all: const ['Proxy', 'Direct'],
          proxies: Map<String, dynamic>.from({
            'Proxy': Map<String, dynamic>.from({
              'name': 'Proxy',
              'type': 'Selector',
              'now': 'HK-01',
              'all': ['HK-01'],
            }),
            'Direct': Map<String, dynamic>.from({
              'name': 'Direct',
              'type': 'Direct',
            }),
            'HK-01': Map<String, dynamic>.from({'name': 'HK-01', 'type': 'ss'}),
          }),
        ),
      );
      final container = runningContainer();
      container.read(groupsProvider.notifier).value = [
        _group('Stale', const []),
      ];

      await actionOf(container).updateGroups();

      expect(container.read(groupsProvider).map((group) => group.name), [
        'Proxy',
      ]);
    });

    test('ignores a result from a superseded refresh', () async {
      final firstResponse = Completer<ProxiesData>();
      var calls = 0;
      when(core.getProxies).thenAnswer((_) async {
        calls++;
        if (calls == 1) {
          return firstResponse.future;
        }
        return ProxiesData(
          all: const ['New', 'Direct'],
          proxies: Map<String, dynamic>.from({
            'New': Map<String, dynamic>.from({
              'name': 'New',
              'type': 'Selector',
              'now': 'HK-01',
              'all': ['HK-01'],
            }),
            'Direct': Map<String, dynamic>.from({
              'name': 'Direct',
              'type': 'Direct',
            }),
            'HK-01': Map<String, dynamic>.from({'name': 'HK-01', 'type': 'ss'}),
          }),
        );
      });
      final container = runningContainer();
      final action = actionOf(container);
      final staleRefresh = action.updateGroups();
      await Future<void>.delayed(Duration.zero);
      await action.updateGroups();
      firstResponse.complete(
        ProxiesData(
          all: const ['Old', 'Direct'],
          proxies: Map<String, dynamic>.from({
            'Old': Map<String, dynamic>.from({
              'name': 'Old',
              'type': 'Selector',
              'now': 'HK-01',
              'all': ['HK-01'],
            }),
            'Direct': Map<String, dynamic>.from({
              'name': 'Direct',
              'type': 'Direct',
            }),
            'HK-01': Map<String, dynamic>.from({'name': 'HK-01', 'type': 'ss'}),
          }),
        ),
      );
      await staleRefresh;

      expect(container.read(groupsProvider).map((group) => group.name), [
        'New',
      ]);
    });

    Future<List<String>> refreshAcross(
      void Function(ProviderContainer container) during,
    ) async {
      final response = Completer<ProxiesData>();
      when(core.getProxies).thenAnswer((_) => response.future);
      final container = runningContainer();
      container.read(groupsProvider.notifier).value = [
        _group('Current', const []),
      ];
      final refresh = actionOf(container).updateGroups();
      await Future<void>.delayed(Duration.zero);
      during(container);
      response.complete(
        ProxiesData(
          all: const ['Fresh', 'Direct'],
          proxies: Map<String, dynamic>.from({
            'Fresh': Map<String, dynamic>.from({
              'name': 'Fresh',
              'type': 'Selector',
              'now': 'HK-01',
              'all': ['HK-01'],
            }),
            'Direct': Map<String, dynamic>.from({
              'name': 'Direct',
              'type': 'Direct',
            }),
            'HK-01': Map<String, dynamic>.from({'name': 'HK-01', 'type': 'ss'}),
          }),
        ),
      );
      await refresh;
      return [for (final group in container.read(groupsProvider)) group.name];
    }

    test('keeps a result while the run time only ticks', () async {
      final names = await refreshAcross(
        (container) => container.read(runTimeProvider.notifier).value = 2,
      );

      expect(names, ['Fresh']);
    });

    test('ignores a result after the Core restarts', () async {
      final names = await refreshAcross((container) {
        container.read(runTimeProvider.notifier).value = null;
        container.read(runTimeProvider.notifier).value = 2;
      });

      expect(names, ['Current']);
    });

    test('defers a health-check refresh until the app is shown', () async {
      when(
        core.getProxies,
      ).thenAnswer((_) async => const ProxiesData(all: [], proxies: {}));
      final container = runningContainer();
      container.listen(appVisibleProvider, (_, _) {});
      container.read(appVisibleProvider.notifier).value = false;
      final action = actionOf(container);

      action.updateGroupsWhenVisible(hiddenConsumer: false);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      verifyNever(core.getProxies);

      container.read(appVisibleProvider.notifier).value = true;
      await Future<void>.delayed(const Duration(milliseconds: 700));
      verify(core.getProxies).called(greaterThan(0));
    });

    test('ignores a result after the current profile changes', () async {
      final response = Completer<ProxiesData>();
      when(core.getProxies).thenAnswer((_) => response.future);
      final container = buildContainer(profile: _selectedProfile('HK-00'));
      container.read(runTimeProvider.notifier).value = 1;
      container.read(groupsProvider.notifier).value = [
        _group('Current', const []),
      ];
      final refresh = actionOf(container).updateGroups();
      await Future<void>.delayed(Duration.zero);
      container.read(currentProfileIdProvider.notifier).value = 2;
      response.complete(
        ProxiesData(
          all: const ['Stale', 'Direct'],
          proxies: Map<String, dynamic>.from({
            'Stale': Map<String, dynamic>.from({
              'name': 'Stale',
              'type': 'Selector',
              'now': 'HK-01',
              'all': ['HK-01'],
            }),
            'Direct': Map<String, dynamic>.from({
              'name': 'Direct',
              'type': 'Direct',
            }),
            'HK-01': Map<String, dynamic>.from({'name': 'HK-01', 'type': 'ss'}),
          }),
        ),
      );
      await refresh;

      expect(container.read(groupsProvider).map((group) => group.name), [
        'Current',
      ]);
    });

    test('a core status change alone does not clear the groups', () {
      final container = buildContainer();
      actionOf(container);
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      container.read(groupsProvider.notifier).value = [
        _group('Stale', const []),
      ];

      container.read(coreStatusProvider.notifier).value =
          CoreStatus.disconnected;

      expect(container.read(groupsProvider).map((group) => group.name), [
        'Stale',
      ]);
    });
  });

  group('computed group pins', () {
    late ProviderContainer scoped;
    late _PinSetupAction setup;
    late ProxiesAction action;

    setUp(() {
      setup = _PinSetupAction();
      scoped = buildContainer(
        profile: _selectedProfile('HK-01'),
        setup: () => setup,
      );
      scoped.read(runTimeProvider.notifier).value = 1;
      scoped.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      action = actionOf(scoped);
      when(core.getProxies).thenAnswer((_) async => _computedGroups());
      when(
        () => core.changeProxy(any()),
      ).thenAnswer((_) async => const ChangeProxyResult(changed: false));
    });

    Map<String, String> selected() =>
        scoped.read(currentProfileProvider)!.selectedMap;

    test(
      'drops an explicit lost pin and preserves the actual current node',
      () async {
        await action.updateGroups();

        expect(selected(), {'Proxy': ''});
        expect(scoped.read(groupsProvider).single.fixed, '');
        expect(scoped.read(groupsProvider).single.realNow, 'HK-02');
      },
    );

    test('also reconciles a URLTest pin', () async {
      when(
        core.getProxies,
      ).thenAnswer((_) async => _computedGroups(type: 'URLTest'));

      await action.updateGroups();

      expect(selected(), {'Proxy': ''});
    });

    test('keeps a pin still present in Core', () async {
      when(
        core.getProxies,
      ).thenAnswer((_) async => _computedGroups(pins: {'Proxy': 'HK-01'}));

      await action.updateGroups();

      expect(selected(), {'Proxy': 'HK-01'});
      expect(scoped.read(groupsProvider).single.fixed, 'HK-01');
    });

    test(
      'a missing fixed field does not prove that Core dropped a pin',
      () async {
        when(
          core.getProxies,
        ).thenAnswer((_) async => _computedGroups(pins: {'Proxy': null}));

        await action.updateGroups();

        expect(selected(), {'Proxy': 'HK-01'});
        expect(scoped.read(groupsProvider).single.fixed, isNull);
      },
    );

    test('does not change a regular Selector selection', () async {
      when(
        core.getProxies,
      ).thenAnswer((_) async => _computedGroups(type: 'Selector'));

      await action.updateGroups();

      expect(selected(), {'Proxy': 'HK-01'});
    });

    test('requires the current profile inputs to be applied', () async {
      setup.applied = false;

      await action.updateGroups();

      expect(selected(), {'Proxy': 'HK-01'});
    });

    test('does not reconcile while stopped', () async {
      scoped.read(runTimeProvider.notifier).value = null;

      await action.updateGroups();

      expect(selected(), {'Proxy': 'HK-01'});
    });

    test('rejects a snapshot that started during a pending apply', () async {
      final response = Completer<ProxiesData>();
      when(core.getProxies).thenAnswer((_) => response.future);
      setup.pending = true;
      final refresh = action.updateGroups();
      await Future<void>.delayed(Duration.zero);
      setup.pending = false;
      response.complete(_computedGroups());

      await refresh;

      expect(selected(), {'Proxy': 'HK-01'});
    });

    test(
      'rejects a snapshot crossing an apply with unchanged inputs',
      () async {
        final response = Completer<ProxiesData>();
        when(core.getProxies).thenAnswer((_) => response.future);
        final refresh = action.updateGroups();
        await Future<void>.delayed(Duration.zero);
        setup.revision++;
        response.complete(_computedGroups());

        await refresh;

        expect(selected(), {'Proxy': 'HK-01'});
      },
    );

    test('rechecks apply state after waiting for inputsApplied', () async {
      setup.applicationCheck = Completer<bool>();
      final refresh = action.updateGroups();
      await setup.inputCheckStarted.future;
      setup.revision++;
      setup.pending = true;
      setup.applicationCheck!.complete(true);

      await refresh;

      expect(selected(), {'Proxy': 'HK-01'});
    });

    test(
      'rechecks profile identity even when the original profile returns',
      () async {
        setup.applicationCheck = Completer<bool>();
        final refresh = action.updateGroups();
        await setup.inputCheckStarted.future;
        scoped.read(currentProfileIdProvider.notifier).value = 2;
        scoped.read(currentProfileIdProvider.notifier).value = 1;
        setup.applicationCheck!.complete(true);

        await refresh;

        expect(selected(), {'Proxy': 'HK-01'});
      },
    );

    test(
      'rejects disconnect and reconnect with the same running timestamp',
      () async {
        final response = Completer<ProxiesData>();
        when(core.getProxies).thenAnswer((_) => response.future);
        final refresh = action.updateGroups();
        await Future<void>.delayed(Duration.zero);
        scoped.read(coreStatusProvider.notifier).value =
            CoreStatus.disconnected;
        scoped.read(coreStatusProvider.notifier).value = CoreStatus.connected;
        response.complete(_computedGroups());

        await refresh;

        expect(selected(), {'Proxy': 'HK-01'});
      },
    );

    test('a superseded snapshot cannot drop a newer retained pin', () async {
      final response = Completer<ProxiesData>();
      var calls = 0;
      when(core.getProxies).thenAnswer(
        (_) async => ++calls == 1
            ? await response.future
            : _computedGroups(pins: {'Proxy': 'HK-01'}),
      );
      final stale = action.updateGroups();
      await Future<void>.delayed(Duration.zero);
      await action.updateGroups();
      response.complete(_computedGroups());

      await stale;

      expect(selected(), {'Proxy': 'HK-01'});
    });

    test('keeps a same-value pick while its Core call is in flight', () async {
      final changed = Completer<ChangeProxyResult>();
      when(() => core.changeProxy(any())).thenAnswer((_) => changed.future);
      final pick = action.changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      await action.updateGroups();

      expect(selected(), {'Proxy': 'HK-01'});
      changed.complete(const ChangeProxyResult(changed: false));
      await pick;
    });

    test('one completed pick does not settle an overlapping pick', () async {
      final first = Completer<ChangeProxyResult>();
      final second = Completer<ChangeProxyResult>();
      var calls = 0;
      when(
        () => core.changeProxy(any()),
      ).thenAnswer((_) => ++calls == 1 ? first.future : second.future);
      final firstPick = action.changeProxy(
        groupName: 'Proxy',
        proxyName: 'HK-01',
      );
      final secondPick = action.changeProxy(
        groupName: 'Proxy',
        proxyName: 'HK-01',
      );
      first.complete(const ChangeProxyResult(changed: false));
      await firstPick;

      await action.updateGroups();

      expect(selected(), {'Proxy': 'HK-01'});
      second.complete(const ChangeProxyResult(changed: false));
      await secondPick;
    });

    test(
      'does not drop a same-value pick completed during the input check',
      () async {
        setup.applicationCheck = Completer<bool>();
        final refresh = action.updateGroups();
        await setup.inputCheckStarted.future;
        await action.changeProxy(groupName: 'Proxy', proxyName: 'HK-01');
        setup.applicationCheck!.complete(true);

        await refresh;

        expect(selected(), {'Proxy': 'HK-01'});
      },
    );

    test('keeps a pick still waiting in the debounce queue', () async {
      action.changeProxyDebounce('Proxy', 'HK-01');
      addTearDown(() => debouncer.cancel((FunctionTag.changeProxy, 'Proxy')));

      await action.updateGroups();

      expect(selected(), {'Proxy': 'HK-01'});
      verifyNever(() => core.changeProxy(any()));
    });

    test('drops a queued pick after the profile switches', () async {
      final first = _selectedProfile('HK-00').copyWith(id: 11);
      final second = _selectedProfile('HK-00').copyWith(id: 12);
      final container = ProviderContainer(
        overrides: [
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          profilesProvider.overrideWith(() => TestProfiles([first, second])),
        ],
      );
      addTearDown(container.dispose);
      final selection = container.listen<int?>(
        currentProfileIdProvider,
        (_, _) {},
        fireImmediately: true,
      );
      addTearDown(selection.close);
      container.read(currentProfileIdProvider.notifier).value = first.id;
      final local = actionOf(container);

      local.changeProxyDebounce('Proxy', 'HK-01');
      container.read(currentProfileIdProvider.notifier).value = second.id;
      debouncer.flush((FunctionTag.changeProxy, 'Proxy'));
      await Future<void>.delayed(Duration.zero);

      verifyNever(() => core.changeProxy(any()));
      expect(
        container.read(profilesProvider).getProfile(first.id)?.selectedMap,
        {'Proxy': 'HK-01'},
      );
      expect(
        container.read(profilesProvider).getProfile(second.id)?.selectedMap,
        {'Proxy': 'HK-00'},
      );
    });

    test(
      'clears each lost computed pin without restoring another one',
      () async {
        scoped
            .read(profilesProvider.notifier)
            .put(
              _selectedProfile('HK-01').copyWith(
                selectedMap: const {'Proxy': 'HK-01', 'Auto': 'HK-02'},
              ),
            );
        when(core.getProxies).thenAnswer(
          (_) async => _computedGroups(pins: {'Proxy': '', 'Auto': ''}),
        );

        await action.updateGroups();

        expect(selected(), {'Proxy': '', 'Auto': ''});
      },
    );

    test(
      'does not write a pin after disposal during the input check',
      () async {
        setup.applicationCheck = Completer<bool>();
        final refresh = action.updateGroups();
        await setup.inputCheckStarted.future;
        scoped.dispose();
        setup.applicationCheck!.complete(true);

        await expectLater(refresh, completes);
      },
    );
  });

  group('changeProxy', () {
    setUp(() {
      when(
        () => core.changeProxy(any()),
      ).thenAnswer((_) async => const ChangeProxyResult(changed: true));
      when(core.closeConnections).thenAnswer((_) async => true);
      when(core.resetConnections).thenAnswer((_) async => true);
    });

    test('closes connections when enabled', () async {
      final container = runningContainer();
      container.read(appSettingProvider.notifier).value = const AppSettingProps(
        closeConnections: true,
      );

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      verify(
        () => core.changeProxy(
          const ChangeProxyParams(groupName: 'Proxy', proxyName: 'HK-01'),
        ),
      ).called(1);
      verify(core.closeConnections).called(1);
      verifyNever(core.resetConnections);
    });

    test('resets connections instead when the setting is off', () async {
      final container = buildContainer();
      container.read(appSettingProvider.notifier).value = const AppSettingProps(
        closeConnections: false,
      );

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      verify(core.resetConnections).called(1);
      verifyNever(core.closeConnections);
    });

    test('a failing connection reset does not fail the switch', () async {
      when(core.closeConnections).thenThrow(
        const CoreMethodException(
          code: 'transport_disconnected',
          message: 'Core RPC client is closed',
        ),
      );
      final container = buildContainer(profile: _selectedProfile('HK-00'));
      container.read(appSettingProvider.notifier).value = const AppSettingProps(
        closeConnections: true,
      );

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      verify(core.closeConnections).called(1);
      expect(container.read(currentProfileProvider)?.selectedMap, {
        'Proxy': 'HK-01',
      });
    });

    test('skips the connection reset when the switch itself fails', () async {
      when(() => core.changeProxy(any())).thenThrow(StateError('core down'));
      final container = runningContainer();

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      verifyNever(core.closeConnections);
      verifyNever(core.resetConnections);
    });

    test(
      'skips the connection reset when the Core reports no change',
      () async {
        when(
          () => core.changeProxy(any()),
        ).thenAnswer((_) async => const ChangeProxyResult(changed: false));
        final container = runningContainer();

        await actionOf(
          container,
        ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

        verifyNever(core.closeConnections);
        verifyNever(core.resetConnections);
      },
    );

    test('rolls the selection back when the Core answers a message', () async {
      when(() => core.changeProxy(any())).thenAnswer(
        (_) async => const ChangeProxyResult(message: 'proxy not exist'),
      );
      final container = buildContainer(profile: _selectedProfile('HK-00'));

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      verifyNever(core.closeConnections);
      expect(container.read(currentProfileProvider)?.selectedMap, {
        'Proxy': 'HK-00',
      });
    });

    test('commits the selection the Core accepted', () async {
      final container = buildContainer(profile: _selectedProfile('HK-00'));

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      expect(container.read(currentProfileProvider)?.selectedMap, {
        'Proxy': 'HK-01',
      });
    });

    test('silence propagates switch error and rolls selection back', () async {
      when(() => core.changeProxy(any())).thenThrow(StateError('core down'));
      final container = buildContainer(profile: _selectedProfile('HK-00'));

      await expectLater(
        actionOf(
          container,
        ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01', silence: true),
        throwsStateError,
      );
      expect(container.read(currentProfileProvider)?.selectedMap, {
        'Proxy': 'HK-00',
      });
    });

    test('rolls the selection back when the switch fails', () async {
      when(() => core.changeProxy(any())).thenThrow(StateError('core down'));
      final container = buildContainer(profile: _selectedProfile('HK-00'));

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      expect(container.read(currentProfileProvider)?.selectedMap, {
        'Proxy': 'HK-00',
      });
    });

    test(
      'rolls back to the last selection the Core applied, not the last tap',
      () async {
        when(() => core.changeProxy(any())).thenThrow(StateError('core down'));
        final container = buildContainer(profile: _selectedProfile('HK-00'));
        final action = actionOf(container);

        action.changeProxyDebounce('Proxy', 'HK-01');
        action.changeProxyDebounce('Proxy', 'HK-02');
        expect(container.read(currentProfileProvider)?.selectedMap, {
          'Proxy': 'HK-02',
        });

        await action.changeProxy(groupName: 'Proxy', proxyName: 'HK-02');

        expect(container.read(currentProfileProvider)?.selectedMap, {
          'Proxy': 'HK-00',
        });
        debouncer.cancel((FunctionTag.changeProxy, 'Proxy'));
      },
    );
  });

  group('proxyDelayTest', () {
    test('marks the node pending while it runs, then records it', () async {
      late ProviderContainer container;
      final observed = <bool>[];
      when(() => core.asyncTestDelay(_testUrl, 'HK-01', any())).thenAnswer((
        _,
      ) async {
        observed.add(
          container.read(pendingDelayTestsProvider).containsKey(_delayKey),
        );
        return const Delay(name: 'HK-01', url: _testUrl, value: 128);
      });
      container = _delayContainer(buildContainer);

      await actionOf(container).proxyDelayTest(_proxy);

      expect(observed, [true]);
      expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], 128);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('keeps the last measurement when the Core does not answer', () async {
      when(
        () => core.asyncTestDelay(_testUrl, 'HK-01', any()),
      ).thenAnswer((_) async => null);
      final container = _delayContainer(buildContainer);
      container
          .read(delayDataSourceProvider.notifier)
          .setDelay(const Delay(name: 'HK-01', url: _testUrl, value: 42));

      await actionOf(container).proxyDelayTest(_proxy);

      expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], 42);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('falls back to untested when a throwing call had no value', () async {
      when(
        () => core.asyncTestDelay(_testUrl, 'HK-01', any()),
      ).thenThrow(StateError('channel is gone'));
      final container = _delayContainer(buildContainer);

      await actionOf(container).proxyDelayTest(_proxy);

      expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], null);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('does nothing when the resolved proxy name is empty', () async {
      final container = buildContainer();

      await actionOf(container).proxyDelayTest(const Proxy(name: '', type: ''));

      expect(container.read(delayDataSourceProvider), isEmpty);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
      verifyNever(() => core.asyncTestDelay(any(), any(), any()));
    });
  });

  group('delayTest', () {
    test('measures every proxy and bumps the sort counter', () async {
      when(() => core.asyncTestDelay(_testUrl, any(), any())).thenAnswer(
        (invocation) async => Delay(
          name: invocation.positionalArguments[1] as String,
          url: _testUrl,
          value: 10,
        ),
      );
      final container = _delayContainer(buildContainer);
      final before = container.read(sortNumProvider);

      await actionOf(
        container,
      ).delayTest(const [_proxy, Proxy(name: 'HK-02', type: 'ss')]);

      final delays = container.read(delayDataSourceProvider)[_testUrl];
      expect(delays?['HK-01'], 10);
      expect(delays?['HK-02'], 10);
      expect(container.read(sortNumProvider), before + 1);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('lands a run of quick results in batches, not one per node', () async {
      when(() => core.asyncTestDelay(_testUrl, any(), any())).thenAnswer(
        (invocation) async => Delay(
          name: invocation.positionalArguments[1] as String,
          url: _testUrl,
          value: 10,
        ),
      );
      final container = _delayContainer(buildContainer);
      var delayChanges = 0;
      var pendingChanges = 0;
      container.listen(delayDataSourceProvider, (_, _) => delayChanges++);
      container.listen(pendingDelayTestsProvider, (_, _) => pendingChanges++);
      final proxies = List.generate(
        1000,
        (index) => Proxy(name: 'HK-$index', type: 'ss'),
      );

      await actionOf(container).delayTest(proxies);

      expect(
        container.read(delayDataSourceProvider)[_testUrl],
        hasLength(1000),
      );
      expect(container.read(pendingDelayTestsProvider), isEmpty);
      expect(delayChanges, 1);
      expect(pendingChanges, lessThanOrEqualTo(2));
    });

    test(
      'marks only nodes the pool runs as running, the rest queued',
      () async {
        final answers = <String, Completer<Delay?>>{};
        when(() => core.asyncTestDelay(_testUrl, any(), any())).thenAnswer(
          (invocation) => answers
              .putIfAbsent(
                invocation.positionalArguments[1] as String,
                Completer<Delay?>.new,
              )
              .future,
        );
        final container = _delayContainer(buildContainer);
        final proxies = List.generate(
          maxConcurrentDelayTests + 1,
          (index) => Proxy(name: 'HK-$index', type: 'ss'),
        );
        DelayTestPhase? phaseOf(int index) => container.read(
          pendingDelayTestsProvider,
        )[delayTestKey(_testUrl, 'HK-$index')];

        final run = actionOf(container).delayTest(proxies);

        expect(phaseOf(0), DelayTestPhase.running);
        expect(phaseOf(maxConcurrentDelayTests - 1), DelayTestPhase.running);
        expect(phaseOf(maxConcurrentDelayTests), DelayTestPhase.queued);

        answers['HK-0']!.complete(null);
        await Future<void>.delayed(renderThrottleDuration * 2);

        expect(phaseOf(0), isNull);
        expect(phaseOf(maxConcurrentDelayTests), DelayTestPhase.running);

        for (final answer in answers.values) {
          if (!answer.isCompleted) {
            answer.complete(null);
          }
        }
        await run;

        expect(container.read(pendingDelayTestsProvider), isEmpty);
      },
    );

    test('probes a node that appears twice only once', () async {
      when(() => core.asyncTestDelay(_testUrl, 'HK-01', any())).thenAnswer(
        (_) async => const Delay(name: 'HK-01', url: _testUrl, value: 10),
      );
      final container = _delayContainer(buildContainer);

      await actionOf(container).delayTest(const [_proxy, _proxy]);

      verify(() => core.asyncTestDelay(_testUrl, 'HK-01', any())).called(1);
    });

    test('passes the delay test timeout setting to the core', () async {
      when(() => core.asyncTestDelay(_testUrl, 'HK-01', any())).thenAnswer(
        (_) async => const Delay(name: 'HK-01', url: _testUrl, value: 10),
      );
      final container = _delayContainer(buildContainer);
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(delayTestTimeout: 2000));

      await actionOf(container).delayTest(const [_proxy]);

      verify(
        () => core.asyncTestDelay(
          _testUrl,
          'HK-01',
          const Duration(milliseconds: 2000),
        ),
      ).called(1);
    });

    test('testing groups probes a shared node once per test URL', () async {
      const otherUrl = 'http://other.test';
      when(() => core.asyncTestDelay(any(), any(), any())).thenAnswer(
        (invocation) async => Delay(
          url: invocation.positionalArguments[0] as String,
          name: invocation.positionalArguments[1] as String,
          value: 10,
        ),
      );
      final container = _delayContainer(buildContainer);
      final before = container.read(sortNumProvider);

      await actionOf(container).delayTestGroups([
        _group('A', const [_proxy]),
        _group('B', const [_proxy, Proxy(name: 'HK-02', type: 'ss')]),
        const Group(
          type: GroupType.URLTest,
          name: 'C',
          testUrl: otherUrl,
          all: [_proxy],
        ),
      ]);

      verify(() => core.asyncTestDelay(_testUrl, 'HK-01', any())).called(1);
      verify(() => core.asyncTestDelay(_testUrl, 'HK-02', any())).called(1);
      verify(() => core.asyncTestDelay(otherUrl, 'HK-01', any())).called(1);
      expect(container.read(sortNumProvider), before + 1);
    });

    test(
      'testing a page group probes the nodes the timeout filter hides',
      () async {
        when(() => core.asyncTestDelay(_testUrl, any(), any())).thenAnswer(
          (invocation) async => Delay(
            name: invocation.positionalArguments[1] as String,
            url: _testUrl,
            value: 10,
          ),
        );
        final container = _delayContainer(buildContainer);
        container
            .read(groupsProvider.notifier)
            .update(
              (_) => [
                _group('Proxy', const [
                  _proxy,
                  Proxy(name: 'HK-02', type: 'ss'),
                  Proxy(name: 'JP-01', type: 'ss'),
                ]),
              ],
            );
        container
            .read(delayDataSourceProvider.notifier)
            .setDelay(const Delay(url: _testUrl, name: 'HK-02', value: -1));
        container
            .read(proxiesStyleSettingProvider.notifier)
            .update((state) => state.copyWith(hideTimeoutProxies: true));
        container.read(queryProvider(QueryTag.proxies).notifier).value = 'HK';

        await actionOf(container).delayTestPageGroup('Proxy');

        verify(() => core.asyncTestDelay(_testUrl, 'HK-01', any())).called(1);
        verify(() => core.asyncTestDelay(_testUrl, 'HK-02', any())).called(1);
        verifyNever(() => core.asyncTestDelay(_testUrl, 'JP-01', any()));
      },
    );

    test(
      'a group tested away from the proxies page ignores its search',
      () async {
        when(() => core.asyncTestDelay(_testUrl, any(), any())).thenAnswer(
          (invocation) async => Delay(
            name: invocation.positionalArguments[1] as String,
            url: _testUrl,
            value: 10,
          ),
        );
        final container = _delayContainer(buildContainer);
        container
            .read(groupsProvider.notifier)
            .update(
              (_) => [
                _group('Proxy', const [
                  _proxy,
                  Proxy(name: 'JP-01', type: 'ss'),
                ]),
              ],
            );
        container.listen(queryProvider(QueryTag.proxies), (_, _) {});
        container.read(queryProvider(QueryTag.proxies).notifier).value = 'HK';

        await actionOf(
          container,
        ).delayTestPageGroup('Proxy', matchSearch: false);

        verify(() => core.asyncTestDelay(_testUrl, 'HK-01', any())).called(1);
        verify(() => core.asyncTestDelay(_testUrl, 'JP-01', any())).called(1);
      },
    );

    test('a page group holds its testing mark until the run settles', () async {
      final release = Completer<Delay?>();
      when(
        () => core.asyncTestDelay(_testUrl, 'HK-01', any()),
      ).thenAnswer((_) => release.future);
      final container = _delayContainer(buildContainer);
      container
          .read(groupsProvider.notifier)
          .update(
            (_) => [
              _group('Proxy', const [_proxy]),
            ],
          );

      final run = actionOf(container).delayTestPageGroup('Proxy');
      await actionOf(container).delayTestPageGroup('Proxy');

      expect(container.read(delayTestingGroupsProvider), {'Proxy'});
      release.completeError(
        const CoreMethodException(code: 'internal_error', message: 'boom'),
      );
      await run;

      verify(() => core.asyncTestDelay(_testUrl, 'HK-01', any())).called(1);
      expect(container.read(delayTestingGroupsProvider), isEmpty);
    });

    test('stops the run once the transport is gone', () async {
      var calls = 0;
      when(() => core.asyncTestDelay(_testUrl, any(), any())).thenAnswer((
        _,
      ) async {
        calls++;
        throw const CoreMethodException(
          code: 'transport_disconnected',
          message: 'the Core is gone',
        );
      });
      final container = _delayContainer(buildContainer);
      final proxies = List.generate(
        maxConcurrentDelayTests * 3,
        (index) => Proxy(name: 'HK-$index', type: 'ss'),
      );

      await actionOf(container).delayTest(proxies);

      expect(calls, lessThanOrEqualTo(maxConcurrentDelayTests));
      expect(calls, lessThan(proxies.length));
      expect(container.read(delayDataSourceProvider), isEmpty);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('a proxy that answers nothing leaves the rest of the run', () async {
      var calls = 0;
      when(() => core.asyncTestDelay(_testUrl, any(), any())).thenAnswer((
        invocation,
      ) async {
        calls++;
        final name = invocation.positionalArguments[1] as String;
        if (name == 'HK-1') {
          return null;
        }
        return Delay(name: name, url: _testUrl, value: 10);
      });
      final container = _delayContainer(buildContainer);
      final proxies = List.generate(
        8,
        (index) => Proxy(name: 'HK-$index', type: 'ss'),
      );

      await actionOf(container).delayTest(proxies);

      expect(calls, proxies.length);
      final delays = container.read(delayDataSourceProvider)[_testUrl];
      expect(delays?.length, proxies.length - 1);
      expect(delays?['HK-1'], isNull);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('a proxy that fails leaves the rest of the run', () async {
      var calls = 0;
      when(() => core.asyncTestDelay(_testUrl, any(), any())).thenAnswer((
        invocation,
      ) async {
        calls++;
        final name = invocation.positionalArguments[1] as String;
        if (name == 'HK-1') {
          throw const CoreMethodException(
            code: 'internal_error',
            message: 'internal panic',
          );
        }
        return Delay(name: name, url: _testUrl, value: 10);
      });
      final container = _delayContainer(buildContainer);
      final proxies = List.generate(
        8,
        (index) => Proxy(name: 'HK-$index', type: 'ss'),
      );

      await actionOf(container).delayTest(proxies);

      expect(calls, proxies.length);
      final delays = container.read(delayDataSourceProvider)[_testUrl];
      expect(delays?.length, proxies.length - 1);
      expect(delays?['HK-1'], isNull);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('drops every spinner when the Core goes away mid-run', () async {
      final release = Completer<Delay?>();
      when(
        () => core.asyncTestDelay(_testUrl, any(), any()),
      ).thenAnswer((_) => release.future);
      final container = _delayContainer(buildContainer);
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;

      final run = actionOf(
        container,
      ).delayTest(const [_proxy, Proxy(name: 'HK-02', type: 'ss')]);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(pendingDelayTestsProvider), isNotEmpty);

      container.read(coreStatusProvider.notifier).value =
          CoreStatus.disconnected;
      expect(container.read(pendingDelayTestsProvider), isEmpty);

      release.complete(const Delay(name: 'HK-01', url: _testUrl, value: 10));
      await run;

      expect(container.read(delayDataSourceProvider), isEmpty);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });
  });

  group('updateProvider', () {
    test(
      'stores the refreshed provider and clears the updating flag',
      () async {
        final refreshed = _provider('geo', count: 5);
        final release = Completer<String>();
        when(
          () => core.updateExternalProvider('geo'),
        ).thenAnswer((_) => release.future);
        when(
          () => core.getExternalProvider('geo'),
        ).thenAnswer((_) async => refreshed);
        final container = buildContainer();
        container.read(providersProvider.notifier).value = [_provider('geo')];

        final update = actionOf(
          container,
        ).updateProvider(_provider('geo'), showLoading: true);

        expect(container.read(isUpdatingProvider('provider_geo')), isTrue);

        release.complete('');
        final message = await update;

        expect(message, isEmpty);
        expect(container.read(providersProvider), [refreshed]);
        expect(container.read(isUpdatingProvider('provider_geo')), isFalse);
      },
    );

    testWidgets('the stale sweep does not interrupt the provider update', (
      tester,
    ) async {
      final refreshed = _provider('geo', count: 8);
      final release = Completer<String>();
      when(
        () => core.updateExternalProvider('geo'),
      ).thenAnswer((_) => release.future);
      when(
        () => core.getExternalProvider('geo'),
      ).thenAnswer((_) async => refreshed);
      final container = buildContainer();
      container.read(updatingActionProvider.notifier);
      container.read(providersProvider.notifier).value = [_provider('geo')];

      final update = actionOf(
        container,
      ).updateProvider(_provider('geo'), showLoading: true);

      await tester.pump(updatingStaleTimeout + updatingSweepInterval);

      expect(container.read(isUpdatingProvider('provider_geo')), isFalse);

      release.complete('');

      expect(await update, isEmpty);
      expect(container.read(providersProvider), [refreshed]);

      await tester.pump(Duration.zero);
    });

    testWidgets('a core disconnect clears the provider updating state', (
      tester,
    ) async {
      final release = Completer<String>();
      when(
        () => core.updateExternalProvider('geo'),
      ).thenAnswer((_) => release.future);
      when(
        () => core.getExternalProvider('geo'),
      ).thenAnswer((_) async => _provider('geo'));
      final container = buildContainer();
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;

      final update = actionOf(
        container,
      ).updateProvider(_provider('geo'), showLoading: true);

      expect(container.read(isUpdatingProvider('provider_geo')), isTrue);

      container.read(coreStatusProvider.notifier).value =
          CoreStatus.disconnected;
      await tester.pump();

      expect(container.read(isUpdatingProvider('provider_geo')), isFalse);

      release.complete('');
      await update;
      await tester.pump(Duration.zero);
    });

    test('returns the core message without storing a provider', () async {
      when(
        () => core.updateExternalProvider('geo'),
      ).thenAnswer((_) async => 'update failed');
      final container = buildContainer();

      final message = await actionOf(
        container,
      ).updateProvider(_provider('geo'), showLoading: true);

      expect(message, 'update failed');
      expect(container.read(providersProvider), isEmpty);
      expect(container.read(isUpdatingProvider('provider_geo')), isFalse);
      verifyNever(() => core.getExternalProvider(any()));
    });

    test('clears the updating flag when core throws', () async {
      when(
        () => core.updateExternalProvider('geo'),
      ).thenThrow(StateError('boom'));
      final container = buildContainer();

      await expectLater(
        actionOf(container).updateProvider(_provider('geo'), showLoading: true),
        throwsStateError,
      );

      expect(container.read(isUpdatingProvider('provider_geo')), isFalse);
    });
  });

  group('sideLoadExternalProvider', () {
    test('stores the provider after a successful side load', () async {
      final refreshed = _provider('rules', count: 3);
      final release = Completer<String>();
      when(
        () => core.sideLoadExternalProvider(
          providerName: 'rules',
          data: 'payload',
        ),
      ).thenAnswer((_) => release.future);
      when(
        () => core.getExternalProvider('rules'),
      ).thenAnswer((_) async => refreshed);
      final container = buildContainer();
      container.read(providersProvider.notifier).value = [_provider('rules')];

      final sideLoad = actionOf(container).sideLoadExternalProvider(
        _provider('rules'),
        'payload',
        showLoading: true,
      );

      expect(container.read(isUpdatingProvider('provider_rules')), isTrue);

      release.complete('');
      final message = await sideLoad;

      expect(message, isEmpty);
      expect(container.read(providersProvider), [refreshed]);
      expect(container.read(isUpdatingProvider('provider_rules')), isFalse);
    });

    test('surfaces the core message and skips the refresh', () async {
      when(
        () => core.sideLoadExternalProvider(providerName: 'rules', data: 'bad'),
      ).thenAnswer((_) async => 'invalid payload');
      final container = buildContainer();

      final message = await actionOf(
        container,
      ).sideLoadExternalProvider(_provider('rules'), 'bad');

      expect(message, 'invalid payload');
      verifyNever(() => core.getExternalProvider(any()));
    });
  });

  group('addToLocalProxies', () {
    const hongKong = CustomProxy(
      id: 5,
      definition: {'name': 'HK', 'type': 'ss', 'server': 'hk.example.com'},
    );

    late db.Database testDatabase;

    setUp(() async {
      testDatabase = db.Database(NativeDatabase.memory());
      db.database = testDatabase;
      await testDatabase.customProxies.put(hongKong.toCompanion('a0'));
    });

    tearDown(() => testDatabase.close());

    test(
      'adds the running proxy after the app proxies, without its dialer',
      () async {
        when(() => core.getProxyDefinition('SG')).thenAnswer(
          (_) async => {
            'name': 'SG',
            'type': 'ss',
            'server': 'sg.example.com',
            'dialer-proxy': 'Relay',
          },
        );

        await actionOf(buildContainer()).addToLocalProxies('SG');

        final proxies = await testDatabase.customProxiesDao.query().get();
        expect([for (final proxy in proxies) proxy.name], ['HK', 'SG']);
        expect(proxies.last.definition, {
          'name': 'SG',
          'type': 'ss',
          'server': 'sg.example.com',
        });
      },
    );

    test('adds nothing for a proxy an app proxy already holds', () async {
      when(
        () => core.getProxyDefinition('Hong Kong'),
      ).thenAnswer((_) async => {...hongKong.definition, 'name': 'Hong Kong'});

      await actionOf(buildContainer()).addToLocalProxies('Hong Kong');

      expect(await testDatabase.customProxiesDao.query().get(), [
        hongKong.copyWith(order: 'a0'),
      ]);
    });

    test('names a proxy the running config does not define', () async {
      when(() => core.getProxyDefinition('Gone')).thenAnswer((_) async => null);

      await expectLater(
        actionOf(buildContainer()).addToLocalProxies('Gone'),
        throwsA(
          isA<MessageException>().having(
            (error) => error.message,
            'message',
            currentAppLocalizations.customIssueMissingProxies('Gone'),
          ),
        ),
      );
    });
  });

  group('current profile mutations', () {
    test('updateCurrentGroupName writes the new group onto the profile', () {
      final profile = Profile.normal(label: 'p');
      final container = buildContainer(profile: profile);

      actionOf(container).updateCurrentGroupName('Proxy');

      expect(container.read(profilesProvider).single.currentGroupName, 'Proxy');
    });

    test('updateCurrentGroupName is a no-op for the same group', () {
      final profile = Profile.normal(
        label: 'p',
      ).copyWith(currentGroupName: 'Proxy');
      final container = buildContainer(profile: profile);

      actionOf(container).updateCurrentGroupName('Proxy');

      expect(container.read(profilesProvider).single, same(profile));
    });

    test('updateCurrentUnfoldSet is a no-op without a current profile', () {
      final container = buildContainer();

      expect(
        () => actionOf(container).updateCurrentUnfoldSet({'Proxy'}),
        returnsNormally,
      );
      expect(container.read(profilesProvider), isEmpty);
    });

    test('toggleFavorite adds and removes a proxy on the current profile', () {
      final profile = Profile.normal(label: 'p');
      final container = buildContainer(profile: profile);

      actionOf(container).toggleFavorite('HK-01');
      actionOf(container).toggleFavorite('JP-01');
      expect(container.read(profilesProvider).single.favoriteSet, {
        'HK-01',
        'JP-01',
      });

      actionOf(container).toggleFavorite('HK-01');
      expect(container.read(profilesProvider).single.favoriteSet, {'JP-01'});
    });

    test('updateCurrentUnfoldSet stores the set on the current profile', () {
      final profile = Profile.normal(label: 'p');
      final container = buildContainer(profile: profile);

      actionOf(container).updateCurrentUnfoldSet({'Proxy', 'Auto'});

      expect(container.read(profilesProvider).single.unfoldSet, {
        'Proxy',
        'Auto',
      });
    });
  });
}

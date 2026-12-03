import 'dart:async';

import 'package:rainclash/core/controller.dart';
import 'package:rainclash/core/interface.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/database.dart';
import 'package:rainclash/providers/action.dart';
import 'package:rainclash/providers/app.dart';
import 'package:rainclash/providers/config.dart';
import 'package:rainclash/providers/core.dart';
import 'package:rainclash/providers/kill_switch.dart';
import 'package:rainclash/providers/state.dart';
import 'package:rainclash/providers/on_demand.dart';
import 'package:rainclash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../helpers/test_profiles.dart';

class MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

class _DisarmRecordingHost extends KillSwitchHostState {
  int disarmOnUserStops = 0;

  @override
  Future<void> disarmOnUserStop() async {
    disarmOnUserStops++;
  }
}

class _DisarmHelper extends KillSwitchHostState {
  int disarms = 0;
  Error? error;

  @override
  Future<void> disarm() async {
    disarms++;
    final failure = error;
    if (failure != null) throw failure;
  }
}

class _SetupRunRecorder extends SetupAction {
  int revision = 0;
  final calls = <({bool running, bool initialize})>[];

  @override
  int get runIntentRevision => revision;

  @override
  Future<bool> setRunning(
    bool running, {
    bool initialize = false,
    bool silence = false,
    Object? owner,
    bool allowPrompt = false,
  }) async {
    revision++;
    calls.add((running: running, initialize: initialize));
    return true;
  }
}

class _CoreStartRecorder extends CoreAction {
  int starts = 0;
  bool startResult = true;
  Completer<bool>? pendingStart;
  final started = Completer<void>();

  @override
  Future<bool> startCore({bool silence = false, bool allowPrompt = false}) {
    starts++;
    if (!started.isCompleted) started.complete();
    return pendingStart?.future ?? Future.value(startResult);
  }
}

const runningVersion = '0.8.96';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockCoreHandlerInterface core;

  setUpAll(() {
    core = MockCoreHandlerInterface();
    globalState.packageInfo = PackageInfo(
      appName: 'RainClash',
      packageName: 'com.rainclash',
      version: runningVersion,
      buildNumber: '1',
    );
  });

  setUp(() => reset(core));

  ProviderContainer buildContainer({List<Override> overrides = const []}) {
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        profilesProvider.overrideWith(TestProfiles.new),
        ...overrides,
      ],
    );
    globalState.container = container;
    addTearDown(container.dispose);
    return container;
  }

  group('CommonAction.toggleRunning', () {
    test(
      'a paused running session resumes without issuing a new run intent',
      () async {
        final setup = _SetupRunRecorder();
        final container = buildContainer(
          overrides: [
            setupActionProvider.overrideWith(() => setup),
            isStartProvider.overrideWithValue(true),
            suspendProvider.overrideWithValue(true),
          ],
        );
        unawaited(
          container.read(commonActionProvider.notifier).toggleRunning(),
        );
        await Future<void>.delayed(Duration.zero);
        expect(container.read(onDemandOverrideProvider).paused, isFalse);
        expect(setup.calls, isEmpty);
      },
    );

    test('starts a disconnected Core before an initialized run', () async {
      final coreAction = _CoreStartRecorder();
      final setupAction = _SetupRunRecorder();
      final container = buildContainer(
        overrides: [
          coreActionProvider.overrideWith(() => coreAction),
          setupActionProvider.overrideWith(() => setupAction),
        ],
      );

      unawaited(container.read(commonActionProvider.notifier).toggleRunning());
      await coreAction.started.future;
      for (var i = 0; i < 4 && setupAction.calls.isEmpty; i++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(coreAction.starts, 1);
      expect(setupAction.calls, [(running: true, initialize: true)]);
      expect(container.read(initProvider), isTrue);
    });

    test(
      'uses the existing connected Core without starting it again',
      () async {
        final coreAction = _CoreStartRecorder();
        final setupAction = _SetupRunRecorder();
        final container = buildContainer(
          overrides: [
            coreActionProvider.overrideWith(() => coreAction),
            setupActionProvider.overrideWith(() => setupAction),
          ],
        );
        container.read(coreStatusProvider.notifier).value =
            CoreStatus.connected;
        container.read(initProvider.notifier).value = true;

        unawaited(
          container.read(commonActionProvider.notifier).toggleRunning(),
        );
        for (var i = 0; i < 4 && setupAction.calls.isEmpty; i++) {
          await Future<void>.delayed(Duration.zero);
        }

        expect(coreAction.starts, 0);
        expect(setupAction.calls, [(running: true, initialize: false)]);
      },
    );

    test('does not run setup if starting a disconnected Core fails', () async {
      final coreAction = _CoreStartRecorder()..startResult = false;
      final setupAction = _SetupRunRecorder();
      final container = buildContainer(
        overrides: [
          coreActionProvider.overrideWith(() => coreAction),
          setupActionProvider.overrideWith(() => setupAction),
        ],
      );

      unawaited(container.read(commonActionProvider.notifier).toggleRunning());
      await coreAction.started.future;
      await Future<void>.delayed(Duration.zero);

      expect(setupAction.calls, isEmpty);
      expect(container.read(initProvider), isFalse);
    });

    test('a newer stop intent supersedes a pending Core start', () async {
      final coreAction = _CoreStartRecorder()..pendingStart = Completer<bool>();
      final setupAction = _SetupRunRecorder();
      final container = buildContainer(
        overrides: [
          coreActionProvider.overrideWith(() => coreAction),
          setupActionProvider.overrideWith(() => setupAction),
        ],
      );

      unawaited(container.read(commonActionProvider.notifier).toggleRunning());
      await coreAction.started.future;
      await setupAction.setRunning(false);
      coreAction.pendingStart!.complete(true);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(setupAction.calls, [(running: false, initialize: false)]);
      expect(container.read(initProvider), isFalse);
    });
  });

  group('CommonAction.setRunning', () {
    test(
      'explicit start prepares a disconnected Core before applying settings',
      () async {
        final coreAction = _CoreStartRecorder();
        final setupAction = _SetupRunRecorder();
        final container = buildContainer(
          overrides: [
            coreActionProvider.overrideWith(() => coreAction),
            setupActionProvider.overrideWith(() => setupAction),
          ],
        );
        await container.read(commonActionProvider.notifier).setRunning(true);
        expect(coreAction.starts, 1);
        expect(setupAction.calls, [(running: true, initialize: true)]);
        expect(container.read(initProvider), isTrue);
      },
    );

    test('explicit stop never starts a disconnected Core', () async {
      final coreAction = _CoreStartRecorder();
      final setupAction = _SetupRunRecorder();
      final container = buildContainer(
        overrides: [
          coreActionProvider.overrideWith(() => coreAction),
          setupActionProvider.overrideWith(() => setupAction),
        ],
      );
      await container.read(commonActionProvider.notifier).setRunning(false);
      expect(coreAction.starts, 0);
      expect(setupAction.calls, [(running: false, initialize: false)]);
    });

    test('explicit start resumes an on-demand pause', () async {
      final container = buildContainer(
        overrides: [
          setupActionProvider.overrideWith(() => _SetupRunRecorder()),
          coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
          isStartProvider.overrideWithValue(true),
          suspendProvider.overrideWithValue(true),
        ],
      );

      await container.read(commonActionProvider.notifier).setRunning(true);

      expect(container.read(onDemandOverrideProvider).paused, isFalse);
    });

    test('explicit stop supersedes an in-flight external start', () async {
      final coreAction = _CoreStartRecorder()..pendingStart = Completer<bool>();
      final setupAction = _SetupRunRecorder();
      final container = buildContainer(
        overrides: [
          coreActionProvider.overrideWith(() => coreAction),
          setupActionProvider.overrideWith(() => setupAction),
        ],
      );
      final action = container.read(commonActionProvider.notifier);
      final pending = action.setRunning(true);
      await coreAction.started.future;
      await action.setRunning(false);
      coreAction.pendingStart!.complete(true);
      await pending;
      expect(setupAction.calls, [(running: false, initialize: false)]);
      expect(container.read(initProvider), isFalse);
    });
  });

  group('CommonAction.updateMode', () {
    test('advances through every mode and wraps back to the first', () {
      final container = buildContainer();
      final action = container.read(commonActionProvider.notifier);
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.values.first));

      final seen = <Mode>[container.read(patchClashConfigProvider).mode];
      for (var i = 0; i < Mode.values.length; i++) {
        action.updateMode();
        seen.add(container.read(patchClashConfigProvider).mode);
      }

      expect(seen.sublist(0, Mode.values.length), Mode.values);
      expect(seen.last, Mode.values.first, reason: 'wraps after the last mode');
    });
  });

  group('CommonAction.updateSpeedStatistics', () {
    test('toggles the tray title flag both ways', () {
      final container = buildContainer();
      final action = container.read(commonActionProvider.notifier);
      final initial = container.read(appSettingProvider).showTrayTitle;

      action.updateSpeedStatistics();
      expect(container.read(appSettingProvider).showTrayTitle, !initial);

      action.updateSpeedStatistics();
      expect(container.read(appSettingProvider).showTrayTitle, initial);
    });
  });

  group('CommonAction.updateTraffic', () {
    test('records the sampled traffic and the running total', () async {
      final container = buildContainer();
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(onlyStatisticsProxy: true));
      when(
        () => core.getTraffic(true),
      ).thenAnswer((_) async => const Traffic(up: 10, down: 20));
      when(
        () => core.getTotalTraffic(true),
      ).thenAnswer((_) async => const Traffic(up: 100, down: 200));

      await container.read(commonActionProvider.notifier).updateTraffic();

      expect(container.read(trafficsProvider).list.last.up, 10);
      expect(container.read(trafficsProvider).list.last.down, 20);
      expect(
        container.read(totalTrafficProvider),
        const Traffic(up: 100, down: 200),
      );
      verify(() => core.getTraffic(true)).called(1);
      verify(() => core.getTotalTraffic(true)).called(1);
    });

    test('swallows a core failure and leaves the total untouched', () async {
      final container = buildContainer();
      final before = container.read(totalTrafficProvider);
      when(() => core.getTraffic(any())).thenThrow(StateError('core down'));

      await expectLater(
        container.read(commonActionProvider.notifier).updateTraffic(),
        completes,
      );
      expect(container.read(totalTrafficProvider), before);
    });

    test('does not record a total when only the total call fails', () async {
      final container = buildContainer();
      final before = container.read(totalTrafficProvider);
      when(
        () => core.getTraffic(any()),
      ).thenAnswer((_) async => const Traffic(up: 1, down: 2));
      when(() => core.getTotalTraffic(any())).thenThrow(StateError('boom'));

      await container.read(commonActionProvider.notifier).updateTraffic();

      expect(container.read(trafficsProvider).list.last.up, 1);
      expect(container.read(totalTrafficProvider), before);
    });

    test(
      'drops concurrent in-flight updates while one is in progress',
      () async {
        final container = buildContainer();
        final completer = Completer<Traffic>();
        when(() => core.getTraffic(any())).thenAnswer((_) => completer.future);
        when(
          () => core.getTotalTraffic(any()),
        ).thenAnswer((_) => completer.future);

        final first = container
            .read(commonActionProvider.notifier)
            .updateTraffic();
        final second = container
            .read(commonActionProvider.notifier)
            .updateTraffic();

        await expectLater(second, completes);
        completer.complete(const Traffic(up: 5, down: 10));
        await first;

        verify(() => core.getTraffic(any())).called(1);
        verify(() => core.getTotalTraffic(any())).called(1);
      },
    );
  });

  group('CommonAction.autoCheckUpdate', () {
    test('returns without a network call when the setting is off', () async {
      final container = buildContainer();
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(autoCheckUpdate: false));

      await expectLater(
        container.read(commonActionProvider.notifier).autoCheckUpdate(),
        completion(isFalse),
      );
    });
  });

  group('CommonAction turns a standard kill switch off on a user stop', () {
    test('turning the run off disarms once', () async {
      final host = _DisarmRecordingHost();
      final setup = _SetupRunRecorder();
      final container = buildContainer(
        overrides: [
          killSwitchHostStateProvider.overrideWith(() => host),
          setupActionProvider.overrideWith(() => setup),
          isStartProvider.overrideWithValue(true),
        ],
      );

      await container.read(commonActionProvider.notifier).toggleRunning();

      expect(host.disarmOnUserStops, 1);
      expect(setup.calls, [(running: false, initialize: false)]);
    });

    test('turning the run on never disarms', () async {
      final host = _DisarmRecordingHost();
      final setup = _SetupRunRecorder();
      final coreAction = _CoreStartRecorder();
      final container = buildContainer(
        overrides: [
          killSwitchHostStateProvider.overrideWith(() => host),
          setupActionProvider.overrideWith(() => setup),
          coreActionProvider.overrideWith(() => coreAction),
        ],
      );

      await container.read(commonActionProvider.notifier).toggleRunning();

      expect(setup.calls, [(running: true, initialize: true)]);
      expect(host.disarmOnUserStops, 0);
    });
  });

  group('KillSwitchHostState.disarmOnUserStop', () {
    ProviderContainer hostContainer(
      _DisarmHelper helper,
      KillSwitchMode? mode,
    ) {
      return buildContainer(
        overrides: [
          killSwitchHostStateProvider.overrideWith(() => helper),
          networkSettingProvider.overrideWithBuild(
            (_, _) => NetworkProps(killSwitch: mode),
          ),
        ],
      );
    }

    test('a standard block is lifted only on the host layer', () async {
      final helper = _DisarmHelper();
      final container = hostContainer(helper, KillSwitchMode.standard);

      await container
          .read(killSwitchHostStateProvider.notifier)
          .disarmOnUserStop();

      expect(helper.disarms, killSwitchHostLayer ? 1 : 0);
    });

    test('an always block is never lifted by a user stop', () async {
      final helper = _DisarmHelper();
      final container = hostContainer(helper, KillSwitchMode.always);

      await container
          .read(killSwitchHostStateProvider.notifier)
          .disarmOnUserStop();

      expect(helper.disarms, 0);
    });

    test('without a kill switch nothing is disarmed', () async {
      final helper = _DisarmHelper();
      final container = hostContainer(helper, null);

      await container
          .read(killSwitchHostStateProvider.notifier)
          .disarmOnUserStop();

      expect(helper.disarms, 0);
    });

    test('a failing disarm is logged and does not escape', () async {
      final helper = _DisarmHelper()..error = StateError('helper down');
      final container = hostContainer(helper, KillSwitchMode.standard);

      await expectLater(
        container.read(killSwitchHostStateProvider.notifier).disarmOnUserStop(),
        completes,
      );
    });
  });
}

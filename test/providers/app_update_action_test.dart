import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rainclash/common/app_update_state.dart';
import 'package:rainclash/common/app_update.dart';
import 'package:rainclash/common/update.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/plugins/app.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/subscriptions/metadata/hints.dart';
import 'package:rainclash/subscriptions/metadata/metadata.dart';
import 'package:rainclash/subscriptions/metadata/provider_config.dart';
import 'package:riverpod/misc.dart' show Override;
import 'package:riverpod/riverpod.dart';

import '../helpers/test_update_runtime.dart';

Future<void> settleUntil(bool Function() condition) async {
  for (var attempt = 0; attempt < 200 && !condition(); attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue);
}

/// Removes [directory] once the background writes of a finished test have
/// landed: an automatic install keeps persisting its state after the test
/// returns, so the first attempt can find the directory non-empty.
Future<void> deleteDirectory(Directory directory) async {
  for (var attempt = 1; ; attempt++) {
    try {
      await directory.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 100) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }
}

class _CountingRuntime extends TestUpdateRuntime {
  _CountingRuntime(super.root);

  int checks = 0;

  @override
  Duration checkInterval = const Duration(hours: 1);

  @override
  Future<AppUpdateRelease?> check(
    UpdateChannel channel, {
    Uri? mirror,
    bool preferMirror = false,
  }) {
    checks++;
    return super.check(channel, mirror: mirror, preferMirror: preferMirror);
  }
}

class _PendingCoreAction extends CoreAction {
  final result = Completer<bool>();

  @override
  Future<bool> startCore({bool silence = false, bool allowPrompt = false}) =>
      result.future;
}

class _FakeSystemAction extends SystemAction {
  int exits = 0;

  @override
  Future<void> handleExit([bool needSave = true]) async => exits++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late TestUpdateRuntime runtime;
  late ProviderContainer container;
  late AppUpdateAction action;
  late String previousEnv;

  void recreate({CoreAction? coreAction}) {
    container = ProviderContainer(
      overrides: [
        appUpdateRuntimeProvider.overrideWithValue(runtime),
        providerHintsProvider.overrideWithValue(ProviderHints.empty),
        if (coreAction != null)
          coreActionProvider.overrideWith(() => coreAction),
        if (runtime.desktopMode)
          systemActionProvider.overrideWith(_FakeSystemAction.new),
      ],
    );
    globalState.container = container;
    container.listen(appSettingProvider, (_, _) {}, fireImmediately: true);
    action = container.read(appUpdateActionProvider.notifier);
  }

  AppUpdateState current() => container.read(appUpdateActionProvider);
  void settings(AppSettingProps value) =>
      container.read(appSettingProvider.notifier).update((_) => value);

  setUp(() async {
    previousEnv = globalState.appEnv;
    globalState.appEnv = 'stable';
    globalState.packageInfo = PackageInfo(
      appName: 'RainClash',
      packageName: 'com.rainclash',
      version: '0.8.95',
      buildNumber: '1',
    );
    directory = await Directory.systemTemp.createTemp(
      'rainclash-update-action-',
    );
    runtime = TestUpdateRuntime(directory);
    recreate();
  });

  tearDown(() async {
    container.dispose();
    await runtime.dispose();
    await deleteDirectory(directory);
    globalState.appEnv = previousEnv;
  });

  test(
    'a real check publishes an offer, no-update and failure separately',
    () async {
      runtime.available = testUpdateRelease();
      await action.check();
      expect(current().phase, UpdatePhase.offered);
      expect(current().asset!.sha256, isNotNull);
      runtime.available = null;
      container.dispose();
      recreate();
      await action.check();
      expect(current().phase, UpdatePhase.upToDate);
      runtime.checkFailure = const FormatException('offline');
      await action.check();
      expect(current().phase, UpdatePhase.checkFailed);
      await action.check(automatic: true);
      expect(current().phase, UpdatePhase.idle);
    },
  );

  test(
    'a download verifies before ready and retains its pending record',
    () async {
      await action.offer(testUpdateRelease());
      await action.download();
      expect(current().phase, UpdatePhase.ready);
      expect(current().verified, isTrue);
      expect(runtime.installations, 0);
      expect(runtime.downloads, 1);
      final pending = jsonDecode(
        await File('${directory.path}/pending-install.json').readAsString(),
      );
      expect(pending['verified'], isTrue);
      expect(pending['phase'], 'ready');
      await action.download();
      expect(runtime.downloads, 1);
    },
  );

  test(
    'missing digest and invalid identity never invoke the installer',
    () async {
      await action.offer(testUpdateRelease(digest: false));
      await action.download();
      expect(current().phase, UpdatePhase.verifyFailed);
      expect(runtime.downloads, 0);
      runtime.validPackage = false;
      await action.offer(testUpdateRelease(tag: 'v0.8.97'));
      await action.download();
      expect(current().phase, UpdatePhase.verifyFailed);
      await action.installNow();
      expect(runtime.installations, 0);
    },
  );

  test('native signature rejection stays a verification failure', () async {
    runtime.verifyOperation = () async =>
        throw PlatformException(code: 'APK_INVALID');
    await action.offer(testUpdateRelease());
    await action.download();
    expect(current().phase, UpdatePhase.verifyFailed);
    expect(current().verified, isFalse);
    expect(runtime.installations, 0);
  });

  test(
    'transport integrity rejection cannot be shown as a network retry',
    () async {
      runtime.downloadOperation = (_, _, _) async =>
          throw const UpdateDownloadVerificationException('Digest mismatch');
      await action.offer(testUpdateRelease());
      await action.download();
      expect(current().phase, UpdatePhase.verifyFailed);
      expect(current().verified, isFalse);
      expect(runtime.installations, 0);
    },
  );

  test('network failure preserves a resumable partial download', () async {
    runtime.downloadOperation = (path, token, progress) async {
      await File('$path.tmp').writeAsBytes(updateTestBytes.take(8).toList());
      progress(8, updateTestBytes.length);
      return 'offline';
    };
    await action.offer(testUpdateRelease());
    await action.download();
    expect(current().phase, UpdatePhase.downloadFailed);
    expect(await File('${directory.path}/update-v0.8.96.apk.tmp').length(), 8);
    runtime.downloadOperation = null;
    await action.download();
    expect(current().phase, UpdatePhase.ready);
  });

  test(
    'user pause keeps bytes and does not resume when Wi-Fi returns',
    () async {
      runtime.downloadOperation = (path, token, progress) async {
        await File('$path.tmp').writeAsBytes(updateTestBytes.take(8).toList());
        progress(8, updateTestBytes.length);
        await token.whenCancel;
        return '';
      };
      settings(const AppSettingProps(autoDownloadUpdate: true));
      await action.offer(testUpdateRelease());
      final task = action.download(automatic: true);
      await settleUntil(() => current().received == 8);
      expect(identical(action.download(), action.download()), isTrue);
      action.pause();
      await task;
      expect(current().phase, UpdatePhase.paused);
      expect(current().automaticDownload, isFalse);
      runtime.setWifi(true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(runtime.downloads, 1);
      expect(current().phase, UpdatePhase.paused);
    },
  );

  test('Wi-Fi pause resumes only while preloading remains enabled', () async {
    runtime.downloadOperation = (path, token, progress) async {
      await File('$path.tmp').writeAsBytes(updateTestBytes.take(8).toList());
      progress(8, updateTestBytes.length);
      await token.whenCancel;
      return '';
    };
    settings(
      const AppSettingProps(autoCheckUpdate: false, autoDownloadUpdate: true),
    );
    await action.offer(testUpdateRelease());
    final task = action.download(automatic: true);
    await settleUntil(() => current().received == 8);
    runtime.setWifi(false);
    await task;
    expect(current().automaticDownload, isTrue);
    runtime.downloadOperation = null;
    runtime.setWifi(true);
    await settleUntil(() => current().phase == UpdatePhase.ready);
    expect(runtime.downloads, 2);
  });

  test(
    'cancel removes the owned pending transfer but preserves unrelated files',
    () async {
      runtime.downloadOperation = (path, token, progress) async {
        await File('$path.tmp').writeAsBytes([1, 2]);
        progress(2, updateTestBytes.length);
        await token.whenCancel;
        return '';
      };
      await action.offer(testUpdateRelease());
      final task = action.download();
      await settleUntil(() => current().received == 2);
      final unrelated = File('${directory.path}/keep.txt');
      await unrelated.writeAsString('keep');
      await action.cancelDownload();
      await task;
      expect(current().phase, UpdatePhase.offered);
      expect(
        await File('${directory.path}/pending-install.json').exists(),
        isFalse,
      );
      expect(
        await File('${directory.path}/update-v0.8.96.apk.tmp').exists(),
        isFalse,
      );
      expect(await unrelated.readAsString(), 'keep');
    },
  );

  test('a retained package restores without downloading again', () async {
    await action.offer(testUpdateRelease());
    await action.download();
    container.dispose();
    recreate();
    expect(await action.restorePendingInstall(), isTrue);
    expect(current().phase, UpdatePhase.ready);
    expect(current().verified, isTrue);
    expect(runtime.downloads, 1);
    expect(runtime.verifies, 2);
  });

  test('a paused transfer restores its actual saved byte count', () async {
    runtime.downloadOperation = (path, token, progress) async {
      await File('$path.tmp').writeAsBytes([1, 2, 3]);
      progress(3, updateTestBytes.length);
      return '';
    };
    await action.offer(testUpdateRelease());
    await action.download();
    container.dispose();
    recreate();
    expect(await action.restorePendingInstall(), isTrue);
    expect(current().phase, UpdatePhase.paused);
    expect(current().received, 3);
    expect(current().verified, isFalse);
  });

  test('permission is offered without opening settings on its own', () async {
    runtime.permission = false;
    await action.offer(testUpdateRelease());
    await action.download();
    await action.installNow();
    expect(current().phase, UpdatePhase.permission);
    expect(runtime.permissionRequests, 0);
    await action.openPermission();
    expect(runtime.permissionRequests, 1);
    runtime.permission = true;
    container.read(initProvider.notifier).value = true;
    action.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await settleUntil(() => runtime.installations == 1);
    expect(runtime.lastAutomatic, isFalse);
  });

  test('a grant that restarts the process resumes the install once', () async {
    runtime.permission = false;
    await action.offer(testUpdateRelease());
    await action.download();
    await action.installNow();
    await action.openPermission();
    container.dispose();
    recreate();
    runtime.permission = true;
    expect(await action.restorePendingInstall(), isTrue);
    expect(current().phase, UpdatePhase.permission);
    container.read(initProvider.notifier).value = true;
    await settleUntil(() => runtime.installations == 1);
    expect(runtime.downloads, 1);
    action.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(runtime.installations, 1);
  });

  test('returning without the permission keeps the step offered', () async {
    runtime.permission = false;
    await action.offer(testUpdateRelease());
    await action.download();
    await action.installNow();
    await action.openPermission();
    container.read(initProvider.notifier).value = true;
    action.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(current().phase, UpdatePhase.permission);
    runtime.permission = true;
    action.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(runtime.installations, 0);
  });

  test('active native VPN and Flutter run intent block installation', () async {
    await action.offer(testUpdateRelease());
    await action.download();
    runtime.vpn = true;
    await action.installNow();
    expect(current().phase, UpdatePhase.vpnActive);
    expect(runtime.installations, 0);
    runtime.vpn = false;
    container.read(runTimeProvider.notifier).value = 0;
    await action.installNow();
    expect(current().phase, UpdatePhase.vpnActive);
    expect(runtime.installations, 0);
  });

  test(
    'new VPN intent during the permission check is checked again before installation',
    () async {
      await action.offer(testUpdateRelease());
      await action.download();
      final permitted = Completer<bool>();
      var permissionChecks = 0;
      runtime.permissionOperation = () {
        permissionChecks++;
        return permitted.future;
      };
      final installing = action.installNow();
      await settleUntil(() => permissionChecks == 1);
      container.read(runTimeProvider.notifier).value = 0;
      permitted.complete(true);
      await installing;
      expect(current().phase, UpdatePhase.vpnActive);
      expect(runtime.installations, 0);
    },
  );

  test(
    'automatic install requires readiness and independent durable consent',
    () async {
      settings(
        const AppSettingProps(autoCheckUpdate: false, autoInstallUpdate: true),
      );
      await action.offer(testUpdateRelease());
      await action.download();
      expect(runtime.installations, 0);
      container.read(initProvider.notifier).value = true;
      await settleUntil(() => runtime.installations == 1);
      expect(runtime.lastAutomatic, isTrue);
    },
  );

  for (final (name, release) in [
    ('un-authored', testUpdateRelease(authored: false)),
    ('not opted in by author', testUpdateRelease(automatic: false)),
    ('breaking', testUpdateRelease(breaking: true)),
    ('warning', testUpdateRelease(warning: true)),
    ('prerelease', testUpdateRelease(prerelease: true, tag: 'v0.8.96-pre.1')),
  ]) {
    test('$name releases never install automatically', () async {
      settings(const AppSettingProps(autoInstallUpdate: true));
      container.read(initProvider.notifier).value = true;
      await action.offer(release);
      await action.download();
      expect(current().phase, UpdatePhase.ready);
      expect(runtime.installations, 0);
    });
  }

  test('a tap on update downloads and installs without a second tap', () async {
    await action.offer(testUpdateRelease());
    final phases = <UpdatePhase>[];
    container.listen(
      appUpdateActionProvider,
      (_, next) => phases.add(next.phase),
    );
    await action.download(install: true);
    expect(runtime.installations, 1);
    expect(runtime.lastAutomatic, isFalse);
    expect(runtime.verifies, 1);
    expect(current().phase, UpdatePhase.installing);
    expect(phases, isNot(contains(UpdatePhase.ready)));
  });

  test('a chained install stops at an active VPN', () async {
    runtime.vpn = true;
    await action.offer(testUpdateRelease());
    await action.download(install: true);
    expect(current().phase, UpdatePhase.vpnActive);
    expect(runtime.installations, 0);
  });

  test('a paused download forgets the tap to install', () async {
    runtime.downloadOperation = (path, token, progress) async {
      progress(2, updateTestBytes.length);
      await token.whenCancel;
      return '';
    };
    await action.offer(testUpdateRelease());
    final task = action.download(install: true);
    await settleUntil(() => current().received == 2);
    action.pause();
    await task;
    runtime.downloadOperation = null;
    await action.download();
    expect(current().phase, UpdatePhase.ready);
    expect(runtime.installations, 0);
  });

  test('a failed download forgets the tap to install', () async {
    runtime.downloadOperation = (path, token, progress) async => 'offline';
    await action.offer(testUpdateRelease());
    await action.download(install: true);
    expect(current().phase, UpdatePhase.downloadFailed);
    runtime.downloadOperation = null;
    await action.download(automatic: true);
    expect(current().phase, UpdatePhase.ready);
    expect(runtime.installations, 0);
  });

  test('the tapped install opens the Android prompt once by itself', () async {
    final binding = TestWidgetsFlutterBinding.instance;
    final previous = binding.lifecycleState ?? AppLifecycleState.resumed;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => binding.handleAppLifecycleStateChanged(previous));
    runtime.nativeStatus = ApkInstallStatus.awaitingConfirmation;
    await action.offer(testUpdateRelease());
    await action.download(install: true);
    expect(runtime.confirmations, 1);
    expect(current().phase, UpdatePhase.installing);
    runtime.installEvents.add(ApkInstallStatus.awaitingConfirmation);
    await settleUntil(() => current().phase == UpdatePhase.confirmation);
    expect(runtime.confirmations, 1);
  });

  test(
    'native confirmation in the background waits and repeated taps are coalesced',
    () async {
      final binding = TestWidgetsFlutterBinding.instance;
      final previous = binding.lifecycleState ?? AppLifecycleState.resumed;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      addTearDown(() => binding.handleAppLifecycleStateChanged(previous));
      runtime.nativeStatus = ApkInstallStatus.awaitingConfirmation;
      await action.offer(testUpdateRelease());
      await action.download();
      await action.installNow();
      expect(current().phase, UpdatePhase.confirmation);
      expect(runtime.confirmations, 0);
      final confirmation = Completer<bool>();
      runtime.confirmOperation = () => confirmation.future;
      final first = action.confirmInstall();
      await action.confirmInstall();
      await settleUntil(() => runtime.confirmations == 1);
      confirmation.complete(true);
      await first;
      expect(current().phase, UpdatePhase.installing);
      expect(runtime.confirmations, 1);
    },
  );

  test(
    'native success is not accepted without the actual installed version',
    () async {
      await action.offer(testUpdateRelease());
      await action.download();
      await action.installNow();
      runtime.installEvents.add(ApkInstallStatus.success);
      await settleUntil(() => current().phase == UpdatePhase.installFailed);
      expect(
        await File('${directory.path}/pending-install.json').exists(),
        isTrue,
      );
      runtime.actualVersion = '0.8.96';
      runtime.installEvents.add(ApkInstallStatus.success);
      await settleUntil(() => current().phase == UpdatePhase.installed);
      expect(current().hasUpdate, isFalse);
      expect(
        await File('${directory.path}/pending-install.json').exists(),
        isFalse,
      );
    },
  );

  test('native cancellation retains a verified package for retry', () async {
    await action.offer(testUpdateRelease());
    await action.download();
    await action.installNow();
    runtime.installEvents.add(ApkInstallStatus.cancelled);
    await settleUntil(() => current().phase == UpdatePhase.ready);
    expect(current().verified, isTrue);
  });

  test(
    'a failed preference save does not enable automatic installation',
    () async {
      runtime.saved = false;
      final saved = await action.savePreferences(
        check: false,
        preload: true,
        install: true,
        channel: UpdateChannel.release,
      );
      expect(saved, isFalse);
      expect(container.read(appSettingProvider).autoInstallUpdate, isFalse);
      expect(container.read(appSettingProvider).autoDownloadUpdate, isFalse);
      expect(runtime.savedConfig!.appSettingProps.autoInstallUpdate, isTrue);
    },
  );

  test('the build default channel is stored as unset', () async {
    final buildDefault = defaultUpdateChannel(isPreBuild: globalState.isPre);
    final other = buildDefault == UpdateChannel.pre
        ? UpdateChannel.release
        : UpdateChannel.pre;

    await action.savePreferences(
      check: true,
      preload: false,
      install: false,
      channel: other,
    );
    expect(container.read(appSettingProvider).updateChannel, other);
    expect(runtime.savedConfig!.appSettingProps.updateChannel, other);

    await action.savePreferences(
      check: true,
      preload: false,
      install: false,
      channel: buildDefault,
    );
    expect(container.read(appSettingProvider).updateChannel, isNull);
    expect(runtime.savedConfig!.appSettingProps.updateChannel, isNull);
  });

  test(
    'automatic policy starts only after the consent save has finished',
    () async {
      await action.offer(testUpdateRelease());
      await action.download();
      container.read(initProvider.notifier).value = true;
      final save = Completer<bool>();
      runtime.saveOperation = () => save.future;
      final saving = action.savePreferences(
        check: true,
        preload: false,
        install: true,
        channel: UpdateChannel.release,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(runtime.installations, 0);
      expect(container.read(appSettingProvider).autoInstallUpdate, isFalse);
      save.complete(true);
      expect(await saving, isTrue);
      await settleUntil(() => runtime.installations == 1);
    },
  );

  group('desktop self-update', () {
    int exits() =>
        (container.read(systemActionProvider.notifier) as _FakeSystemAction)
            .exits;
    void setProxy(bool running) =>
        container.read(runTimeProvider.notifier).value = running ? 1 : null;
    void markInitialized() =>
        container.read(initProvider.notifier).value = true;

    /// download() hands back the task in flight, which ends with the install check.
    Future<void> finishDownload() => action.download();

    setUp(() {
      container.dispose();
      runtime.desktopMode = true;
      recreate();
      container.listen(
        patchClashConfigProvider,
        (_, _) {},
        fireImmediately: true,
      );
      container
          .read(patchClashConfigProvider.notifier)
          .update((config) => config.copyWith.tun(enable: false));
    });

    test(
      'a prerelease downloads but waits while the window is visible',
      () async {
        settings(const AppSettingProps(desktopAutoUpdate: true));
        markInitialized();
        runtime.available = testUpdateRelease(
          tag: 'v0.8.96-pre.1',
          prerelease: true,
          automatic: false,
        );
        await action.check(automatic: true);
        await finishDownload();
        expect(current().phase, UpdatePhase.ready);
        expect(current().verified, isTrue);
        expect(runtime.installations, 0);
        expect(exits(), 0);
      },
    );

    test('a hidden window with the proxy off applies at once', () async {
      markInitialized();
      runtime.hidden = true;
      runtime.available = testUpdateRelease();
      await action.check(automatic: true);
      await finishDownload();
      expect(runtime.relaunches, [true]);
      expect(exits(), 1);
    });

    test(
      'a running proxy waits regardless of idle time and installs after stop',
      () async {
        markInitialized();
        setProxy(true);
        runtime.hidden = true;
        runtime.idle = const Duration(minutes: 30);
        runtime.available = testUpdateRelease();
        await action.check(automatic: true);
        await finishDownload();
        await action.check(automatic: true);
        expect(current().phase, UpdatePhase.ready);
        expect(runtime.installations, 0);
        expect(exits(), 0);
        setProxy(false);
        await container.pump();
        expect(container.read(isStartProvider), isFalse);
        await settleUntil(() => runtime.installations == 1);
        expect(runtime.relaunches, [true]);
      },
    );

    test(
      'starting a connection during verification defers automatic installation',
      () async {
        await action.offer(testUpdateRelease());
        await finishDownload();
        markInitialized();
        final verification = Completer<bool>();
        runtime.verifyOperation = () => verification.future;
        final previousVerifies = runtime.verifies;
        final installing = action.installNow(automatic: true);
        await settleUntil(() => runtime.verifies > previousVerifies);
        setProxy(true);
        verification.complete(true);
        await installing;
        expect(current().phase, UpdatePhase.ready);
        expect(runtime.installations, 0);
        expect(exits(), 0);
      },
    );

    test('a pending connection start blocks automatic installation', () async {
      container.dispose();
      final coreAction = _PendingCoreAction();
      recreate(coreAction: coreAction);
      await action.offer(testUpdateRelease());
      await finishDownload();
      markInitialized();
      final starting = container
          .read(commonActionProvider.notifier)
          .setRunning(true);
      expect(container.read(isStartProvider), isFalse);
      await action.installNow(automatic: true);
      expect(await action.applyAtLaunch(), isFalse);
      expect(runtime.installations, 0);
      expect(exits(), 0);
      coreAction.result.complete(false);
      await starting;
    });

    test(
      'a running TUN holds the idle install until an explicit restart',
      () async {
        markInitialized();
        setProxy(true);
        container.read(tunAppliedProvider.notifier).value = true;
        runtime.idle = const Duration(minutes: 30);
        runtime.available = testUpdateRelease();
        await action.check(automatic: true);
        await finishDownload();
        await action.check(automatic: true);
        expect(current().phase, UpdatePhase.ready);
        expect(runtime.installations, 0);
        await action.installNow();
        expect(runtime.installations, 1);
        expect(runtime.relaunches, [true]);
      },
    );

    test(
      'a requested TUN blocks idle updates while the tunnel is inactive',
      () async {
        markInitialized();
        setProxy(true);
        container
            .read(patchClashConfigProvider.notifier)
            .update((config) => config.copyWith.tun(enable: true));
        expect(container.read(tunAppliedProvider), isFalse);
        runtime.hidden = true;
        runtime.idle = const Duration(minutes: 30);
        runtime.available = testUpdateRelease();
        await action.check(automatic: true);
        await finishDownload();
        await action.check(automatic: true);
        expect(current().phase, UpdatePhase.ready);
        expect(runtime.installations, 0);
        expect(exits(), 0);
        await action.installNow();
        expect(runtime.installations, 1);
      },
    );

    for (final (name, release) in [
      ('warning', testUpdateRelease(warning: true)),
      ('breaking', testUpdateRelease(breaking: true)),
    ]) {
      test(
        'a $name release waits for an explicit click even when idle',
        () async {
          markInitialized();
          setProxy(true);
          runtime.idle = const Duration(minutes: 20);
          runtime.available = release;
          await action.check(automatic: true);
          await finishDownload();
          await action.check(automatic: true);
          expect(current().phase, UpdatePhase.ready);
          expect(runtime.installations, 0);
          await action.installNow();
          expect(runtime.installations, 1);
          expect(runtime.relaunches, [true]);
          expect(exits(), 1);
        },
      );
    }

    test(
      'disabled desktop updates stay offered and download nothing',
      () async {
        settings(const AppSettingProps(desktopAutoUpdate: false));
        markInitialized();
        runtime.hidden = true;
        runtime.available = testUpdateRelease();
        await action.check(automatic: true);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(current().phase, UpdatePhase.offered);
        expect(runtime.downloads, 0);
      },
    );

    test('a release without a desktop package stays offered', () async {
      runtime.desktopAssetMissing = true;
      runtime.available = testUpdateRelease();
      await action.check(automatic: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(current().phase, UpdatePhase.offered);
      expect(current().asset, isNull);
      expect(runtime.downloads, 0);
    });

    test('applyOnExit installs from ready without relaunching', () async {
      await action.offer(testUpdateRelease());
      await finishDownload();
      expect(current().phase, UpdatePhase.ready);
      await action.applyOnExit();
      expect(runtime.relaunches, [false]);
      expect(exits(), 0);
      await action.applyOnExit();
      expect(runtime.relaunches, [false]);
      expect(runtime.installations, 1);
    });

    test(
      'applyOnExit leaves a ready update when the setting is turned off',
      () async {
        await action.offer(testUpdateRelease());
        await finishDownload();
        settings(const AppSettingProps(desktopAutoUpdate: false));
        await action.applyOnExit();
        expect(current().phase, UpdatePhase.ready);
        expect(runtime.relaunches, isEmpty);
      },
    );

    test(
      'an install cut short by exit restores as failed and is retried only by a newer release',
      () async {
        await action.offer(testUpdateRelease());
        await finishDownload();
        await action.installNow();
        expect(runtime.relaunches, [true]);
        expect(exits(), 1);
        container.dispose();
        recreate();
        expect(await action.restorePendingInstall(), isTrue);
        expect(current().phase, UpdatePhase.installFailed);
        expect(await action.applyAtLaunch(), isFalse);
        expect(exits(), 0);
        markInitialized();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(runtime.installations, 1);
        runtime.available = testUpdateRelease(tag: 'v0.8.97');
        await action.check(automatic: true);
        await finishDownload();
        expect(current().release?.tag, 'v0.8.97');
        expect(current().phase, UpdatePhase.ready);
        expect(runtime.downloads, 2);
        expect(runtime.installations, 1);
      },
    );

    test(
      'a ready update restored at launch applies before the window opens',
      () async {
        await action.offer(testUpdateRelease());
        await finishDownload();
        container.dispose();
        recreate();
        expect(await action.restorePendingInstall(), isTrue);
        expect(current().phase, UpdatePhase.ready);
        expect(await action.applyAtLaunch(), isTrue);
        expect(runtime.relaunches, [true]);
        expect(exits(), 1);
      },
    );

    test(
      'automatic connection takes priority over an update at launch',
      () async {
        await action.offer(testUpdateRelease());
        await finishDownload();
        settings(const AppSettingProps(autoRun: true));
        expect(await action.applyAtLaunch(), isFalse);
        expect(current().phase, UpdatePhase.ready);
        expect(runtime.installations, 0);
        expect(exits(), 0);
      },
    );

    test(
      'restoring a connection takes priority over an update at launch',
      () async {
        await action.offer(testUpdateRelease());
        await finishDownload();
        final record = File('${directory.path}/pending-install.json');
        final pending =
            jsonDecode(await record.readAsString()) as Map<String, dynamic>;
        pending['resumeProxy'] = true;
        await record.writeAsString(jsonEncode(pending));
        container.dispose();
        recreate();
        expect(await action.restorePendingInstall(), isTrue);
        expect(await action.applyAtLaunch(), isFalse);
        expect(current().phase, UpdatePhase.ready);
        expect(runtime.installations, 0);
        expect(exits(), 0);
      },
    );

    test(
      'a connection started during launch verification defers the update',
      () async {
        await action.offer(testUpdateRelease());
        await finishDownload();
        final verification = Completer<bool>();
        runtime.verifyOperation = () => verification.future;
        final previousVerifies = runtime.verifies;
        final installing = action.applyAtLaunch();
        await settleUntil(() => runtime.verifies > previousVerifies);
        setProxy(true);
        verification.complete(true);
        expect(await installing, isFalse);
        expect(current().phase, UpdatePhase.ready);
        expect(runtime.installations, 0);
        expect(exits(), 0);
      },
    );

    test(
      'an update installed by launch clears its record and package',
      () async {
        await action.offer(testUpdateRelease());
        await finishDownload();
        expect(
          await File('${directory.path}/update-v0.8.96.apk').exists(),
          isTrue,
        );
        container.dispose();
        recreate();
        runtime.version = '0.8.96';
        expect(await action.restorePendingInstall(), isFalse);
        expect(current().phase, UpdatePhase.installed);
        expect(current().hasUpdate, isFalse);
        expect(
          await File('${directory.path}/pending-install.json').exists(),
          isFalse,
        );
        expect(
          await File('${directory.path}/update-v0.8.96.apk').exists(),
          isFalse,
        );
        expect(runtime.installations, 0);
      },
    );
  });

  group('automatic update checks', () {
    late _CountingRuntime counting;

    void useCounting({List<Override> overrides = const []}) {
      container.dispose();
      counting = _CountingRuntime(directory);
      runtime = counting;
      container = ProviderContainer(
        overrides: [
          appUpdateRuntimeProvider.overrideWithValue(runtime),
          if (overrides.isEmpty)
            providerHintsProvider.overrideWithValue(ProviderHints.empty),
          ...overrides,
        ],
      );
      globalState.container = container;
      container.listen(appSettingProvider, (_, _) {}, fireImmediately: true);
      action = container.read(appUpdateActionProvider.notifier);
    }

    void advance(FakeAsync async, Duration duration) {
      runtime.clock = runtime.clock.add(duration);
      async.elapse(duration);
    }

    void start(FakeAsync async) {
      container.read(initProvider.notifier).value = true;
      unawaited(action.checkOnEntry());
      async.flushMicrotasks();
    }

    void resume(FakeAsync async) {
      action.didChangeAppLifecycleState(AppLifecycleState.resumed);
      async.flushMicrotasks();
    }

    setUp(useCounting);

    test('failures retry on re-entry with increasing cooldowns', () {
      runtime.checkFailure = const FormatException('offline');
      fakeAsync((async) {
        start(async);
        expect(counting.checks, 1);
        advance(async, const Duration(minutes: 1, seconds: 59));
        resume(async);
        expect(counting.checks, 1);
        advance(async, const Duration(seconds: 1));
        expect(counting.checks, 1);
        resume(async);
        expect(counting.checks, 2);
        advance(async, const Duration(minutes: 4, seconds: 59));
        resume(async);
        expect(counting.checks, 2);
        advance(async, const Duration(seconds: 1));
        expect(counting.checks, 2);
        resume(async);
        expect(counting.checks, 3);
        container.dispose();
      });
    });

    test('an open app does not poll again as time passes', () {
      fakeAsync((async) {
        start(async);
        advance(async, const Duration(hours: 3));
        expect(counting.checks, 1);
        resume(async);
        expect(counting.checks, 2);
        container.dispose();
      });
    });

    test('a catalog-enabled build rechecks on entry after 15 minutes', () {
      counting.checkInterval = const Duration(minutes: 15);
      fakeAsync((async) {
        start(async);
        advance(async, const Duration(minutes: 14));
        resume(async);
        expect(counting.checks, 1);
        advance(async, const Duration(minutes: 1));
        expect(counting.checks, 1);
        resume(async);
        expect(counting.checks, 2);
        container.dispose();
      });
    });

    test('entry checks respect the automatic check setting', () {
      settings(const AppSettingProps(autoCheckUpdate: false));
      fakeAsync((async) {
        start(async);
        advance(async, const Duration(hours: 3));
        resume(async);
        expect(counting.checks, 0);
        container.dispose();
      });
    });

    test('resuming checks only once an hour has passed', () async {
      container.read(initProvider.notifier).value = true;
      await action.check();
      expect(counting.checks, 1);
      runtime.clock = runtime.clock.add(const Duration(minutes: 59));
      action.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(counting.checks, 1);
      runtime.clock = runtime.clock.add(const Duration(minutes: 1));
      action.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settleUntil(() => counting.checks == 2);
    });

    test('the provider update mirror reaches the runtime', () async {
      useCounting(
        overrides: [
          providerHintsProvider.overrideWithValue(
            const ProviderHints(
              SubscriptionMetadata({
                'updates.mirror': 'https://m.example/u.json',
              }),
            ),
          ),
        ],
      );
      await action.check();
      expect(runtime.checkedMirror, Uri.parse('https://m.example/u.json'));
      expect(runtime.checkedPreferMirror, isFalse);
    });

    test('a hosted config can opt into mirror priority', () async {
      useCounting(
        overrides: [
          providerHintsProvider.overrideWithValue(
            ProviderHints(
              const SubscriptionMetadata({
                'updates.mirror': 'https://m.example/u.json',
              }),
              config: parseProviderConfig(
                'version: 1\nupdates: {prefer-mirror: true}',
                'en',
              ).config,
            ),
          ),
        ],
      );
      await action.check();
      expect(runtime.checkedMirror, Uri.parse('https://m.example/u.json'));
      expect(runtime.checkedPreferMirror, isTrue);
    });

    test('without provider hints no mirror is passed', () async {
      await action.check();
      expect(counting.checks, 1);
      expect(runtime.checkedMirror, isNull);
    });
  });
}

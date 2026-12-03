import 'dart:async';
import 'dart:io';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:rainclash/common/boot_guard.dart';
import 'package:rainclash/common/boot_record.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/common/launch.dart';
import 'package:rainclash/common/migration.dart';
import 'package:rainclash/common/setup_check.dart';
import 'package:rainclash/providers/setup.dart';
import 'package:rainclash/common/tray.dart';
import 'package:rainclash/common/window.dart';
import 'package:rainclash/database/database.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/features/doctor/environment/reader.dart'
    show isLoopbackHost;
import 'package:rainclash/features/doctor/environment/scanner.dart'
    show environmentReaderProvider;
import 'package:rainclash/l10n/l10n.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/views/disclaimer.dart';
import 'package:rainclash/views/navigation.dart';
import 'package:rainclash/widgets/pre_release_notice_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_color_utilities/palettes/tonal_palette.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _preReleaseNoticeEnabled = false;

class Bootstrap {
  static Bootstrap? _instance;

  Bootstrap._internal();

  factory Bootstrap() {
    _instance ??= Bootstrap._internal();
    return _instance!;
  }

  BootDecision _bootDecision = const BootDecision();

  Future<ProviderContainer> init(int version) async {
    globalState.appEnv = const String.fromEnvironment(
      'APP_ENV',
      defaultValue: 'pre',
    );
    windowPort = window;
    trayPort = appTray;
    navigationPort = navigation;
    disableAutoLaunchPort = () async {
      if (!safeModeBuild) await autoLaunch?.disable();
    };
    final dynamicColor = await _initDynamicColor();
    unawaited(registerAppLicenses());
    return _initData(version, dynamicColor);
  }

  Future<DynamicColorSeeds> _initDynamicColor() async {
    TonalPalette? primaryPalette;
    Color? accentColor;
    try {
      primaryPalette = await _getSystemPrimaryPalette();
    } catch (error) {
      commonPrint.log(
        'Failed to get core palette: $error',
        logLevel: LogLevel.warning,
      );
    }
    try {
      accentColor = await DynamicColorPlugin.getAccentColor();
    } catch (error) {
      commonPrint.log(
        'Failed to get accent color: $error',
        logLevel: LogLevel.warning,
      );
    }
    return (
      lightSeed: primaryPalette != null ? Color(primaryPalette.get(40)) : null,
      darkSeed: primaryPalette != null ? Color(primaryPalette.get(80)) : null,
      accentColor: accentColor ?? const Color(defaultPrimaryColor),
    );
  }

  /// Runs before migration and the database: a copy started from another
  /// install path gets past the platform's single-instance hand-off.
  Future<void> _claimDataDirectory() async {
    if (!system.isDesktop || await singleInstanceLock.acquire()) {
      return;
    }
    commonPrint.log('another instance owns the data directory, exiting');
    exit(0);
  }

  Future<TonalPalette?> _getSystemPrimaryPalette() async {
    final raw = await DynamicColorPlugin.channel.invokeMethod<List<dynamic>>(
      DynamicColorPlugin.methodName,
    );
    if (raw == null || raw.length < TonalPalette.commonSize) {
      return null;
    }
    return TonalPalette.fromList(
      raw.sublist(0, TonalPalette.commonSize).cast<int>(),
    );
  }

  Future<ProviderContainer> _initData(
    int version,
    DynamicColorSeeds dynamicColor,
  ) async {
    await _claimDataDirectory();
    globalState.packageInfo = await PackageInfo.fromPlatform();
    final installed = await preferences.getConfigMap() != null;
    var config = await migration.run();
    if (system.isDesktop &&
        Platform.environment['FLCLASH_ACCEPT_DISCLAIMER'] == '1' &&
        config.appSettingProps.acceptedDisclaimerVersion < disclaimerVersion) {
      config = config.copyWith(
        appSettingProps: config.appSettingProps.copyWith(
          acceptedDisclaimerVersion: disclaimerVersion,
        ),
      );
      await preferences.saveConfig(config);
    }
    _bootDecision = await bootGuard.evaluate(
      profileId: config.currentProfileId,
    );
    if (_bootDecision.recovery == BootRecovery.clearProfile) {
      config = config.copyWith(currentProfileId: null);
      await preferences.saveConfig(config);
    }
    final patchClashConfig = config.patchClashConfig.ensureControllerSecret();
    if (patchClashConfig != config.patchClashConfig) {
      config = config.copyWith(patchClashConfig: patchClashConfig);
      await preferences.saveConfig(config);
    }
    config = await preferences.restoreReportCaptureLevel(config);
    final profiles = await database.profilesDao.query().get();
    final settings = initializeSetupSettings(
      config.appSettingProps,
      installed: installed,
      hasProfiles: profiles.isNotEmpty,
    );
    if (settings != config.appSettingProps) {
      config = config.copyWith(appSettingProps: settings);
      await preferences.saveConfig(config);
    }
    final appState = AppState(
      coreStatus: CoreStatus.disconnected,
      brightness: WidgetsBinding.instance.platformDispatcher.platformBrightness,
      version: version,
      viewSize: Size.zero,
      requests: ConnectionLog(maxRequestsLength),
      logs: FixedList(maxLogsLength),
      traffics: FixedList(trafficSampleLength),
      totalTraffic: const Traffic(),
      systemUiOverlayStyle: const SystemUiOverlayStyle(),
    );
    final appStateOverrides = buildAppStateOverrides(appState);
    final configOverrides = buildConfigOverrides(config);
    final container = ProviderContainer(
      overrides: [...appStateOverrides, ...configOverrides],
    );
    globalState.container = container;
    container
        .read(dynamicColorProvider.notifier)
        .seed(
          lightSeed: dynamicColor.lightSeed,
          darkSeed: dynamicColor.darkSeed,
          accentColor: dynamicColor.accentColor,
        );
    container.read(profilesProvider.notifier).reorder(profiles);
    container.read(setupSessionProvider);
    await AppLocalizations.load(
      getLocaleForString(config.appSettingProps.locale) ??
          WidgetsBinding.instance.platformDispatcher.locale,
    );
    await window?.init(version, config.windowProps);
    if (system.isAndroid) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    return container;
  }

  Future<void> attach() async {
    if (globalState.isAttach == true) {
      return;
    }
    if (_container.read(setupSessionProvider).active) {
      unawaited(_container.read(systemActionProvider.notifier).updateTray());
      unawaited(window?.show());
      await bootGuard.markRunning();
      await _handleFailedPreference();
      if (_preReleaseNoticeEnabled) {
        unawaited(_maybeShowPreReleaseNotice());
      }
    } else {
      await _initApp();
    }
    globalState.isAttach = true;
  }

  Future<void>? _setupCompletion;

  Future<void> completeSetup() => _setupCompletion ??= _afterSetup();

  Future<void> _afterSetup() async {
    await bootGuard.markRunning();
    unawaited(_container.read(systemActionProvider.notifier).updateTray());
    await _syncAutoLaunch();
    // Auto-run applies to the next launch; only Connect now starts a tunnel.
    if (_container.read(profilesProvider).isNotEmpty &&
        _container.read(coreStatusProvider) != CoreStatus.connecting) {
      final coreAction = _container.read(coreActionProvider.notifier);
      if (!await coreAction.startCore() && system.isAndroid) {
        await Future<void>.delayed(const Duration(seconds: 2));
        await coreAction.startCore();
      }
      if (!_bootDecision.isDegraded) {
        await _container
            .read(setupActionProvider.notifier)
            .initStatus(autoRun: false);
      }
      _container.read(initProvider.notifier).value = true;
    }
    unawaited(
      _container.read(profilesActionProvider.notifier).autoUpdateProfiles(),
    );
    unawaited(_container.read(resourcesActionProvider.notifier).autoUpdate());
    unawaited(_container.read(locationPermissionsProvider.notifier).refresh());
    if (!await _container
        .read(appUpdateActionProvider.notifier)
        .restorePendingInstall()) {
      unawaited(
        _container.read(commonActionProvider.notifier).autoCheckUpdate(),
      );
    }
  }

  /// Applies the stored login-item preference and keeps the setting honest
  /// when the platform refuses the change.
  Future<void> _syncAutoLaunch() async {
    final handle = autoLaunch;
    if (handle == null) return;
    final desired = _container.read(appSettingProvider).autoLaunch;
    if (await handle.reconcile(desired)) return;
    _container
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(autoLaunch: !desired));
  }

  ProviderContainer get _container => globalState.container;

  Future<void> _initApp() async {
    unawaited(_container.read(systemActionProvider.notifier).updateTray());
    unawaited(
      _container.read(profilesActionProvider.notifier).autoUpdateProfiles(),
    );
    final hasPendingInstall = await _container
        .read(appUpdateActionProvider.notifier)
        .restorePendingInstall();
    if (await _container
        .read(appUpdateActionProvider.notifier)
        .applyAtLaunch()) {
      return;
    }
    await _syncAutoLaunch();
    if (!_container.read(appSettingProvider).silentLaunch) {
      unawaited(window?.show());
    } else {
      unawaited(window?.hide());
    }
    await _handleFailedPreference();
    if (!await _handlerDisclaimer()) {
      return;
    }
    await _showCrashRecoveryTip();
    final coreAction = _container.read(coreActionProvider.notifier);
    // Honor and HyperOS fail the first Core start after install, then pass.
    if (!await coreAction.startCore() && system.isAndroid) {
      await Future<void>.delayed(const Duration(seconds: 2));
      await coreAction.startCore();
    }
    unawaited(_releaseStaleSystemProxy());
    if (!_bootDecision.isDegraded) {
      await _container.read(setupActionProvider.notifier).initStatus();
    }
    _container.read(initProvider.notifier).value = true;
    unawaited(_container.read(resourcesActionProvider.notifier).autoUpdate());
    await bootGuard.markRunning();
    if (_preReleaseNoticeEnabled) {
      unawaited(_maybeShowPreReleaseNotice());
    }
    unawaited(_container.read(locationPermissionsProvider.notifier).refresh());
    if (!hasPendingInstall) {
      unawaited(
        _container.read(commonActionProvider.notifier).autoCheckUpdate(),
      );
    }
  }

  /// A run that set the system proxy, starting now, takes it over; otherwise
  /// one a crash or forced quit left pointing at a dead port is released.
  Future<void> _releaseStaleSystemProxy() async {
    final queue = systemProxyQueue;
    final reader = _container.read(environmentReaderProvider);
    if (queue == null || reader == null) return;
    final autoRun =
        !_bootDecision.isDegraded &&
        _container.read(appSettingProvider).autoRun;
    if (autoRun && _container.read(networkSettingProvider).systemProxy) return;
    await queue.releaseStale((port) async {
      final live = await reader.systemProxy();
      if (live == null) return null;
      return live.enabled && isLoopbackHost(live.host) && live.port == port;
    });
  }

  Future<void> _maybeShowPreReleaseNotice() async {
    if (!await preferences.isInit ||
        globalState.navigatorKey.currentContext == null) {
      return;
    }
    final version = globalState.packageInfo.version;
    final acknowledged = _container
        .read(appSettingProvider)
        .preReleaseNoticeVersion;
    if (!shouldShowPreReleaseNotice(
      appEnv: globalState.appEnv,
      version: version,
      acknowledgedVersion: acknowledged,
    )) {
      return;
    }
    _container
        .read(appSettingProvider.notifier)
        .update(
          (settings) => settings.copyWith(preReleaseNoticeVersion: version),
        );
    try {
      await _container.read(storeActionProvider.notifier).savePreferencesNow();
    } catch (error) {
      commonPrint.log('Pre-release notice: $error', logLevel: LogLevel.warning);
    }
    await dialogs.showCommonDialog<void>(
      child: PreReleaseNoticeDialog(version: version),
    );
  }

  Future<void> _showCrashRecoveryTip() async {
    switch (_bootDecision.recovery) {
      case BootRecovery.none:
        return;
      case BootRecovery.skipAutoSetup:
        await dialogs.showAlert(
          title: currentAppLocalizations.launchInterrupted,
          dismissible: false,
          message: TextSpan(text: currentAppLocalizations.launchInterruptedTip),
        );
      case BootRecovery.clearProfile:
        await dialogs.showAlert(
          title: currentAppLocalizations.crashDetected,
          dismissible: false,
          message: TextSpan(
            text: currentAppLocalizations.crashDetectedTip(_failedProfileLabel),
          ),
        );
    }
  }

  String get _failedProfileLabel {
    final profileId = _bootDecision.failedProfileId;
    if (profileId == null) {
      return '';
    }
    final profile = _container.read(profilesProvider).getProfile(profileId);
    return profile?.label.takeFirstValid(['$profileId']) ?? '$profileId';
  }

  Future<void> _handleFailedPreference() async {
    if (await preferences.isInit) return;
    final res = await dialogs.showMessage(
      title: currentAppLocalizations.tip,
      message: TextSpan(text: currentAppLocalizations.cacheCorrupt),
    );
    if (res == true) {
      final file = File(await appPath.sharedPreferencesPath);
      await file.safeDelete();
    }
    // Saving here would rewrite the preferences file the user just chose to delete.
    await _container.read(systemActionProvider.notifier).handleExit(false);
  }

  /// Unattended desktop installs, such as a container nobody watches, accept
  /// up front: the core only starts after the disclaimer is accepted.
  bool get _isDisclaimerAcceptedByEnvironment =>
      system.isDesktop &&
      Platform.environment['FLCLASH_ACCEPT_DISCLAIMER'] == '1';

  /// Android's exit only finishes the activity, so Dart keeps running after
  /// [SystemAction.handleExit] returns and must not go on to start the app.
  Future<bool> _handlerDisclaimer() async {
    final acceptedVersion = _container.read(
      appSettingProvider.select((state) => state.acceptedDisclaimerVersion),
    );
    if (acceptedVersion >= disclaimerVersion) {
      return true;
    }
    final isDisclaimerAccepted =
        _isDisclaimerAcceptedByEnvironment || await requestDisclaimerConsent();
    if (!isDisclaimerAccepted) {
      await _container.read(systemActionProvider.notifier).handleExit();
      return false;
    }
    _container
        .read(appSettingProvider.notifier)
        .update(
          (state) =>
              state.copyWith(acceptedDisclaimerVersion: disclaimerVersion),
        );
    return true;
  }
}

final bootstrap = Bootstrap();

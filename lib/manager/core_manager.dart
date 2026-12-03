import 'dart:async';

import 'package:rainclash/common/common.dart';
import 'package:rainclash/core/core.dart';
import 'package:rainclash/core/desktop/helper_client.dart';
import 'package:rainclash/core/desktop/kill_switch_policy.dart';
import 'package:rainclash/core/desktop/site_lock_policy.dart';
import 'package:rainclash/core/sandbox.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/plugins/service.dart';
import 'package:rainclash/providers/action.dart';
import 'package:rainclash/providers/app.dart';
import 'package:rainclash/providers/config.dart';
import 'package:rainclash/providers/core.dart';
import 'package:rainclash/providers/database.dart';
import 'package:rainclash/providers/kill_switch.dart';
import 'package:rainclash/providers/route_state.dart';
import 'package:rainclash/providers/routing.dart';
import 'package:rainclash/providers/setup.dart';
import 'package:rainclash/providers/site_lock.dart';
import 'package:rainclash/providers/state.dart';
import 'package:rainclash/features/doctor/explain.dart';
import 'package:rainclash/features/doctor/recorder/provider.dart';
import 'package:rainclash/features/doctor/probes/telegram.dart';
import 'package:rainclash/features/doctor/providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class CoreManager extends ConsumerStatefulWidget {
  final Widget child;

  const CoreManager({super.key, required this.child});

  @override
  ConsumerState<CoreManager> createState() => _CoreContainerState();
}

class _CoreContainerState extends ConsumerState<CoreManager>
    with CoreEventListener {
  CoreController get _core => ref.read(coreHandlerProvider);

  bool get _setupActive => ref.read(setupSessionProvider).active;

  SiteLockHostPolicy? _hostPolicy;
  KillSwitchHostPolicy? _killSwitchPolicy;

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }

  @override
  void initState() {
    super.initState();
    coreEventManager.addListener(this);
    ref.read(updatingActionProvider.notifier);
    ref.read(rcxStatusStateProvider.notifier);
    // A rejected profile stays selected on purpose: silently reverting to
    // the previous one hides the error and looks like the switch was lost.
    ref.listenManual(currentProfileIdProvider, (prev, next) {
      if (prev == next || _setupActive) return;
      runAfterFrame(() {
        if (!_setupActive) {
          unawaited(ref.read(setupActionProvider.notifier).fullSetup());
        }
      });
    });
    ref.listenManual(sandboxProvider, (_, next) {
      _core.sandbox = next ? CoreSandbox() : null;
    }, fireImmediately: true);
    ref.listenManual(updateParamsProvider, (prev, next) {
      if (prev != next && !_setupActive) {
        ref.read(setupActionProvider.notifier).updateConfigDebounce();
      }
    });
    ref.listenManual(setupPatchProvider, (prev, next) {
      if (prev != next && !_setupActive) {
        ref
            .read(setupActionProvider.notifier)
            .applyProfileDebounce(
              silence: true,
              // The test URL changes no YAML, so only a forced apply hands
              // it over.
              force:
                  prev != null &&
                  prev.patchConfig.testUrl != next.patchConfig.testUrl,
            );
      }
    });
    ref.listenManual(globalRulesProvider, (prev, next) {
      if (prev?.value != null && next.hasValue) {
        ref.read(setupActionProvider.notifier).applyIfGlobalRulesUsed();
      }
    });
    ref.listenManual(appSettingProvider.select((state) => state.openLogs), (
      prev,
      next,
    ) {
      if (prev != next) {
        _syncLogStream();
      }
    });
    // Every Core process starts without a log stream.
    ref.listenManual(coreStatusProvider, (prev, next) {
      if (next == CoreStatus.connected && prev != CoreStatus.connected) {
        _syncLogStream();
        unawaited(_syncTelegramProxy(afterCoreStart: true));
      }
    }, fireImmediately: true);
    ref.listenManual(activeSiteLocksProvider, (prev, next) {
      if (prev == next ||
          ref.read(coreStatusProvider) != CoreStatus.connected ||
          ref.read(siteLockReportStateProvider.notifier).holds(next)) {
        return;
      }
      unawaited(_pushSiteLocks(next));
    });
    ref.listenManual(telegramProxySettingProvider, (prev, next) {
      if (prev != next) {
        unawaited(_syncTelegramProxy());
      }
    });
    if (system.isLinux || system.isWindows) {
      _startHostPolicy();
      _startKillSwitchPolicy();
    }
  }

  void _startHostPolicy() {
    final policy = _hostPolicy = SiteLockHostPolicy(
      fetch: (known) => _core.siteLockPolicy(known: known),
      put: (policy) => helperClient.putSiteLock(
        tun: policy.tun,
        addresses: policy.addresses,
        fake: policy.fakeRanges,
        names: policy.names,
        guarded: policy.guarded,
      ),
      delete: helperClient.deleteSiteLock,
      readiness: () => helperClient.readiness(logFailure: false),
      onStatus: (status) =>
          ref.read(siteLockHostStateProvider.notifier).set(status),
    );
    void sync() => policy.update(
      locksEnabled: ref.read(siteLockActiveProvider),
      coreConnected: ref.read(coreStatusProvider) == CoreStatus.connected,
    );
    ref.listenManual(activeSiteLocksProvider, (_, _) => sync());
    ref.listenManual(coreStatusProvider, (_, _) => sync());
    sync();
  }

  void _startKillSwitchPolicy() {
    final policy = _killSwitchPolicy = KillSwitchHostPolicy(
      readiness: () => helperClient.readiness(logFailure: false),
      read: helperClient.killSwitch,
      put: (config) => helperClient.putKillSwitch(
        mode: config.mode,
        tun: config.tun,
        allowLan: config.allowLan,
      ),
      delete: helperClient.deleteKillSwitch,
      arm: helperClient.armKillSwitch,
      onSnapshot: (snapshot) =>
          ref.read(killSwitchHostStateProvider.notifier).set(snapshot),
    );
    ref.listenManual(
      killSwitchWantedProvider,
      (_, next) => policy.update(next),
      fireImmediately: true,
    );
    void observeTun() => policy.observeTun(
      up:
          ref.read(coreStatusProvider) == CoreStatus.connected &&
          ref.read(tunAppliedProvider),
    );
    ref.listenManual(coreStatusProvider, (_, _) => observeTun());
    ref.listenManual(tunAppliedProvider, (_, _) => observeTun());
  }

  Future<void> _pushSiteLocks(List<SiteLock> locks) async {
    final report = await ref
        .read(siteLockReportStateProvider.notifier)
        .push(locks);
    if (report == null || report.applied) return;
    final problems = report.problems.map((p) => p.message).join('; ');
    commonPrint.log(
      'Site locks rejected: $problems',
      logLevel: LogLevel.warning,
    );
  }

  // A relay lives and dies with its Core process, so each new Core gets the
  // desired state again; on Android the service has it already and this merely
  // restates it, unless the notification stopped the relay while no engine ran.
  Future<void> _syncTelegramProxy({bool afterCoreStart = false}) async {
    if (ref.read(safeModeProvider)) {
      return;
    }
    if (afterCoreStart &&
        system.isAndroid &&
        await (service?.consumeTelegramProxyStop() ?? Future.value(false))) {
      ref
          .read(telegramProxySettingProvider.notifier)
          .update((props) => props.copyWith(enabled: false));
      return;
    }
    final props = ref.read(telegramProxySettingProvider);
    if (!props.enabled && afterCoreStart) {
      return;
    }
    if (props.enabled && props.secret.isEmpty) {
      ref
          .read(telegramProxySettingProvider.notifier)
          .update((props) => props.copyWith(secret: newTelegramProxySecret()));
      return;
    }
    await _core.setTelegramProxy(
      props,
      notificationTitle: currentAppLocalizations.telegramProxyNotificationTitle,
      notificationStop: currentAppLocalizations.telegramProxyNotificationStop,
    );
    unawaited(
      ref
          .read(diagnosticKernelProvider)
          .probe(telegramProxyProbe(_core).forced())
          .then<void>((_) {}, onError: (_) {}),
    );
  }

  void _syncLogStream() {
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    if (ref.read(appSettingProvider).openLogs) {
      _core.startLog();
    } else {
      _core.stopLog();
    }
  }

  @override
  void dispose() {
    coreEventManager.removeListener(this);
    _hostPolicy?.dispose();
    _killSwitchPolicy?.dispose();
    super.dispose();
  }

  @override
  Future<void> onDelay(Delay delay) async {
    super.onDelay(delay);
    final proxiesAction = ref.read(proxiesActionProvider.notifier);
    proxiesAction.setDelay(delay);
    debouncer.call(FunctionTag.updateDelay, () async {
      proxiesAction.updateGroupsWhenVisible(hiddenConsumer: system.isMacOS);
    }, duration: const Duration(milliseconds: 5000));
  }

  @override
  void onLog(Log log) {
    ref.read(logsProvider.notifier).add(log);
    if (log.logLevel == LogLevel.error &&
        !_setupActive &&
        ref.read(appSettingProvider).coreErrorNotices) {
      throttler.call(
        FunctionTag.coreErrorNotifier,
        () => dialogs.showNotifier(
          log.payload,
          level: MessageLevel.error,
          actionState: explainAction(log.payload),
        ),
        duration: const Duration(seconds: 3),
        fire: true,
      );
    }
    super.onLog(log);
  }

  @override
  void onDialerLoop(String proxyName) {
    if (!_setupActive) {
      throttler.call(
        FunctionTag.dialerLoopNotifier,
        () => dialogs.showNotifier(
          currentAppLocalizations.dialerProxyLoopStopped(proxyName),
          level: MessageLevel.error,
        ),
        duration: const Duration(seconds: 3),
        fire: true,
      );
    }
    super.onDialerLoop(proxyName);
  }

  @override
  void onRequest(TrackerInfo trackerInfo) async {
    ref.read(requestsProvider.notifier).addRequest(trackerInfo);
    ref.read(requestCountProvider.notifier).update((count) => count + 1);
    super.onRequest(trackerInfo);
  }

  @override
  void onRequestTraffic(Map<String, RequestTraffic> traffic) {
    ref.read(requestsProvider.notifier).updateTraffic(traffic);
    super.onRequestTraffic(traffic);
  }

  @override
  void onRequestsClosed(Set<String> ids) {
    ref.read(requestsProvider.notifier).close(ids);
    super.onRequestsClosed(ids);
  }

  @override
  void onDns(DnsQuery dnsQuery) {
    ref.read(dnsQueriesProvider.notifier).addQuery(dnsQuery);
    ref.read(dnsQueryCountProvider.notifier).update((count) => count + 1);
    super.onDns(dnsQuery);
  }

  @override
  Future<void> onLoaded(String providerName) async {
    ExternalProvider? provider;
    try {
      provider = await _core.getExternalProvider(providerName);
    } catch (e) {
      commonPrint.log(
        'getExternalProvider failed: $e',
        logLevel: coreFailureLogLevel(e),
      );
      provider = null;
    }
    if (!mounted) {
      return;
    }
    ref.read(providersProvider.notifier).setProvider(provider);
    debouncer.call(FunctionTag.loadedProvider, () async {
      if (!mounted) {
        return;
      }
      ref.read(proxiesActionProvider.notifier).updateGroupsDebounce();
    }, duration: const Duration(milliseconds: 5000));
    super.onLoaded(providerName);
  }

  @override
  Future<void> onCrash(String message) async {
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    ref.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    ref.read(passiveRecorderProvider).addEvent('coreCrash', {
      'message': message,
    });
    if (!_setupActive &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      context.showNotifier(message, level: MessageLevel.error);
    }
    if (system.isDesktop) {
      unawaited(ref.read(setupActionProvider.notifier).recoverFromCoreCrash());
    }
    super.onCrash(message);
  }

  @override
  void onGeoUpdate(String geoType, bool updating, bool skipped, String? error) {
    ref
        .read(geoResourceActionProvider.notifier)
        .handleCoreUpdate(geoType, updating, skipped, error);
    super.onGeoUpdate(geoType, updating, skipped, error);
  }

  @override
  void onRouteChanged(RouteSnapshot snapshot) {
    ref.read(routeTrackerProvider.notifier).applySnapshot(snapshot);
    super.onRouteChanged(snapshot);
  }

  @override
  void onRcxStatus(RcxStatus status) {
    ref.read(rcxStatusStateProvider.notifier).apply(status);
    super.onRcxStatus(status);
  }
}

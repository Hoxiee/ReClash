part of '../state.dart';

@riverpod
Future<RegionDetectionResult?> detectedRegion(Ref ref) async {
  final signals = await readDeviceRegionSignals();
  return detectRegionWithSource(
    signals,
    WidgetsBinding.instance.platformDispatcher.locale,
  );
}

PatchClashConfig _providerPatchConfig(Ref ref) {
  final config = ref.watch(patchClashConfigProvider);
  if (!ref.watch(providerSecureNetworkProvider)) return config;
  return withoutLocalProxyPorts(config);
}

@riverpod
UpdateParams updateParams(Ref ref) {
  final authentication = ref.watch(
    networkSettingProvider.select((state) => state.authentication),
  );
  final checkCertificate = ref.watch(
    appSettingProvider.select((state) => state.checkCertificate),
  );
  return webDashboardEffectiveConfig(
    ref.watch(patchClashConfigProvider),
    temporarySecret: ref.watch(
      webDashboardAccessProvider.select((state) => state.temporarySecret),
    ),
    safeMode:
        ref.watch(safeModeProvider) || ref.watch(providerSecureNetworkProvider),
  ).toUpdateParams(
    authentication: authentication.credentials,
    skipCertVerify: !checkCertificate,
  );
}

@riverpod
({
  PatchClashConfig patchConfig,
  bool appendSystemDns,
  bool bypassPrivateRoute,
  bool blockBrowserDoh,
})
setupPatch(Ref ref) {
  return (
    patchConfig: _providerPatchConfig(ref).setupOnly,
    appendSystemDns: ref.watch(
      networkSettingProvider.select((state) => state.appendSystemDns),
    ),
    // Android's VPN service takes it on its next start instead.
    bypassPrivateRoute:
        system.isDesktop &&
        ref.watch(
          networkSettingProvider.select((state) => state.bypassPrivateRoute),
        ),
    blockBrowserDoh: ref.watch(
      networkSettingProvider.select((state) => state.blockBrowserDoh),
    ),
  );
}

@riverpod
TrayState trayState(Ref ref) {
  final isStart = ref.watch(runTimeProvider.select((state) => state != null));
  final systemProxy = ref.watch(
    networkSettingProvider.select((state) => state.systemProxy),
  );
  final clashConfig = ref.watch(
    patchClashConfigProvider.select(
      (state) => (
        mode: state.mode,
        mixedPort: state.mixedPort,
        tunEnable: state.tun.enable,
      ),
    ),
  );
  final appSetting = ref.watch(
    appSettingProvider.select(
      (state) => (
        autoLaunch: state.autoLaunch,
        showTrayTitle: state.showTrayTitle,
        monochromeTrayIcon: state.monochromeTrayIcon,
      ),
    ),
  );
  final listsGroups = system.isMacOS;
  final groups = listsGroups
      ? ref.watch(currentGroupsStateProvider).value
      : const <Group>[];
  final selectedMap = listsGroups
      ? ref.watch(selectedMapProvider)
      : const <String, String>{};
  final safeMode = ref.watch(safeModeProvider);
  final suspended = ref.watch(suspendProvider);
  final hotKeys = _trayHotKeys(ref);

  return TrayState(
    mode: clashConfig.mode,
    modes: ref.watch(availableModesProvider),
    port: clashConfig.mixedPort,
    autoLaunch: appSetting.autoLaunch,
    systemProxy: systemProxy,
    tunEnable: clashConfig.tunEnable,
    isStart: isStart,
    suspended: isStart && suspended,
    groups: groups,
    selectedMap: selectedMap,
    showTrayTitle: appSetting.showTrayTitle,
    monochromeTrayIcon: appSetting.monochromeTrayIcon,
    safeMode: safeMode,
    hotKeys: hotKeys,
  );
}

Map<HotAction, HotKeyAction> _trayHotKeys(Ref ref) {
  final failures = ref.watch(hotKeyFailuresProvider);
  return {
    for (final hotKeyAction in ref.watch(hotKeyActionsProvider))
      if (isValidHotKey(hotKeyAction.modifiers, hotKeyAction.key) &&
          !failures.containsKey(hotKeyAction.action))
        hotKeyAction.action: hotKeyAction,
  };
}

/// Measured delays of the proxies the tray lists, by group and then proxy
/// name. Resolved like a proxy card, so a nested group shows its selection.
@riverpod
Map<String, Map<String, int>> trayDelays(Ref ref) {
  final delayMap = ref.watch(delayDataSourceProvider);
  if (delayMap.isEmpty) {
    return const {};
  }
  final groups = ref.watch(currentGroupsStateProvider).value;
  final allGroups = ref.watch(groupsProvider);
  final selectedMap = ref.watch(selectedMapProvider);
  final defaultTestUrl = ref.watch(
    patchClashConfigProvider.select((state) => state.testUrl),
  );
  final delays = <String, Map<String, int>>{};
  for (final group in groups) {
    final testUrl = group.testUrl.takeFirstValid([defaultTestUrl]);
    final groupDelays = <String, int>{};
    for (final proxy in group.all) {
      final delay = computeProxyDelayState(
        proxyName: proxy.name,
        testUrl: testUrl,
        groups: allGroups,
        selectedMap: selectedMap,
        delayMap: delayMap,
      ).delay;
      if (delay != 0) {
        groupDelays[proxy.name] = delay;
      }
    }
    if (groupDelays.isNotEmpty) {
      delays[group.name] = groupDelays;
    }
  }
  return delays;
}

@riverpod
TrayTitleState trayTitleState(Ref ref) {
  final showTrayTitle = ref.watch(
    appSettingProvider.select((state) => state.showTrayTitle),
  );
  final traffic = ref.watch(
    trafficsProvider.select((state) => state.list.safeLast(const Traffic())),
  );
  return TrayTitleState(showTrayTitle: showTrayTitle, traffic: traffic);
}

@riverpod
HotKeyAction getHotKeyAction(Ref ref, HotAction hotAction) {
  return ref.watch(
    hotKeyActionsProvider.select((state) {
      final index = state.indexWhere((item) => item.action == hotAction);
      return index != -1 ? state[index] : HotKeyAction(action: hotAction);
    }),
  );
}

@riverpod
bool shouldPatchSystemDns(Ref ref) {
  final autoSetSystemDns = ref.watch(
    networkSettingProvider.select((state) => state.autoSetSystemDns),
  );
  if (!autoSetSystemDns || ref.watch(safeModeProvider)) {
    return false;
  }
  final isStart = ref.watch(runTimeProvider.select((state) => state != null));
  final tunEnable = ref.watch(
    patchClashConfigProvider.select((state) => state.tun.enable),
  );
  final authorized =
      ref.watch(authorizedTunEnableProvider) ==
      TunAuthorizationState.authorized;
  return isStart && tunEnable && authorized && ref.watch(tunAppliedProvider);
}

@riverpod
SharedState sharedState(Ref ref) {
  ref.watch(loadedLocaleProvider);
  final currentProfile = ref.watch(
    currentProfileProvider.select(
      (state) => CurrentProfileSelectorState(
        label: state?.label ?? '',
        selectedMap: state?.selectedMap ?? {},
      ),
    ),
  );
  final appSetting = ref.watch(
    appSettingProvider.select(
      (state) => (
        onlyStatisticsProxy: state.onlyStatisticsProxy,
        notificationSettings: state.notificationSettings,
        checkCertificate: state.checkCertificate,
      ),
    ),
  );
  final currentProfileName = currentProfile.label;
  final selectedMap = currentProfile.selectedMap;
  final onlyStatisticsProxy = appSetting.onlyStatisticsProxy;
  final testUrl = ref.watch(
    patchClashConfigProvider.select((state) => state.testUrl),
  );
  return SharedState(
    currentProfileName: currentProfileName,
    onlyStatisticsProxy: onlyStatisticsProxy,
    showStopAction: appSetting.notificationSettings.projected.showStopAction,
    notificationSettings: appSetting.notificationSettings.projected,
    notificationActiveText: currentAppLocalizations.notificationActive,
    notificationServerText: currentAppLocalizations.notificationCurrentServer,
    notificationTrafficText: currentAppLocalizations.notificationSessionTraffic,
    notificationServerGroup: ref.watch(notificationServerGroupProvider),
    stopText: currentAppLocalizations.stop,
    stopTip: currentAppLocalizations.stopVpn,
    startTip: currentAppLocalizations.startVpn,
    localNetworkTip: currentAppLocalizations.localNetworkDeniedTip,
    setupParams: SetupParams(
      selectedMap: selectedMap,
      testUrl: testUrl,
      skipCertVerify: !appSetting.checkCertificate,
      noGlobal: ref
          .watch(providerRestrictionsProvider)
          .contains(ProviderRestriction.noGlobal),
      lockGlobal: ref.watch(providerPolicyProvider)?.lockGlobal,
      lockApps: ref.watch(providerPolicyProvider)?.lockApps,
      vpnEnabled: ref.watch(vpnSettingProvider).enable,
      excludedApps: ref.watch(providerRequiredAppsProvider).toList()..sort(),
      rcx: ref.watch(currentRoutingLayerProvider),
      siteLocks: ref.watch(activeSiteLocksProvider),
    ),
    vpnOptions: ref.watch(vpnOptionsProvider).value,
  );
}

@Riverpod(keepAlive: true)
Future<List<String>> vpnRouteAddress(Ref ref) {
  final routes = ref.watch(
    patchClashConfigProvider.select(
      (state) => Tun(
        routeAddress: state.tun.routeAddress,
        routeExcludeAddress: state.tun.routeExcludeAddress,
      ),
    ),
  );
  final bypassPrivateRoute = ref.watch(
    networkSettingProvider.select((state) => state.bypassPrivateRoute),
  );
  return routes.vpnRouteAddress(bypassPrivateRoute: bypassPrivateRoute);
}

@Riverpod(keepAlive: true)
Future<VpnOptions> vpnOptions(Ref ref) async {
  final authenticated = ref.watch(
    networkSettingProvider.select(
      (state) => state.authentication.credentials.isNotEmpty,
    ),
  );
  final clashConfig = _providerPatchConfig(ref);
  final vpnSetting = ref.watch(vpnSettingProvider);
  final safeMode = ref.watch(safeModeProvider);
  final routeAddress = ref.watch(vpnRouteAddressProvider.future);
  final providerApps = ref.watch(providerAppsProvider.future);
  final siteLocked = ref.watch(siteLockActiveProvider);
  final siteLockRoutes = ref.watch(siteLockRoutesProvider.future);
  final tun = clashConfig.tun;
  final options = VpnOptions(
    enable: vpnSetting.enable && !safeMode,
    stack: tun.stack.name,
    // VpnService.setHttpProxy cannot carry credentials, so an authenticated
    // mixed port is left to TUN instead of declared as the system proxy.
    systemProxy:
        vpnSetting.systemProxy &&
        !authenticated &&
        !safeMode &&
        clashConfig.mixedPort != 0,
    port: clashConfig.mixedPort,
    ipv6: vpnSetting.ipv6,
    dnsHijacking: vpnSetting.dnsHijacking,
    requiredExcludedApps: ref.watch(providerRequiredAppsProvider).toList()
      ..sort(),
    accessControlProps: vpnSetting.accessControlProps.withProviderApps(
      await providerApps,
    ),
    allowBypass: vpnSetting.allowBypass,
    bypassDomain: ref.watch(
      networkSettingProvider.select((state) => state.bypassDomain),
    ),
    routeAddress: await routeAddress,
    mtu: tun.mtu,
    congestionController: tun.congestionController,
    onDemandEnabled: vpnSetting.onDemandEnabled,
    onDemandFullStop: vpnSetting.onDemandFullStop,
    onDemandCloseConnections: vpnSetting.onDemandCloseConnections,
    onDemandStrict: vpnSetting.onDemandStrict,
    onDemandNetworks: ref.watch(excludeSSIDsProvider),
  );
  return siteLocked ? options.underSiteLock(await siteLockRoutes) : options;
}

@riverpod
class AccessControlState extends _$AccessControlState
    with AutoDisposeNotifierMixin {
  @override
  AccessControlProps build() => const AccessControlProps();
}

@riverpod
bool suspend(Ref ref) {
  if (system.isAndroid) return ref.watch(nativeOnDemandPauseProvider);
  final override = ref.watch(onDemandOverrideProvider).paused;
  return override ?? ref.watch(onDemandMatchedNetworksProvider).isNotEmpty;
}

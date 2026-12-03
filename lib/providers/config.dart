import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'generated/config.g.dart';

@riverpod
class AppSetting extends _$AppSetting with AutoDisposeNotifierMixin {
  @override
  AppSettingProps build() {
    return const AppSettingProps();
  }
}

final tabAnimationProvider = Provider<TabAnimation>(
  (ref) => system.isDesktop ? TabAnimation.fade : TabAnimation.slide,
);

@Riverpod(keepAlive: true)
class WindowSetting extends _$WindowSetting with AutoDisposeNotifierMixin {
  @override
  WindowProps build() {
    return const WindowProps();
  }
}

@riverpod
class VpnSetting extends _$VpnSetting with AutoDisposeNotifierMixin {
  @override
  VpnProps build() {
    return const VpnProps();
  }
}

@riverpod
class NetworkSetting extends _$NetworkSetting with AutoDisposeNotifierMixin {
  @override
  NetworkProps build() {
    return const NetworkProps();
  }
}

@riverpod
class TelegramProxySetting extends _$TelegramProxySetting
    with AutoDisposeNotifierMixin {
  @override
  TelegramProxyProps build() {
    return defaultTelegramProxyProps;
  }
}

@riverpod
class ThemeSetting extends _$ThemeSetting with AutoDisposeNotifierMixin {
  @override
  ThemeProps build() {
    return const ThemeProps();
  }
}

@riverpod
class CurrentProfileId extends _$CurrentProfileId
    with AutoDisposeNotifierMixin {
  @override
  int? build() {
    return null;
  }
}

@riverpod
class DavSetting extends _$DavSetting with AutoDisposeNotifierMixin {
  @override
  DAVProps? build() {
    return null;
  }
}

@riverpod
class HotKeyActions extends _$HotKeyActions with AutoDisposeNotifierMixin {
  @override
  List<HotKeyAction> build() {
    return [];
  }
}

@riverpod
class ProxiesStyleSetting extends _$ProxiesStyleSetting
    with AutoDisposeNotifierMixin {
  @override
  ProxiesStyleProps build() {
    return const ProxiesStyleProps();
  }
}

@Riverpod(name: 'patchClashConfigProvider')
class _PatchClashConfig extends _$PatchClashConfig
    with AutoDisposeNotifierMixin {
  @override
  PatchClashConfig build() {
    return const PatchClashConfig();
  }
}

@riverpod
class ExcludeSSIDs extends _$ExcludeSSIDs with AutoDisposeNotifierMixin {
  @override
  List<String> build() {
    return [];
  }
}

@riverpod
class RcxProfiles extends _$RcxProfiles with AutoDisposeNotifierMixin {
  @override
  Map<String, RcxUserProfile> build() {
    return const {};
  }
}

@riverpod
class SiteLocks extends _$SiteLocks with AutoDisposeNotifierMixin {
  @override
  List<SiteLock> build() {
    return const [];
  }
}

@riverpod
class ProfileSiteLocks extends _$ProfileSiteLocks
    with AutoDisposeNotifierMixin {
  @override
  Map<String, List<SiteLock>> build() => const {};

  void setFor(int id, List<SiteLock> locks) => state = {...state, '$id': locks};

  void remove(int id) {
    if (state.containsKey('$id')) state = Map.of(state)..remove('$id');
  }
}

@riverpod
List<SiteLock> locksForProfile(Ref ref, int? id) =>
    ref.watch(
      profileSiteLocksProvider.select((lists) => lists[id?.toString()]),
    ) ??
    ref.watch(siteLocksProvider);

@riverpod
List<SiteLock> activeSiteLocks(Ref ref) =>
    ref.watch(locksForProfileProvider(ref.watch(currentProfileIdProvider)));

@riverpod
class ProviderSettings extends _$ProviderSettings
    with AutoDisposeNotifierMixin {
  @override
  ProviderSettingsState build() {
    return const ProviderSettingsState();
  }
}

@Riverpod(name: 'configProvider')
Config _config(Ref ref) {
  final appSettingProps = ref.watch(appSettingProvider);
  final windowProps = ref.watch(windowSettingProvider);
  final vpnProps = ref.watch(vpnSettingProvider);
  final networkProps = ref.watch(networkSettingProvider);
  final telegramProxyProps = ref.watch(telegramProxySettingProvider);
  final themeProps = ref.watch(themeSettingProvider);
  final currentProfileId = ref.watch(currentProfileIdProvider);
  final davProps = ref.watch(davSettingProvider);
  final hotKeyActions = ref.watch(hotKeyActionsProvider);
  final proxiesStyleProps = ref.watch(proxiesStyleSettingProvider);
  final patchClashConfig = ref.watch(patchClashConfigProvider);
  final excludeSSIDs = ref.watch(excludeSSIDsProvider);
  final rcxProfiles = ref.watch(rcxProfilesProvider);
  final siteLocks = ref.watch(siteLocksProvider);
  final providerSettings = ref.watch(providerSettingsProvider);
  return Config(
    appSettingProps: appSettingProps,
    windowProps: windowProps,
    vpnProps: vpnProps,
    networkProps: networkProps,
    telegramProxyProps: telegramProxyProps,
    themeProps: themeProps,
    currentProfileId: currentProfileId,
    davProps: davProps,
    hotKeyActions: hotKeyActions,
    proxiesStyleProps: proxiesStyleProps,
    patchClashConfig: patchClashConfig,
    excludeSSIDs: excludeSSIDs,
    rcxProfiles: rcxProfiles,
    siteLocks: siteLocks,
    profileSiteLocks: ref.watch(profileSiteLocksProvider),
    providerSettings: providerSettings,
  );
}

void writeConfig(Ref ref, Config config) {
  ref.read(appSettingProvider.notifier).value = config.appSettingProps;
  ref.read(windowSettingProvider.notifier).value = config.windowProps;
  ref.read(vpnSettingProvider.notifier).value = config.vpnProps;
  ref.read(networkSettingProvider.notifier).value = config.networkProps;
  ref.read(telegramProxySettingProvider.notifier).value =
      config.telegramProxyProps;
  ref.read(themeSettingProvider.notifier).value = config.themeProps;
  ref.read(currentProfileIdProvider.notifier).value = config.currentProfileId;
  ref.read(davSettingProvider.notifier).value = config.davProps;
  ref.read(hotKeyActionsProvider.notifier).value = config.hotKeyActions;
  ref.read(proxiesStyleSettingProvider.notifier).value =
      config.proxiesStyleProps;
  ref.read(patchClashConfigProvider.notifier).value = config.patchClashConfig
      .ensureControllerSecret();
  ref.read(excludeSSIDsProvider.notifier).value = config.excludeSSIDs;
  ref.read(rcxProfilesProvider.notifier).value = config.rcxProfiles;
  ref.read(siteLocksProvider.notifier).value = config.siteLocks;
  ref.read(profileSiteLocksProvider.notifier).value = config.profileSiteLocks;
  ref.read(providerSettingsProvider.notifier).value = config.providerSettings;
}

List<Override> buildConfigOverrides(Config config) {
  return [
    appSettingProvider.overrideWithBuild((_, _) => config.appSettingProps),
    windowSettingProvider.overrideWithBuild((_, _) => config.windowProps),
    vpnSettingProvider.overrideWithBuild((_, _) => config.vpnProps),
    networkSettingProvider.overrideWithBuild((_, _) => config.networkProps),
    telegramProxySettingProvider.overrideWithBuild(
      (_, _) => config.telegramProxyProps,
    ),
    themeSettingProvider.overrideWithBuild((_, _) => config.themeProps),
    currentProfileIdProvider.overrideWithBuild(
      (_, _) => config.currentProfileId,
    ),
    davSettingProvider.overrideWithBuild((_, _) => config.davProps),
    hotKeyActionsProvider.overrideWithBuild((_, _) => config.hotKeyActions),
    proxiesStyleSettingProvider.overrideWithBuild(
      (_, _) => config.proxiesStyleProps,
    ),
    patchClashConfigProvider.overrideWithBuild(
      (_, _) => config.patchClashConfig,
    ),
    excludeSSIDsProvider.overrideWithBuild((_, _) => config.excludeSSIDs),
    rcxProfilesProvider.overrideWithBuild((_, _) => config.rcxProfiles),
    siteLocksProvider.overrideWithBuild((_, _) => config.siteLocks),
    profileSiteLocksProvider.overrideWithBuild(
      (_, _) => config.profileSiteLocks,
    ),
    providerSettingsProvider.overrideWithBuild(
      (_, _) => config.providerSettings,
    ),
  ];
}

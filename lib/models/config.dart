import 'package:collection/collection.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/common/regional/country_profile.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/ui/color.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import 'models.dart';
import 'speed_test.dart';

part 'generated/config.freezed.dart';
part 'generated/config.g.dart';

const defaultBypassDomain = [
  'localhost',
  '*.local',
  '127.*',
  '10.*',
  '172.16.*',
  '172.17.*',
  '172.18.*',
  '172.19.*',
  '172.2*',
  '172.30.*',
  '172.31.*',
  '192.168.*',
];

const defaultUserAgents = ['clash-verge/v2.4.2', 'ClashforWindows/0.19.23'];

const defaultFilters = [
  Filter(
    label: 'Hong Kong',
    regex: r'(?i)🇭🇰|港|(?<![a-z])hk(?![a-z])|hong\s*kong',
  ),
  Filter(
    label: 'Taiwan',
    regex: r'(?i)🇹🇼|台湾|台灣|台北|新北|彰化|(?<![a-z])tw(?![a-z])|taiwan',
  ),
  Filter(
    label: 'Japan',
    regex: r'(?i)🇯🇵|日本|东京|東京|大阪|埼玉|(?<![a-z])jp(?![a-z])|japan|tokyo|osaka',
  ),
  Filter(
    label: 'Singapore',
    regex: r'(?i)🇸🇬|新加坡|狮城|獅城|(?<![a-z])sg(?![a-z])|singapore',
  ),
  Filter(
    label: 'United States',
    regex:
        r'(?i)🇺🇸|美国|美國|美西|美东|美東|洛杉矶|圣何塞|西雅图|硅谷|纽约'
        r'|(?<![a-z])usa?(?![a-z])|united\s*states',
  ),
  Filter(
    label: 'South Korea',
    regex: r'(?i)🇰🇷|韩国|韓國|首尔|首爾|(?<![a-z])kr(?![a-z])|korea|seoul',
  ),
  Filter(
    label: 'United Kingdom',
    regex:
        r'(?i)🇬🇧|英国|英國|伦敦|倫敦|(?<![a-z])(uk|gb)(?![a-z])'
        r'|united\s*kingdom|britain|london',
  ),
  Filter(
    label: 'Remaining Traffic',
    regex: r'(?i)剩余|剩餘|已用|流量\s*[:：]|traffic|remaining',
  ),
  Filter(label: 'Expiry Date', regex: r'(?i)到期|过期|過期|有效期|expir'),
  Filter(label: 'Traffic Reset', regex: r'(?i)重置|reset'),
  Filter(
    label: 'Website & Notices',
    regex:
        r'(?i)官网|官網|网址|網址|域名|公告|套餐|客服|群组|群組|频道|頻道'
        r'|website|telegram|(?<![a-z])tg(?![a-z])',
  ),
];

bool resolveSidebarNarrow(bool? narrow, {required bool isTV}) => narrow ?? isTV;

const defaultAppSettingProps = AppSettingProps();
const defaultVpnProps = VpnProps();
const defaultAuthenticationProps = AuthenticationProps();
const defaultNetworkProps = NetworkProps();
const defaultTelegramProxyPort = 1443;
const defaultTelegramProxyProps = TelegramProxyProps();
const defaultProxiesStyleProps = ProxiesStyleProps();
const defaultWindowProps = WindowProps();
const defaultAccessControlProps = AccessControlProps();
const defaultThemeProps = ThemeProps(primaryColor: defaultPrimaryColor);

HotKeyAction _defaultHotKeyAction(HotAction action, PhysicalKeyboardKey key) {
  return HotKeyAction(
    action: action,
    key: key.usbHidUsage,
    modifiers: const {KeyboardModifier.control, KeyboardModifier.alt},
  );
}

// Windows reports AltGr as Ctrl+Alt, and every letter is an AltGr character
// on some layout (@ on German Q, ś on Polish S), so a default there would fire
// while the user types.
final List<HotKeyAction> defaultHotKeyActions = system.isWindows
    ? const []
    : [
        _defaultHotKeyAction(HotAction.view, PhysicalKeyboardKey.keyV),
        _defaultHotKeyAction(HotAction.start, PhysicalKeyboardKey.keyS),
        _defaultHotKeyAction(HotAction.mode, PhysicalKeyboardKey.keyM),
        _defaultHotKeyAction(HotAction.proxy, PhysicalKeyboardKey.keyP),
        _defaultHotKeyAction(HotAction.delayTest, PhysicalKeyboardKey.keyD),
      ];

const List<DashboardWidget> defaultDashboardWidgets = [
  DashboardWidget.currentOutbound,
  DashboardWidget.health,
  DashboardWidget.networkSpeed,
  DashboardWidget.outboundMode,
  DashboardWidget.vpnButton,
  DashboardWidget.networkTakeover,
  DashboardWidget.intranetIp,
  DashboardWidget.serviceStatus,
  DashboardWidget.profiles,
  DashboardWidget.proxyGroups,
  DashboardWidget.connectionStats,
];

/// A phone starts without the VPN switch and the diagnostic cards, which stay
/// addable. The field default keeps the shared list because it must be const.
final List<DashboardWidget> platformDefaultDashboardWidgets = system.isAndroid
    ? const [
        DashboardWidget.currentOutbound,
        DashboardWidget.health,
        DashboardWidget.networkSpeed,
        DashboardWidget.outboundMode,
        DashboardWidget.profiles,
        DashboardWidget.proxyGroups,
      ]
    : defaultDashboardWidgets;

const _legacyDefaultDashboardWidgets = {
  'networkSpeed',
  'systemProxyButton',
  'tunButton',
  'outboundMode',
  'networkDetection',
  'trafficUsage',
  'intranetIp',
};

/// The run time has no replacement: it moved onto the current outbound card,
/// as did the outbound IP, whose card became the intranet one.
const _legacyDashboardWidgets = {
  'networkDetection': DashboardWidget.intranetIp,
  'outboundModeV2': DashboardWidget.outboundMode,
  'systemProxyButton': DashboardWidget.networkTakeover,
  'tunButton': DashboardWidget.networkTakeover,
  'connections': DashboardWidget.connectionStats,
  'requests': DashboardWidget.connectionStats,
  'dnsQueries': DashboardWidget.connectionStats,
  'trafficUsage': DashboardWidget.networkSpeed,
};

const _retiredDashboardWidgets = {
  'runTime',
  'overrideDnsButton',
  'overrideNtpButton',
};

const defaultSimpleDashboardWidgets = SimpleDashboardWidget.values;

List<SimpleDashboardWidget> simpleDashboardWidgetsFromJson(
  List<dynamic>? widgets,
) {
  if (widgets == null) return defaultSimpleDashboardWidgets;
  final byName = SimpleDashboardWidget.values.asNameMap();
  return widgets.map((name) => byName[name]).nonNulls.toSet().toList();
}

/// The current outbound card cannot be removed: a list without it predates it.
List<DashboardWidget> dashboardWidgetsFromJson(
  List<dynamic>? dashboardWidgets,
) {
  if (dashboardWidgets == null) {
    return platformDefaultDashboardWidgets;
  }
  final byName = DashboardWidget.values.asNameMap();
  if (dashboardWidgets.contains(DashboardWidget.currentOutbound.name)) {
    return dashboardWidgets
        .map((e) => _legacyDashboardWidgets[e] ?? byName[e])
        .nonNulls
        .toSet()
        .toList();
  }
  final names = {
    for (final name in dashboardWidgets)
      name == 'outboundModeV2' ? DashboardWidget.outboundMode.name : name,
  };
  if (names.length == _legacyDefaultDashboardWidgets.length &&
      names.containsAll(_legacyDefaultDashboardWidgets)) {
    return platformDefaultDashboardWidgets;
  }
  final kept = dashboardWidgets
      .map((e) => _legacyDashboardWidgets[e] ?? byName[e])
      .nonNulls;
  if (kept.isEmpty &&
      !dashboardWidgets.every(_retiredDashboardWidgets.contains)) {
    return platformDefaultDashboardWidgets;
  }
  return {DashboardWidget.currentOutbound, ...kept}.toList();
}

Object? _readSidebarExpanded(Map<dynamic, dynamic> json, String key) {
  return json.containsKey(key) ? json[key] : json['showLabel'];
}

/// The simplest dashboard outlives a restart only once pinned.
Object? _readDashboardStyle(Map<dynamic, dynamic> json, String key) {
  final style = json[key];
  final forgotten =
      style == DashboardStyle.simplest.name &&
      json['simplestDashboardPinned'] != true;
  return forgotten ? null : style;
}

UpdateChannel? updateChannelFromJson(Object? value) => switch (value) {
  'release' => UpdateChannel.release,
  'pre' => UpdateChannel.pre,
  _ => null,
};

Object? _readUserAgents(Map<dynamic, dynamic> json, String key) {
  if (json.containsKey(key)) {
    return json[key];
  }
  final legacy = json['customUserAgent'];
  if (legacy is! String) {
    return null;
  }
  final custom = legacy.trim();
  if (custom.isEmpty || defaultUserAgents.contains(custom)) {
    return null;
  }
  return [...defaultUserAgents, custom];
}

@freezed
abstract class Filter with _$Filter {
  const factory Filter({required String label, required String regex}) =
      _Filter;

  factory Filter.fromJson(Map<String, Object?> json) => _$FilterFromJson(json);
}

@freezed
abstract class AppSettingProps with _$AppSettingProps {
  const factory AppSettingProps({
    String? locale,
    @JsonKey(fromJson: sanitizeRegionCode) String? regionCode,
    @Default(defaultDashboardWidgets)
    @JsonKey(fromJson: dashboardWidgetsFromJson)
    List<DashboardWidget> dashboardWidgets,
    @Default(DashboardStyle.simple)
    @JsonKey(
      unknownEnumValue: DashboardStyle.simple,
      readValue: _readDashboardStyle,
    )
    DashboardStyle dashboardStyle,
    @Default(false) bool simplestDashboardPinned,
    @Default(false) bool slotMachineUnlocked,
    @Default(false) bool slotMachinePower,
    @Default(ProfilesStyle.wallet)
    @JsonKey(unknownEnumValue: ProfilesStyle.wallet)
    ProfilesStyle profilesStyle,
    @Default(defaultSimpleDashboardWidgets)
    @JsonKey(fromJson: simpleDashboardWidgetsFromJson)
    List<SimpleDashboardWidget> simpleDashboardWidgets,
    @Default(false) bool editScriptedGroups,
    @Default(false) bool onlyStatisticsProxy,
    @Default(NotificationSettings())
    @JsonKey(
      readValue: readNotificationSettings,
      fromJson: NotificationSettings.safeFromJson,
    )
    NotificationSettings notificationSettings,
    @Default(false) bool autoLaunch,
    @Default(false) bool silentLaunch,
    @Default(false) bool autoRun,
    @Default(false) bool openLogs,
    @Default(true) bool coreErrorNotices,
    @Default(true) bool closeConnections,
    @Default(defaultDelayTestTimeout) int delayTestTimeout,
    @Default(false) bool pageSwipe,
    @Default(true) bool floatingNavigationBar,
    @Default(NavigationLayout.auto)
    @JsonKey(unknownEnumValue: NavigationLayout.auto)
    NavigationLayout navigationLayout,
    bool? sidebarNarrow,
    @Default(NavigationLabels.always)
    @JsonKey(unknownEnumValue: NavigationLabels.always)
    NavigationLabels navigationLabels,
    @Default(AppIcon.standard)
    @JsonKey(unknownEnumValue: AppIcon.standard)
    AppIcon appIcon,
    @Default(TrayIconStyle.color)
    @JsonKey(unknownEnumValue: TrayIconStyle.color)
    TrayIconStyle trayIconStyle,
    @Default(true) bool autoCheckUpdate,
    @Default(false) bool autoDownloadUpdate,
    @Default(false) bool autoInstallUpdate,
    @Default(true) bool desktopAutoUpdate,
    @JsonKey(fromJson: updateChannelFromJson) UpdateChannel? updateChannel,
    @Default(false)
    @JsonKey(readValue: _readSidebarExpanded)
    bool sidebarExpanded,
    @Default(0) int acceptedDisclaimerVersion,
    String? preReleaseNoticeVersion,
    bool? setupCompleted,
    @Default(0) int setupStep,
    int? setupProfileId,
    String? setupCoverage,
    String? setupRegionCode,
    @Default(false) bool setupRegionChosen,
    @Default(true) bool setupDirectRoutes,
    @Default(true) bool minimizeOnExit,
    @Default(false) bool hidden,
    @Default(false) bool developerMode,
    @Default(RestoreStrategy.compatible) RestoreStrategy restoreStrategy,
    @Default(true) bool showTrayTitle,
    @Default(true) bool monochromeTrayIcon,
    @Default(true) bool checkCertificate,
    @Default(defaultUserAgents)
    @JsonKey(readValue: _readUserAgents)
    List<String> userAgents,
    @Default(defaultFilters) List<Filter> filters,
    @Default(false) bool hideIp,
    @Default(false) bool editorLineWrap,
    @Default(EditorFontSize.standard) EditorFontSize editorFontSize,
    @Default(true) bool preventDuplicateProfiles,
    @Default(true) bool autoCheckActiveServices,
    @Default(true) bool autoHeal,
    @Default(true) bool smartPowerButton,
    @Default(false) bool autoCheckAllServices,
    @Default(true) bool serviceCheckOnlyWhenConnected,
    @Default([]) List<String> serviceOrder,
    @Default([]) List<String> enabledServices,
    @Default([]) List<String> disabledServices,
    @Default([]) List<String> ipSourceOrder,
    @Default([]) List<String> enabledIpSources,
    @Default([]) List<String> disabledIpSources,
    @Default({}) Map<String, Map<String, double>> tableColumnWidths,
    @Default(WebDashboardFlavor.zashboard)
    @JsonKey(unknownEnumValue: WebDashboardFlavor.zashboard)
    WebDashboardFlavor webDashboardFlavor,
    @Default(SpeedTestSettings())
    @JsonKey(fromJson: SpeedTestSettings.safeFromJson)
    SpeedTestSettings speedTest,
  }) = _AppSettingProps;

  factory AppSettingProps.fromJson(Map<String, Object?> json) =>
      _$AppSettingPropsFromJson(json);

  factory AppSettingProps.safeFromJson(Map<String, Object?>? json) {
    if (json == null) {
      return defaultAppSettingProps;
    }
    return decodeSalvaging('app settings', json, AppSettingProps.fromJson);
  }
}

@freezed
abstract class AccessControlProps with _$AccessControlProps {
  const factory AccessControlProps({
    @Default(false) bool enable,
    @Default(AccessControlMode.rejectSelected) AccessControlMode mode,
    @Default([]) List<String> acceptList,
    @Default([]) List<String> rejectList,
    @Default(AccessSortType.none) AccessSortType sort,
    @Default(true) bool isFilterSystemApp,
    @Default(true) bool isFilterNonInternetApp,

    /// Apps the subscription keeps out of the tunnel that the user put back.
    @Default([]) List<String> rejectReleased,

    /// Apps the subscription routes through the tunnel that the user took out.
    @Default([]) List<String> acceptReleased,
  }) = _AccessControlProps;

  factory AccessControlProps.fromJson(Map<String, Object?> json) =>
      _$AccessControlPropsFromJson(json);
}

extension AccessControlPropsExt on AccessControlProps {
  bool get hasPackages => acceptList.isNotEmpty || rejectList.isNotEmpty;

  List<String> get currentList => switch (mode) {
    AccessControlMode.acceptSelected => acceptList,
    AccessControlMode.rejectSelected => rejectList,
  };

  AccessControlProps copyWithNewList(List<String> value) => switch (mode) {
    AccessControlMode.acceptSelected => copyWith(acceptList: value),
    AccessControlMode.rejectSelected => copyWith(rejectList: value),
  };

  List<String> get currentReleased => switch (mode) {
    AccessControlMode.acceptSelected => acceptReleased,
    AccessControlMode.rejectSelected => rejectReleased,
  };

  AccessControlProps copyWithReleased(List<String> value) => switch (mode) {
    AccessControlMode.acceptSelected => copyWith(acceptReleased: value),
    AccessControlMode.rejectSelected => copyWith(rejectReleased: value),
  };

  /// A subscription's exclusions apply with access control off too, so its
  /// apps work without the user having to set anything up.
  AccessControlProps withProviderApps(ProviderApps apps) {
    final required = apps.requiredExcluded;
    if (!enable || mode == AccessControlMode.rejectSelected) {
      final excluded = {
        ...apps.excluded.difference(rejectReleased.toSet()),
        ...required,
      };
      if (!enable) {
        return excluded.isEmpty
            ? this
            : copyWith(
                enable: true,
                mode: AccessControlMode.rejectSelected,
                rejectList: excluded.toList()..sort(),
              );
      }
      return copyWith(
        rejectList: ({...rejectList, ...excluded}.toList()..sort()),
      );
    }
    final included = apps.included.difference(acceptReleased.toSet());
    return copyWith(
      acceptList: ({...acceptList, ...included}.difference(required).toList()
        ..sort()),
    );
  }
}

/// The apps the current subscription keeps out of the tunnel or, for the
/// whitelist mode, routes through it.
class ProviderApps {
  const ProviderApps({
    this.excluded = const {},
    this.included = const {},
    this.requiredExcluded = const {},
  });

  final Set<String> excluded;
  final Set<String> included;
  final Set<String> requiredExcluded;

  Set<String> of(AccessControlMode mode) => switch (mode) {
    AccessControlMode.acceptSelected => included.difference(requiredExcluded),
    AccessControlMode.rejectSelected => {...excluded, ...requiredExcluded},
  };

  @override
  bool operator ==(Object other) =>
      other is ProviderApps &&
      const SetEquality<String>().equals(excluded, other.excluded) &&
      const SetEquality<String>().equals(included, other.included) &&
      const SetEquality<String>().equals(
        requiredExcluded,
        other.requiredExcluded,
      );

  @override
  int get hashCode => Object.hash(
    const SetEquality<String>().hash(excluded),
    const SetEquality<String>().hash(included),
    const SetEquality<String>().hash(requiredExcluded),
  );
}

@freezed
abstract class WindowProps with _$WindowProps {
  const factory WindowProps({
    @Default(0) double width,
    @Default(0) double height,
    double? top,
    double? left,
    double? scale,
  }) = _WindowProps;

  factory WindowProps.fromJson(Map<String, Object?>? json) =>
      json == null ? const WindowProps() : _$WindowPropsFromJson(json);
}

/// Four dashboard columns at full density beside the expanded sidebar, with
/// room for the Windows and Linux title bar.
const defaultWindowSize = Size(1280, 880);

extension WindowPropsExt on WindowProps {
  Size? get savedSize {
    final size = Size(width, height);
    return size.isEmpty ? null : size;
  }

  Size get size => savedSize ?? defaultWindowSize;
}

@freezed
abstract class VpnProps with _$VpnProps {
  const factory VpnProps({
    @Default(true) bool enable,
    @Default(false) bool systemProxy,
    @Default(true) bool ipv6,
    @Default(false) bool allowBypass,
    @Default(false) bool dnsHijacking,
    @Default(defaultAccessControlProps) AccessControlProps accessControlProps,
    @Default(true) bool onDemandEnabled,
    @Default(false) bool onDemandFullStop,
    @Default(false) bool onDemandCloseConnections,
    @Default(false) bool onDemandStrict,
  }) = _VpnProps;

  factory VpnProps.fromJson(Map<String, Object?>? json) =>
      json == null ? defaultVpnProps : _$VpnPropsFromJson(json);
}

@freezed
abstract class AuthenticationProps with _$AuthenticationProps {
  const factory AuthenticationProps({
    @Default(false) bool enable,
    @Default('') String username,
    @Default('') String password,
  }) = _AuthenticationProps;

  factory AuthenticationProps.fromJson(Map<String, Object?>? json) =>
      json == null
      ? defaultAuthenticationProps
      : _$AuthenticationPropsFromJson(json);
}

extension AuthenticationPropsExt on AuthenticationProps {
  List<String> get credentials =>
      enable && username.isNotEmpty ? ['$username:$password'] : [];
}

/// Picks the profile's rules for the DCs the relay cannot reach itself; an empty
/// outbound leaves the profile unused. Mirrors `telegramOutboundRules` in Core.
const telegramProxyOutboundRules = '@rules';

@freezed
abstract class TelegramProxyProps with _$TelegramProxyProps {
  const factory TelegramProxyProps({
    @Default(false) bool enabled,
    @Default(defaultTelegramProxyPort) int port,
    @Default('') String secret,
    @Default([]) List<String> endpoints,
    @Default([]) List<String> cfDomains,
    @Default([]) List<String> cfWorkerDomains,
    @Default('') String fakeTlsDomain,
    @Default(false) bool proxyProtocol,
    @Default([]) List<String> targets,
    @Default(false) bool disableSecure,
    @Default('') String outbound,
    @Default(false) bool autostart,
  }) = _TelegramProxyProps;

  factory TelegramProxyProps.fromJson(Map<String, Object?> json) =>
      _$TelegramProxyPropsFromJson(json);
}

@freezed
abstract class NetworkProps with _$NetworkProps {
  const factory NetworkProps({
    @Default(false) bool systemProxy,
    @Default(defaultBypassDomain) List<String> bypassDomain,
    @Default(true) bool bypassPrivateRoute,
    @Default(true) bool autoSetSystemDns,
    @Default(false) bool appendSystemDns,
    @Default(false) bool blockBrowserDoh,
    @Default(defaultAuthenticationProps) AuthenticationProps authentication,
    KillSwitchMode? killSwitch,
    @Default(true) bool killSwitchAllowLan,
  }) = _NetworkProps;

  factory NetworkProps.fromJson(Map<String, Object?>? json) =>
      json == null ? const NetworkProps() : _$NetworkPropsFromJson(json);
}

/// Reads the styles named `standard`, `icon` and `none` before they became
/// [ProxiesIconStyle.filled], [ProxiesIconStyle.plain] and
/// [ProxiesIconStyle.hidden].
ProxiesIconStyle proxiesIconStyleSafeFromJson(Object? iconStyle) {
  return switch (iconStyle) {
    'filled' || 'standard' => ProxiesIconStyle.filled,
    'plain' || 'icon' => ProxiesIconStyle.plain,
    'hidden' || 'none' => ProxiesIconStyle.hidden,
    _ => ProxiesIconStyle.filled,
  };
}

ProxyCardType proxyCardTypeSafeFromJson(Object? cardType) {
  return switch (cardType) {
    'loose' || 'expand' => ProxyCardType.loose,
    'standard' || 'shrink' => ProxyCardType.standard,
    'compact' || 'min' => ProxyCardType.compact,
    'oneline' => ProxyCardType.oneline,
    _ => ProxyCardType.standard,
  };
}

@freezed
abstract class ProxiesStyleProps with _$ProxiesStyleProps {
  const factory ProxiesStyleProps({
    @Default(ProxiesType.list) ProxiesType type,
    @Default(ProxiesSortType.none) ProxiesSortType sortType,
    @Default(ProxiesLayout.standard) ProxiesLayout layout,
    @Default(ProxiesIconStyle.filled)
    @JsonKey(fromJson: proxiesIconStyleSafeFromJson)
    ProxiesIconStyle iconStyle,
    @Default(ProxyCardType.standard)
    @JsonKey(fromJson: proxyCardTypeSafeFromJson)
    ProxyCardType cardType,
    @Default(false) bool hideTimeoutProxies,
  }) = _ProxiesStyleProps;

  factory ProxiesStyleProps.fromJson(Map<String, Object?>? json) => json == null
      ? defaultProxiesStyleProps
      : _$ProxiesStylePropsFromJson(json);
}

@freezed
abstract class TextScale with _$TextScale {
  const factory TextScale({
    @Default(false) bool enable,
    @Default(1.0) double scale,
  }) = _TextScale;

  factory TextScale.fromJson(Map<String, Object?> json) =>
      _$TextScaleFromJson(json);
}

// Older configs name one of Material's nine scheme variants instead.
Object? _readColorStyle(Map<dynamic, dynamic> json, String key) {
  if (json.containsKey(key)) {
    return json[key];
  }
  return switch (json['schemeVariant']) {
    'monochrome' => ColorStyle.monochrome.name,
    'tonalSpot' || 'neutral' => ColorStyle.soft.name,
    _ => null,
  };
}

// Older configs say whether glass is on.
Object? _readLiquidGlass(Map<dynamic, dynamic> json, String key) {
  return switch (json[key]) {
    true => LiquidGlassMode.standard.name,
    false => LiquidGlassMode.none.name,
    final value => value,
  };
}

@freezed
abstract class ThemeProps with _$ThemeProps {
  const factory ThemeProps({
    int? primaryColor,

    /// A provider's seed for the dark theme, while its `app.color` holds.
    int? primaryColorDark,
    @Default(defaultPrimaryColors) List<int> primaryColors,
    @Default(ThemeMode.system) ThemeMode themeMode,
    @Default(ColorStyle.vivid)
    @JsonKey(readValue: _readColorStyle)
    ColorStyle colorStyle,
    @Default(ColorContrast.standard)
    @JsonKey(unknownEnumValue: ColorContrast.standard)
    ColorContrast contrast,
    @Default(false) bool pureBlack,
    @Default(false) bool sidebarBlur,
    @Default(true) bool seasonalEffects,
    @Default(LiquidGlassMode.none)
    @JsonKey(readValue: _readLiquidGlass)
    LiquidGlassMode liquidGlass,
    @Default(WallpaperProps())
    @JsonKey(fromJson: WallpaperProps.safeFromJson)
    WallpaperProps wallpaper,
    @Default(TextScale()) TextScale textScale,
    // `fontFamily` held the names of a removed enum, which old configs may
    // still carry.
    @JsonKey(name: 'systemFontFamily') String? fontFamily,
  }) = _ThemeProps;

  factory ThemeProps.fromJson(Map<String, Object?> json) =>
      _$ThemePropsFromJson(json);

  factory ThemeProps.safeFromJson(Map<String, Object?>? json) {
    if (json == null) {
      return defaultThemeProps;
    }
    return decodeSalvaging('theme settings', json, ThemeProps.fromJson);
  }
}

@freezed
abstract class Config with _$Config {
  const factory Config({
    int? currentProfileId,
    @Default([]) List<HotKeyAction> hotKeyActions,
    @JsonKey(fromJson: AppSettingProps.safeFromJson)
    @Default(defaultAppSettingProps)
    AppSettingProps appSettingProps,
    DAVProps? davProps,
    @Default(defaultNetworkProps) NetworkProps networkProps,
    @Default(defaultVpnProps) VpnProps vpnProps,
    @Default(defaultTelegramProxyProps) TelegramProxyProps telegramProxyProps,
    @JsonKey(fromJson: ThemeProps.safeFromJson) required ThemeProps themeProps,
    @Default(defaultProxiesStyleProps) ProxiesStyleProps proxiesStyleProps,
    // A new key opens every window once at defaultWindowSize.
    @Default(defaultWindowProps)
    @JsonKey(name: 'windowGeometry')
    WindowProps windowProps,
    @Default(defaultClashConfig) PatchClashConfig patchClashConfig,
    @Default([]) List<String> excludeSSIDs,

    /// The user's own routing profiles, shared by every subscription.
    @Default({}) Map<String, RcxUserProfile> rcxProfiles,

    /// Site locks are global: they follow the app, not the selected profile.
    @Default([]) List<SiteLock> siteLocks,
    @Default({}) Map<String, List<SiteLock>> profileSiteLocks,
    @Default(ProviderSettingsState())
    @JsonKey(fromJson: ProviderSettingsState.safeFromJson)
    ProviderSettingsState providerSettings,
  }) = _Config;

  factory Config.fromJson(Map<String, Object?> json) =>
      decodeSalvaging('config', json, Config.strictFromJson);

  factory Config.strictFromJson(Map<String, Object?> json) =>
      _withPlatformSystemProxy(
        _withLegacyOverrideDns(
          _$ConfigFromJson(_withLegacyTestUrl(_withLegacyRouteMode(json))),
          json,
        ),
        json,
      );

  factory Config.realFromJson(Map<String, Object?>? json) {
    if (json == null) {
      return Config(
        themeProps: defaultThemeProps,
        hotKeyActions: defaultHotKeyActions,
        networkProps: NetworkProps(systemProxy: system.isMacOS),
        appSettingProps: AppSettingProps(
          dashboardWidgets: platformDefaultDashboardWidgets,
        ),
      );
    }
    return Config.fromJson(json);
  }
}

Config _withPlatformSystemProxy(Config config, Map<String, Object?> json) {
  final network = json['networkProps'];
  if (network is Map && network.containsKey('systemProxy')) return config;
  if (config.networkProps.systemProxy == system.isMacOS) return config;
  return config.copyWith.networkProps(systemProxy: system.isMacOS);
}

const _legacyOverrideDnsKey = 'overrideDns';

/// An off `overrideDns` left a profile's own DNS section alone.
Config _withLegacyOverrideDns(Config config, Map<String, Object?> json) {
  if (!json.containsKey(_legacyOverrideDnsKey)) {
    return config;
  }
  final keys = json[_legacyOverrideDnsKey] == true
      ? config.patchClashConfig.dnsOverrideKeys.intersection(
          DnsOverrideKey.normalProfileKeys,
        )
      : <DnsOverrideKey>{};
  return config.copyWith.patchClashConfig(dnsOverrideKeys: keys);
}

/// The test URL moved from the app settings into the general overrides.
Map<String, Object?> _withLegacyTestUrl(Map<String, Object?> json) {
  final app = json['appSettingProps'];
  final testUrl = app is Map ? app['testUrl'] : null;
  final clash = json['patchClashConfig'] ?? const <String, Object?>{};
  if (testUrl is! String ||
      testUrl.isEmpty ||
      clash is! Map ||
      clash.containsKey(GeneralOverrideKey.testUrl.path)) {
    return json;
  }
  return {
    ...json,
    'patchClashConfig': {
      ...Map<String, Object?>.from(clash),
      GeneralOverrideKey.testUrl.path: testUrl,
    },
  };
}

Map<String, Object?> _withLegacyRouteMode(Map<String, Object?> json) {
  final network = json['networkProps'];
  if (network is! Map ||
      !network.containsKey('routeMode') ||
      network.containsKey('bypassPrivateRoute')) {
    return json;
  }
  final bypassPrivate = network['routeMode'] == 'bypassPrivate';
  final clash = json['patchClashConfig'];
  final tun = clash is Map ? clash['tun'] : null;
  return {
    ...json,
    'networkProps': {
      ...Map<String, Object?>.from(network),
      'bypassPrivateRoute': bypassPrivate,
    },
    if (bypassPrivate && clash is Map && tun is Map)
      'patchClashConfig': {
        ...Map<String, Object?>.from(clash),
        'tun': {...Map<String, Object?>.from(tun), 'route-address': <String>[]},
      },
  };
}

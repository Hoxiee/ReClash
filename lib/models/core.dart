import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'generated/core.freezed.dart';
part 'generated/core.g.dart';

@freezed
abstract class SetupParams with _$SetupParams {
  const factory SetupParams({
    @JsonKey(name: 'selected-map') required Map<String, String> selectedMap,
    @JsonKey(name: 'test-url') required String testUrl,
    @Default(false) @JsonKey(name: 'skip-cert-verify') bool skipCertVerify,
    @JsonKey(includeIfNull: false) SetupBase? base,
    @JsonKey(includeIfNull: false) RcxUserLayer? rcx,
    @JsonKey(name: 'policy-path', includeIfNull: false) String? policyPath,
    @JsonKey(name: 'no-global', includeIfNull: false) bool? noGlobal,
    @JsonKey(name: 'lock-global', includeIfNull: false) bool? lockGlobal,
    @JsonKey(name: 'lock-apps', includeIfNull: false) bool? lockApps,
    @JsonKey(name: 'vpn-enabled', includeIfNull: false) bool? vpnEnabled,
    @JsonKey(name: 'excluded-apps', includeIfNull: false)
    List<String>? excludedApps,
    @JsonKey(includeIfNull: false) List<ChainSpec>? chains,
    @JsonKey(name: 'main-group-hint', includeIfNull: false)
    String? mainGroupHint,
    @JsonKey(name: 'site-locks', includeIfNull: false, toJson: siteLocksToCore)
    List<SiteLock>? siteLocks,
  }) = _SetupParams;

  factory SetupParams.fromJson(Map<String, dynamic> json) =>
      _$SetupParamsFromJson(json);
}

@freezed
abstract class SetupBase with _$SetupBase {
  const factory SetupBase({required String path, required String overlay}) =
      _SetupBase;

  factory SetupBase.fromJson(Map<String, dynamic> json) =>
      _$SetupBaseFromJson(json);
}

@freezed
abstract class ProfileBase with _$ProfileBase {
  const factory ProfileBase({
    required Map<String, dynamic> config,
    required String digest,
    @Default([]) @JsonKey(name: 'match-rules') List<String> matchRules,
    @Default(0) int proxies,
    @Default(0) @JsonKey(name: 'proxy-groups') int proxyGroups,
    @Default(0) int rules,
  }) = _ProfileBase;

  factory ProfileBase.fromJson(Map<String, dynamic> json) =>
      _$ProfileBaseFromJson(json);
}

@freezed
abstract class UpdateParams with _$UpdateParams {
  const factory UpdateParams({
    @JsonKey(toJson: _tunCoreJson) required Tun tun,
    @JsonKey(name: 'mixed-port') required int mixedPort,
    @JsonKey(name: 'allow-lan') required bool allowLan,
    @JsonKey(name: 'find-process-mode')
    required FindProcessMode findProcessMode,
    required Mode mode,
    @JsonKey(name: 'log-level') required LogLevel logLevel,
    bool? ipv6,
    @JsonKey(name: 'tcp-concurrent') bool? tcpConcurrent,
    @JsonKey(name: 'external-controller')
    required ExternalControllerStatus externalController,
    @Default('') String secret,
    @JsonKey(name: 'unified-delay') bool? unifiedDelay,
    @Default([]) List<String> authentication,
    @Default(false) @JsonKey(name: 'geo-auto-update') bool geoAutoUpdate,
    @Default(24) @JsonKey(name: 'geo-update-interval') int geoUpdateInterval,
    @Default({}) @JsonKey(name: 'geox-url') Map<String, String> geoXUrl,
    @Default(false) @JsonKey(name: 'skip-cert-verify') bool skipCertVerify,
  }) = _UpdateParams;

  factory UpdateParams.fromJson(Map<String, dynamic> json) =>
      _$UpdateParamsFromJson(json);
}

Map<String, Object?> _tunCoreJson(Tun tun) => tun.coreJson;

@freezed
abstract class VpnOptions with _$VpnOptions {
  const factory VpnOptions({
    required bool enable,
    required int port,
    required bool ipv6,
    required bool dnsHijacking,
    required AccessControlProps accessControlProps,
    @Default([]) List<String> requiredExcludedApps,
    required bool allowBypass,
    required bool systemProxy,
    required List<String> bypassDomain,
    required String stack,
    @Default([]) List<String> routeAddress,
    @Default(0) int mtu,
    @Default('') String congestionController,
    @Default(true) bool onDemandEnabled,
    @Default(false) bool onDemandFullStop,
    @Default(false) bool onDemandCloseConnections,
    @Default(false) bool onDemandStrict,
    @Default([]) List<String> onDemandNetworks,
  }) = _VpnOptions;

  factory VpnOptions.fromJson(Map<String, Object?> json) =>
      _$VpnOptionsFromJson(json);
}

extension VpnOptionsExt on VpnOptions {
  bool excludesRequiredApps(Set<String> packages) {
    if (packages.isEmpty) return true;
    if (!enable) return false;
    final remaining = packages.difference(requiredExcludedApps.toSet());
    if (remaining.isEmpty) return true;
    final access = accessControlProps;
    if (!access.enable) return false;
    return access.mode == AccessControlMode.acceptSelected
        ? !access.acceptList.any(remaining.contains)
        : access.rejectList.toSet().containsAll(remaining);
  }

  /// The apps the tunnel leaves out, as the service's effectiveAccessControl
  /// builds them; null when it covers only the selected apps.
  Set<String>? get excludedApps {
    final access = accessControlProps;
    if (!access.enable) return requiredExcludedApps.toSet();
    if (access.mode == AccessControlMode.acceptSelected) return null;
    return {...access.rejectList, ...requiredExcludedApps};
  }

  /// No app may bypass the tunnel, and [lockRoutes] reach it past a partial
  /// route list; an empty list already routes everything.
  VpnOptions underSiteLock(List<String> lockRoutes) => copyWith(
    allowBypass: false,
    routeAddress: routeAddress.isEmpty || lockRoutes.isEmpty
        ? routeAddress
        : {...routeAddress, ...lockRoutes}.toList(),
  );

  /// Settings that require rebuilding the Android VPN, excluding live policy.
  VpnOptions get effective {
    if (!enable) {
      return const VpnOptions(
        enable: false,
        port: 0,
        ipv6: false,
        dnsHijacking: false,
        accessControlProps: AccessControlProps(),
        allowBypass: false,
        systemProxy: false,
        bypassDomain: [],
        stack: '',
      );
    }
    final accessControl = accessControlProps;
    final accepts = accessControl.mode == AccessControlMode.acceptSelected;
    return copyWith(
      onDemandEnabled: true,
      onDemandFullStop: false,
      onDemandCloseConnections: false,
      onDemandStrict: false,
      onDemandNetworks: const [],
      port: systemProxy ? port : 0,
      bypassDomain: systemProxy ? bypassDomain : const [],
      accessControlProps: accessControl.enable
          ? AccessControlProps(
              enable: true,
              mode: accessControl.mode,
              acceptList: accepts ? accessControl.acceptList : const [],
              rejectList: accepts ? const [] : accessControl.rejectList,
            )
          : const AccessControlProps(),
    );
  }
}

@freezed
abstract class InitParams with _$InitParams {
  const factory InitParams({
    @JsonKey(name: 'home-dir') required String homeDir,
    required int version,
  }) = _InitParams;

  factory InitParams.fromJson(Map<String, Object?> json) =>
      _$InitParamsFromJson(json);
}

@freezed
abstract class ChangeProxyParams with _$ChangeProxyParams {
  const factory ChangeProxyParams({
    @JsonKey(name: 'group-name') required String groupName,
    @JsonKey(name: 'proxy-name') required String proxyName,
  }) = _ChangeProxyParams;

  factory ChangeProxyParams.fromJson(Map<String, Object?> json) =>
      _$ChangeProxyParamsFromJson(json);
}

@freezed
abstract class ChangeProxyResult with _$ChangeProxyResult {
  const factory ChangeProxyResult({
    @Default('') String message,
    @Default(false) bool changed,
  }) = _ChangeProxyResult;

  factory ChangeProxyResult.fromJson(Map<String, Object?> json) =>
      _$ChangeProxyResultFromJson(json);
}

@freezed
abstract class RouteSnapshot with _$RouteSnapshot {
  const factory RouteSnapshot({
    @JsonKey(name: 'core-epoch') @Default(0) int coreEpoch,
    @JsonKey(name: 'route-version') @Default(0) int routeVersion,
  }) = _RouteSnapshot;

  factory RouteSnapshot.fromJson(Map<String, Object?> json) =>
      _$RouteSnapshotFromJson(json);
}

/// [exit] is the Core's name for where a connection left, only compared whole.
@freezed
abstract class RouteHit with _$RouteHit {
  const factory RouteHit({
    @Default('') String host,
    @Default('') String proxy,
    @Default('') String exit,
  }) = _RouteHit;

  factory RouteHit.fromJson(Map<String, Object?> json) =>
      _$RouteHitFromJson(json);
}

@freezed
abstract class CheckRoutesParams with _$CheckRoutesParams {
  const factory CheckRoutesParams({@Default([]) List<List<RouteHit>> routes}) =
      _CheckRoutesParams;

  factory CheckRoutesParams.fromJson(Map<String, Object?> json) =>
      _$CheckRoutesParamsFromJson(json);
}

@freezed
abstract class RouteCheck with _$RouteCheck {
  const factory RouteCheck({
    @JsonKey(name: 'core-epoch') @Default(0) int coreEpoch,
    @JsonKey(name: 'route-version') @Default(0) int routeVersion,
    @Default([]) List<bool> held,
  }) = _RouteCheck;

  factory RouteCheck.fromJson(Map<String, Object?> json) =>
      _$RouteCheckFromJson(json);
}

@freezed
abstract class CoreEvent with _$CoreEvent {
  const factory CoreEvent({required CoreEventType type, dynamic data}) =
      _CoreEvent;

  factory CoreEvent.fromJson(Map<String, Object?> json) =>
      _$CoreEventFromJson(json);
}

@freezed
abstract class Delay with _$Delay {
  const factory Delay({required String name, required String url, int? value}) =
      _Delay;

  factory Delay.fromJson(Map<String, Object?> json) => _$DelayFromJson(json);
}

@freezed
abstract class ProbeParams with _$ProbeParams {
  const factory ProbeParams({
    required String url,
    @JsonKey(name: 'proxy-name') @Default('') String proxyName,
    @Default({}) Map<String, String> headers,
    required int timeout,
    @JsonKey(name: 'max-body') @Default(0) int maxBody,
  }) = _ProbeParams;

  factory ProbeParams.fromJson(Map<String, Object?> json) =>
      _$ProbeParamsFromJson(json);
}

@freezed
abstract class ProbeResult with _$ProbeResult {
  const factory ProbeResult({
    @JsonKey(name: 'status-code') @Default(0) int statusCode,
    @Default(0) int delay,
    @Default('') String body,
    @Default('') String url,
    @Default([]) List<String> chains,
    @Default('') String rule,
    @JsonKey(name: 'rule-payload') @Default('') String rulePayload,
    String? error,
    String? message,
    String? cause,
    @JsonKey(name: 'core-epoch') @Default(0) int coreEpoch,
    @JsonKey(name: 'route-version') @Default(0) int routeVersion,
    @Default([]) List<RouteHit> hits,
  }) = _ProbeResult;

  factory ProbeResult.fromJson(Map<String, Object?> json) =>
      _$ProbeResultFromJson(json);
}

@freezed
abstract class OutboundIpParams with _$OutboundIpParams {
  const factory OutboundIpParams({
    @JsonKey(name: 'proxy-name') @Default('') String proxyName,
    @Default([]) List<String> urls,
    required int timeout,
  }) = _OutboundIpParams;

  factory OutboundIpParams.fromJson(Map<String, Object?> json) =>
      _$OutboundIpParamsFromJson(json);
}

@freezed
abstract class OutboundIpResult with _$OutboundIpResult {
  const factory OutboundIpResult({
    @Default('') String url,
    @Default('') String body,
    @Default(0) int delay,
    @Default([]) List<String> chains,
    String? error,
    @JsonKey(name: 'core-epoch') @Default(0) int coreEpoch,
    @JsonKey(name: 'route-version') @Default(0) int routeVersion,
    @Default([]) List<RouteHit> hits,
    @JsonKey(name: 'node-hits') @Default([]) List<RouteHit> nodeHits,
  }) = _OutboundIpResult;

  factory OutboundIpResult.fromJson(Map<String, Object?> json) =>
      _$OutboundIpResultFromJson(json);
}

@freezed
abstract class ClockSkewParams with _$ClockSkewParams {
  const factory ClockSkewParams({
    required String url,
    @JsonKey(name: 'proxy-name') @Default('') String proxyName,
    required int timeout,
  }) = _ClockSkewParams;

  factory ClockSkewParams.fromJson(Map<String, Object?> json) =>
      _$ClockSkewParamsFromJson(json);
}

@freezed
abstract class ClockSkewResult with _$ClockSkewResult {
  const factory ClockSkewResult({
    @JsonKey(name: 'skew-ms') @Default(0) int skewMs,
    @JsonKey(name: 'server-time') @Default(0) int serverTime,
    @Default(0) int delay,
    @Default('') String url,
    String? cause,
    String? message,
  }) = _ClockSkewResult;

  factory ClockSkewResult.fromJson(Map<String, Object?> json) =>
      _$ClockSkewResultFromJson(json);
}

@freezed
abstract class ReachParams with _$ReachParams {
  const factory ReachParams({
    required String url,
    @JsonKey(name: 'proxy-name') @Default('') String proxyName,
    required int timeout,
  }) = _ReachParams;

  factory ReachParams.fromJson(Map<String, Object?> json) =>
      _$ReachParamsFromJson(json);
}

@freezed
abstract class ReachResult with _$ReachResult {
  const factory ReachResult({
    @Default('') String stage,
    @Default(false) bool direct,
    @Default('') String proxy,
    @Default('') String server,
    @JsonKey(name: 'dns-ms') @Default(0) int dnsMs,
    @JsonKey(name: 'resolve-ms') @Default(0) int resolveMs,
    @JsonKey(name: 'tcp-ms') @Default(0) int tcpMs,
    @JsonKey(name: 'handshake-ms') @Default(0) int handshakeMs,
    String? cause,
    String? message,
    @JsonKey(name: 'core-epoch') @Default(0) int coreEpoch,
    @JsonKey(name: 'route-version') @Default(0) int routeVersion,
    @Default([]) List<RouteHit> hits,
  }) = _ReachResult;

  factory ReachResult.fromJson(Map<String, Object?> json) =>
      _$ReachResultFromJson(json);
}

@freezed
abstract class DialDirectParams with _$DialDirectParams {
  const factory DialDirectParams({
    @JsonKey(name: 'proxy-name') required String proxyName,
    @Default('') String url,
    required int timeout,
  }) = _DialDirectParams;

  factory DialDirectParams.fromJson(Map<String, Object?> json) =>
      _$DialDirectParamsFromJson(json);
}

/// An empty [server] means the node has no server of its own to dial.
@freezed
abstract class DialDirectResult with _$DialDirectResult {
  const factory DialDirectResult({
    @Default('') String stage,
    @Default('') String type,
    @Default('') String server,
    @Default(0) int port,
    @JsonKey(name: 'resolve-ms') @Default(0) int resolveMs,
    @JsonKey(name: 'tcp-ms') @Default(0) int tcpMs,
    @JsonKey(name: 'handshake-ms') @Default(0) int handshakeMs,
    String? cause,
    String? message,
  }) = _DialDirectResult;

  factory DialDirectResult.fromJson(Map<String, Object?> json) =>
      _$DialDirectResultFromJson(json);
}

@freezed
abstract class ServiceCheckParams with _$ServiceCheckParams {
  const factory ServiceCheckParams({
    @JsonKey(name: 'proxy-name') @Default('') String proxyName,
    @Default([]) List<String> names,
    required int timeout,
  }) = _ServiceCheckParams;

  factory ServiceCheckParams.fromJson(Map<String, Object?> json) =>
      _$ServiceCheckParamsFromJson(json);
}

@freezed
abstract class ServiceCheckItem with _$ServiceCheckItem {
  const factory ServiceCheckItem({
    @Default('') String name,
    @Default('') String status,
    @Default('') String region,
    @Default(0) int delay,
    @Default([]) List<String> chains,
    @JsonKey(name: 'checked-at') @Default(0) int checkedAt,
    @JsonKey(name: 'core-epoch') @Default(0) int coreEpoch,
    @JsonKey(name: 'route-version') @Default(0) int routeVersion,
    @Default([]) List<RouteHit> hits,
  }) = _ServiceCheckItem;

  factory ServiceCheckItem.fromJson(Map<String, Object?> json) =>
      _$ServiceCheckItemFromJson(json);
}

@freezed
abstract class CoreInfo with _$CoreInfo {
  const factory CoreInfo({
    @Default('') String version,
    @Default('') String rainCoreVersion,
    @Default('') String mihomoVersion,
    @Default('') String goVersion,
    @Default('') String platform,
    @Default('') String architecture,
    DateTime? buildTime,
    @Default([]) List<String> tags,
    @Default('') String workingDirectory,
    @Default('') String executablePath,
    @Default(false) bool tunActive,
    @Default(<int>[]) List<int> extensionProtocol,
  }) = _CoreInfo;

  factory CoreInfo.fromJson(Map<String, Object?> json) =>
      _$CoreInfoFromJson(json);
}

@freezed
abstract class TelegramProxyDc with _$TelegramProxyDc {
  const factory TelegramProxyDc({
    required int dc,
    @Default('idle') String route,
    @Default(0) int active,
    @Default(0) int connects,
    @Default(0) int failures,
    @Default(0) int fastFails,
    @Default(0) int connectMs,
    @Default(0) int lastConnect,
    @Default('') String lastError,
    @Default(0) int bytesUp,
    @Default(0) int bytesDown,
  }) = _TelegramProxyDc;

  factory TelegramProxyDc.fromJson(Map<String, Object?> json) =>
      _$TelegramProxyDcFromJson(json);
}

@freezed
abstract class TelegramProxyEndpoint with _$TelegramProxyEndpoint {
  const factory TelegramProxyEndpoint({
    required String address,
    @Default(0) int latencyMs,
    @Default(0) int successes,
    @Default(0) int failures,
    @Default(false) bool healthy,
    @Default('') String lastError,
  }) = _TelegramProxyEndpoint;

  factory TelegramProxyEndpoint.fromJson(Map<String, Object?> json) =>
      _$TelegramProxyEndpointFromJson(json);
}

@freezed
abstract class TelegramProxyStatus with _$TelegramProxyStatus {
  const factory TelegramProxyStatus({
    @Default(0) int port,
    @Default(0) int clients,
    @Default(0) int badSecrets,
    @Default(0) int httpRejects,
    @Default(0) int masked,
    @Default(0) int poolHits,
    @Default(0) int poolMisses,
    @Default(0) int bytesUp,
    @Default(0) int bytesDown,
    @Default(0) int lastTraffic,
    @Default([]) List<TelegramProxyDc> dcs,
    @Default([]) List<TelegramProxyEndpoint> endpoints,
  }) = _TelegramProxyStatus;

  factory TelegramProxyStatus.fromJson(Map<String, Object?> json) =>
      _$TelegramProxyStatusFromJson(json);
}

@freezed
abstract class TelegramProxyState with _$TelegramProxyState {
  const factory TelegramProxyState({
    @Default(false) bool running,
    @Default('') String error,
    @Default(false) bool outboundAvailable,
    @Default('') String outboundName,
    TelegramProxyStatus? status,
  }) = _TelegramProxyState;

  factory TelegramProxyState.fromJson(Map<String, Object?> json) =>
      _$TelegramProxyStateFromJson(json);
}

@freezed
abstract class CoreMemoryStats with _$CoreMemoryStats {
  const factory CoreMemoryStats({
    @Default(0) int rss,
    @Default(0) int heapInuse,
    @Default(0) int heapIdle,
    @Default(0) int stackInuse,
    @Default(0) int runtimeOther,
  }) = _CoreMemoryStats;

  factory CoreMemoryStats.fromJson(Map<String, Object?> json) =>
      _$CoreMemoryStatsFromJson(json);
}

extension CoreMemoryStatsExt on CoreMemoryStats {
  int get runtimeTotal => heapInuse + heapIdle + stackInuse + runtimeOther;
}

SubscriptionInfo? subscriptionInfoFormCore(Map<String, Object?>? json) {
  if (json == null) return null;
  return SubscriptionInfo(
    upload: (json['Upload'] as num?)?.toInt() ?? 0,
    download: (json['Download'] as num?)?.toInt() ?? 0,
    total: (json['Total'] as num?)?.toInt() ?? 0,
    expire: (json['Expire'] as num?)?.toInt() ?? 0,
  );
}

@freezed
abstract class ExternalProvider with _$ExternalProvider {
  const factory ExternalProvider({
    required String name,
    required String type,
    String? path,
    required int count,
    @JsonKey(name: 'subscription-info', fromJson: subscriptionInfoFormCore)
    SubscriptionInfo? subscriptionInfo,
    @JsonKey(name: 'vehicle-type') required String vehicleType,
    @JsonKey(name: 'update-at') required DateTime updateAt,
  }) = _ExternalProvider;

  factory ExternalProvider.fromJson(Map<String, Object?> json) =>
      _$ExternalProviderFromJson(json);
}

extension ExternalProviderExt on ExternalProvider {
  String get updatingKey => 'provider_$name';
}

@freezed
abstract class ProxiesData with _$ProxiesData {
  const factory ProxiesData({
    required Map<String, dynamic> proxies,
    required List<String> all,
  }) = _ProxiesData;

  factory ProxiesData.fromJson(Map<String, Object?> json) =>
      _$ProxiesDataFromJson(json);
}

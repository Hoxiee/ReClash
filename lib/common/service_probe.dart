import 'dart:convert';

import 'package:rainclash/common/constant.dart';
import 'package:rainclash/common/ip_sources.dart';
import 'package:rainclash/common/regional/country_profile.dart';
import 'package:rainclash/core/controller.dart';
import 'package:rainclash/models/models.dart';
import 'package:flutter/foundation.dart';

const directOutbound = 'DIRECT';
const routedOutbound = '';

/// [id] must match the checker name registered in core/service_check.go.
enum ServiceTarget {
  google('google', 'Google', 'google'),
  github('github', 'GitHub', 'github'),
  youtube('youtube', 'YouTube', 'youtube'),
  chatgpt('chatgpt', 'ChatGPT', 'openai'),
  claude('claude', 'Claude', 'claude'),
  gemini('gemini', 'Gemini', 'gemini'),
  netflix('netflix', 'Netflix', 'netflix'),
  disneyPlus('disney-plus', 'Disney+', 'disneyplus'),
  primeVideo('prime-video', 'Prime Video', 'primevideo'),
  spotify('spotify', 'Spotify', 'spotify'),
  tiktok('tiktok', 'TikTok', 'tiktok'),
  discord('discord', 'Discord', 'discord'),
  bilibili('bilibili', 'bilibili', 'bilibili'),
  telegram('telegram', 'Telegram', 'telegram'),
  sberbank('sberbank', 'Сбербанк', 'sberbank'),
  gosuslugi('gosuslugi', 'Госуслуги', 'gosuslugi'),
  vk('vk', 'ВК', 'vk'),
  kinopoisk('kinopoisk', 'Кинопоиск', 'kinopoisk'),
  yandex('yandex', 'Яндекс', 'yandex');

  const ServiceTarget(this.id, this.label, this.icon);

  final String id;
  final String label;
  final String icon;

  static ServiceTarget? byId(String id) {
    for (final target in values) {
      if (target.id == id) return target;
    }
    return null;
  }
}

List<ServiceTarget> defaultServiceTargetsForRegion(String? regionCode) =>
    sanitizeRegionCode(regionCode) == null
    ? ServiceTarget.values
    : [
        for (final id in profileForCode(regionCode).defaultServiceIds)
          ?ServiceTarget.byId(id),
      ];

List<ServiceTarget> enabledServiceTargetsForRegion({
  required String? regionCode,
  required List<String> order,
  required Set<String> enabled,
  required Set<String> disabled,
}) {
  final defaults = defaultServiceTargetsForRegion(regionCode).toSet();
  return [
    for (final target in orderServiceTargets(order))
      if (!disabled.contains(target.id) &&
          (enabled.contains(target.id) || defaults.contains(target)))
        target,
  ];
}

enum ServiceProbeStatus {
  available('available'),
  unavailable('unavailable'),
  restricted('restricted'),
  disallowedIsp('disallowed-isp'),
  blocked('blocked'),
  unsupportedRegion('unsupported-region'),
  originalsOnly('originals-only'),
  comingSoon('coming-soon'),
  timeout('timeout'),
  failed('failed');

  const ServiceProbeStatus(this.id);

  final String id;

  static ServiceProbeStatus byId(String id) {
    for (final status in values) {
      if (status.id == id) return status;
    }
    return ServiceProbeStatus.failed;
  }
}

List<ServiceTarget> orderServiceTargets(List<String> order) {
  return {
    for (final id in order) ?ServiceTarget.byId(id),
    ...ServiceTarget.values,
  }.toList();
}

class ServiceCheck {
  const ServiceCheck(
    this.status, {
    this.delay,
    this.chains = const [],
    this.region,
    this.checkedAt,
    this.coreEpoch = 0,
    this.routeVersion = 0,
    this.hits = const [],
  });

  factory ServiceCheck.of(ServiceCheckItem item) {
    return ServiceCheck(
      ServiceProbeStatus.byId(item.status),
      delay: item.delay > 0 ? item.delay : null,
      chains: item.chains,
      region: item.region.isEmpty ? null : item.region,
      checkedAt: item.checkedAt > 0
          ? DateTime.fromMillisecondsSinceEpoch(item.checkedAt)
          : null,
      coreEpoch: item.coreEpoch,
      routeVersion: item.routeVersion,
      hits: item.hits,
    );
  }

  final ServiceProbeStatus status;
  final int? delay;
  final List<String> chains;
  final String? region;
  final DateTime? checkedAt;
  final int coreEpoch;
  final int routeVersion;
  final List<RouteHit> hits;

  String? get node => chains.firstOrNull;

  @override
  bool operator ==(Object other) =>
      other is ServiceCheck &&
      other.status == status &&
      other.delay == delay &&
      listEquals(other.chains, chains) &&
      other.region == region &&
      other.checkedAt == checkedAt &&
      other.coreEpoch == coreEpoch &&
      other.routeVersion == routeVersion &&
      listEquals(other.hits, hits);

  @override
  int get hashCode => Object.hash(
    status,
    delay,
    Object.hashAll(chains),
    region,
    checkedAt,
    coreEpoch,
    routeVersion,
    Object.hashAll(hits),
  );

  @override
  String toString() =>
      'ServiceCheck(${status.id}, delay: $delay, node: $node, region: $region)';
}

/// An empty [proxyName] lets the Core route by its rules; an empty [targets]
/// checks every service.
Future<Map<ServiceTarget, ServiceCheck>> checkServices(
  CoreController core, {
  String proxyName = '',
  List<ServiceTarget> targets = const [],
  Duration timeout = probeTimeoutDuration,
}) async {
  final items = await core.serviceCheck(
    ServiceCheckParams(
      proxyName: proxyName,
      names: targets.map((target) => target.id).toList(),
      timeout: timeout.inMilliseconds,
    ),
  );
  return {
    for (final item in items)
      ?ServiceTarget.byId(item.name): ServiceCheck.of(item),
  };
}

IpInfo Function(String) _json(IpInfo Function(Map<String, dynamic>) parse) {
  return (body) => parse(jsonDecode(body) as Map<String, dynamic>);
}

final Map<IpSource, IpInfo Function(String)> _ipInfoParsers = {
  IpSource.cloudflare: IpInfo.fromCloudflareTrace,
  IpSource.ipSb: _json(IpInfo.fromIpSbJson),
  IpSource.ipInfo: _json(IpInfo.fromIpInfoIoJson),
  IpSource.ipWhoIs: _json(IpInfo.fromIpWhoIsJson),
  IpSource.geoJs: _json(IpInfo.fromGeoJsJson),
  IpSource.countryIs: _json(IpInfo.fromCountryIsJson),
  IpSource.ipQuery: _json(IpInfo.fromIpQueryJson),
  IpSource.identMe: _json(IpInfo.fromIdentMeJson),
  IpSource.ipApiCom: _json(IpInfo.fromIpApiComJson),
  IpSource.seeIp: _json(IpInfo.fromSeeIpJson),
};

/// Raw so the route stamp survives; [parseOutboundIp] reads the address.
/// The Core asks [sources] in their order.
Future<OutboundIpResult?> lookupOutboundIp(
  CoreController core,
  String proxyName, {
  List<IpSource> sources = IpSource.values,
  Duration timeout = outboundIpTimeoutDuration,
}) {
  return core.outboundIp(
    OutboundIpParams(
      proxyName: proxyName,
      urls: [for (final source in sources) ?source.echoUrl],
      timeout: timeout.inMilliseconds,
    ),
  );
}

IpInfo? parseOutboundIp(OutboundIpResult? result) {
  if (result == null || result.error != null || result.body.isEmpty) {
    return null;
  }
  final source = IpSource.byEchoUrl(result.url);
  final parse = source == null ? null : _ipInfoParsers[source];
  if (parse == null) return null;
  try {
    return parse(result.body);
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

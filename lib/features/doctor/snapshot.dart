import 'package:flutter/foundation.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/plugins/doctor.dart';

import 'environment/facts.dart';

export 'environment/facts.dart';

/// Names one fact and the type of its value. Values cross into the rules
/// isolate, so they must be plain data: no closures, handles or providers.
@immutable
final class FactKey<T extends Object> {
  const FactKey(this.id);

  final String id;

  @override
  String toString() => id;
}

@immutable
final class Fact<T extends Object> {
  const Fact(this.value, {required this.at, this.ttl});

  final T value;
  final DateTime at;

  /// A measured fact goes stale; a sensed one stays true until its source
  /// changes it, and has no TTL.
  final Duration? ttl;

  bool isFreshAt(DateTime now) {
    final ttl = this.ttl;
    return ttl == null || now.difference(at) < ttl;
  }
}

@immutable
final class SubscriptionFact {
  const SubscriptionFact({
    required this.profileId,
    this.expiresAt,
    this.used = 0,
    this.total = 0,
    this.fetchedAt,
  });

  final int profileId;
  final DateTime? expiresAt;
  final int used;
  final int total;

  /// The last successful fetch these figures came from.
  final DateTime? fetchedAt;

  @override
  bool operator ==(Object other) =>
      other is SubscriptionFact &&
      other.profileId == profileId &&
      other.expiresAt == expiresAt &&
      other.used == used &&
      other.total == total &&
      other.fetchedAt == fetchedAt;

  @override
  int get hashCode => Object.hash(profileId, expiresAt, used, total, fetchedAt);
}

/// The last subscription fetch of a profile, successful or not.
@immutable
final class ProfileUpdateFact {
  const ProfileUpdateFact({
    required this.profileId,
    required this.at,
    this.status,
    this.error,
    this.servers,
  });

  final int profileId;
  final DateTime at;

  /// The HTTP status the subscription URL refused with.
  final int? status;

  /// The failure class; null when the fetch landed.
  final String? error;

  /// Nodes and proxy providers the fetched profile carries; null on failure.
  final int? servers;

  bool get ok => error == null;

  @override
  bool operator ==(Object other) =>
      other is ProfileUpdateFact &&
      other.profileId == profileId &&
      other.at == at &&
      other.status == status &&
      other.error == error &&
      other.servers == servers;

  @override
  int get hashCode => Object.hash(profileId, at, status, error, servers);
}

abstract final class Facts {
  static const coreStatus = FactKey<CoreStatus>('core.status');
  static const mode = FactKey<Mode>('config.mode');
  static const batteryOptimizationIgnored = FactKey<bool>(
    'device.batteryOptimizationIgnored',
  );

  /// Device clock minus server clock: positive when the device runs ahead.
  static const clockSkew = FactKey<Duration>('device.clockSkew');
  static const telegramProxyFailure = FactKey<String>('telegram.proxyFailure');
  static const subscription = FactKey<SubscriptionFact>('profile.subscription');
  static const profileUpdate = FactKey<ProfileUpdateFact>(
    'profile.updateResult',
  );
  static const vpnPermission = FactKey<VpnPermission>('device.vpnPermission');
  static const otherVpn = FactKey<bool>('device.otherVpn');

  /// The apps that may hold the slot since the system revoked this app's
  /// tunnel, joined for display; absent while nothing was taken.
  static const vpnLostTo = FactKey<String>('device.vpnLostTo');

  /// Empty when no app is the always-on VPN.
  static const alwaysOnVpnApp = FactKey<String>('device.alwaysOnVpnApp');
  static const privateDns = FactKey<PrivateDnsMode>('device.privateDns');
  static const privateDnsHost = FactKey<String>('device.privateDnsHost');
  static const captivePortal = FactKey<bool>('network.captivePortal');

  static const hosts = FactKey<HostsFact>('system.hosts');
  static const software = FactKey<SoftwareFact>('system.software');
  static const tunnels = FactKey<TunnelsFact>('network.tunnels');
  static const systemProxy = FactKey<SystemProxyFact>('network.systemProxy');
  static const ports = FactKey<List<PortFact>>('network.ports');
  static const systemDns = FactKey<SystemDnsFact>('network.systemDns');

  /// Whether the Core reads the system `hosts`, after profile and overrides.
  static const useSystemHosts = FactKey<bool>('config.useSystemHosts');
  static const tunEnabled = FactKey<bool>('config.tun');
  static const tunDevice = FactKey<String>('config.tunDevice');
  static const systemProxyWanted = FactKey<bool>('config.systemProxy');
  static const mixedPort = FactKey<int>('config.mixedPort');

  /// The port of a system proxy RainClash applied and has not removed yet,
  /// persisted, so it survives a crash; absent when none is ours.
  static const ownProxyPort = FactKey<int>('network.ownProxyPort');
}

/// The immutable merge of every current fact. A missing fact means the kernel
/// cannot tell, which a rule reads as "no finding", never as a problem.
@immutable
final class DiagnosticSnapshot {
  DiagnosticSnapshot({
    required this.takenAt,
    Map<String, Fact<Object>> facts = const {},
  }) : _facts = Map.unmodifiable(facts);

  final DateTime takenAt;
  final Map<String, Fact<Object>> _facts;

  Iterable<String> get factIds => _facts.keys;

  Fact<T>? fact<T extends Object>(FactKey<T> key) {
    final fact = _facts[key.id];
    return fact is Fact<T> ? fact : null;
  }

  T? valueOf<T extends Object>(FactKey<T> key) {
    final fact = this.fact(key);
    return fact != null && fact.isFreshAt(takenAt) ? fact.value : null;
  }

  /// A rough size of the data the rules walk, which decides whether they run
  /// off the UI isolate.
  int get weight {
    var weight = 0;
    for (final fact in _facts.values) {
      weight += switch (fact.value) {
        final Iterable<Object?> items => items.length,
        final Map<Object?, Object?> entries => entries.length,
        _ => 1,
      };
    }
    return weight;
  }

  DiagnosticSnapshot withFact<T extends Object>(
    FactKey<T> key,
    Fact<T>? fact, {
    DateTime? at,
  }) {
    final facts = Map.of(_facts);
    if (fact == null) {
      facts.remove(key.id);
    } else {
      facts[key.id] = fact;
    }
    return DiagnosticSnapshot(takenAt: at ?? takenAt, facts: facts);
  }

  DiagnosticSnapshot at(DateTime takenAt) =>
      DiagnosticSnapshot(takenAt: takenAt, facts: _facts);
}

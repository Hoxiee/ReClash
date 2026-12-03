import 'dart:async';
import 'dart:convert';

import 'package:rainclash/common/boot_record.dart';
import 'package:rainclash/subscriptions/notification/record.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/common/system_dns.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _reportCaptureRestoreLevelKey = 'report.captureRestoreLevel';
const lovenseEndpointKey = 'lovense.endpoint';

class Preferences {
  static Preferences? _instance;
  var _store = ResolveOnce(_open);
  bool _preventWrites = false;
  bool _unreadableData = false;

  Future<bool> get isInit async =>
      await _store.value != null && !_unreadableData;

  Preferences._internal();

  static Future<SharedPreferences?> _open() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  Future<void> rebind() async {
    _preventWrites = false;
    _unreadableData = false;
    _store = ResolveOnce(_open);
    await _store.value;
  }

  factory Preferences() {
    _instance ??= Preferences._internal();
    return _instance!;
  }

  Future<List<String>> getPinnedTools() async {
    try {
      final store = await _store.value;
      return store?.getStringList('tools.pinned')?.toSet().toList() ?? const [];
    } catch (error) {
      commonPrint.log('Tools pins: $error', logLevel: LogLevel.warning);
      return const [];
    }
  }

  Future<void> savePinnedTools(List<String> pinned) async {
    final store = await _store.value;
    if (_preventWrites) return;
    await store?.setStringList('tools.pinned', pinned);
  }

  Future<List<String>> getDismissedNotices() async {
    try {
      final store = await _store.value;
      return store?.getStringList('provider.notices') ?? const [];
    } on Object {
      return const [];
    }
  }

  Future<void> saveDismissedNotices(List<String> dismissed) async {
    final store = await _store.value;
    await store?.setStringList('provider.notices', dismissed);
  }

  Future<Set<int>> getChainsHintDismissed() async {
    try {
      final store = await _store.value;
      return {
        for (final id in store?.getStringList('chains.hintDismissed') ?? [])
          ?int.tryParse(id),
      };
    } on Object {
      return const {};
    }
  }

  Future<void> saveChainsHintDismissed(Set<int> profileIds) async {
    final store = await _store.value;
    if (_preventWrites) return;
    await store?.setStringList('chains.hintDismissed', [
      for (final id in profileIds) '$id',
    ]);
  }

  /// Provider chains the user turned off, as `<profile id>:<chain name>`.
  Future<Set<String>> getProviderChainsOff() async {
    try {
      final store = await _store.value;
      return (store?.getStringList('chains.providerOff') ?? const []).toSet();
    } on Object {
      return const {};
    }
  }

  Future<void> saveProviderChainsOff(Set<String> keys) async {
    final store = await _store.value;
    if (_preventWrites) return;
    await store?.setStringList('chains.providerOff', keys.toList());
  }

  Future<List<String>> getSpeedTestHistory() async {
    final store = await _store.value;
    if (store == null) throw StateError('Preferences are unavailable');
    return store.getStringList('speedTest.history') ?? const [];
  }

  Future<void> saveSpeedTestHistory(List<String> records) async {
    final store = await _store.value;
    if (store == null || _preventWrites) {
      throw StateError('Preferences are not writable');
    }
    if (!await store.setStringList('speedTest.history', records)) {
      throw StateError('Could not save speed test history');
    }
  }

  Future<List<String>> getDoctorIncidents() async {
    try {
      final store = await _store.value;
      return store?.getStringList('doctor.incidents') ?? const [];
    } on Object {
      return const [];
    }
  }

  Future<void> saveDoctorIncidents(List<String> incidents) async {
    final store = await _store.value;
    if (_preventWrites) return;
    await store?.setStringList('doctor.incidents', incidents);
  }

  Future<List<String>> getFixLinkNonces() async {
    try {
      final store = await _store.value;
      return store?.getStringList('doctor.fixLinkNonces') ?? const [];
    } on Object {
      return const [];
    }
  }

  Future<void> saveFixLinkNonces(List<String> nonces) async {
    final store = await _store.value;
    if (_preventWrites) return;
    await store?.setStringList('doctor.fixLinkNonces', nonces);
  }

  Future<String?> getDoctorAccount() async {
    try {
      final store = await _store.value;
      return store?.getString('doctor.account');
    } on Object {
      return null;
    }
  }

  Future<void> saveDoctorAccount(String memo) async {
    final store = await _store.value;
    if (_preventWrites) return;
    await store?.setString('doctor.account', memo);
  }

  Future<String?> getLovenseEndpoint() async {
    try {
      final store = await _store.value;
      return store?.getString(lovenseEndpointKey);
    } on Object {
      return null;
    }
  }

  Future<bool> saveLovenseEndpoint(String address) async {
    final store = await _store.value;
    if (_preventWrites || store == null) return false;
    return store.setString(lovenseEndpointKey, address);
  }

  Future<int?> getOwnProxyPort() async {
    try {
      final store = await _store.value;
      return store?.getInt('proxy.ownPort');
    } on Object {
      return null;
    }
  }

  Future<void> saveOwnProxyPort(int? port) async {
    final store = await _store.value;
    if (_preventWrites) return;
    if (port == null) {
      await store?.remove('proxy.ownPort');
    } else {
      await store?.setInt('proxy.ownPort', port);
    }
  }

  Future<LogLevel?> getReportCaptureRestoreLevel() async {
    try {
      final store = await _store.value;
      return LogLevel.values.asNameMap()[store?.getString(
        _reportCaptureRestoreLevelKey,
      )];
    } on Object {
      return null;
    }
  }

  Future<void> saveReportCaptureRestoreLevel(LogLevel? level) async {
    final store = await _store.value;
    if (_preventWrites) return;
    if (level == null) {
      await store?.remove(_reportCaptureRestoreLevelKey);
    } else {
      await store?.setString(_reportCaptureRestoreLevelKey, level.name);
    }
  }

  /// Undoes the debug level of a report capture the app died during.
  Future<Config> restoreReportCaptureLevel(Config config) async {
    final level = await getReportCaptureRestoreLevel();
    if (level == null) return config;
    await saveReportCaptureRestoreLevel(null);
    if (config.patchClashConfig.logLevel != LogLevel.debug) return config;
    final restored = config.copyWith.patchClashConfig(logLevel: level);
    await saveConfig(restored);
    return restored;
  }

  Future<int> getVersion() => _readVersionMarker('version');

  Future<void> setVersion(int version) async {
    final preferences = await _store.value;
    if (_preventWrites) return;
    await preferences?.setInt('version', version);
  }

  Future<int> getUpgradeVersion() => _readVersionMarker('upgradeVersion');

  Future<int> _readVersionMarker(String key) async {
    final preferences = await _store.value;
    final value = preferences?.get(key);
    if (value == null) return 0;
    if (value is int && value >= 0) return value;
    _unreadableData = true;
    _preventWrites = true;
    throw FormatException('Invalid preferences marker: $key');
  }

  Future<void> setUpgradeVersion(int version) async {
    final preferences = await _store.value;
    if (_preventWrites) return;
    await preferences?.setInt('upgradeVersion', version);
  }

  Future<void> saveShareState(SharedState shareState) async {
    final preferences = await _store.value;
    if (_preventWrites) return;
    await preferences?.setString('sharedState', json.encode(shareState));
  }

  /// The md5 of the config.yaml the Core last accepted, which is also what
  /// the Android service applies when it starts without Flutter.
  Future<String?> getAppliedConfigMd5() async {
    final preferences = await _store.value;
    return preferences?.getString(appliedConfigMd5Key);
  }

  Future<void> saveAppliedConfigMd5(String? md5) async {
    final preferences = await _store.value;
    if (md5 == null) {
      await preferences?.remove(appliedConfigMd5Key);
    } else {
      await preferences?.setString(appliedConfigMd5Key, md5);
    }
  }

  Future<Map<String, Object?>?> getConfigMap() async {
    try {
      final preferences = await _store.value;
      final configString = preferences?.getString(configKey);
      if (configString == null) return null;
      final Map<String, Object?> configMap = json.decode(configString);
      return configMap;
    } catch (e) {
      _unreadableData = true;
      _preventWrites = true;
      final reason = e is FormatException ? e.message : e.runtimeType;
      commonPrint.log('getConfigMap error $reason', logLevel: LogLevel.warning);
      return null;
    }
  }

  Future<Map<String, Object?>?> getClashConfigMap() async {
    try {
      final preferences = await _store.value;
      final clashConfigString = preferences?.getString(clashConfigKey);
      if (clashConfigString == null) return null;
      return json.decode(clashConfigString);
    } catch (e) {
      final reason = e is FormatException ? e.message : e.runtimeType;
      commonPrint.log(
        'getClashConfigMap error $reason',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> clearClashConfig() async {
    try {
      final preferences = await _store.value;
      await preferences?.remove(clashConfigKey);
      return;
    } catch (e) {
      commonPrint.log(
        'clearClashConfig error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return;
    }
  }

  Future<Config?> getConfig() async {
    final configMap = await getConfigMap();
    if (configMap == null) {
      return null;
    }
    return Config.fromJson(configMap);
  }

  Future<bool> saveConfig(Config config) async {
    final preferences = await _store.value;
    if (_preventWrites) return false;
    return preferences?.setString(configKey, json.encode(config)) ?? false;
  }

  Future<SystemDnsRecord?> getSystemDnsRecord() async {
    try {
      final sharedPreferencesIns = await _store.value;
      final raw = sharedPreferencesIns?.getString(systemDnsRecordKey);
      if (raw == null) {
        return null;
      }
      return SystemDnsRecord.fromJson(json.decode(raw));
    } catch (e) {
      commonPrint.log(
        'getSystemDnsRecord error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> saveSystemDnsRecord(SystemDnsRecord record) async {
    final sharedPreferencesIns = await _store.value;
    if (_preventWrites) return;
    await sharedPreferencesIns?.setString(
      systemDnsRecordKey,
      json.encode(record),
    );
  }

  Future<void> clearSystemDnsRecord() async {
    final sharedPreferencesIns = await _store.value;
    if (_preventWrites) return;
    await sharedPreferencesIns?.remove(systemDnsRecordKey);
  }

  Future<BootRecord?> getBootRecord() async {
    try {
      final sharedPreferencesIns = await _store.value;
      final raw = sharedPreferencesIns?.getString(bootRecordKey);
      if (raw == null) {
        return null;
      }
      return BootRecord.fromJson(json.decode(raw));
    } catch (e) {
      commonPrint.log(
        'getBootRecord error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> saveBootRecord(BootRecord record) async {
    final sharedPreferencesIns = await _store.value;
    if (_preventWrites) return;
    await sharedPreferencesIns?.setString(bootRecordKey, json.encode(record));
  }

  Future<SubscriptionNoticeRecord> getSubscriptionNoticeRecord() async {
    try {
      final store = await _store.value;
      final raw = store?.getString('subscription.notices');
      return SubscriptionNoticeRecord.fromJson(
        raw == null ? null : json.decode(raw),
      );
    } on Object {
      return const SubscriptionNoticeRecord();
    }
  }

  Future<void> saveSubscriptionNoticeRecord(
    SubscriptionNoticeRecord record,
  ) async {
    final store = await _store.value;
    if (_preventWrites) return;
    await store?.setString(
      'subscription.notices',
      json.encode(record.toJson()),
    );
  }

  Future<void> clearPreferences({bool preventWrites = false}) async {
    _preventWrites = _preventWrites || preventWrites;
    final sharedPreferencesIns = await _store.value;
    if (sharedPreferencesIns == null || !await sharedPreferencesIns.clear()) {
      throw StateError('Unable to clear preferences');
    }
    _unreadableData = false;
    _preventWrites = preventWrites;
  }
}

final preferences = Preferences();

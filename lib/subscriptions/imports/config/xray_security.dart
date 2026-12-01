library;

import 'dart:convert';

import 'xray_fingerprint.dart';

/// Copies the client-side TLS and REALITY fields of an Xray [streamSettings]
/// into a mihomo proxy. Returns true when a field mihomo cannot express was
/// present, so the caller can require the usual loss review.
bool applyXraySecurity(
  Map<String, Object?> proxy,
  Map<String, Object?> stream, {
  required String type,
}) {
  final security = (stream['security']?.toString() ?? '').toLowerCase();
  final tls = _map(stream['tlsSettings']);
  final reality = _map(stream['realitySettings']);
  var losses = false;

  if (security == 'reality') {
    proxy['tls'] = true;
    final options = <String, Object?>{};
    final password = _text(reality?['password']);
    final publicKey = password ?? _text(reality?['publicKey']);
    if (publicKey != null) options['public-key'] = publicKey;
    final shortId = _text(reality?['shortId']);
    if (shortId != null) options['short-id'] = shortId;
    final mldsa = _text(reality?['mldsa65Verify']);
    if (mldsa != null) options['mldsa65-verify'] = mldsa;
    if (_text(reality?['spiderX']) != null) losses = true;
    proxy['reality-opts'] = options;
    _applyTlsCommon(proxy, tls, type: type, losses: () => losses = true);
    // REALITY owns the ClientHello; Core ignores ech-opts on that path.
    if (_text(tls?['echConfigList']) != null) losses = true;
    final serverName =
        _text(reality?['serverName']) ?? _text(tls?['serverName']);
    if (serverName != null) _setServerName(proxy, type, serverName);
    applyClientFingerprint(proxy, _text(reality?['fingerprint']) ?? '');
    if (publicKey == null) losses = true;
    losses = _serverOnlyRealityFields(reality) || losses;
    return losses;
  }

  if (security == 'tls' || security == 'xtls') {
    proxy['tls'] = true;
    _applyTlsCommon(proxy, tls, type: type, losses: () => losses = true);
    applyClientFingerprint(proxy, _text(tls?['fingerprint']) ?? '');
    if (reality != null) losses = true;
    if (security == 'xtls') losses = true;
    return losses;
  }

  if (_present(tls) ||
      _present(reality) ||
      security.isNotEmpty && security != 'none') {
    losses = true;
  }
  return losses;
}

void _applyTlsCommon(
  Map<String, Object?> proxy,
  Map<String, Object?>? tls, {
  required String type,
  required void Function() losses,
}) {
  if (tls == null) return;
  final serverName = _text(tls['serverName']);
  if (serverName != null) _setServerName(proxy, type, serverName);
  if (tls['allowInsecure'] == true) proxy['skip-cert-verify'] = true;
  final alpn = tls['alpn'];
  if (alpn is List && alpn.every((entry) => entry is String)) {
    proxy['alpn'] = alpn.cast<String>();
  } else if (alpn != null) {
    losses();
  }
  final pin = _text(tls['pinnedPeerCertSha256']);
  if (pin != null) proxy['fingerprint'] = pin;
  final verifyName = _text(tls['verifyPeerCertByName']);
  if (verifyName != null) proxy['name-cert-verify'] = verifyName;
  final ech = xrayEchOptions(tls['echConfigList']);
  if (ech != null) proxy['ech-opts'] = ech;

  for (final key in const [
    'minVersion',
    'maxVersion',
    'cipherSuites',
    'curvePreferences',
    'disableSystemRoot',
    'useSystemCA',
    'enableSessionResumption',
    'rejectUnknownSni',
    'certificates',
    'masterKeyLog',
    'echSockopt',
    'echServerKeys',
  ]) {
    if (_present(tls[key])) losses();
  }
}

bool _serverOnlyRealityFields(Map<String, Object?>? reality) {
  if (reality == null) return false;
  for (final key in const [
    'show',
    'target',
    'xver',
    'serverNames',
    'privateKey',
    'minClientVer',
    'maxClientVer',
    'maxTimeDiff',
    'shortIds',
    'mldsa65Seed',
    'limitFallbackUpload',
    'limitFallbackDownload',
  ]) {
    if (_present(reality[key])) return true;
  }
  return false;
}

bool xrayRealityValid(Map<String, Object?>? reality) {
  final password = _text(reality?['password']);
  final publicKey = password ?? _text(reality?['publicKey']);
  if (publicKey == null || !isValidRealityPublicKey(publicKey)) return false;
  final shortId = _text(reality?['shortId']);
  if (shortId != null && !isValidRealityShortId(shortId)) return false;
  final mldsa = _text(reality?['mldsa65Verify']);
  if (mldsa != null && !isValidRealityMldsa65Verify(mldsa)) return false;
  return true;
}

bool isValidRealityPublicKey(String value) =>
    _decodeRawBase64Url(value)?.length == _realityPublicKeyLength;

bool isValidRealityShortId(String value) {
  if (value.isEmpty) return true;
  if (value.length > _realityShortIdMaxHexLength || value.length.isOdd) {
    return false;
  }
  return _hexPattern.hasMatch(value);
}

bool isValidRealityMldsa65Verify(String value) =>
    _decodeRawBase64Url(value)?.length == _mldsa65PublicKeyLength;

bool xrayEchConfigValid(Object? value) {
  final raw = _text(value);
  if (raw == null) return true;
  final plus = raw.indexOf('+');
  if (plus > 0 && _isEchResolver(raw.substring(plus + 1))) return true;
  if (_isEchResolver(raw)) return true;
  if (raw.contains('-----BEGIN')) {
    return raw.contains('-----BEGIN ECH CONFIGS-----') &&
        raw.contains('-----END ECH CONFIGS-----');
  }
  final compact = raw.replaceAll(RegExp(r'\s'), '');
  if (compact.isEmpty || compact.length % 4 != 0) return false;
  // Core decodes with the strict standard alphabet; Dart's decoder would
  // accept URL-safe characters and turn a valid-looking import into a
  // profile the Core refuses to load.
  if (!RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(compact)) return false;
  try {
    return base64.decode(compact).isNotEmpty;
  } on FormatException {
    return false;
  }
}

const _realityPublicKeyLength = 32;
const _mldsa65PublicKeyLength = 1952;
const _realityShortIdMaxHexLength = 16;
final _hexPattern = RegExp(r'^[0-9a-fA-F]+$');

List<int>? _decodeRawBase64Url(String value) {
  if (value.isEmpty || value.contains('=')) return null;
  try {
    return base64Url.decode(base64Url.normalize(value));
  } on FormatException {
    return null;
  }
}

/// Xray's ECHConfig sources: a fixed config, a DNS URL, or a forced
/// `name+https://resolver` pair. Mihomo takes the same three forms through
/// `ech-opts`.
Map<String, Object?>? xrayEchOptions(Object? value) {
  final raw = _text(value);
  if (raw == null) return null;
  final plus = raw.indexOf('+');
  if (plus > 0) {
    final resolver = raw.substring(plus + 1);
    if (_isEchResolver(resolver)) {
      return {
        'enable': true,
        'query-server-name': raw.substring(0, plus),
        'query-server': resolver,
      };
    }
  }
  if (_isEchResolver(raw)) return {'enable': true, 'query-server': raw};
  return {'enable': true, 'config': raw};
}

bool _isEchResolver(String value) =>
    value.startsWith('udp://') ||
    value.startsWith('https://') ||
    value.startsWith('h2c://');

String xrayServerNameKey(String type) => switch (type) {
  'trojan' || 'http' || 'socks5' => 'sni',
  _ => 'servername',
};

void _setServerName(
  Map<String, Object?> proxy,
  String type,
  String serverName,
) {
  proxy[xrayServerNameKey(type)] = serverName;
}

/// Applies the Xray `streamSettings.sockopt` fields mihomo supports and marks
/// the rest as losses.
bool applyXraySockopt(Map<String, Object?> proxy, Object? value) {
  final sockopt = _map(value);
  if (sockopt == null) return false;
  var losses = false;
  if (sockopt['tcpFastOpen'] == true) proxy['tfo'] = true;
  if (sockopt['tcpMptcp'] == true) proxy['mptcp'] = true;
  final mark = switch (sockopt['mark']) {
    final num value => value.toInt(),
    final String value => int.tryParse(value),
    _ => null,
  };
  if (mark != null) {
    proxy['routing-mark'] = mark;
  } else if (_present(sockopt['mark'])) {
    losses = true;
  }
  final interface = _text(sockopt['interface']);
  if (interface != null) proxy['interface-name'] = interface;
  for (final key in const [
    'tcpKeepAliveInterval',
    'tcpKeepAliveIdle',
    'tcpUserTimeout',
    'tcpNoDelay',
    'tcpCongestion',
    'tcpWindowClamp',
    'domainStrategy',
    'tproxy',
    'acceptProxyProtocol',
    'bindToDevice',
    'v6only',
  ]) {
    if (_present(sockopt[key])) losses = true;
  }
  return losses;
}

Map<String, Object?>? _map(Object? value) =>
    value is Map<String, Object?> ? value : null;

String? _text(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

bool _present(Object? value) => switch (value) {
  null || '' || false => false,
  List() => value.isNotEmpty,
  Map() => value.isNotEmpty,
  _ => true,
};

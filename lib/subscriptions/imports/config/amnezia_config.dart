library;

import 'dart:convert';
import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

import '../routing/skipped_node.dart';
import '../subscription/subscription_links.dart';

class _WireguardConfResult implements ConvertedSubscription {
  const _WireguardConfResult({required this.config});

  @override
  final String config;

  @override
  List<SkippedNode> get skipped => const [];
}

bool isWireguardConfInput(String body) {
  final trimmed = body.trim();
  if (trimmed.isEmpty) return false;
  if (_looksLikeConf(trimmed)) return true;
  final decoded = tryBase64Decode(trimmed);
  return decoded != null && _looksLikeConf(decoded);
}

ConvertedSubscription? tryConvertWireguardConf(String body) {
  final trimmed = body.trim();
  var conf = trimmed;
  if (!_looksLikeConf(conf)) {
    conf = tryBase64Decode(trimmed) ?? '';
  }
  final proxy = _looksLikeConf(conf) ? parseAwgConf(conf) : null;
  if (proxy == null) return null;
  final name = proxy['name']! as String;
  if (reservedProxyNames.contains(name)) proxy['name'] = '$name node';
  return _WireguardConfResult(config: emitProxiesConfig([proxy]));
}

bool _looksLikeConf(String text) {
  final lower = text.toLowerCase();
  return lower.contains('[interface]') && lower.contains('privatekey');
}

Map<String, Object?>? parseAwgConf(String conf, {String? name}) {
  final (interface, peer, comments) = _parseIni(conf);
  final privateKey = interface['privatekey'];
  final endpoint = peer['endpoint'];
  if (privateKey == null || privateKey.isEmpty) return null;
  final split = endpoint == null ? null : splitHostPort(endpoint);
  if (split == null) return null;
  final (server, port) = split;

  final publicKey = peer['publickey'];
  final presharedKey = peer['presharedkey'];
  final peerMap = <String, Object?>{
    'server': server,
    'port': port,
    if ((publicKey ?? '').isNotEmpty)
      'public-key': normalizeWireGuardKey(publicKey!),
    if ((presharedKey ?? '').isNotEmpty)
      'pre-shared-key': normalizeWireGuardKey(presharedKey!),
    'allowed-ips': _splitAllowedIps(peer['allowedips']),
  };

  final proxy = <String, Object?>{
    'name': name ?? _commentName(comments) ?? server,
    'type': 'wireguard',
    'server': server,
    'port': port,
    'private-key': normalizeWireGuardKey(privateKey),
    'ip': '',
    'ipv6': '',
    if ((interface['address'] ?? '').isNotEmpty)
      ...splitWireguardAddresses(interface['address']!),
    'peers': [peerMap],
    'udp': true,
  };
  final mtu = int.tryParse(interface['mtu'] ?? '');
  if (mtu != null && mtu > 0) proxy['mtu'] = mtu;
  final dns = interface['dns'];
  if (dns != null && dns.isNotEmpty) {
    proxy['dns'] = [
      for (final entry in dns.split(','))
        if (entry.trim().isNotEmpty) entry.trim(),
    ];
  }
  final keepalive = _leadingInt(peer['persistentkeepalive']);
  if (keepalive != null && keepalive > 0) {
    proxy['persistent-keepalive'] = keepalive;
  }
  final option = _amneziaOption(interface);
  if (option != null) proxy['amnezia-wg-option'] = option;
  return proxy;
}

(Map<String, String>, Map<String, String>, List<String>) _parseIni(
  String text,
) {
  final interface = <String, String>{};
  final peer = <String, String>{};
  final comments = <String>[];
  Map<String, String>? section;
  var peerIndex = -1;
  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#') || line.startsWith(';')) {
      comments.add(line.replaceFirst(RegExp(r'^[#;]\s*'), ''));
      continue;
    }
    if (line.startsWith('[') && line.endsWith(']')) {
      switch (line.substring(1, line.length - 1).trim().toLowerCase()) {
        case 'interface' || 'device':
          section = interface;
        case 'peer':
          peerIndex++;
          section = peerIndex == 0 ? peer : null;
        default:
          section = null;
      }
      continue;
    }
    final eq = line.indexOf('=');
    if (eq <= 0 || section == null) continue;
    section[line.substring(0, eq).trim().toLowerCase()] = line
        .substring(eq + 1)
        .trim();
  }
  return (interface, peer, comments);
}

String? _commentName(List<String> comments) {
  for (final comment in comments) {
    final match = RegExp(
      r'^name\s*=\s*(.+)$',
      caseSensitive: false,
    ).firstMatch(comment);
    if (match != null) return match.group(1)!.trim();
  }
  if (comments.length == 1 && comments.first.isNotEmpty) {
    return comments.first;
  }
  return null;
}

List<String> _splitAllowedIps(String? allowedIps) {
  final entries = [
    for (final entry in (allowedIps ?? '').split(','))
      if (entry.trim().isNotEmpty) entry.trim(),
  ];
  return entries.isEmpty ? const ['0.0.0.0/0', '::/0'] : entries;
}

int? _leadingInt(String? value) {
  if (value == null) return null;
  final match = RegExp(r'\d+').firstMatch(value);
  return match == null ? null : int.tryParse(match.group(0)!);
}

const _v3StringKeys = {
  'header-protection-key': 'headerprotectionkey',
  'content-padding-addition': 'contentpaddingaddition',
  'rekey-after-time': 'rekeyaftertime',
  'rekey-timeout': 'rekeytimeout',
  'reject-after-time': 'rejectaftertime',
  'keepalive-timeout': 'keepalivetimeout',
  'max-handshake-attempts': 'maxhandshakeattempts',
};

const _v3BoolKeys = {
  'random-trailers': 'randomtrailers',
  'disable-cookies': 'disablecookies',
};

Map<String, Object?>? _amneziaOption(Map<String, String> fields) {
  final option = <String, Object?>{};
  for (final key in const ['jc', 'jmin', 'jmax', 's1', 's2', 's3', 's4']) {
    final value = int.tryParse(fields[key] ?? '');
    if (value != null && value != 0) option[key] = value;
  }
  for (final key in const ['h1', 'h2', 'h3', 'h4']) {
    final value = fields[key];
    if (value != null && value.isNotEmpty) option[key] = value;
  }
  final hasV3 = _hasV3Markers(fields);
  if (!hasV3) {
    for (final key in const ['i1', 'i2', 'i3', 'i4', 'i5']) {
      final value = fields[key];
      if (value != null && value.isNotEmpty) option[key] = value;
    }
  } else {
    option['version'] = 3;
    for (final entry in _v3StringKeys.entries) {
      final value = fields[entry.value];
      if (value != null && value.isNotEmpty) option[entry.key] = value;
    }
    for (final entry in _v3BoolKeys.entries) {
      final value = _parseBool(fields[entry.value]);
      if (value != null) option[entry.key] = value;
    }
    final hpk = fields['headerprotectionkey'];
    if (hpk != null && hpk.isNotEmpty) {
      option['header-protection-key'] = normalizeWireGuardKey(hpk);
    }
  }
  return option.isEmpty ? null : option;
}

bool _hasV3Markers(Map<String, String> fields) =>
    _v3StringKeys.values.any((k) => (fields[k] ?? '').isNotEmpty) ||
    _v3BoolKeys.values.any((k) => _parseBool(fields[k]) == true);

bool? _parseBool(String? value) {
  if (value == null) return null;
  switch (value.trim().toLowerCase()) {
    case 'on' || 'yes' || 'true' || '1' || 'enabled':
      return true;
    case 'off' || 'no' || 'false' || '0' || 'disabled':
      return false;
    default:
      return null;
  }
}

final _hexKey = RegExp(r'^[0-9a-fA-F]{64}$');

String normalizeWireGuardKey(String value) {
  final text = value.trim();
  if (_hexKey.hasMatch(text)) {
    final bytes = <int>[
      for (var i = 0; i < text.length; i += 2)
        int.parse(text.substring(i, i + 2), radix: 16),
    ];
    return base64.encode(bytes);
  }
  final bytes = _tryBase64Bytes(text);
  return bytes != null && bytes.length == 32 ? base64.encode(bytes) : text;
}

String? awgConfFromLinkParams({
  required String privateKey,
  required String server,
  required int port,
  required Map<String, String> params,
}) {
  final lower = {
    for (final entry in params.entries) entry.key.toLowerCase(): entry.value,
  };
  final fields = <String, String>{
    'Address': lower['address'] ?? '',
    'DNS': lower['dns'] ?? '',
    'MTU': lower['mtu'] ?? '',
    for (final key in _awgConfKeys)
      if (lower[key.toLowerCase()] != null) key: lower[key.toLowerCase()]!,
  };
  final peer = <String, String>{
    'PublicKey': lower['publickey'] ?? lower['public-key'] ?? '',
    'PresharedKey': lower['presharedkey'] ?? lower['psk'] ?? '',
    'AllowedIPs': lower['allowedips'] ?? '',
    'PersistentKeepalive': lower['keepalive'] ?? '',
    'Endpoint': server.contains(':') ? '[$server]:$port' : '$server:$port',
  };
  final newline = RegExp(r'[\r\n]');
  if ([privateKey, ...fields.values, ...peer.values].any(newline.hasMatch)) {
    return null;
  }
  final buffer = StringBuffer('[Interface]\n')
    ..writeln('PrivateKey = $privateKey');
  fields.forEach((key, value) {
    if (value.isNotEmpty) buffer.writeln('$key = $value');
  });
  buffer.writeln('[Peer]');
  peer.forEach((key, value) {
    if (value.isNotEmpty) buffer.writeln('$key = $value');
  });
  return buffer.toString();
}

(List<Map<String, Object?>>, List<SkippedNode>) parseVpnLink(String payload) {
  final bytes = _tryBase64Bytes(payload);
  if (bytes == null) return (const [], const []);
  final uncompressed = _tryQtUncompress(bytes);
  for (final text in [
    ?uncompressed,
    utf8.decode(bytes, allowMalformed: true),
  ]) {
    final (proxies, skipped) = _parseAmneziaText(text);
    if (proxies.isNotEmpty || skipped.isNotEmpty) return (proxies, skipped);
  }
  return (const [], const []);
}

(List<Map<String, Object?>>, List<SkippedNode>) _parseAmneziaText(String text) {
  final decoded = _tryJson(text);
  if (decoded is Map<String, Object?> && decoded['containers'] is List) {
    return _parseContainers(decoded);
  }
  final proxy = _looksLikeConf(text) ? parseAwgConf(text) : null;
  return (proxy == null ? const [] : [proxy], const []);
}

(List<Map<String, Object?>>, List<SkippedNode>) _parseContainers(
  Map<String, Object?> share,
) {
  final proxies = <Map<String, Object?>>[];
  final skipped = <SkippedNode>[];
  for (final entry in share['containers']! as List) {
    if (entry is! Map<String, Object?>) continue;
    final containerName = entry['container']?.toString();
    final isWireguardFamily =
        containerName != null &&
        const [
          'amnezia-awg',
          'amnezia-wg',
          'wireguard',
          'awg',
        ].contains(containerName);
    Map<String, Object?>? protocolConfig;
    for (final key in const ['amnezia-awg', 'wireguard', 'awg']) {
      if (entry[key] is Map<String, Object?>) {
        protocolConfig = entry[key]! as Map<String, Object?>;
      }
    }
    if (protocolConfig == null &&
        isWireguardFamily &&
        entry[containerName] is Map<String, Object?>) {
      protocolConfig = entry[containerName]! as Map<String, Object?>;
    }
    if (protocolConfig == null) {
      final kind = containerName ?? 'container';
      skipped.add(
        SkippedNode(name: kind, kind: kind, reason: SkippedNodeReason.protocol),
      );
      continue;
    }
    final proxy = _convertAmneziaContainer(share, protocolConfig);
    if (proxy != null) {
      proxies.add(proxy);
    } else {
      final kind = containerName ?? 'amnezia';
      skipped.add(
        SkippedNode(name: kind, kind: kind, reason: SkippedNodeReason.protocol),
      );
    }
  }
  return (proxies, skipped);
}

Map<String, Object?>? _convertAmneziaContainer(
  Map<String, Object?> share,
  Map<String, Object?> protocolConfig,
) {
  final lastConfig = _tryJson(protocolConfig['last_config']?.toString() ?? '');
  final source = lastConfig is Map<String, Object?>
      ? lastConfig
      : protocolConfig;
  final client = source['clientConfig'] is Map<String, Object?>
      ? source['clientConfig']! as Map<String, Object?>
      : source;
  final shareName = share['description']?.toString();

  final conf = (source['config'] ?? client['config'])?.toString();
  if (conf != null && conf.isNotEmpty) {
    return parseAwgConf(conf, name: shareName);
  }

  final privateKey = client['client_priv_key']?.toString() ?? '';
  final serverPublicKey = client['server_pub_key']?.toString() ?? '';
  final host =
      client['hostName']?.toString() ?? share['hostName']?.toString() ?? '';
  final port = _toInt(client['port']);
  final psk = client['psk_key']?.toString() ?? '';
  if (privateKey.isEmpty ||
      serverPublicKey.isEmpty ||
      host.isEmpty ||
      port == null ||
      [
        privateKey,
        serverPublicKey,
        host,
        psk,
      ].any((value) => value.contains(RegExp(r'[\r\n]')))) {
    return null;
  }
  final buffer = StringBuffer('[Interface]\n')
    ..writeln('PrivateKey = $privateKey');
  final address = _flatAddress(client);
  if (address != null) buffer.writeln('Address = $address');
  for (final key in _awgConfKeys) {
    final value = source[key]?.toString();
    if (value != null && value.isNotEmpty && !value.contains('\n')) {
      buffer.writeln('$key = $value');
    }
  }
  buffer
    ..writeln('[Peer]')
    ..writeln('PublicKey = $serverPublicKey');
  if (psk.isNotEmpty) buffer.writeln('PresharedKey = $psk');
  buffer.writeln('Endpoint = $host:$port');
  return parseAwgConf(buffer.toString(), name: shareName);
}

String? _flatAddress(Map<String, Object?> client) {
  final clientIp = client['client_ip']?.toString();
  if (clientIp != null && clientIp.isNotEmpty) return clientIp;
  final allowedIps = client['allowed_ips'];
  if (allowedIps is List && allowedIps.isNotEmpty) {
    return allowedIps.map((e) => e.toString()).join(',');
  }
  return null;
}

const _awgConfKeys = [
  'Jc',
  'Jmin',
  'Jmax',
  'S1',
  'S2',
  'S3',
  'S4',
  'H1',
  'H2',
  'H3',
  'H4',
  'I1',
  'I2',
  'I3',
  'I4',
  'I5',
  'HeaderProtectionKey',
  'ContentPaddingAddition',
  'RekeyAfterTime',
  'RekeyTimeout',
  'RejectAfterTime',
  'KeepaliveTimeout',
  'MaxHandshakeAttempts',
  'RandomTrailers',
  'DisableCookies',
];

Object? _tryJson(String body) {
  try {
    return jsonDecode(body);
  } catch (_) {
    return null;
  }
}

int? _toInt(Object? value) {
  if (value is int) return value;
  if (value is String) return int.tryParse(value);
  if (value is num) return value.toInt();
  return null;
}

List<int>? _tryBase64Bytes(String input) {
  final clean = input.replaceAll(RegExp(r'\s'), '');
  if (clean.isEmpty) return null;
  final padded = clean.padRight((clean.length + 3) ~/ 4 * 4, '=');
  final normalized = padded.replaceAll('-', '+').replaceAll('_', '/');
  try {
    return base64.decode(normalized);
  } catch (_) {
    return null;
  }
}

String? _tryQtUncompress(List<int> bytes) {
  if (bytes.length <= 4) return null;
  final declaredSize = ByteData.sublistView(
    Uint8List.fromList(bytes),
  ).getUint32(0, Endian.big);
  if (declaredSize > 32 * 1024 * 1024) return null;
  final output = _BoundedBytesSink(32 * 1024 * 1024);
  try {
    final decoder = ZLibDecoder().startChunkedConversion(output);
    decoder.add(bytes.sublist(4));
    decoder.close();
    return utf8.decode(output.bytes.takeBytes(), allowMalformed: true);
  } catch (_) {
    return null;
  }
}

class _BoundedBytesSink implements Sink<List<int>> {
  _BoundedBytesSink(this.limit);

  final int limit;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > limit) {
      throw const FormatException('Decompressed import exceeds byte limit');
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}

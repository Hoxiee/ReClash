library;

import 'dart:convert';
import 'dart:io';

/// Xray accepts PEM, PKCS#8, or SEC1; mihomo needs SEC1 DER.
String? normalizeMasquePrivateKey(Object? value) {
  final text = value?.toString().trim() ?? '';
  if (text.isEmpty) return null;
  final der = _decodePemOrBase64(text, const {'PRIVATE KEY', 'EC PRIVATE KEY'});
  if (der == null) return null;
  final sec1 = _sec1PrivateKey(der);
  return sec1 == null ? null : base64.encode(sec1);
}

/// Xray accepts PEM or base64 PKIX; mihomo needs base64 PKIX.
String? normalizeMasquePublicKey(Object? value) {
  final text = value?.toString().trim() ?? '';
  if (text.isEmpty) return null;
  final der = _decodePemOrBase64(text, const {'PUBLIC KEY'});
  if (der == null || der.length < 2 || der.first != 0x30) return null;
  final root = _DerReader(der).read();
  if (root == null || root.tag != 0x30) return null;
  final reader = _DerReader(root.value);
  final algorithm = reader.read();
  final key = reader.read();
  if (algorithm == null ||
      algorithm.tag != 0x30 ||
      key == null ||
      key.tag != 0x03 ||
      key.value.isEmpty ||
      key.value.first != 0) {
    return null;
  }
  return base64.encode(der);
}

/// WARP assigns one IPv4/IPv6; mihomo separates them.
({String ip, String ipv6})? masqueWarpAddresses(Object? value) {
  final entries = switch (value) {
    List() => value.map((entry) => entry.toString()),
    String() => value.split(','),
    _ => const <String>[],
  };
  var ip = '';
  var ipv6 = '';
  for (final entry in entries) {
    final address = entry.trim();
    if (address.isEmpty) continue;
    final normalized = _masqueAddress(address);
    if (normalized == null) return null;
    if (address.contains(':')) {
      if (ipv6.isNotEmpty) return null;
      ipv6 = address;
    } else {
      if (ip.isNotEmpty) return null;
      ip = address;
    }
  }
  return ip.isEmpty && ipv6.isEmpty ? null : (ip: ip, ipv6: ipv6);
}

String? _masqueAddress(String value) {
  final slash = value.indexOf('/');
  final raw = slash < 0 ? value : value.substring(0, slash);
  final address = InternetAddress.tryParse(raw);
  if (address == null) return null;
  if (slash < 0) return value;
  final bits = int.tryParse(value.substring(slash + 1));
  if (bits == null || bits < 0 || bits > address.rawAddress.length * 8) {
    return null;
  }
  return value;
}

List<int>? _decodePemOrBase64(String text, Set<String> labels) {
  if (text.contains('-----BEGIN')) {
    final match = RegExp(
      r'-----BEGIN ([A-Z0-9 ]+)-----([\s\S]*?)-----END \1-----',
    ).firstMatch(text);
    if (match == null || !labels.contains(match.group(1))) return null;
    return _decodeBase64(match.group(2)!);
  }
  return _decodeBase64(text);
}

List<int>? _decodeBase64(String value) {
  final compact = value.replaceAll(RegExp(r'\s'), '');
  if (compact.isEmpty) return null;
  final padded = compact.padRight((compact.length + 3) ~/ 4 * 4, '=');
  final normalized = padded.replaceAll('-', '+').replaceAll('_', '/');
  try {
    final decoded = base64.decode(normalized);
    return decoded.isEmpty ? null : decoded;
  } on FormatException {
    return null;
  }
}

/// Returns the SEC1 key from a SEC1 or PKCS#8 structure.
List<int>? _sec1PrivateKey(List<int> der) {
  final root = _DerReader(der).read();
  if (root == null || root.tag != 0x30) return null;
  final inner = _DerReader(root.value);
  final version = inner.read();
  if (version == null || version.tag != 0x02 || version.value.length != 1) {
    return null;
  }
  if (version.value.single == 1) return _normalizeSec1(der, null);
  if (version.value.single != 0) return null;
  final algorithm = inner.read();
  if (algorithm == null || algorithm.tag != 0x30) return null;
  final key = inner.read();
  if (key == null || key.tag != 0x04) return null;
  return _normalizeSec1(key.value, algorithm.value);
}

/// PKCS#8 stores the curve OID in the algorithm, SEC1 in [0].
List<int>? _normalizeSec1(List<int> der, List<int>? algorithm) {
  final root = _DerReader(der).read();
  if (root == null || root.tag != 0x30) return null;
  final reader = _DerReader(root.value);
  final version = reader.read();
  final private = reader.read();
  if (version == null ||
      version.tag != 0x02 ||
      private == null ||
      private.tag != 0x04) {
    return null;
  }
  final rest = <_DerValue>[];
  while (true) {
    final value = reader.read();
    if (value == null) break;
    rest.add(value);
  }
  if (rest.any((value) => value.tag == 0xa0)) {
    return _tlv(0x30, root.value);
  }
  final parameters = algorithm == null ? null : _curveParameters(algorithm);
  if (parameters == null) return _tlv(0x30, root.value);
  final content = <int>[
    ..._tlv(0x02, version.value),
    ..._tlv(0x04, private.value),
    ..._tlv(0xa0, parameters),
    for (final value in rest) ..._tlv(value.tag, value.value),
  ];
  return _tlv(0x30, content);
}

List<int>? _curveParameters(List<int> algorithm) {
  final reader = _DerReader(algorithm);
  final id = reader.read();
  final curve = reader.read();
  if (id == null || id.tag != 0x06 || curve == null || curve.tag != 0x06) {
    return null;
  }
  return _tlv(0x06, curve.value);
}

List<int> _tlv(int tag, List<int> value) => [
  tag,
  ..._derLength(value.length),
  ...value,
];

List<int> _derLength(int length) {
  if (length < 0x80) return [length];
  final bytes = <int>[];
  var remaining = length;
  while (remaining > 0) {
    bytes.insert(0, remaining & 0xff);
    remaining >>= 8;
  }
  return [0x80 | bytes.length, ...bytes];
}

class _DerValue {
  const _DerValue(this.tag, this.value);

  final int tag;
  final List<int> value;
}

class _DerReader {
  _DerReader(this.bytes);

  final List<int> bytes;
  var offset = 0;

  _DerValue? read() {
    if (offset >= bytes.length) return null;
    final tag = bytes[offset++];
    final length = _length();
    if (length == null || length < 0 || offset + length > bytes.length) {
      return null;
    }
    final value = bytes.sublist(offset, offset + length);
    offset += length;
    return _DerValue(tag, value);
  }

  int? _length() {
    if (offset >= bytes.length) return null;
    final first = bytes[offset++];
    if (first & 0x80 == 0) return first;
    final count = first & 0x7f;
    if (count == 0 || count > 4 || offset + count > bytes.length) return null;
    var length = 0;
    for (var index = 0; index < count; index++) {
      length = (length << 8) | bytes[offset++];
    }
    return length;
  }
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rainclash/subscriptions/imports/subscription/subscription_links.dart';
import 'package:yaml/yaml.dart';

const _uuid = '11111111-1111-4111-8111-111111111111';
final _realityKey = base64Url.encode(List.filled(32, 1)).replaceAll('=', '');
final _mldsaKey = base64Url.encode(List.filled(1952, 7)).replaceAll('=', '');
const _masqueKey =
    'MHcCAQEEILI1eOtnbEIh89Fj4yNDuFR6UjayCKI3NdLl3DhetimWoAoGCCqGSM49'
    'AwEHoUQDQgAEgyXrE8v+hHsHy3ewSb3WcRjYgCrM9T9hiE0Uv6k2DZ1+4kefrDT'
    '9v1Q/8wdRigTf6t6gGNUV8W+IUMdrfUt+9g==';
const _masquePeer =
    'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEIaU7MToJm9NKp8YfGxR6r+/h4mcG'
    '7SxI8tsW8OR1A5tv/zCzVbCRRh2t87/kxnP6lAy0lkr7qYwu+ox+k3dr6w==';

String _description(String text) => base64.encode(utf8.encode(text));

List<YamlMap> _convert(List<String> links) {
  final result = tryConvertShareLinks(links.join('\n'));
  expect(result, isNotNull);
  final doc = loadYaml(result!.config) as YamlMap;
  return (doc['proxies'] as YamlList).cast<YamlMap>();
}

YamlMap _one(String link) => _convert([link]).single;

void main() {
  group('Happ extended names', () {
    test('strips serverDescription from fragments', () {
      final description = Uri.encodeComponent(_description('Fast route'));
      final german = Uri.encodeComponent('🇩🇪 Германия');
      final proxies = _convert([
        'vless://$_uuid@de1.example:443?security=tls#$german?serverDescription=$description',
        'trojan://pw@nl1.example:443#Nederland?serverDescription=${_description('x')}',
        'ss://YWVzLTI1Ni1nY206cGFzcw==@fi1.example:8388#Finland',
      ]);
      expect(proxies.map((proxy) => proxy['name']), [
        '🇩🇪 Германия',
        'Nederland',
        'Finland',
      ]);
    });

    test('strips resolve-address, host and insecure extras together', () {
      final proxy = _one(
        'vless://$_uuid@edge.example:443?security=tls#Front'
        '?resolve-address=visa.com&host=front.example&insecure=1',
      );
      expect(proxy['name'], 'Front');
    });

    test('keeps names whose query tail is not a known extension', () {
      expect(
        _one('vless://$_uuid@edge.example:443#Why%3F%20not')['name'],
        'Why? not',
      );
      expect(
        _one('vless://$_uuid@edge.example:443#Name%3Ffoo%3Dbar')['name'],
        'Name?foo=bar',
      );
      expect(
        _one(
          'vless://$_uuid@edge.example:443#Name%3FserverDescription%3Dx%26foo%3Dy',
        )['name'],
        'Name?serverDescription=x&foo=y',
      );
    });

    test('reports ECH as a loss on a REALITY link', () {
      final result = tryConvertShareLinks(
        'vless://$_uuid@edge.example:443?security=reality'
        '&pbk=$_realityKey&sid=ab&ech=${Uri.encodeComponent('udp://1.1.1.1')}#Edge',
      );
      expect(result, isNotNull);
      expect(result!.hasOtherLosses, isTrue);
      final node =
          ((loadYaml(result.config) as YamlMap)['proxies'] as YamlList).single
              as YamlMap;
      expect(node['reality-opts'], isA<YamlMap>());
      expect(node['ech-opts'], {
        'enable': true,
        'query-server': 'udp://1.1.1.1',
      });
    });

    test('keeps the security flag when every link is skipped', () {
      final result = tryConvertShareLinks(
        'vless://$_uuid@edge.example:443?security=reality&sid=ab#bad',
      );
      expect(result, isNotNull);
      expect(result!.skipped.single.kind, 'reality');
      expect((result as SecurityLossyConversion).hasSecurityLoss, isTrue);
    });

    test('does not drop REALITY fields from a non-REALITY link', () {
      for (final body in [
        'vless://$_uuid@edge.example:443?security=none&pbk=$_realityKey&sid=ab#plain',
        'trojan://pass@edge.example:443?sni=edge.example&pbk=$_realityKey&sid=ab#trojan',
      ]) {
        final result = tryConvertShareLinks(body);
        expect(result, isNotNull, reason: body);
        expect(result!.skipped, isNotEmpty, reason: body);
        expect(
          (result as SecurityLossyConversion).hasSecurityLoss,
          isTrue,
          reason: body,
        );
      }
    });

    test('rejects an ECH value the Core cannot decode', () {
      final result = tryConvertShareLinks(
        'vless://$_uuid@edge.example:443?security=tls&sni=edge.example'
        '&ech=not-a-config#ech',
      );
      expect(result, isNotNull);
      expect(result!.skipped.single.kind, 'ech');
      expect((result as SecurityLossyConversion).hasSecurityLoss, isTrue);
    });

    test('strips the tail from skipped link names', () {
      final result = tryConvertShareLinks(
        'vless://$_uuid@edge.example:443#Ok\n'
        'hysteria://bad.example:443?auth=x#Bad?serverDescription=eA==',
      );
      expect(result!.skipped.single.name, 'Bad');
    });
  });

  group('Incy and Happ advanced parameters', () {
    test('maps REALITY pins, ECH, fragments and finalmask', () {
      final fm = Uri.encodeComponent(
        jsonEncode({
          'tcp': [
            {'type': 'fragment', 'packets': 'tlshello', 'length': '10-20'},
          ],
        }),
      );
      final result = tryConvertShareLinks(
        'vless://$_uuid@edge.example:443?security=reality'
        '&pbk=$_realityKey&sid=ab&pqv=$_mldsaKey&pcs=AA%3ABB'
        '&vcn=front.example&ech=${Uri.encodeComponent('udp://1.1.1.1')}'
        '&fragmentPackets=tlshello&fragmentLength=10-20'
        '&fragmentInterval=5-10&fm=$fm&spx=%2F#Edge',
      );
      expect(result, isNotNull);
      expect(result!.hasOtherLosses, isTrue);
      final proxy = (loadYaml(result.config) as YamlMap)['proxies'] as YamlList;
      final node = proxy.single as YamlMap;
      expect(node['fingerprint'], 'AA:BB');
      expect(node['name-cert-verify'], 'front.example');
      expect(node['ech-opts'], {
        'enable': true,
        'query-server': 'udp://1.1.1.1',
      });
      expect(node['fragment-opts'], {
        'packets': 'tlshello',
        'length': '10-20',
        'delay': '5-10',
      });
      final reality = node['reality-opts'] as YamlMap;
      expect(reality['public-key'], _realityKey);
      expect(reality['short-id'], 'ab');
      expect(reality['mldsa65-verify'], _mldsaKey);
      expect(node['finalmask'], isA<YamlMap>());
    });

    test('maps Trojan REALITY and certificate verification', () {
      final proxy = _one(
        'trojan://pw@edge.example:443?security=reality&pbk=$_realityKey&sid=ab'
        '&pqv=$_mldsaKey&sni=front.example&vcn=front.example&pcs=AA%3ABB#T',
      );
      expect(proxy['tls'], isTrue);
      expect(proxy['sni'], 'front.example');
      expect(proxy['fingerprint'], 'AA:BB');
      expect(proxy['name-cert-verify'], 'front.example');
      final reality = proxy['reality-opts'] as YamlMap;
      expect(reality['public-key'], _realityKey);
      expect(reality['short-id'], 'ab');
      expect(reality['mldsa65-verify'], _mldsaKey);
    });

    test('maps XHTTP session parameters into extra', () {
      final proxy = _one(
        'vless://$_uuid@edge.example:443?type=xhttp&sit=uuid'
        '&sil=16-32&path=%2Fx&host=front.example#X',
      );
      final options = proxy['xhttp-opts'] as YamlMap;
      expect(options['path'], '/x');
      expect(options['host'], 'front.example');
      expect(options['session-table'], 'uuid');
      expect(options['session-length'], '16-32');
    });

    test('maps the legacy Happ fragment tuple', () {
      final proxy = _one(
        'vless://$_uuid@edge.example:443?security=tls'
        '&fragment=10-20,5-10,tlshello,3-6#F',
      );
      expect(proxy['fragment-opts'], {
        'packets': 'tlshello',
        'length': '10-20',
        'delay': '5-10',
        'max-split': '3-6',
      });
    });

    test('accepts Hysteria2 port and hop aliases', () {
      final proxy = _one(
        'hysteria2://pw@edge.example:443?mport=443,5000-5010'
        '&mportHopInt=30&sni=front.example#H',
      );
      expect(proxy['ports'], '443,5000-5010');
      expect(proxy['hop-interval'], 30);
    });
  });

  group('MASQUE links', () {
    test('maps the Hiddify masque:// query form', () {
      final proxy = _one(
        'masque://?'
        'key=${Uri.encodeComponent(_masqueKey)}&'
        'peer=${Uri.encodeComponent(_masquePeer)}&'
        'addr=172.16.0.2&addr6=2606:4700:110:8b8a:71e9:89b4:f73c:2605&'
        'endpoint=162.159.198.2:443&transport=h2'
        '&sni=consumer-masque.cloudflareclient.com&mtu=1280#WARP',
      );
      expect(proxy['name'], 'WARP');
      expect(proxy['type'], 'masque');
      expect(proxy['server'], '162.159.198.2');
      expect(proxy['port'], 443);
      expect(proxy['private-key'], _masqueKey);
      expect(proxy['public-key'], _masquePeer);
      expect(proxy['ip'], '172.16.0.2');
      expect(proxy['ipv6'], '2606:4700:110:8b8a:71e9:89b4:f73c:2605');
      expect(proxy['network'], 'h2');
      expect(proxy['mtu'], 1280);
      expect(proxy['sni'], 'consumer-masque.cloudflareclient.com');
    });

    test('does not emit MASQUE without a peer public key', () {
      final result = tryConvertShareLinks(
        'masque://?key=${Uri.encodeComponent(_masqueKey)}'
        '&addr=172.16.0.2&endpoint=162.159.198.2:443',
      );
      expect(result, isNotNull);
      expect(result!.skipped, isNotEmpty);
      expect(
        (loadYaml(result.config) as YamlMap)['proxies'],
        anyOf(isNull, isEmpty),
      );
    });

    test('defaults a portless endpoint and keeps an IPv6 literal whole', () {
      final v4 = _one(
        'masque://?key=${Uri.encodeComponent(_masqueKey)}'
        '&peer=${Uri.encodeComponent(_masquePeer)}'
        '&addr=172.16.0.2&addr6=2606:4700:110:8b8a:71e9:89b4:f73c:2605'
        '&endpoint=162.159.198.2#V4',
      );
      expect(v4['server'], '162.159.198.2');
      expect(v4['port'], 443);

      final v6 = _one(
        'masque://?key=${Uri.encodeComponent(_masqueKey)}'
        '&peer=${Uri.encodeComponent(_masquePeer)}'
        '&addr=172.16.0.2&addr6=2606:4700:110:8b8a:71e9:89b4:f73c:2605'
        '&endpoint6=2606:4700:103::1#V6',
      );
      expect(v6['server'], '2606:4700:103::1');
      expect(v6['port'], 443);
    });

    test('accepts URL-safe key material', () {
      final urlSafe = _masqueKey.replaceAll('+', '-').replaceAll('/', '_');
      final proxy = _one(
        'masque://?key=${Uri.encodeComponent(urlSafe)}'
        '&peer=${Uri.encodeComponent(_masquePeer)}'
        '&addr=172.16.0.2&endpoint=162.159.198.2:443#WARP',
      );
      expect(proxy['private-key'], _masqueKey);
    });
  });

  group('TLS fingerprints', () {
    test('defaults a missing fp to chrome on TLS', () {
      final proxy = _one(
        'vless://$_uuid@edge.example:443?security=tls&sni=a.example#a',
      );
      expect(proxy['client-fingerprint'], 'chrome');
    });

    test('leaves the hybrid key share adaptive on chrome REALITY links', () {
      final proxy = _one(
        'vless://$_uuid@edge.example:443?security=reality&pbk=$_realityKey&sid=ab'
        '&sni=a.example&flow=xtls-rprx-vision#a',
      );
      expect(proxy['client-fingerprint'], 'chrome');
      final reality = proxy['reality-opts'] as YamlMap;
      expect(reality['public-key'], _realityKey);
      expect(reality.containsKey('support-x25519mlkem768'), isFalse);
    });

    test('honors an explicit MLKEM opt-out', () {
      final proxy = _one(
        'vless://$_uuid@edge.example:443?security=reality&pbk=$_realityKey'
        '&support-x25519mlkem768=false#a',
      );
      final reality = proxy['reality-opts'] as YamlMap;
      expect(reality['support-x25519mlkem768'], isFalse);
    });

    test('skips REALITY links with an unusable key', () {
      final result = tryConvertShareLinks(
        'vless://$_uuid@bad.example:443?security=reality&pbk=not-a-key#bad\n'
        'vless://$_uuid@good.example:443?security=tls#good',
      );
      expect(result, isNotNull);
      expect(result!.hasSecurityLoss, isTrue);
      expect(result.skipped.single.kind, 'reality');
      expect(result.config, isNot(contains('bad.example')));
      expect(result.config, contains('good.example'));
    });

    test('skips REALITY links without a public key', () {
      final result = tryConvertShareLinks(
        'vless://$_uuid@bad.example:443?security=reality&sid=ab#bad\n'
        'vless://$_uuid@good.example:443?security=tls#good',
      );
      expect(result, isNotNull);
      expect(result!.hasSecurityLoss, isTrue);
      expect(result.skipped.single.kind, 'reality');
      expect(result.config, isNot(contains('"public-key": ""')));
    });

    test('skips REALITY links with an unusable short id', () {
      final result = tryConvertShareLinks(
        'vless://$_uuid@bad.example:443?security=reality'
        '&pbk=$_realityKey&sid=zz#bad\n'
        'vless://$_uuid@good.example:443?security=tls#good',
      );
      expect(result, isNotNull);
      expect(result!.hasSecurityLoss, isTrue);
      expect(result.skipped.single.kind, 'reality');
    });

    test('skips a malformed ECH config as a security loss', () {
      final result = tryConvertShareLinks(
        'vless://$_uuid@bad.example:443?security=tls&ech=not-base64#bad\n'
        'vless://$_uuid@good.example:443?security=tls#good',
      );
      expect(result, isNotNull);
      expect(result!.hasSecurityLoss, isTrue);
      expect(result.skipped.single.kind, 'ech');
    });

    test('accepts the legacy VMess TLS flag instead of dropping the node', () {
      final vmess = base64.encode(
        utf8.encode(
          jsonEncode({
            'v': '2',
            'ps': 'vm',
            'add': 'vm.example',
            'port': '443',
            'id': _uuid,
            'net': 'ws',
            'path': '/x',
            'tls': '1',
            'sni': 'cdn.example',
          }),
        ),
      );
      final proxy = _one('vmess://$vmess');
      expect(proxy['tls'], isTrue);
      expect(proxy['servername'], 'cdn.example');
    });

    test('maps VMess none to auto', () {
      final vmess = base64.encode(
        utf8.encode(
          jsonEncode({
            'v': '2',
            'ps': 'vm',
            'add': 'vm.example',
            'port': '443',
            'id': _uuid,
            'net': 'tcp',
            'scy': 'none',
          }),
        ),
      );
      expect(_one('vmess://$vmess')['cipher'], 'auto');
    });

    test('keeps VMess KCP options', () {
      final vmess = base64.encode(
        utf8.encode(
          jsonEncode({
            'v': '2',
            'ps': 'kcp',
            'add': 'kcp.example',
            'port': '443',
            'id': _uuid,
            'net': 'kcp',
            'mtu': '1350',
            'tti': '20',
            'uplinkCapacity': '5',
            'downlinkCapacity': '20',
            'congestion': true,
            'readBufferSize': '1',
            'writeBufferSize': '2',
            'seed': 'seed',
            'type': 'srtp',
          }),
        ),
      );
      final proxy = _one('vmess://$vmess');
      expect(proxy['mkcp-opts'], {
        'mtu': 1350,
        'tti': 20,
        'uplink-capacity': 5,
        'downlink-capacity': 20,
        'congestion': true,
        'read-buffer': 1,
        'write-buffer': 2,
        'seed': 'seed',
        'header': 'srtp',
      });
    });

    test('keeps v2ray-plugin tls=false as no TLS', () {
      final credential = base64.encode(utf8.encode('aes-128-gcm:pw'));
      final plugin = Uri.encodeComponent(
        'v2ray-plugin;tls=false;host=cdn.example',
      );
      final proxy = _one('ss://$credential@ss.example:8388?plugin=$plugin#ss');
      expect((proxy['plugin-opts'] as YamlMap).containsKey('tls'), isFalse);
    });

    test('drops finalmask UDP masks that Core cannot use on TCP', () {
      final fm = Uri.encodeComponent(
        jsonEncode({
          'tcp': [
            {
              'type': 'fragment',
              'settings': {'packets': 'tlshello'},
            },
          ],
          'udp': [
            {'type': 'noise', 'settings': {}},
          ],
        }),
      );
      final result = tryConvertShareLinks(
        'vless://$_uuid@edge.example:443?security=tls&fm=$fm#a',
      );
      expect(result, isNotNull);
      expect(result!.hasOtherLosses, isTrue);
      final node = (loadYaml(result.config) as YamlMap)['proxies'] as YamlList;
      final mask = (node.single as YamlMap)['finalmask'] as YamlMap;
      expect(mask.containsKey('udp'), isFalse);
      expect(mask.containsKey('tcp'), isTrue);
    });

    test('keeps other known fingerprints without the key share', () {
      final proxy = _one(
        'vless://$_uuid@edge.example:443?security=reality&pbk=$_realityKey&fp=safari#a',
      );
      expect(proxy['client-fingerprint'], 'safari');
      expect(
        (proxy['reality-opts'] as YamlMap).containsKey(
          'support-x25519mlkem768',
        ),
        isFalse,
      );
    });

    test('omits unsafe on TLS and maps unknown names to chrome', () {
      expect(
        _one(
          'vless://$_uuid@edge.example:443?security=tls&fp=unsafe#a',
        ).containsKey('client-fingerprint'),
        isFalse,
      );
      expect(
        _one(
          'vless://$_uuid@edge.example:443?security=tls&fp=bogus#a',
        )['client-fingerprint'],
        'chrome',
      );
    });

    test('does not invent a fingerprint without TLS', () {
      final proxy = _one('vless://$_uuid@edge.example:80?security=none#a');
      expect(proxy.containsKey('client-fingerprint'), isFalse);
    });

    test('maps raw and http transports to Core names', () {
      final raw = _one(
        'vless://$_uuid@edge.example:443?security=tls&type=raw#raw',
      );
      expect(raw['network'], 'tcp');

      final http = _one(
        'vless://$_uuid@edge.example:443?security=tls&type=http'
        '&host=front.example&path=/h2#http',
      );
      expect(http['network'], 'h2');
      expect(http['h2-opts'], {
        'path': '/h2',
        'host': ['front.example'],
      });
    });

    test('reports an invalid flow instead of emitting it', () {
      final result = tryConvertShareLinks(
        'vless://$_uuid@edge.example:443?security=tls&flow=short#bad',
      );
      expect(result, isNotNull);
      expect(result!.hasOtherLosses, isTrue);
      final node = (loadYaml(result.config) as YamlMap)['proxies'] as YamlList;
      expect((node.single as YamlMap).containsKey('flow'), isFalse);
    });

    test('skips VMess REALITY instead of silently downgrading it', () {
      final vmess = base64.encode(
        utf8.encode(
          jsonEncode({
            'v': '2',
            'ps': 'vm',
            'add': 'edge.example',
            'port': '443',
            'id': _uuid,
            'net': 'tcp',
            'tls': 'reality',
            'pbk': _realityKey,
          }),
        ),
      );
      final result = tryConvertShareLinks(
        'vless://$_uuid@good.example:443?security=tls#good\n'
        'vmess://$vmess',
      );
      expect(result, isNotNull);
      expect(result!.skipped.single.kind, 'reality');
    });

    test('defaults trojan and TLS vmess links to chrome', () {
      expect(
        _one(
          'trojan://pw@edge.example:443?sni=a.example#t',
        )['client-fingerprint'],
        'chrome',
      );
      final vmess = base64.encode(
        utf8.encode(
          jsonEncode({
            'v': '2',
            'ps': 'vm',
            'add': 'edge.example',
            'port': '443',
            'id': _uuid,
            'net': 'tcp',
            'tls': 'tls',
          }),
        ),
      );
      expect(_one('vmess://$vmess')['client-fingerprint'], 'chrome');
    });
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rainclash/subscriptions/imports/config/xray_config.dart';
import 'package:rainclash/subscriptions/imports/subscription/subscription_links.dart';
import 'package:yaml/yaml.dart';

final _realityKeys = [
  for (var fill = 1; fill <= 3; fill++)
    base64Url.encode(List.filled(32, fill)).replaceAll('=', ''),
];
final _mldsaKey = base64Url.encode(List.filled(1952, 7)).replaceAll('=', '');
final _wgPrivateKey = base64.encode(List.filled(32, 11));
final _wgPublicKey = base64.encode(List.filled(32, 12));
final _wgPresharedKey = base64.encode(List.filled(32, 13));
final _wgSecondPublicKey = base64.encode(List.filled(32, 14));
const _masquePrivateKey =
    'MHcCAQEEILI1eOtnbEIh89Fj4yNDuFR6UjayCKI3NdLl3DhetimWoAoGCCqGSM49'
    'AwEHoUQDQgAEgyXrE8v+hHsHy3ewSb3WcRjYgCrM9T9hiE0Uv6k2DZ1+4kefrDT'
    '9v1Q/8wdRigTf6t6gGNUV8W+IUMdrfUt+9g==';
const _masquePkcs8 =
    'MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgsjV462dsQiHz0WPj'
    'I0O4VHpSNrIIojc10uXcOF62KZahRANCAASDJesTy/6EewfLd7BJvdZxGNiAKsz1'
    'P2GITRS/qTYNnX7iR5+sNP2/VD/zB1GKBN/q3qAY1RXxb4hQx2t9S372';
const _masquePublicKey =
    'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEIaU7MToJm9NKp8YfGxR6r+/h4mcG'
    '7SxI8tsW8OR1A5tv/zCzVbCRRh2t87/kxnP6lAy0lkr7qYwu+ox+k3dr6w==';
const _masquePublicPem =
    '-----BEGIN PUBLIC KEY-----\n'
    'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEIaU7MToJm9NKp8YfGxR6r+/h4mcG\n'
    '7SxI8tsW8OR1A5tv/zCzVbCRRh2t87/kxnP6lAy0lkr7qYwu+ox+k3dr6w==\n'
    '-----END PUBLIC KEY-----\n';

const _servers = [
  ('de1.example', '11111111-1111-4111-8111-111111111111'),
  ('nl1.example', '22222222-2222-4222-8222-222222222222'),
  ('fi1.example', '33333333-3333-4333-8333-333333333333'),
];

Map<String, Object?> _vless(
  String tag,
  int server, {
  Object? fingerprint = 'chrome',
  Map<String, Object?>? sockopt,
}) => {
  'tag': tag,
  'protocol': 'vless',
  'settings': {
    'vnext': [
      {
        'address': _servers[server].$1,
        'port': 443,
        'users': [
          {
            'id': _servers[server].$2,
            'encryption': 'none',
            'flow': 'xtls-rprx-vision',
          },
        ],
      },
    ],
  },
  'streamSettings': {
    'network': 'tcp',
    'security': 'reality',
    'realitySettings': {
      'serverName': 'cdn.example',
      'publicKey': _realityKeys[server],
      'shortId': 'ab',
      'fingerprint': ?fingerprint,
    },
    'sockopt': ?sockopt,
  },
};

Map<String, Object?> _vlessUsers(Map<String, Object?> outbound) =>
    ((((outbound['settings']! as Map<String, Object?>)['vnext']! as List).first
                    as Map<String, Object?>)['users']!
                as List)
            .first
        as Map<String, Object?>;

const _direct = {'tag': 'direct', 'protocol': 'freedom'};
const _block = {'tag': 'block', 'protocol': 'blackhole'};

List<Map<String, Object?>> _baseRules(Object catchAll) => [
  {
    'type': 'field',
    'domain': ['geosite:private'],
    'outboundTag': 'direct',
  },
  {
    'type': 'field',
    'ip': ['geoip:private'],
    'outboundTag': 'direct',
  },
  {'type': 'field', 'network': 'tcp,udp', ...(catchAll as Map<String, Object>)},
];

Map<String, Object?> _balancerConfig({
  String strategy = 'leastPing',
  Map<String, Object?>? observatory,
  String? domainStrategy,
  Object? fallbackTag,
}) => {
  'remarks': ' 🚀 Авто | Лучший ',
  'outbounds': [
    for (var i = 0; i < 3; i++) _vless('proxy-${i + 1}', i, fingerprint: null),
    _direct,
    _block,
  ],
  'routing': {
    'domainStrategy': ?domainStrategy,
    'balancers': [
      {
        'tag': 'auto',
        'selector': ['proxy'],
        'strategy': {'type': strategy},
        'fallbackTag': ?fallbackTag,
      },
    ],
    'rules': _baseRules({'balancerTag': 'auto'}),
  },
  ...?observatory,
};

Map<String, Object?> _countryConfig(String remarks, int server) => {
  'remarks': remarks,
  'outbounds': [_vless('proxy', server, fingerprint: null), _direct, _block],
  'routing': {
    'rules': _baseRules({'outboundTag': 'proxy'}),
  },
};

const _burst = {
  'burstObservatory': {
    'subjectSelector': ['proxy'],
    'pingConfig': {
      'destination': 'https://probe.example/204',
      'interval': '1m30s',
      'timeout': '3s',
      'sampling': 2,
    },
  },
};

const _countries = ['🇩🇪 Германия', '🇳🇱 Нидерланды', '🇫🇮 Финляндия'];

List<Object?> _remnawave({Map<String, Object?>? balancer}) => [
  balancer ?? _balancerConfig(observatory: _burst),
  for (var i = 0; i < 3; i++) _countryConfig(_countries[i], i),
];

YamlMap _convert(Object? input) {
  final result = tryConvertXrayConfigValue(input);
  expect(result, isNotNull);
  return loadYaml(result!.config) as YamlMap;
}

YamlMap _group(YamlMap doc, String name) => (doc['proxy-groups'] as YamlList)
    .cast<YamlMap>()
    .firstWhere((group) => group['name'] == name);

YamlMap _proxy(YamlMap doc, String name) => (doc['proxies'] as YamlList)
    .cast<YamlMap>()
    .firstWhere((proxy) => proxy['name'] == name);

void main() {
  group('Remnawave-style array', () {
    late YamlMap doc;

    setUp(() => doc = _convert(_remnawave()));

    test('lists one PROXY entry per config in source order', () {
      expect(_group(doc, 'PROXY')['proxies'], [
        '🚀 Авто | Лучший',
        ..._countries,
        'DIRECT',
      ]);
    });

    test('names the standalone servers by remarks and emits each once', () {
      final proxies = (doc['proxies'] as YamlList).cast<YamlMap>();
      expect(proxies.map((proxy) => proxy['name']), _countries);
      expect(proxies.map((proxy) => proxy['server']), [
        for (final server in _servers) server.$1,
      ]);
    });

    test('turns the main balancer into a hidden group named by remarks', () {
      final group = _group(doc, '🚀 Авто | Лучший');
      expect(group['type'], 'url-test');
      expect(group['hidden'], isTrue);
      expect(group['proxies'], _countries);
      expect(group['url'], 'https://probe.example/204');
      expect(group['interval'], 90);
      expect(group['timeout'], 3000);
      expect(group.containsKey('lazy'), isFalse);
    });

    test('merges routing into one list without catch-alls', () {
      expect(doc['rules'], [
        'GEOSITE,private,DIRECT',
        'GEOIP,lan,DIRECT,no-resolve',
        'MATCH,PROXY',
      ]);
    });

    test('names members after a later remarks-named config', () {
      final configs = _remnawave().reversed.toList();
      final reordered = _convert(configs);
      expect(_group(reordered, '🚀 Авто | Лучший')['proxies'], [
        _countries[0],
        _countries[1],
        _countries[2],
      ]);
    });
  });

  group('health checks', () {
    test('uses observatory probe settings with a 30 second floor', () {
      final doc = _convert([
        _balancerConfig(
          observatory: {
            'observatory': {
              'subjectSelector': ['proxy'],
              'probeInterval': '10s',
            },
          },
        ),
      ]);
      final group = _group(doc, '🚀 Авто | Лучший');
      expect(group['url'], 'https://www.google.com/generate_204');
      expect(group['interval'], 30);
      expect(group['timeout'], 5000);
    });

    test('reads the Xray probeURL casing', () {
      final doc = _convert([
        _balancerConfig(
          observatory: {
            'observatory': {
              'subjectSelector': ['proxy'],
              'probeURL': 'https://probe.example/204',
              'probeInterval': '10s',
            },
          },
        ),
      ]);
      final group = _group(doc, '🚀 Авто | Лучший');
      expect(group['url'], 'https://probe.example/204');
      expect(group['interval'], 30);
    });

    test('emits no probe settings without an observatory', () {
      final group = _group(_convert([_balancerConfig()]), '🚀 Авто | Лучший');
      expect(group.containsKey('url'), isFalse);
      expect(group.containsKey('interval'), isFalse);
      expect(group.containsKey('timeout'), isFalse);
    });

    test('defaults burst probe values', () {
      final doc = _convert([
        _balancerConfig(
          observatory: {
            'burstObservatory': {'pingConfig': <String, Object?>{}},
          },
        ),
      ]);
      final group = _group(doc, '🚀 Авто | Лучший');
      expect(group['url'], 'https://www.gstatic.com/generate_204');
      expect(group['interval'], 60);
      expect(group['timeout'], 5000);
    });
  });

  group('balancer strategies', () {
    test('maps leastLoad to url-test with tolerance', () {
      final group = _group(
        _convert([_balancerConfig(strategy: 'leastLoad')]),
        '🚀 Авто | Лучший',
      );
      expect(group['type'], 'url-test');
      expect(group['tolerance'], 50);
    });

    test('maps random and roundRobin to round-robin load balancing', () {
      for (final strategy in ['random', 'roundRobin']) {
        final group = _group(
          _convert([_balancerConfig(strategy: strategy)]),
          '🚀 Авто | Лучший',
        );
        expect(group['type'], 'load-balance');
        expect(group['strategy'], 'round-robin');
      }
    });

    test('ignores a direct fallbackTag but appends a proxy fallback', () {
      final direct = _group(
        _convert([_balancerConfig(fallbackTag: 'direct')]),
        '🚀 Авто | Лучший',
      );
      expect(direct['proxies'], hasLength(3));

      final config = _balancerConfig(fallbackTag: 'backup');
      (config['outbounds']! as List).add({
        ..._vless('backup', 0),
        'settings': {
          'vnext': [
            {
              'address': 'backup.example',
              'port': 443,
              'users': [
                {'id': _servers[0].$2},
              ],
            },
          ],
        },
      });
      final doc = _convert([config]);
      expect(_group(doc, '🚀 Авто | Лучший')['proxies'], hasLength(4));
      expect(_group(doc, 'PROXY')['proxies'], ['🚀 Авто | Лучший', 'DIRECT']);
    });

    test('keeps tiered costs as fallback groups', () {
      final config = _balancerConfig(strategy: 'leastLoad');
      final balancer =
          ((config['routing']! as Map)['balancers'] as List).first
              as Map<String, Object?>;
      balancer['selector'] = ['proxy-1', 'proxy-2'];
      balancer['strategy'] = {
        'type': 'leastLoad',
        'settings': {
          'costs': [
            {'match': 'proxy-2', 'value': 5},
          ],
        },
      };
      final group = _group(_convert([config]), '🚀 Авто | Лучший');
      expect(group['type'], 'fallback');
    });
  });

  group('entries', () {
    test('lists unclaimed proxies after the config entry', () {
      final doc = _convert({
        'remarks': 'Edge',
        'outbounds': [_vless('primary', 0), _vless('spare', 1), _direct],
      });
      expect(_group(doc, 'PROXY')['proxies'], ['Edge', 'spare', 'DIRECT']);
    });

    test('prefers a catch-all target over the first outbound', () {
      final doc = _convert({
        'remarks': 'Edge',
        'outbounds': [_vless('first', 0), _vless('chosen', 1)],
        'routing': {
          'rules': [
            {'type': 'field', 'outboundTag': 'chosen', 'network': 'tcp,udp'},
          ],
        },
      });
      expect(_proxy(doc, 'Edge')['server'], 'nl1.example');
      expect(_group(doc, 'PROXY')['proxies'], ['Edge', 'first', 'DIRECT']);
    });

    test('falls back to the first balancer when no proxy leads', () {
      final config = _balancerConfig();
      (config['outbounds']! as List).insert(0, _direct);
      final doc = _convert([config]);
      expect(_group(doc, 'PROXY')['proxies'], ['🚀 Авто | Лучший', 'DIRECT']);
    });

    test('hides secondary balancers behind rules', () {
      final config = _balancerConfig();
      final routing = config['routing']! as Map<String, Object?>;
      (routing['balancers']! as List).add({
        'tag': 'pair',
        'selector': ['proxy-1', 'proxy-2'],
        'strategy': {'type': 'random'},
      });
      (routing['rules']! as List).insert(0, {
        'type': 'field',
        'domain': ['domain:video.example'],
        'balancerTag': 'pair',
      });
      final doc = _convert([config]);
      expect(_group(doc, 'pair')['hidden'], isTrue);
      expect(_group(doc, 'PROXY')['proxies'], ['🚀 Авто | Лучший', 'DIRECT']);
      expect(
        (doc['rules'] as YamlList).first,
        'DOMAIN-SUFFIX,video.example,pair',
      );
    });

    test('falls back to host names for generic tags without remarks', () {
      final doc = _convert({
        'outbounds': [_vless('proxy-1', 0), _vless('proxy', 1)],
      });
      expect(_group(doc, 'PROXY')['proxies'], [
        'de1.example',
        'nl1.example',
        'DIRECT',
      ]);
    });
  });

  group('dialerProxy', () {
    test('links a convertible hop and does not list it as an entry', () {
      final doc = _convert({
        'remarks': 'Chained',
        'outbounds': [
          _vless('exit', 0, sockopt: {'dialerProxy': 'hop'}),
          _vless('hop', 1),
        ],
      });
      expect(_proxy(doc, 'Chained')['dialer-proxy'], 'hop');
      expect(_group(doc, 'PROXY')['proxies'], ['Chained', 'DIRECT']);
    });

    test('drops a node whose hop cannot be converted', () {
      final result = tryConvertXrayConfigValue({
        'remarks': 'Broken',
        'outbounds': [
          _vless('exit', 0, sockopt: {'dialerProxy': 'missing'}),
          _vless('good', 1),
          _direct,
        ],
      });
      expect(result, isNotNull);
      expect(result!.config, isNot(contains('de1.example')));
      expect(result.config, contains('nl1.example'));
      expect(result.config, isNot(contains('dialer-proxy')));
      expect(
        (result as LossyConversion).skipped.map((node) => node.kind),
        contains('dialer-proxy'),
      );
    });

    test('keeps a freedom fragment dialer as a freedom node', () {
      final result = tryConvertXrayConfigValue({
        'remarks': 'Fragmented',
        'outbounds': [
          _vless('exit', 0, sockopt: {'dialerProxy': 'frag'}),
          {
            'tag': 'frag',
            'protocol': 'freedom',
            'settings': {
              'fragment': {'packets': 'tlshello', 'length': '10-20'},
            },
          },
        ],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isFalse);
      final config = loadYaml(result.config) as YamlMap;
      final freedom = _proxy(config, 'frag');
      expect(freedom['type'], 'freedom');
      expect(freedom['fragment'], {'packets': 'tlshello', 'length': '10-20'});
      final exit = _proxy(config, 'Fragmented');
      expect(exit['dialer-proxy'], 'frag');
      expect(exit, isNot(contains('fragment-opts')));
    });

    test('keeps freedom sockopt settings on the freedom node', () {
      final result = tryConvertXrayConfigValue({
        'remarks': 'Sockopt',
        'outbounds': [
          _vless('exit', 0, sockopt: {'dialerProxy': 'frag'}),
          {
            'tag': 'frag',
            'protocol': 'freedom',
            'streamSettings': {
              'sockopt': {
                'tcpCongestion': 'bbr',
                'tcpKeepAliveIdle': 300,
                'customSockopt': [
                  {'opt': '1', 'type': 'int', 'value': 0},
                ],
              },
            },
          },
        ],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isFalse);
      final config = loadYaml(result.config) as YamlMap;
      final freedom = _proxy(config, 'frag');
      expect(freedom['type'], 'freedom');
      expect(freedom['sockopt'], {
        'tcp-congestion': 'bbr',
        'tcp-keep-alive-idle': 300,
        'custom-sockopt': [
          {'opt': '1', 'type': 'int', 'value': 0},
        ],
      });
      expect(_proxy(config, 'Sockopt')['dialer-proxy'], 'frag');
    });

    test('maps a finalmask fragment to the freedom node', () {
      final result = tryConvertXrayConfigValue({
        'remarks': 'Finalmask',
        'outbounds': [
          _vless('exit', 0, sockopt: {'dialerProxy': 'frag'}),
          {
            'tag': 'frag',
            'protocol': 'freedom',
            'streamSettings': {
              'finalmask': {
                'tcp': [
                  {
                    'type': 'fragment',
                    'settings': {
                      'packets': 'tlshello',
                      'length': '10-20',
                      'delay': '1-2',
                    },
                  },
                ],
              },
            },
          },
        ],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isFalse);
      final freedom = _proxy(loadYaml(result.config) as YamlMap, 'frag');
      expect(freedom['type'], 'freedom');
      expect(freedom['fragment'], {
        'packets': 'tlshello',
        'length': '10-20',
        'interval': '1-2',
      });
      expect(freedom, isNot(contains('finalmask')));
    });

    test('is not a loss without dialers', () {
      final result = tryConvertXrayConfigValue(_remnawave());
      expect((result! as LossyConversion).hasOtherLosses, isFalse);
    });
  });

  group('routing rules', () {
    Map<String, Object?> withRules(
      List<Map<String, Object?>> rules, {
      String? domainStrategy,
    }) => {
      'remarks': 'Edge',
      'outbounds': [_vless('proxy', 0), _vless('other', 1), _direct, _block],
      'routing': {'domainStrategy': ?domainStrategy, 'rules': rules},
    };

    test('maps targets, geo predicates and bare addresses', () {
      final doc = _convert(
        withRules([
          {
            'type': 'field',
            'domain': ['geosite:google', 'full:a.example', 'ext:x:y'],
            'outboundTag': 'proxy',
          },
          {
            'type': 'field',
            'ip': ['geoip:cn', 'geoip:!us', '1.2.3.4', '2001:db8::1'],
            'outboundTag': 'block',
          },
          {'type': 'field', 'port': '53', 'outboundTag': 'other'},
          {
            'type': 'field',
            'domain': ['ext:foo'],
            'outboundTag': 'direct',
          },
        ]),
      );
      expect(doc['rules'], [
        'GEOSITE,google,PROXY',
        'DOMAIN,a.example,PROXY',
        'GEOIP,cn,REJECT,no-resolve',
        'IP-CIDR,1.2.3.4/32,REJECT,no-resolve',
        'IP-CIDR6,2001:db8::1/128,REJECT,no-resolve',
        'DST-PORT,53,other',
        'MATCH,PROXY',
      ]);
    });

    test('maps a bare domain as a suffix, like domain:', () {
      final doc = _convert(
        withRules([
          {
            'type': 'field',
            'domain': ['bank.example'],
            'outboundTag': 'proxy',
          },
        ]),
      );
      expect(doc['rules'], ['DOMAIN-SUFFIX,bank.example,PROXY', 'MATCH,PROXY']);
    });

    test('keeps IP rules resolvable for non-AsIs domain strategies', () {
      final doc = _convert(
        withRules([
          {
            'type': 'field',
            'ip': ['geoip:private'],
            'outboundTag': 'direct',
          },
        ], domainStrategy: 'IPIfNonMatch'),
      );
      expect(doc['rules'], ['GEOIP,lan,DIRECT', 'MATCH,PROXY']);
    });

    test('places no-resolve inside logical sub-rules', () {
      final doc = _convert(
        withRules([
          {
            'type': 'field',
            'ip': ['10.0.0.0/8'],
            'network': 'tcp',
            'outboundTag': 'direct',
          },
        ]),
      );
      expect(doc['rules'], [
        'AND,((IP-CIDR,10.0.0.0/8,no-resolve),(NETWORK,tcp)),DIRECT',
        'MATCH,PROXY',
      ]);
    });

    test('maps protocol rules and enables their sniffers', () {
      final doc = _convert(
        withRules([
          {
            'type': 'field',
            'protocol': ['bittorrent'],
            'outboundTag': 'direct',
          },
          {
            'type': 'field',
            'protocol': ['tls', 'http'],
            'outboundTag': 'proxy',
          },
          {
            'type': 'field',
            'domain': ['a.example'],
            'protocol': ['bittorrent'],
            'outboundTag': 'direct',
          },
        ]),
      );

      expect(doc['rules'], [
        'PROTOCOL,bittorrent,DIRECT',
        'PROTOCOL,tls,PROXY',
        'PROTOCOL,http,PROXY',
        'AND,((DOMAIN-SUFFIX,a.example),(PROTOCOL,bittorrent)),DIRECT',
        'MATCH,PROXY',
      ]);
      expect(doc['sniffer'], {
        'enable': true,
        'override-destination': false,
        'sniff': {
          'BITTORRENT': {
            'ports': ['1-65535'],
          },
          'TLS': <String, Object?>{},
          'HTTP': <String, Object?>{},
        },
      });
    });

    test('sniffs the ports explicit protocol rules name', () {
      final doc = _convert(
        withRules([
          {
            'type': 'field',
            'protocol': ['tls'],
            'port': '8443',
            'outboundTag': 'direct',
          },
          {
            'type': 'field',
            'protocol': ['bittorrent'],
            'port': '6881',
            'outboundTag': 'proxy',
          },
          {
            'type': 'field',
            'protocol': ['http'],
            'port': ['8080', '8081'],
            'outboundTag': 'other',
          },
        ]),
      );

      expect(doc['sniffer'], {
        'enable': true,
        'override-destination': false,
        'sniff': {
          'TLS': {
            'ports': ['8443'],
          },
          'BITTORRENT': {
            'ports': ['6881'],
          },
          'HTTP': {
            'ports': ['8080', '8081'],
          },
        },
      });
      expect(
        doc['rules'],
        contains('AND,((DST-PORT,8443),(PROTOCOL,tls)),DIRECT'),
      );
    });

    test('adds explicit ports to a no-port protocol default', () {
      final doc = _convert(
        withRules([
          {
            'type': 'field',
            'protocol': ['tls'],
            'outboundTag': 'direct',
          },
          {
            'type': 'field',
            'protocol': ['tls'],
            'port': '8443',
            'outboundTag': 'proxy',
          },
        ]),
      );

      expect(doc['sniffer'], {
        'enable': true,
        'override-destination': false,
        'sniff': {
          'TLS': {
            'ports': ['443', '8443'],
          },
        },
      });
    });

    test('drops an unsupported protocol rule without enabling sniffers', () {
      final result = tryConvertXrayConfigValue(
        withRules([
          {
            'type': 'field',
            'protocol': ['smtp'],
            'outboundTag': 'direct',
          },
        ]),
      );

      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final doc = loadYaml(result.config) as YamlMap;
      expect(doc['rules'], ['MATCH,PROXY']);
      expect(doc.containsKey('sniffer'), isFalse);
    });

    test('does not enable sniffers for a rule with an unresolved target', () {
      final result = tryConvertXrayConfigValue(
        withRules([
          {
            'type': 'field',
            'protocol': ['bittorrent'],
            'outboundTag': 'missing',
          },
        ]),
      );

      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final doc = loadYaml(result.config) as YamlMap;
      expect(doc['rules'], ['MATCH,PROXY']);
      expect(doc.containsKey('sniffer'), isFalse);
    });

    test('keeps known protocols from a partly unsupported list', () {
      final result = tryConvertXrayConfigValue(
        withRules([
          {
            'type': 'field',
            'protocol': ['bittorrent', 'smtp'],
            'outboundTag': 'direct',
          },
        ]),
      );

      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final doc = loadYaml(result.config) as YamlMap;
      expect(doc['rules'], ['PROTOCOL,bittorrent,DIRECT', 'MATCH,PROXY']);
      expect(
        (doc['sniffer'] as YamlMap)['sniff'],
        containsPair('BITTORRENT', isNotNull),
      );
    });

    test('drops dns targets and rules with only unsupported values', () {
      final config = withRules([
        {
          'type': 'field',
          'domain': ['domain:a.example'],
          'outboundTag': 'dns-out',
        },
        {
          'type': 'field',
          'ip': ['geoip:!cn'],
          'outboundTag': 'direct',
        },
        {
          'type': 'field',
          'protocol': ['smtp'],
          'outboundTag': 'direct',
        },
      ]);
      (config['outbounds']! as List).add({'tag': 'dns-out', 'protocol': 'dns'});
      expect(_convert(config)['rules'], ['MATCH,PROXY']);
    });

    test('reports a partially unsupported predicate list', () {
      final result = tryConvertXrayConfigValue(
        withRules([
          {
            'type': 'field',
            'domain': ['geosite:google', 'ext:x:y'],
            'outboundTag': 'proxy',
          },
        ]),
      );
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final doc = loadYaml(result.config) as YamlMap;
      expect((doc['rules'] as YamlList).cast<String>(), [
        'GEOSITE,google,PROXY',
        'MATCH,PROXY',
      ]);
    });

    test('ignores rules shadowed by a catch-all', () {
      final doc = _convert(
        withRules([
          {'type': 'field', 'outboundTag': 'proxy'},
          {
            'type': 'field',
            'domain': ['domain:late.example'],
            'outboundTag': 'direct',
          },
        ]),
      );
      expect(doc['rules'], ['MATCH,PROXY']);
    });
  });

  group('TLS fidelity', () {
    Map<String, Object?> outbound(
      Object? fingerprint, {
      String security = 'reality',
    }) {
      final proxy = _vless('edge-a', 0, fingerprint: fingerprint);
      if (security == 'tls') {
        (proxy['streamSettings']! as Map<String, Object?>)
          ..['security'] = 'tls'
          ..remove('realitySettings')
          ..['tlsSettings'] = {
            'serverName': 'tls.example',
            'fingerprint': ?fingerprint,
          };
      }
      return proxy;
    }

    YamlMap node(Map<String, Object?> proxy) => _proxy(
      _convert({
        'outbounds': [proxy],
      }),
      'edge-a',
    );

    test(
      'defaults a missing fingerprint to chrome, leaving mlkem adaptive',
      () {
        final proxy = node(outbound(null));
        expect(proxy['client-fingerprint'], 'chrome');
        expect(
          (proxy['reality-opts'] as YamlMap).containsKey(
            'support-x25519mlkem768',
          ),
          isFalse,
        );
        expect(
          (proxy['reality-opts'] as YamlMap).containsKey('spider-x'),
          isFalse,
        );
      },
    );

    test('reports spiderX as a conversion loss', () {
      final proxy = _vless('edge-a', 0);
      ((proxy['streamSettings']! as Map<String, Object?>)['realitySettings']!
              as Map<String, Object?>)['spiderX'] =
          '/';
      final result = tryConvertXrayConfigValue({
        'outbounds': [proxy],
      });
      expect(result, isA<LossyConversion>());
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      expect((result as SecurityLossyConversion).hasSecurityLoss, isTrue);
      expect(result.config, isNot(contains('spider-x')));
    });

    test('treats an empty fingerprint as chrome', () {
      expect(node(outbound(''))['client-fingerprint'], 'chrome');
    });

    test('skips the key share for non-chrome fingerprints', () {
      final proxy = node(outbound('firefox'));
      expect(proxy['client-fingerprint'], 'firefox');
      expect(
        (proxy['reality-opts'] as YamlMap).containsKey(
          'support-x25519mlkem768',
        ),
        isFalse,
      );
    });

    test('omits unsafe on TLS and maps unknown names to chrome', () {
      expect(
        node(
          outbound('unsafe', security: 'tls'),
        ).containsKey('client-fingerprint'),
        isFalse,
      );
      expect(
        node(
          outbound('hellochrome_133', security: 'tls'),
        )['client-fingerprint'],
        'chrome133',
      );
      expect(
        node(outbound('bogus', security: 'tls'))['client-fingerprint'],
        'chrome',
      );
      expect(
        node(outbound('hellofirefox_120'))['client-fingerprint'],
        'firefox120',
      );
    });

    test('maps TLS certificate pins, name verification and ECH', () {
      final raw = _vless('edge-a', 0);
      final stream = raw['streamSettings']! as Map<String, Object?>;
      stream
        ..['security'] = 'tls'
        ..remove('realitySettings')
        ..['tlsSettings'] = {
          'serverName': 'front.example',
          'pinnedPeerCertSha256': 'AA:BB',
          'verifyPeerCertByName': 'front.example,alt.example',
          'echConfigList': 'udp://1.1.1.1',
        };
      final proxy = _proxy(
        _convert({
          'outbounds': [raw],
        }),
        'edge-a',
      );
      expect(proxy['fingerprint'], 'AA:BB');
      expect(proxy['name-cert-verify'], 'front.example,alt.example');
      expect(proxy['ech-opts'], {
        'enable': true,
        'query-server': 'udp://1.1.1.1',
      });
    });

    test(
      'keeps skipped reasons and the security flag when all outbounds fail',
      () {
        final raw = _vless('bad-reality', 0);
        final stream = raw['streamSettings']! as Map<String, Object?>;
        (stream['realitySettings'] = <String, Object?>{
          'serverName': 'localhost',
          'fingerprint': 'chrome',
          'shortId': '0123456789abcdef',
        });
        stream['security'] = 'reality';
        final result = tryConvertXrayConfigValue({
          'outbounds': [raw],
        });
        expect(result, isNotNull);
        expect(result!.skipped.single.name, 'bad-reality');
        expect((result as SecurityLossyConversion).hasSecurityLoss, isTrue);
      },
    );

    test('skips a lenient ECH value before the Core sees it', () {
      final raw = _vless('bad-ech', 0);
      final stream = raw['streamSettings']! as Map<String, Object?>;
      (stream['tlsSettings'] = <String, Object?>{
        'echConfigList': 'not-a-config',
      });
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect(result!.skipped.single.kind, 'ech');
    });

    test('reports ECH as a loss on a REALITY node', () {
      final raw = _vless('edge-a', 0);
      final stream = raw['streamSettings']! as Map<String, Object?>;
      (stream['tlsSettings'] = <String, Object?>{
        'echConfigList': 'udp://1.1.1.1',
      });
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'edge-a');
      expect(proxy['reality-opts'], isNotNull);
      expect(proxy['ech-opts'], {
        'enable': true,
        'query-server': 'udp://1.1.1.1',
      });
    });

    test('maps the new REALITY password and ML-DSA fields', () {
      final raw = _vless('edge-a', 0);
      final reality =
          (raw['streamSettings']! as Map<String, Object?>)['realitySettings']!
              as Map<String, Object?>;
      reality
        ..remove('publicKey')
        ..['password'] = _realityKeys[1]
        ..['mldsa65Verify'] = _mldsaKey;
      final proxy = _proxy(
        _convert({
          'outbounds': [raw],
        }),
        'edge-a',
      );
      final options = proxy['reality-opts'] as YamlMap;
      expect(options['public-key'], _realityKeys[1]);
      expect(options['mldsa65-verify'], _mldsaKey);
    });

    test('maps sockopt and WS headers, and reports keepalive loss', () {
      final raw = _vless('edge-a', 0);
      final stream = raw['streamSettings']! as Map<String, Object?>;
      stream
        ..['network'] = 'ws'
        ..['wsSettings'] = {
          'path': '/ws',
          'headers': {'Host': 'front.example', 'X-Test': 'yes'},
          'maxEarlyData': 2048,
          'earlyDataHeaderName': 'Sec-WebSocket-Protocol',
        }
        ..['sockopt'] = {
          'tcpFastOpen': true,
          'tcpMptcp': true,
          'mark': 123,
          'interface': 'eth0',
          'tcpKeepAliveInterval': 15,
        };
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'edge-a');
      expect(proxy['tfo'], true);
      expect(proxy['mptcp'], true);
      expect(proxy['routing-mark'], 123);
      expect(proxy['interface-name'], 'eth0');
      expect(proxy['ws-opts'], {
        'path': '/ws',
        'headers': {'Host': 'front.example', 'X-Test': 'yes'},
        'max-early-data': 2048,
        'early-data-header-name': 'Sec-WebSocket-Protocol',
      });
    });

    test('maps Xray mux to mux.cool, except with Vision', () {
      final plain = _vless('edge-a', 0);
      final users =
          ((((plain['settings']! as Map<String, Object?>)['vnext']! as List)
                              .first
                          as Map<String, Object?>)['users']!
                      as List)
                  .first
              as Map<String, Object?>;
      users.remove('flow');
      plain['mux'] = {
        'enabled': true,
        'concurrency': 8,
        'xudpConcurrency': 16,
        'xudpProxyUDP443': 'allow',
      };
      final proxy = _proxy(
        _convert({
          'outbounds': [plain],
        }),
        'edge-a',
      );
      expect(proxy['mux.cool'], {
        'enabled': true,
        'max-concurrency': 128,
        'xudp-concurrency': 16,
        'xudp-proxy-udp443': 'allow',
      });

      final vision = _vless('edge-b', 1);
      vision['mux'] = {'enabled': true, 'concurrency': 8};
      final result = tryConvertXrayConfigValue({
        'outbounds': [vision],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      expect(result.config, isNot(contains('mux.cool')));
    });

    test('raises Xray zero concurrency to the 128-worker floor', () {
      final raw = _vless('mux-xudp', 0);
      _vlessUsers(raw).remove('flow');
      raw['mux'] = {
        'enabled': true,
        'concurrency': 0,
        'xudpConcurrency': 8,
        'xudpProxyUDP443': 'reject',
      };
      final proxy = _proxy(
        _convert({
          'outbounds': [raw],
        }),
        'mux-xudp',
      );
      expect(proxy['mux.cool'], {
        'enabled': true,
        'max-concurrency': 128,
        'xudp-concurrency': 8,
        'xudp-proxy-udp443': 'reject',
      });
    });

    test('keeps TCP mux for a zero concurrency without an XUDP pool', () {
      for (final mux in [
        {'enabled': true, 'concurrency': 0},
        {'enabled': true, 'concurrency': 0, 'xudpConcurrency': 0},
      ]) {
        final raw = _vless('mux-none', 0);
        _vlessUsers(raw).remove('flow');
        raw['mux'] = mux;
        final result = tryConvertXrayConfigValue({
          'outbounds': [raw],
        });
        expect(result, isNotNull);
        expect((result! as LossyConversion).hasOtherLosses, isFalse);
        final proxy = _proxy(loadYaml(result.config) as YamlMap, 'mux-none');
        expect(proxy['mux.cool'], {'enabled': true, 'max-concurrency': 128});
      }
    });

    test('defaults absent Xray concurrency to the 128-worker floor', () {
      final raw = _vless('mux-default', 0);
      _vlessUsers(raw).remove('flow');
      raw['mux'] = {'enabled': true};
      final proxy = _proxy(
        _convert({
          'outbounds': [raw],
        }),
        'mux-default',
      );
      expect(proxy['mux.cool'], {'enabled': true, 'max-concurrency': 128});
    });

    test('keeps Xray concurrency above the floor and omits zero XUDP', () {
      final raised = _vless('mux-floor', 0);
      _vlessUsers(raised).remove('flow');
      raised['mux'] = {'enabled': true, 'concurrency': 8};
      final raisedProxy = _proxy(
        _convert({
          'outbounds': [raised],
        }),
        'mux-floor',
      );
      expect(raisedProxy['mux.cool'], {
        'enabled': true,
        'max-concurrency': 128,
      });

      final above = _vless('mux-above', 1);
      _vlessUsers(above).remove('flow');
      above['mux'] = {
        'enabled': true,
        'concurrency': 256,
        'xudpConcurrency': 0,
      };
      final aboveProxy = _proxy(
        _convert({
          'outbounds': [above],
        }),
        'mux-above',
      );
      expect(aboveProxy['mux.cool'], {'enabled': true, 'max-concurrency': 256});
    });

    test('keeps Vision with a pure-XUDP mux.cool block', () {
      final raw = _vless('vision-xudp', 0);
      raw['mux'] = {
        'enabled': true,
        'concurrency': 0,
        'xudpConcurrency': 8,
        'xudpProxyUDP443': 'allow',
      };
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isFalse);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'vision-xudp');
      expect(proxy['flow'], 'xtls-rprx-vision');
      expect(proxy['mux.cool'], {
        'enabled': true,
        'concurrency': 0,
        'xudp-concurrency': 8,
        'xudp-proxy-udp443': 'allow',
      });
    });

    test('keeps Vision with a pure-XUDP block for absent concurrency', () {
      final raw = _vless('vision-default', 0);
      raw['mux'] = {'enabled': true, 'xudpConcurrency': 8};
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isFalse);
      final proxy = _proxy(
        loadYaml(result.config) as YamlMap,
        'vision-default',
      );
      expect(proxy['flow'], 'xtls-rprx-vision');
      expect(proxy['mux.cool'], {
        'enabled': true,
        'concurrency': 0,
        'xudp-concurrency': 8,
      });
    });

    test('drops Vision mux without an XUDP pool', () {
      final raw = _vless('vision-plain', 0);
      raw['mux'] = {'enabled': true, 'concurrency': 0};
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isFalse);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'vision-plain');
      expect(proxy['flow'], 'xtls-rprx-vision');
      expect(proxy.containsKey('mux.cool'), isFalse);
    });

    test('reports mux on a non-VLESS outbound as a loss', () {
      final result = tryConvertXrayConfigValue({
        'outbounds': [
          {
            'tag': 'ss-mux',
            'protocol': 'shadowsocks',
            'settings': {
              'servers': [
                {
                  'address': 'ss.example',
                  'port': 8388,
                  'method': 'aes-128-gcm',
                  'password': 'pw',
                },
              ],
            },
            'mux': {'enabled': true, 'concurrency': 8},
          },
          _vless('edge-good', 1),
        ],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'ss-mux');
      expect(proxy.containsKey('mux.cool'), isFalse);
    });

    test('reports an invalid Xray UDP 443 policy as a loss', () {
      final raw = _vless('mux-443', 0);
      _vlessUsers(raw).remove('flow');
      raw['mux'] = {
        'enabled': true,
        'concurrency': 8,
        'xudpProxyUDP443': 'sometimes',
      };
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'mux-443');
      expect(proxy.containsKey('mux.cool'), isFalse);
    });

    test('maps raw to tcp and http to h2', () {
      final raw = _vless('raw-node', 0);
      final rawStream = raw['streamSettings']! as Map<String, Object?>;
      rawStream
        ..['network'] = 'raw'
        ..['security'] = 'tls'
        ..remove('realitySettings')
        ..['tlsSettings'] = {'serverName': 'raw.example'};
      final rawProxy = _proxy(
        _convert({
          'outbounds': [raw],
        }),
        'raw-node',
      );
      expect(rawProxy.containsKey('network'), isFalse);

      final http = _vless('http-node', 1);
      final httpStream = http['streamSettings']! as Map<String, Object?>;
      httpStream
        ..['network'] = 'http'
        ..['security'] = 'tls'
        ..remove('realitySettings')
        ..['tlsSettings'] = {'serverName': 'http.example'}
        ..['httpSettings'] = {
          'path': '/h2',
          'host': ['front.example'],
        };
      final httpProxy = _proxy(
        _convert({
          'outbounds': [http],
        }),
        'http-node',
      );
      expect(httpProxy['network'], 'h2');
      expect(httpProxy['h2-opts'], {
        'path': '/h2',
        'host': ['front.example'],
      });
    });

    test('drops an invalid xhttp session-length and records the loss', () {
      final raw = _vless('edge-a', 0);
      final stream = raw['streamSettings']! as Map<String, Object?>;
      stream['network'] = 'xhttp';
      stream['xhttpSettings'] = {
        'path': '/x',
        'sessionIDTable': 'a',
        'sessionIDLength': '2147483647',
      };
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'edge-a');
      final opts = proxy['xhttp-opts'] as YamlMap;
      expect(opts.containsKey('session-table'), isFalse);
      expect(opts.containsKey('session-length'), isFalse);
    });

    test('drops a session range starting at zero and records the loss', () {
      final raw = _vless('edge-a', 0);
      final stream = raw['streamSettings']! as Map<String, Object?>;
      stream['network'] = 'xhttp';
      stream['xhttpSettings'] = {
        'path': '/x',
        'sessionIDTable': '01',
        'sessionIDLength': '0-31',
      };
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'edge-a');
      final opts = proxy['xhttp-opts'] as YamlMap;
      expect(opts.containsKey('session-table'), isFalse);
      expect(opts.containsKey('session-length'), isFalse);
    });

    test('drops an oversized session table and records the loss', () {
      final raw = _vless('edge-a', 0);
      final stream = raw['streamSettings']! as Map<String, Object?>;
      stream['network'] = 'xhttp';
      stream['xhttpSettings'] = {
        'path': '/x',
        'sessionIDTable': 'a' * 4097,
        'sessionIDLength': '16-32',
      };
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'edge-a');
      final opts = proxy['xhttp-opts'] as YamlMap;
      expect(opts.containsKey('session-table'), isFalse);
    });

    test('reports an invalid VLESS flow instead of emitting it', () {
      final raw = _vless('edge-flow', 0);
      final users = _vlessUsers(raw);
      users['flow'] = 'short';
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'edge-flow');
      expect(proxy.containsKey('flow'), isFalse);
    });

    test(
      'skips an invalid VLESS encryption instead of emitting a broken node',
      () {
        final raw = _vless('edge-encryption', 1);
        final users = _vlessUsers(raw);
        users['encryption'] = 'not-a-known-scheme';
        final result = tryConvertXrayConfigValue({
          'outbounds': [raw, _vless('edge-good', 0)],
        });
        expect(result, isNotNull);
        expect(
          result!.skipped.map((node) => node.kind),
          contains('encryption'),
        );
        expect(result.config, isNot(contains('edge-encryption')));
        expect(result.config, contains('edge-good'));
      },
    );

    test('skips REALITY with an unusable key as a security loss', () {
      final raw = _vless('bad-reality', 0);
      final reality =
          (raw['streamSettings']! as Map<String, Object?>)['realitySettings']!
              as Map<String, Object?>;
      reality['publicKey'] = 'not-a-key';
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw, _vless('edge-good', 1)],
      });
      expect(result, isNotNull);
      expect((result! as SecurityLossyConversion).hasSecurityLoss, isTrue);
      expect(result.skipped.map((node) => node.kind), contains('reality'));
      expect(result.config, isNot(contains('bad-reality')));
      expect(result.config, contains('edge-good'));
    });

    test('skips REALITY with an unusable short id', () {
      final raw = _vless('bad-short-id', 0);
      final reality =
          (raw['streamSettings']! as Map<String, Object?>)['realitySettings']!
              as Map<String, Object?>;
      reality['shortId'] = 'zz';
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw, _vless('edge-good', 1)],
      });
      expect(result, isNotNull);
      expect((result! as SecurityLossyConversion).hasSecurityLoss, isTrue);
      expect(result.skipped.map((node) => node.kind), contains('reality'));
    });

    test('skips an unusable ECH config as a security loss', () {
      final raw = _vless('bad-ech', 0);
      final stream = raw['streamSettings']! as Map<String, Object?>;
      stream
        ..['security'] = 'tls'
        ..remove('realitySettings')
        ..['tlsSettings'] = {'echConfigList': 'not-base64'};
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw, _vless('edge-good', 1)],
      });
      expect(result, isNotNull);
      expect((result! as SecurityLossyConversion).hasSecurityLoss, isTrue);
      expect(result.skipped.map((node) => node.kind), contains('ech'));
    });

    test('skips a Shadowsocks node with a stream the Core cannot express', () {
      final result = tryConvertXrayConfigValue({
        'outbounds': [
          {
            'tag': 'ss-ws',
            'protocol': 'shadowsocks',
            'settings': {
              'servers': [
                {
                  'address': 'ss.example',
                  'port': 8388,
                  'method': 'aes-128-gcm',
                  'password': 'pw',
                },
              ],
            },
            'streamSettings': {
              'network': 'ws',
              'security': 'tls',
              'wsSettings': {'path': '/ws'},
            },
          },
          _vless('edge-good', 1),
        ],
      });
      expect(result, isNotNull);
      expect(result!.skipped.map((node) => node.kind), contains('shadowsocks'));
      expect(result.config, isNot(contains('ss-ws')));
    });

    test('maps stream finalmask on VLESS and Trojan only', () {
      final raw = _vless('edge-a', 0);
      (raw['streamSettings']! as Map<String, Object?>)['finalmask'] = {
        'tcp': [
          {
            'type': 'fragment',
            'settings': {'packets': 'tlshello'},
          },
        ],
      };
      final proxy = _proxy(
        _convert({
          'outbounds': [raw],
        }),
        'edge-a',
      );
      expect(proxy['finalmask'], {
        'tcp': [
          {
            'type': 'fragment',
            'settings': {'packets': 'tlshello'},
          },
        ],
      });
    });

    test('drops finalmask UDP masks that Core cannot use on TCP', () {
      final raw = _vless('edge-a', 0);
      (raw['streamSettings']! as Map<String, Object?>)['finalmask'] = {
        'tcp': [
          {
            'type': 'fragment',
            'settings': {'packets': 'tlshello'},
          },
        ],
        'udp': [
          {'type': 'noise', 'settings': {}},
        ],
      };
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'edge-a');
      final mask = proxy['finalmask'] as YamlMap;
      expect(mask.containsKey('udp'), isFalse);
      expect(mask.containsKey('tcp'), isTrue);
    });

    test('keeps TLS HTTP header, WS headers and source rules', () {
      final raw = _vless('edge-a', 0);
      (raw['streamSettings']! as Map<String, Object?>)
        ..['network'] = 'tcp'
        ..['tcpSettings'] = {
          'header': {
            'type': 'http',
            'request': {
              'method': 'POST',
              'path': ['/upload'],
              'headers': {
                'Host': ['front.example'],
              },
            },
          },
        };
      final doc = _convert({
        'outbounds': [raw],
        'routing': {
          'rules': [
            {
              'type': 'field',
              'source': ['10.0.0.0/8'],
              'sourcePort': '53',
              'outboundTag': 'direct',
            },
          ],
        },
      });
      final proxy = _proxy(doc, 'edge-a');
      expect(proxy['network'], 'http');
      expect(proxy['http-opts'], {
        'method': 'POST',
        'path': ['/upload'],
        'headers': {
          'Host': ['front.example'],
        },
      });
      expect(doc['rules'], [
        'AND,((SRC-IP-CIDR,10.0.0.0/8),(SRC-PORT,53)),DIRECT',
        'MATCH,PROXY',
      ]);
    });

    test('uses TLS serverName as the WS Host and reads rawSettings', () {
      final ws = _vless('ws-node', 0);
      final wsStream = ws['streamSettings']! as Map<String, Object?>;
      wsStream
        ..['network'] = 'ws'
        ..['security'] = 'tls'
        ..remove('realitySettings')
        ..['tlsSettings'] = {'serverName': 'front.example'}
        ..['wsSettings'] = {'path': '/ws'};
      final wsProxy = _proxy(
        _convert({
          'outbounds': [ws],
        }),
        'ws-node',
      );
      expect((wsProxy['ws-opts'] as YamlMap)['headers'], {
        'Host': 'front.example',
      });

      final raw = _vless('raw-node', 1);
      final rawStream = raw['streamSettings']! as Map<String, Object?>;
      rawStream
        ..['network'] = 'raw'
        ..['security'] = 'tls'
        ..remove('realitySettings')
        ..['tlsSettings'] = {'serverName': 'raw.example'}
        ..['rawSettings'] = {
          'header': {
            'type': 'http',
            'request': {
              'path': ['/raw'],
              'headers': {
                'Host': ['front.example'],
              },
            },
          },
        };
      final rawProxy = _proxy(
        _convert({
          'outbounds': [raw],
        }),
        'raw-node',
      );
      expect(rawProxy['network'], 'http');
      expect((rawProxy['http-opts'] as YamlMap)['path'], ['/raw']);
    });

    test('keeps settings-level WireGuard reserved bytes', () {
      final proxy = _proxy(
        _convert({
          'outbounds': [
            {
              'tag': 'wg',
              'protocol': 'wireguard',
              'settings': {
                'secretKey': _wgPrivateKey,
                'address': ['10.0.0.2/32'],
                'reserved': [0, 0, 0],
                'peers': [
                  {
                    'publicKey': _wgPublicKey,
                    'endpoint': 'engage.example:2408',
                  },
                ],
              },
            },
          ],
        }),
        'wg',
      );
      final peer = (proxy['peers'] as YamlList).single as YamlMap;
      expect(peer['reserved'], [0, 0, 0]);
    });

    test('maps all Xray WireGuard peers, keys, and remote DNS', () {
      final proxy = _proxy(
        _convert({
          'outbounds': [
            {
              'tag': 'wg',
              'protocol': 'wireguard',
              'settings': {
                'secretKey': _wgPrivateKey,
                'address': ['10.0.0.2/32', 'fd00::2/128'],
                'remoteDNS': ['1.1.1.1', '2606:4700:4700::1111'],
                'reserved': base64.encode([1, 2, 3]),
                'peers': [
                  {
                    'publicKey': _wgPublicKey,
                    'preSharedKey': _wgPresharedKey,
                    'endpoint': 'one.example:51820',
                    'keepAlive': 25,
                    'allowedIPs': ['0.0.0.0/0', '::/0'],
                  },
                  {
                    'publicKey': _wgSecondPublicKey,
                    'endpoint': 'two.example:51821',
                    'keepAlive': 25,
                  },
                ],
              },
            },
          ],
        }),
        'wg',
      );
      expect(proxy['type'], 'wireguard');
      expect(proxy['private-key'], _wgPrivateKey);
      expect(proxy['ip'], '10.0.0.2/32');
      expect(proxy['ipv6'], 'fd00::2/128');
      expect(proxy['mtu'], 1420);
      expect(proxy['persistent-keepalive'], 25);
      expect(proxy['remote-dns-resolve'], isTrue);
      expect((proxy['dns'] as YamlList).toList(), [
        '1.1.1.1',
        '2606:4700:4700::1111',
      ]);
      final peers = (proxy['peers'] as YamlList).cast<YamlMap>();
      expect(peers, hasLength(2));
      expect(peers.first['public-key'], _wgPublicKey);
      expect(peers.first['pre-shared-key'], _wgPresharedKey);
      expect(peers.first['allowed-ips'], ['0.0.0.0/0', '::/0']);
      expect((peers.first['reserved'] as YamlList).toList(), [1, 2, 3]);
      expect(peers.last['server'], 'two.example');
      expect(peers.last['port'], 51821);
    });

    test('defaults WireGuard remote DNS and resolution like Xray', () {
      final proxy = _proxy(
        _convert({
          'outbounds': [
            {
              'tag': 'wg',
              'protocol': 'wireguard',
              'settings': {
                'secretKey': _wgPrivateKey,
                'address': ['10.0.0.2/32'],
                'peers': [
                  {
                    'publicKey': _wgPublicKey,
                    'endpoint': 'engage.example:2408',
                  },
                ],
              },
            },
          ],
        }),
        'wg',
      );
      expect(proxy['remote-dns-resolve'], isTrue);
      expect((proxy['dns'] as YamlList).toList(), [
        '1.1.1.1',
        '1.0.0.1',
        '2606:4700:4700::1111',
        '2606:4700:4700::1001',
      ]);
    });

    test('normalizes Xray WireGuard hex keys for mihomo', () {
      String hexKey(int fill) => [
        for (var i = 0; i < 32; i++) fill.toRadixString(16).padLeft(2, '0'),
      ].join();
      final proxy = _proxy(
        _convert({
          'outbounds': [
            {
              'tag': 'wg',
              'protocol': 'wireguard',
              'settings': {
                'secretKey': hexKey(1),
                'address': ['10.0.0.2/32'],
                'peers': [
                  {'publicKey': hexKey(2), 'endpoint': 'wg.example:51820'},
                ],
              },
            },
          ],
        }),
        'wg',
      );
      expect(proxy['private-key'], base64.encode(List.filled(32, 1)));
      final peer = (proxy['peers'] as YamlList).single as YamlMap;
      expect(peer['public-key'], base64.encode(List.filled(32, 2)));
    });

    test('converts flat Xray HTTP and SOCKS endpoints', () {
      final doc = _convert({
        'outbounds': [
          {
            'tag': 'upstream-http',
            'protocol': 'http',
            'settings': {
              'address': 'http.example',
              'port': 8080,
              'user': 'user',
              'pass': 'pass',
              'headers': {'X-Edge': 'one'},
            },
          },
          {
            'tag': 'upstream-socks',
            'protocol': 'socks',
            'settings': {
              'address': 'socks.example',
              'port': 1080,
              'user': 'user',
              'pass': 'pass',
            },
          },
        ],
      });
      final http = _proxy(doc, 'upstream-http');
      expect(http['type'], 'http');
      expect(http['server'], 'http.example');
      expect(http['port'], 8080);
      expect(http['username'], 'user');
      expect(http['password'], 'pass');
      expect(http['headers'], {'X-Edge': 'one'});
      final socks = _proxy(doc, 'upstream-socks');
      expect(socks['type'], 'socks5');
      expect(socks['server'], 'socks.example');
      expect(socks['port'], 1080);
      expect(socks['username'], 'user');
      expect(socks['password'], 'pass');
    });

    test('handles negative Xray mux concurrency', () {
      final off = _vless('mux-off', 0);
      _vlessUsers(off).remove('flow');
      off['mux'] = {'enabled': true, 'concurrency': -1};
      expect(
        _proxy(
          _convert({
            'outbounds': [off],
          }),
          'mux-off',
        ).containsKey('mux.cool'),
        isFalse,
      );

      final udpOff = _vless('mux-udp-off', 1);
      _vlessUsers(udpOff).remove('flow');
      udpOff['mux'] = {'enabled': true, 'xudpConcurrency': -1};
      final result = tryConvertXrayConfigValue({
        'outbounds': [udpOff],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'mux-udp-off');
      expect(proxy['mux.cool'], {'enabled': true, 'max-concurrency': 128});
    });

    test('drops a mux.cool block the Core would ignore', () {
      final raw = _vless('bad-mux', 0);
      _vlessUsers(raw).remove('flow');
      raw['mux'] = {
        'enabled': true,
        'concurrency': 'many',
        'xudpProxyUDP443': 'sometimes',
      };
      final result = tryConvertXrayConfigValue({
        'outbounds': [raw, _vless('edge-good', 1)],
      });
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'bad-mux');
      expect(proxy.containsKey('mux.cool'), isFalse);
    });

    test('prefers the REALITY password over a stale public key', () {
      final raw = _vless('edge-a', 0);
      final reality =
          ((raw['streamSettings']! as Map<String, Object?>)['realitySettings']!
                as Map<String, Object?>)
            ..['password'] = _realityKeys[1];
      reality['publicKey'] = _realityKeys[0];
      final proxy = _proxy(
        _convert({
          'outbounds': [raw],
        }),
        'edge-a',
      );
      expect((proxy['reality-opts'] as YamlMap)['public-key'], _realityKeys[1]);
    });

    test('merges xhttp extra headers with the canonical headers', () {
      final raw = _vless('edge-a', 0);
      final stream = raw['streamSettings']! as Map<String, Object?>;
      stream['network'] = 'xhttp';
      stream['xhttpSettings'] = {
        'path': '/x',
        'headers': {'X-Top': '1'},
        'extra': {
          'headers': {'X-Extra': '2'},
        },
      };
      final proxy = _proxy(
        _convert({
          'outbounds': [raw],
        }),
        'edge-a',
      );
      expect((proxy['xhttp-opts'] as YamlMap)['headers'], {
        'X-Extra': '2',
        'X-Top': '1',
      });
    });

    test('keeps canonical xhttp headers when extra carries only xmux', () {
      final raw = _vless('edge-a', 0);
      final stream = raw['streamSettings']! as Map<String, Object?>;
      stream['network'] = 'xhttp';
      stream['xhttpSettings'] = {
        'path': '/x',
        'headers': {'X-Top': '1'},
        'extra': {
          'xmux': {'maxConcurrency': 16},
        },
      };
      final proxy = _proxy(
        _convert({
          'outbounds': [raw],
        }),
        'edge-a',
      );
      final opts = proxy['xhttp-opts'] as YamlMap;
      expect(opts['headers'], {'X-Top': '1'});
      expect((opts['reuse-settings'] as YamlMap)['max-concurrency'], '16');
    });
  });

  group('Remnawave annotations', () {
    test('reads a rule remarks annotation as metadata', () {
      final doc = _convert({
        'outbounds': [_vless('proxy', 0), _direct, _block],
        'routing': {
          'rules': [
            {
              'domain': ['site.example'],
              'outboundTag': 'proxy',
              'remarks': 'Keep this rule',
            },
            {'network': 'tcp,udp', 'outboundTag': 'proxy'},
          ],
        },
      });
      expect(doc['rules'], ['DOMAIN-SUFFIX,site.example,PROXY', 'MATCH,PROXY']);
    });
  });

  group('VMess', () {
    test('maps Xray security none to auto', () {
      final proxy = _proxy(
        _convert({
          'outbounds': [
            {
              'tag': 'vmess',
              'protocol': 'vmess',
              'settings': {
                'vnext': [
                  {
                    'address': 'vm.example',
                    'port': 443,
                    'users': [
                      {'id': _servers[0].$2, 'security': 'none'},
                    ],
                  },
                ],
              },
              'streamSettings': {'network': 'tcp', 'security': 'none'},
            },
          ],
        }),
        'vmess',
      );
      expect(proxy['cipher'], 'auto');
    });
  });

  group('Hysteria 2', () {
    Map<String, Object?> config({
      int version = 2,
      String network = 'hysteria',
      Map<String, Object?>? tls,
      Map<String, Object?>? finalmask,
    }) => {
      'remarks': 'HY2',
      'outbounds': [
        {
          'tag': 'hy2',
          'protocol': 'hysteria',
          'settings': {
            'address': 'hy.example',
            'port': 443,
            'version': version,
          },
          'streamSettings': {
            'network': network,
            'security': 'tls',
            'tlsSettings':
                tls ??
                {
                  'serverName': 'cdn.example',
                  'allowInsecure': true,
                  'alpn': ['h3'],
                  'pinnedPeerCertSha256': 'pin',
                  'verifyPeerCertByName': 'cdn.example',
                },
            'hysteriaSettings': {'version': 2, 'auth': 'secret'},
            'finalmask':
                finalmask ??
                {
                  'quicParams': {
                    'congestion': 'brutal',
                    'brutalUp': '30 mbps',
                    'brutalDown': '100 mbps',
                  },
                },
          },
        },
      ],
    };

    test('maps the Xray Hysteria 2 outbound', () {
      final result = tryConvertXrayConfigValue(config());
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isFalse);
      final proxy = _proxy(loadYaml(result.config) as YamlMap, 'HY2');
      expect(proxy['type'], 'hysteria2');
      expect(proxy['server'], 'hy.example');
      expect(proxy['port'], 443);
      expect(proxy['password'], 'secret');
      expect(proxy['sni'], 'cdn.example');
      expect(proxy['skip-cert-verify'], isTrue);
      expect(proxy['alpn'], ['h3']);
      expect(proxy['fingerprint'], 'pin');
      expect(proxy['name-cert-verify'], 'cdn.example');
      expect(proxy['up'], '30 mbps');
      expect(proxy['down'], '100 mbps');
    });

    test('skips an unsupported Hysteria transport or version', () {
      for (final input in [config(version: 1), config(network: 'tcp')]) {
        final result = tryConvertXrayConfigValue(input);
        expect(result, isNotNull);
        expect(result!.skipped.map((node) => node.kind), contains('hysteria'));
        final skipped = probeUnsupportedXrayConfigValue(input);
        expect(skipped.map((node) => node.kind), contains('hysteria'));
      }
    });

    test('reports the Hysteria TLS fields mihomo cannot express', () {
      final result = tryConvertXrayConfigValue(
        config(
          tls: {
            'serverName': 'cdn.example',
            'fingerprint': 'chrome',
            'certificates': [
              {'certificateFile': '/cert.pem'},
            ],
          },
        ),
      );
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
    });
  });

  group('MASQUE', () {
    Map<String, Object?> config({
      String privateKey = _masquePrivateKey,
      String publicKey = _masquePublicKey,
      int port = 443,
      Map<String, Object?>? tls,
      Map<String, Object?>? settings,
      Map<String, Object?>? finalmask,
    }) => {
      'outbounds': [
        {
          'tag': 'warp',
          'protocol': 'masque',
          'settings': {
            'address': '162.159.198.1',
            'port': port,
            'remoteDNS': ['1.1.1.1'],
          },
          'streamSettings': {
            'network': 'masque',
            'security': 'tls',
            'tlsSettings':
                tls ??
                const {'serverName': 'consumer-masque.cloudflareclient.com'},
            'masqueSettings':
                settings ??
                {
                  'warp': {
                    'privateKey': privateKey,
                    'publicKey': publicKey,
                    'address': [
                      '172.16.0.2',
                      '2606:4700:110:84c0:163a:4914:a0ad:3342',
                    ],
                  },
                },
            'finalmask': ?finalmask,
          },
        },
      ],
    };

    test('maps WARP MASQUE and converts PKCS8 private keys', () {
      final result = tryConvertXrayConfigValue(
        config(privateKey: _masquePkcs8),
      );
      expect(result, isNotNull);
      final proxy = _proxy(loadYaml(result!.config) as YamlMap, 'warp');
      expect(proxy['type'], 'masque');
      expect(proxy['server'], '162.159.198.1');
      expect(proxy['port'], 443);
      expect(proxy['private-key'], _masquePrivateKey);
      expect(proxy['public-key'], _masquePublicKey);
      expect(proxy['ip'], '172.16.0.2');
      expect(proxy['ipv6'], '2606:4700:110:84c0:163a:4914:a0ad:3342');
      expect(proxy['uri'], 'https://cloudflareaccess.com/');
      expect(proxy['sni'], 'consumer-masque.cloudflareclient.com');
      expect((proxy['dns'] as YamlList).toList(), ['1.1.1.1']);
      expect(proxy['remote-dns-resolve'], isTrue);
      expect((result as LossyConversion).hasOtherLosses, isFalse);
    });

    test('accepts a PEM public key and maps h2 ALPN', () {
      final result = tryConvertXrayConfigValue(
        config(
          publicKey: _masquePublicPem,
          tls: const {
            'serverName': 'edge.example',
            'alpn': ['h2'],
          },
        ),
      );
      expect(result, isNotNull);
      final proxy = _proxy(loadYaml(result!.config) as YamlMap, 'warp');
      expect(proxy['public-key'], _masquePublicKey);
      expect(proxy['network'], 'h2');
      expect(proxy['sni'], 'edge.example');
    });

    test('accepts the Xray method alias', () {
      final input = config();
      final outbound =
          (input['outbounds']! as List).single as Map<String, Object?>;
      final stream = outbound['streamSettings']! as Map<String, Object?>;
      stream['method'] = stream.remove('network');
      final proxy = _proxy(_convert(input), 'warp');
      expect(proxy['type'], 'masque');
    });

    test('maps generic MASQUE with server-assigned addresses and headers', () {
      final result = tryConvertXrayConfigValue(
        config(
          settings: const {
            'host': 'edge.example',
            'path': '/.well-known/masque/ip/{target}/{ipproto}/',
            'headers': {'Authorization': 'Basic dTpw', 'X-Token': 'token'},
          },
          tls: const {
            'serverName': 'edge.example',
            'alpn': ['h2'],
          },
        ),
      );
      expect(result, isNotNull);
      final proxy = _proxy(loadYaml(result!.config) as YamlMap, 'warp');
      expect(proxy['type'], 'masque');
      expect(proxy.containsKey('private-key'), isFalse);
      expect(proxy.containsKey('public-key'), isFalse);
      expect(proxy.containsKey('ip'), isFalse);
      expect(
        proxy['uri'],
        'https://edge.example/.well-known/masque/ip/%2A/%2A/',
      );
      expect(proxy['network'], 'h2');
      expect(proxy['sni'], 'edge.example');
      expect(proxy['headers'], {
        'Authorization': 'Basic dTpw',
        'X-Token': 'token',
      });
      expect((result as LossyConversion).hasOtherLosses, isFalse);
    });

    test('maps generic MASQUE user and pass to a Basic header', () {
      final result = tryConvertXrayConfigValue(
        config(
          settings: const {'user': 'u', 'pass': 'p', 'path': '/tunnel'},
          tls: const {'serverName': 'edge.example'},
        ),
      );
      expect(result, isNotNull);
      final proxy = _proxy(loadYaml(result!.config) as YamlMap, 'warp');
      expect(proxy['headers'], {'Authorization': 'Basic dTpw'});
      expect(proxy['uri'], 'https://edge.example/tunnel');
    });

    test('maps a custom MASQUE authority and path', () {
      final result = tryConvertXrayConfigValue(
        config(
          tls: const {},
          settings: const {
            'host': 'edge.example',
            'path': '/tunnel',
            'warp': {
              'privateKey': _masquePrivateKey,
              'publicKey': _masquePublicKey,
              'address': ['172.16.0.2'],
            },
          },
        ),
      );
      expect(result, isNotNull);
      final proxy = _proxy(loadYaml(result!.config) as YamlMap, 'warp');
      expect(proxy['uri'], 'https://edge.example/tunnel');
      expect(proxy['sni'], 'edge.example');
    });

    test('keeps an explicit host without appending the dial port', () {
      final result = tryConvertXrayConfigValue(
        config(
          port: 8443,
          tls: const {},
          settings: const {
            'host': 'edge.example',
            'path': '/tunnel',
            'warp': {
              'privateKey': _masquePrivateKey,
              'publicKey': _masquePublicKey,
              'address': ['172.16.0.2'],
            },
          },
        ),
      );
      expect(result, isNotNull);
      final proxy = _proxy(loadYaml(result!.config) as YamlMap, 'warp');
      expect(proxy['port'], 8443);
      expect(proxy['uri'], 'https://edge.example/tunnel');
    });

    test('keeps a bracketed IPv6 host with its own port', () {
      final result = tryConvertXrayConfigValue(
        config(
          port: 8443,
          tls: const {},
          settings: const {
            'host': '[2001:db8::1]:8443',
            'path': '/tunnel',
            'warp': {
              'privateKey': _masquePrivateKey,
              'publicKey': _masquePublicKey,
              'address': ['172.16.0.2'],
            },
          },
        ),
      );
      expect(result, isNotNull);
      final proxy = _proxy(loadYaml(result!.config) as YamlMap, 'warp');
      expect(proxy['uri'], 'https://[2001:db8::1]:8443/tunnel');
    });

    test('reports MASQUE settings mihomo cannot express', () {
      final result = tryConvertXrayConfigValue(
        config(
          finalmask: const {
            'quicParams': {'congestion': 'brutal', 'maxIdleTimeout': 30},
          },
        ),
      );
      expect(result, isNotNull);
      expect((result! as LossyConversion).hasOtherLosses, isTrue);
    });

    test('skips WARP MASQUE without addresses or with unsupported auth', () {
      for (final input in [
        config(privateKey: 'not-a-key'),
        config(
          settings: const {
            'warp': {
              'privateKey': _masquePrivateKey,
              'publicKey': _masquePublicKey,
              'address': ['not-an-ip'],
            },
          },
        ),
        config(
          settings: const {
            'warp': {
              'privateKey': _masquePrivateKey,
              'publicKey': _masquePublicKey,
              'address': ['172.16.0.2/33'],
            },
          },
        ),
        config(
          settings: const {
            'warp': {
              'privateKey': _masquePrivateKey,
              'publicKey': _masquePublicKey,
              'address': ['172.16.0.2'],
            },
            'user': 'u',
          },
        ),
      ]) {
        final result = tryConvertXrayConfigValue(input);
        expect(result, isNotNull);
        expect(result!.skipped, isNotEmpty);
        final skipped = probeUnsupportedXrayConfigValue(input);
        expect(skipped, isNotEmpty);
        expect(skipped.first.reason.name, 'transport');
      }
    });

    test('skips reserved generic MASQUE headers', () {
      final input = config(
        settings: const {
          'headers': {'Host': 'edge.example'},
        },
        tls: const {'serverName': 'edge.example'},
      );
      final result = tryConvertXrayConfigValue(input);
      expect(result, isNotNull);
      expect(result!.skipped.single.kind, 'masque-auth');
    });

    test('skips MASQUE when certificate verification changes', () {
      final input = config(
        tls: const {
          'serverName': 'edge.example',
          'pinnedPeerCertSha256': 'pin',
        },
      );
      final result = tryConvertXrayConfigValue(input);
      expect(result, isNotNull);
      expect(result!.skipped.single.kind, 'masque-tls');
    });

    test('percent-encodes wildcard URI template values', () {
      for (final path in const [
        '/.well-known/masque/ip/{target}/{ipproto}/',
        '/.well-known/masque/ip/*/*/',
        '/masque?target={target}&ipproto={ipproto}',
      ]) {
        final result = tryConvertXrayConfigValue(
          config(
            settings: {'path': path},
            tls: const {'serverName': 'edge.example'},
          ),
        );
        expect(result, isNotNull, reason: path);
        final proxy = _proxy(loadYaml(result!.config) as YamlMap, 'warp');
        expect(proxy['uri'], contains('%2A'), reason: path);
        expect(proxy['uri'], isNot(contains('/*')), reason: path);
      }
    });

    test('uses the RFC default path for generic MASQUE', () {
      final result = tryConvertXrayConfigValue(
        config(settings: const {}, tls: const {'serverName': 'edge.example'}),
      );
      expect(result, isNotNull);
      final proxy = _proxy(loadYaml(result!.config) as YamlMap, 'warp');
      expect(
        proxy['uri'],
        'https://edge.example/.well-known/masque/ip/%2A/%2A/',
      );
    });

    test('skips malformed MASQUE paths and authorities', () {
      for (final settings in const [
        {'path': '/tunnel#fragment'},
        {'path': '/tunnel with space'},
        {'path': '/tunnel{unknown}'},
        {'host': 'edge.example/path'},
        {'host': 'edge.example@evil.example'},
        {'host': 'edge.example:bad'},
        {'host': 'edge.example?x'},
      ]) {
        final input = config(
          settings: settings,
          tls: const {'serverName': 'edge.example'},
        );
        final result = tryConvertXrayConfigValue(input);
        expect(result, isNotNull, reason: '$settings');
        expect(result!.skipped, isNotEmpty, reason: '$settings');
      }
    });

    test('skips reserved and hop-by-hop MASQUE headers', () {
      for (final name in const [
        'Connection',
        'Proxy-Connection',
        'Keep-Alive',
        'Transfer-Encoding',
        'Upgrade',
        'TE',
        'Trailer',
        'Content-Length',
        ':protocol',
      ]) {
        final input = config(
          settings: {
            'headers': {name: 'value'},
          },
          tls: const {'serverName': 'edge.example'},
        );
        final result = tryConvertXrayConfigValue(input);
        expect(result, isNotNull, reason: name);
        expect(result!.skipped.single.kind, 'masque-auth', reason: name);
      }
    });

    test('skips TLS policy and unsupported ALPN changes', () {
      for (final tls in const [
        {'serverName': 'edge.example', 'disableSystemRoot': true},
        {'serverName': 'edge.example', 'minVersion': '1.2'},
        {'serverName': 'edge.example', 'maxVersion': '1.2'},
        {
          'serverName': 'edge.example',
          'cipherSuites': ['TLS_AES_128_GCM_SHA256'],
        },
        {
          'serverName': 'edge.example',
          'alpn': ['http/1.1'],
        },
      ]) {
        final input = config(settings: const {}, tls: tls);
        final result = tryConvertXrayConfigValue(input);
        expect(result, isNotNull, reason: '$tls');
        expect(result!.skipped.single.kind, 'masque-tls', reason: '$tls');
      }
    });
  });

  group('large Xray subscriptions', () {
    test('keeps duplicate remarks unique without quadratic allocation', () {
      final configs = [
        for (var i = 0; i < 2000; i++)
          {
            'remarks': 'Same',
            'outbounds': [
              _vless('proxy', 0)
                ..['settings'] = {
                  'vnext': [
                    {
                      'address': 'node$i.example',
                      'port': 443,
                      'users': [
                        {'id': _servers[0].$2, 'encryption': 'none'},
                      ],
                    },
                  ],
                },
            ],
          },
      ];
      final result = tryConvertXrayConfigValue(configs);
      expect(result, isNotNull);
      final doc = loadYaml(result!.config) as YamlMap;
      final names = (doc['proxies'] as YamlList)
          .cast<YamlMap>()
          .map((proxy) => proxy['name'])
          .toList();
      expect(names, hasLength(2000));
      expect(names.toSet(), hasLength(2000));
      expect(names.first, 'Same');
      expect(names.last, 'Same 2000');
    });
  });
}

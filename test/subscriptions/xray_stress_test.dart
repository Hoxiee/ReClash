import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rainclash/subscriptions/imports/config/xray_config.dart';
import 'package:rainclash/subscriptions/imports/import.dart';
import 'package:yaml/yaml.dart';

Map<String, Object?> _vless(String tag, String server) => {
  'tag': tag,
  'protocol': 'vless',
  'settings': {
    'vnext': [
      {
        'address': server,
        'port': 443,
        'users': [
          {'id': '11111111-1111-4111-8111-111111111111', 'encryption': 'none'},
        ],
      },
    ],
  },
  'streamSettings': {'network': 'tcp', 'security': 'none'},
};

Map<String, Object?> _arrayConfig(String remarks, String server) => {
  'remarks': remarks,
  'outbounds': [
    _vless('proxy', server),
    {'tag': 'direct', 'protocol': 'freedom'},
  ],
  'routing': {
    'rules': [
      {'network': 'tcp,udp', 'outboundTag': 'proxy'},
    ],
  },
};

Uint8List _bytes(Object value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));

void main() {
  group('Xray stress corpus', () {
    test('converts 10k nodes and keeps unique names', () {
      final input = [
        for (var i = 0; i < 10000; i++) _arrayConfig('Node $i', 'n$i.example'),
      ];
      final result = tryConvertXrayConfigValue(input);
      expect(result, isNotNull);
      final doc = loadYaml(result!.config) as YamlMap;
      final proxies = (doc['proxies'] as YamlList).cast<YamlMap>();
      expect(proxies, hasLength(10000));
      expect(proxies.map((proxy) => proxy['name']).toSet(), hasLength(10000));
    });

    test('converts 10k duplicate remarks without losing nodes', () {
      final input = [
        for (var i = 0; i < 10000; i++) _arrayConfig('Same', 'd$i.example'),
      ];
      final result = tryConvertXrayConfigValue(input);
      expect(result, isNotNull);
      final doc = loadYaml(result!.config) as YamlMap;
      final names = (doc['proxies'] as YamlList)
          .cast<YamlMap>()
          .map((proxy) => proxy['name'])
          .toList();
      expect(names, hasLength(10000));
      expect(names.toSet(), hasLength(10000));
      expect(names.last, 'Same 10000');
    });

    test('converts a 20k-domain rule into a valid config', () {
      final config = {
        'remarks': 'Domains',
        'outbounds': [
          _vless('proxy', 'proxy.example'),
          {'tag': 'direct', 'protocol': 'freedom'},
        ],
        'routing': {
          'rules': [
            {
              'domain': [for (var i = 0; i < 20000; i++) 'site$i.example'],
              'outboundTag': 'proxy',
            },
          ],
        },
      };
      final input = _bytes([config]);
      final result = convertSubscriptionImport(input);
      expect(result.format, SubscriptionFormat.xray);
      expect(result.summary.nodes, 1);
      final doc = loadYaml(utf8.decode(result.bytes)) as YamlMap;
      expect(
        (doc['rules'] as YamlList).where((rule) => rule != 'MATCH,PROXY'),
        hasLength(20000),
      );
    });

    test('rejects a config above the node limit', () {
      final outbounds = [
        for (var i = 0; i <= maxSubscriptionImportNodes; i++)
          _vless('proxy-$i', 'n$i.example'),
      ];
      expect(
        () => convertSubscriptionImport(
          _bytes([
            {'remarks': 'Too many', 'outbounds': outbounds},
          ]),
        ),
        throwsA(isA<SubscriptionImportException>()),
      );
    });

    test('rejects a config above the value limit without a stack trace', () {
      final outbounds = [
        for (var i = 0; i < 30000; i++)
          {
            'tag': 'p$i',
            'protocol': 'vless',
            'settings': {
              'vnext': [
                {
                  'address': 'n$i.example',
                  'port': 443,
                  'users': [
                    {
                      'id': '11111111-1111-4111-8111-111111111111',
                      'encryption': 'none',
                    },
                  ],
                },
              ],
            },
            'streamSettings': {'network': 'tcp', 'security': 'none'},
          },
      ];
      expect(
        () => convertSubscriptionImport(
          _bytes([
            {'remarks': 'Wide', 'outbounds': outbounds},
          ]),
        ),
        throwsA(isA<SubscriptionImportException>()),
      );
    });
  });
}

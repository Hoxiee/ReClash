import 'dart:convert';

import 'package:rainclash/common/constant.dart';
import 'package:rainclash/common/ip_sources.dart';
import 'package:rainclash/common/service_probe.dart';
import 'package:rainclash/core/controller.dart';
import 'package:rainclash/core/interface.dart';
import 'package:rainclash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

void main() {
  setUpAll(() {
    registerFallbackValue(const ServiceCheckParams(timeout: 0));
    registerFallbackValue(const OutboundIpParams(timeout: 0));
  });

  late _MockCore core;
  late CoreController controller;

  setUp(() {
    core = _MockCore();
    controller = CoreController.scoped(core);
  });

  group('ServiceProbeStatus', () {
    test('maps every status the Core can report', () {
      for (final status in ServiceProbeStatus.values) {
        expect(ServiceProbeStatus.byId(status.id), status);
      }
    });

    test('an unknown status reads as a failure rather than throwing', () {
      expect(ServiceProbeStatus.byId('brand-new'), ServiceProbeStatus.failed);
    });
  });

  group('ServiceTarget', () {
    test('ids are unique', () {
      final ids = ServiceTarget.values.map((target) => target.id).toSet();
      expect(ids, hasLength(ServiceTarget.values.length));
    });

    test('includes all requested public services', () {
      expect(
        [
          'telegram',
          'sberbank',
          'gosuslugi',
          'vk',
          'kinopoisk',
          'yandex',
        ].map(ServiceTarget.byId),
        [
          ServiceTarget.telegram,
          ServiceTarget.sberbank,
          ServiceTarget.gosuslugi,
          ServiceTarget.vk,
          ServiceTarget.kinopoisk,
          ServiceTarget.yandex,
        ],
      );
    });

    test('resolves an id back to its target', () {
      expect(ServiceTarget.byId('disney-plus'), ServiceTarget.disneyPlus);
      expect(ServiceTarget.byId('nope'), isNull);
    });
  });

  group('orderServiceTargets', () {
    test('an empty order keeps the declared one', () {
      expect(orderServiceTargets(const []), ServiceTarget.values);
    });

    test('drops unknown and repeated ids and appends the missing', () {
      final ordered = orderServiceTargets(const [
        'netflix',
        'retired',
        'google',
        'netflix',
      ]);

      expect(ordered.take(2), [ServiceTarget.netflix, ServiceTarget.google]);
      expect(ordered.skip(2), [
        for (final target in ServiceTarget.values)
          if (target != ServiceTarget.netflix && target != ServiceTarget.google)
            target,
      ]);
    });
  });

  group('defaultServiceTargetsForRegion', () {
    test('returns every service until a region is explicitly selected', () {
      expect(defaultServiceTargetsForRegion(null), ServiceTarget.values);
      expect(defaultServiceTargetsForRegion(' US '), ServiceTarget.values);
      expect(defaultServiceTargetsForRegion(''), ServiceTarget.values);
    });

    test('uses the country profile services available in this app', () {
      expect(defaultServiceTargetsForRegion('RU'), [
        ServiceTarget.youtube,
        ServiceTarget.discord,
        ServiceTarget.chatgpt,
        ServiceTarget.claude,
      ]);
      expect(defaultServiceTargetsForRegion('CN'), [
        ServiceTarget.google,
        ServiceTarget.youtube,
        ServiceTarget.chatgpt,
        ServiceTarget.claude,
        ServiceTarget.bilibili,
      ]);
      expect(defaultServiceTargetsForRegion('OTHER'), [
        ServiceTarget.google,
        ServiceTarget.youtube,
        ServiceTarget.chatgpt,
        ServiceTarget.claude,
        ServiceTarget.netflix,
      ]);
    });
  });

  group('enabledServiceTargetsForRegion', () {
    test('uses regional defaults while retaining explicit user choices', () {
      expect(
        enabledServiceTargetsForRegion(
          regionCode: 'RU',
          order: const ['netflix', 'youtube'],
          enabled: const {'netflix'},
          disabled: const {'youtube'},
        ),
        [
          ServiceTarget.netflix,
          ServiceTarget.chatgpt,
          ServiceTarget.claude,
          ServiceTarget.discord,
        ],
      );
    });

    test(
      'retains services the user explicitly enabled outside the defaults',
      () {
        final enabled = enabledServiceTargetsForRegion(
          regionCode: 'CN',
          order: const [],
          enabled: const {'discord'},
          disabled: const {},
        );
        expect(enabled, contains(ServiceTarget.discord));
      },
    );

    test('keeps the existing all-services default when region is unset', () {
      expect(
        enabledServiceTargetsForRegion(
          regionCode: null,
          order: const [],
          enabled: const <String>{},
          disabled: const {'netflix'},
        ),
        ServiceTarget.values.where((target) => target != ServiceTarget.netflix),
      );
    });
  });

  group('ServiceCheck.of', () {
    test('carries the region, node and check time across', () {
      final check = ServiceCheck.of(
        const ServiceCheckItem(
          name: 'netflix',
          status: 'originals-only',
          region: 'JP',
          delay: 87,
          chains: ['JP-02', 'auto'],
          checkedAt: 1700000000000,
          coreEpoch: 7,
          routeVersion: 42,
          hits: [RouteHit(host: 'www.netflix.com:443', exit: 'JP-02')],
        ),
      );

      expect(check.status, ServiceProbeStatus.originalsOnly);
      expect(check.region, 'JP');
      expect(check.delay, 87);
      expect(check.node, 'JP-02');
      expect(check.chains, ['JP-02', 'auto']);
      expect(check.coreEpoch, 7);
      expect(check.routeVersion, 42);
      expect(check.hits, const [
        RouteHit(host: 'www.netflix.com:443', exit: 'JP-02'),
      ]);
      expect(
        check.checkedAt,
        DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
    });

    test('drops the placeholders the Core sends for absent values', () {
      final check = ServiceCheck.of(
        const ServiceCheckItem(name: 'google', status: 'failed'),
      );

      expect(check.status, ServiceProbeStatus.failed);
      expect(check.delay, isNull);
      expect(check.region, isNull);
      expect(check.node, isNull);
      expect(check.checkedAt, isNull);
    });
  });

  group('checkServices', () {
    test(
      'asks the Core for the named targets and keys the answers back',
      () async {
        late ServiceCheckParams sent;
        when(() => core.serviceCheck(any())).thenAnswer((invocation) async {
          sent = invocation.positionalArguments.single as ServiceCheckParams;
          return const [
            ServiceCheckItem(name: 'claude', status: 'available', delay: 40),
            ServiceCheckItem(name: 'gemini', status: 'unsupported-region'),
          ];
        });

        final checks = await checkServices(
          controller,
          proxyName: 'HK-01',
          targets: const [ServiceTarget.claude, ServiceTarget.gemini],
        );

        expect(sent.proxyName, 'HK-01');
        expect(sent.names, ['claude', 'gemini']);
        expect(sent.timeout, probeTimeoutDuration.inMilliseconds);
        expect(
          checks[ServiceTarget.claude]?.status,
          ServiceProbeStatus.available,
        );
        expect(
          checks[ServiceTarget.gemini]?.status,
          ServiceProbeStatus.unsupportedRegion,
        );
      },
    );

    test('an empty target list asks for every service', () async {
      late ServiceCheckParams sent;
      when(() => core.serviceCheck(any())).thenAnswer((invocation) async {
        sent = invocation.positionalArguments.single as ServiceCheckParams;
        return const [];
      });

      await checkServices(controller);

      expect(sent.names, isEmpty);
      expect(sent.proxyName, isEmpty);
    });

    test('skips a name this build does not know', () async {
      when(() => core.serviceCheck(any())).thenAnswer(
        (_) async => const [
          ServiceCheckItem(name: 'someday-tv', status: 'available'),
          ServiceCheckItem(name: 'spotify', status: 'available'),
        ],
      );

      final checks = await checkServices(controller);

      expect(checks.keys, [ServiceTarget.spotify]);
    });
  });

  group('lookupOutboundIp', () {
    test('hands the Core every source and parses the one that won', () async {
      late OutboundIpParams sent;
      when(() => core.outboundIp(any())).thenAnswer((invocation) async {
        sent = invocation.positionalArguments.single as OutboundIpParams;
        return const OutboundIpResult(
          url: 'https://www.cloudflare.com/cdn-cgi/trace',
          body: 'fl=1\nip=203.0.113.7\nloc=US\n',
        );
      });

      final ipInfo = parseOutboundIp(
        await lookupOutboundIp(controller, 'HK-01'),
      );

      expect(sent.urls, [
        for (final source in IpSource.values) ?source.echoUrl,
      ]);
      expect(sent.proxyName, 'HK-01');
      expect(sent.timeout, outboundIpTimeoutDuration.inMilliseconds);
      expect(ipInfo, const IpInfo(ip: '203.0.113.7', countryCode: 'US'));
    });

    test('parses whichever source answered, not just the first', () async {
      when(() => core.outboundIp(any())).thenAnswer(
        (_) async => OutboundIpResult(
          url: 'https://api.country.is',
          body: jsonEncode({'ip': '198.51.100.4', 'country': 'DE'}),
        ),
      );

      final ipInfo = parseOutboundIp(
        await lookupOutboundIp(controller, 'DE-01'),
      );

      expect(ipInfo, const IpInfo(ip: '198.51.100.4', countryCode: 'DE'));
    });

    test('asks only the given sources, in their order', () async {
      late OutboundIpParams sent;
      when(() => core.outboundIp(any())).thenAnswer((invocation) async {
        sent = invocation.positionalArguments.single as OutboundIpParams;
        return OutboundIpResult(
          url: IpSource.ipApiCom.echoUrl!,
          body: jsonEncode({
            'status': 'success',
            'countryCode': 'NL',
            'query': '192.0.2.8',
          }),
        );
      });

      final ipInfo = parseOutboundIp(
        await lookupOutboundIp(
          controller,
          'NL-01',
          sources: const [IpSource.seeIp, IpSource.ipLocate, IpSource.ipApiCom],
        ),
      );

      expect(sent.urls, [IpSource.seeIp.echoUrl, IpSource.ipApiCom.echoUrl]);
      expect(ipInfo, const IpInfo(ip: '192.0.2.8', countryCode: 'NL'));
    });

    test('reads the seeip.org answer', () {
      final ipInfo = parseOutboundIp(
        OutboundIpResult(
          url: IpSource.seeIp.echoUrl!,
          body: jsonEncode({'ip': '192.0.2.9', 'country_code': 'BE'}),
        ),
      );

      expect(ipInfo, const IpInfo(ip: '192.0.2.9', countryCode: 'BE'));
    });

    test('gives up on an error, an empty body or an unparseable one', () async {
      final answers = <OutboundIpResult?>[
        const OutboundIpResult(error: 'timeout'),
        const OutboundIpResult(url: 'https://api.country.is'),
        const OutboundIpResult(url: 'https://api.country.is', body: 'garbage'),
        const OutboundIpResult(
          url: 'https://unknown.example',
          body: 'ip=1.2.3.4',
        ),
        null,
      ];
      when(
        () => core.outboundIp(any()),
      ).thenAnswer((_) async => answers.removeAt(0));

      for (var attempt = 0; attempt < 5; attempt++) {
        expect(
          parseOutboundIp(await lookupOutboundIp(controller, 'HK-01')),
          isNull,
        );
      }
    });
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:rainclash/subscriptions/protocol/registry.dart';
import 'package:rainclash/core/event.dart';
import 'package:rainclash/core/desktop/model.dart';
import 'package:rainclash/core/interface.dart';
import 'package:rainclash/core/method.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingCoreHandler extends CoreHandlerInterface {
  final Map<CoreMethod, Object?> calls = {};

  @override
  Future<CoreLifecycleResult> start() async => const CoreLifecycleResult(
    revision: 1,
    outcome: CoreLifecycleOutcome.applied,
  );

  @override
  Future<CoreLifecycleResult> restart() => start();

  @override
  Future<CoreLifecycleResult> stop() => start();

  @override
  Future<CoreLifecycleResult> close() => start();

  @override
  Future<T?> invokeMethod<T>({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
  }) async {
    calls[method] = arguments;
    final result = switch (method) {
      CoreMethod.initClash || CoreMethod.setOnDemandPaused => true as T,
      CoreMethod.getCoreInfo => {
        'version': '1.19.31-2-gf77b7475',
        'rainCoreVersion': 'v1.19.34-rain.2',
        'mihomoVersion': 'v1.19.34',
        'goVersion': 'go1.27.0',
        'platform': 'linux',
        'architecture': 'amd64',
        'buildTime': '2026-10-02T08:05:06.123Z',
        'tags': ['with_gvisor'],
        'workingDirectory': '/home/rainclash/.config',
        'executablePath': '/usr/bin/RainClashCore',
        'tunActive': false,
        'extensionProtocol': [1],
      },
      CoreMethod.getTraffic ||
      CoreMethod.getTotalTraffic => {'up': 12, 'down': 34},
      CoreMethod.asyncTestDelay => {
        'name': 'DIRECT',
        'url': 'https://example.com',
        'value': 42,
      },
      CoreMethod.probe => {
        'status-code': 204,
        'delay': 17,
        'body': '',
        'url': 'https://example.com/',
        'chains': ['DIRECT'],
        'rule': 'Match',
        'rule-payload': '',
        'core-epoch': 2,
        'route-version': 7,
        'hits': [
          {'host': 'example.com', 'proxy': 'DIRECT', 'exit': 'DIRECT'},
        ],
      },
      CoreMethod.getConnections => {
        'connections': [
          {
            'id': 'connection-1',
            'metadata': {'network': 'tcp'},
            'upload': 0,
            'download': 0,
            'start': '2024-01-01',
            'chains': ['DIRECT'],
            'rule': 'DIRECT',
            'rulePayload': '',
          },
        ],
      },
      CoreMethod.getExternalProviders => [
        {
          'name': 'provider-1',
          'type': 'Proxy',
          'count': 1,
          'vehicle-type': 'HTTP',
          'update-at': '2024-01-01T00:00:00.000Z',
        },
      ],
      CoreMethod.getExternalProvider => {
        'name': 'provider-1',
        'type': 'Proxy',
        'count': 1,
        'vehicle-type': 'HTTP',
        'update-at': '2024-01-01T00:00:00.000Z',
      },
      CoreMethod.getConfig => {
        'mode': 'rule',
        'rule': ['MATCH,DIRECT'],
      },
      CoreMethod.getProfileOutbounds => {
        'proxies': [
          {'name': 'a', 'type': 'ss'},
        ],
        'proxy-groups': <Object>[],
      },
      CoreMethod.getProxyDefinition when arguments == 'a' => {
        'name': 'a',
        'type': 'ss',
        'plugin-opts': {'mode': 'websocket'},
      },
      CoreMethod.getProxyDefinition => null,
      CoreMethod.getChainReport => [
        {
          'id': 7,
          'group': 'A → B',
          'status': 'broken',
          'issues': [
            {
              'hop': 0,
              'code': 'missingHop',
              'fingerprint': {'type': 'vless', 'server': 'a.test', 'port': 443},
              'suggest': ['A2'],
            },
            {'hop': -1, 'code': 'fromTheFuture'},
          ],
          'members': {
            'A → B ⟶ B': {'leaf': 'B', 'server': 'b.test', 'port': 8443},
          },
          'udp': 'lost',
          'target': 'Proxy',
        },
      ],
      CoreMethod.inspectChain => {
        'issues': <Object>[],
        'leaves': ['B'],
        'udp': [true, false],
        'blocked': {'Proxy': 'loop', 'C': 'somethingNew'},
      },
      CoreMethod.buildProfile => '/home/responses/1.yaml',
      CoreMethod.getProfileBase => {
        'config': {'mode': 'rule', 'rule': null},
        'digest': 'abc',
        'match-rules': ['MATCH,DIRECT'],
        'proxies': 2,
        'proxy-groups': 1,
        'rules': 3,
      },
      CoreMethod.getMemoryStats => {
        'rss': 2048,
        'heapInuse': 1024,
        'heapIdle': 256,
        'stackInuse': 64,
        'runtimeOther': 32,
      },
      CoreMethod.changeProxy => {'message': '', 'changed': true},
      CoreMethod.compileRuleSet => {'behavior': 'ipcidr', 'format': 'text'},
      CoreMethod.fetchSubscription => {
        'status': 200,
        'headers': {
          'x-test': ['ok'],
        },
        'bodyBase64': base64.encode(utf8.encode('profile bytes')),
        'finalUrl': 'https://example.com/profile',
        'protected': false,
        'bypassed': false,
      },
      CoreMethod.cancelSubscriptionFetch => true,
      CoreMethod.getConnectionCount => 3,
      CoreMethod.validateFilters => ['', 'missing closing )'],
      CoreMethod.watchRoute => {'core-epoch': 1, 'route-version': 0},
      CoreMethod.checkRoutes => {
        'core-epoch': 1,
        'route-version': 3,
        'held': [true, false],
      },
      _ => '',
    };
    return result as T?;
  }
}

class _FailingConfigCoreHandler extends _RecordingCoreHandler {
  @override
  Future<T?> invokeMethod<T>({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
  }) async {
    if (method == CoreMethod.getConfig) {
      throw const CoreMethodException(
        code: 'core_error',
        message: 'config not found',
        details: {'path': '/missing.yaml'},
      );
    }
    return super.invokeMethod(
      method: method,
      arguments: arguments,
      timeout: timeout,
    );
  }
}

class _EmptyConfigCoreHandler extends _RecordingCoreHandler {
  @override
  Future<T?> invokeMethod<T>({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
  }) async {
    if (method == CoreMethod.getConfig) {
      return null;
    }
    return super.invokeMethod(
      method: method,
      arguments: arguments,
      timeout: timeout,
    );
  }
}

void main() {
  test('on-demand sends structured pause and full-stop flags', () async {
    final handler = _RecordingCoreHandler();
    expect(await handler.setOnDemandPaused(true, fullStop: false), isTrue);
    expect(handler.calls[CoreMethod.setOnDemandPaused], {
      'paused': true,
      'fullStop': false,
    });
    expect(await handler.setOnDemandPaused(false, fullStop: true), isTrue);
    expect(handler.calls[CoreMethod.setOnDemandPaused], {
      'paused': false,
      'fullStop': true,
    });
  });

  test('method call keeps structured arguments', () async {
    final fixture =
        json.decode(
              await File('test/fixtures/core_protocol.json').readAsString(),
            )
            as Map<String, dynamic>;
    final call = CoreMethodCall.fromJson(
      Map<String, Object?>.from(fixture['methodCall'] as Map),
    );

    expect(call.method, CoreMethod.updateConfig);
    expect(call.arguments, isA<Map<String, dynamic>>());
    expect((call.arguments as Map)['mixed-port'], 7890);
    expect(call.toJson(), containsPair('arguments', call.arguments));
    expect(call.toJson(), isNot(contains('data')));
  });

  test('CoreInfo matches the shared wire fixture', () async {
    final fixture =
        json.decode(await File('test/fixtures/core_info.json').readAsString())
            as Map<String, dynamic>;
    final info = CoreInfo.fromJson(Map<String, Object?>.from(fixture));
    final handler = _RecordingCoreHandler();

    expect(info.toJson(), fixture);
    expect(await handler.getCoreInfo(), info);
    expect(handler.calls.keys, contains(CoreMethod.getCoreInfo));
  });

  test('core interface sends structured request parameters', () async {
    final handler = _RecordingCoreHandler();

    await handler.init(
      const InitParams(homeDir: '/tmp/rainclash', version: 35),
    );
    await handler.setupConfig(
      const SetupParams(selectedMap: {'GLOBAL': 'DIRECT'}, testUrl: 'test'),
    );
    final switched = await handler.changeProxy(
      const ChangeProxyParams(groupName: 'GLOBAL', proxyName: 'DIRECT'),
    );
    expect(switched, const ChangeProxyResult(changed: true));
    final route = await handler.watchRoute(true);
    expect(route, const RouteSnapshot(coreEpoch: 1));
    expect(handler.calls[CoreMethod.watchRoute], isTrue);
    final check = await handler.checkRoutes(
      const CheckRoutesParams(
        routes: [
          [RouteHit(host: 'example.com:443', proxy: 'DIRECT', exit: 'x')],
          [],
        ],
      ),
    );
    expect(
      check,
      const RouteCheck(coreEpoch: 1, routeVersion: 3, held: [true, false]),
    );
    expect(jsonDecode(jsonEncode(handler.calls[CoreMethod.checkRoutes])), {
      'routes': [
        [
          {'host': 'example.com:443', 'proxy': 'DIRECT', 'exit': 'x'},
        ],
        <Object?>[],
      ],
    });
    await handler.sideLoadExternalProvider(providerName: 'provider', data: 'x');
    await handler.asyncTestDelay(
      'https://example.com',
      'DIRECT',
      const Duration(seconds: 8),
    );
    await handler.probe(
      const ProbeParams(
        url: 'https://example.com',
        proxyName: 'DIRECT',
        timeout: 1000,
        maxBody: 64,
      ),
    );
    await handler.clearEffect(42);

    for (final method in [
      CoreMethod.initClash,
      CoreMethod.setupConfig,
      CoreMethod.changeProxy,
      CoreMethod.sideLoadExternalProvider,
      CoreMethod.asyncTestDelay,
      CoreMethod.probe,
    ]) {
      expect(handler.calls[method], isA<Map>());
    }
    expect(handler.calls[CoreMethod.probe], {
      'url': 'https://example.com',
      'proxy-name': 'DIRECT',
      'headers': <String, String>{},
      'timeout': 1000,
      'max-body': 64,
    });
    expect(handler.calls[CoreMethod.clearEffect], 42);
  });

  test('validateFilters sends the filters and reads one error each', () async {
    final handler = _RecordingCoreHandler();

    final errors = await handler.validateFilters(['hk`jp', '(hk']);

    expect(handler.calls[CoreMethod.validateFilters], ['hk`jp', '(hk']);
    expect(errors, ['', 'missing closing )']);
  });

  test('dumpRuleSet sends the rule set path', () async {
    final handler = _RecordingCoreHandler();

    await handler.dumpRuleSet('/rules.mrs');

    expect(handler.calls[CoreMethod.dumpRuleSet], '/rules.mrs');
  });

  test('decryptConfig sends the path and the age key', () async {
    final handler = _RecordingCoreHandler();

    await handler.decryptConfig('/profile.yaml', 'AGE-SECRET-KEY-1A');

    expect(handler.calls[CoreMethod.decryptConfig], {
      'path': '/profile.yaml',
      'age-secret-key': 'AGE-SECRET-KEY-1A',
    });
  });

  test(
    'subscription fetch encodes request headers and decodes raw response bytes',
    () async {
      final handler = _RecordingCoreHandler();
      final response = await handler.fetchSubscription(
        'request-1',
        Uri.parse('https://example.com/profile'),
        headers: const {'X-Subscription': 'token'},
        timeout: const Duration(seconds: 20),
      );

      expect(handler.calls[CoreMethod.fetchSubscription], {
        'requestId': 'request-1',
        'url': 'https://example.com/profile',
        'headers': {'x-subscription': 'token'},
        'timeoutMillis': 20000,
        'maxBytes': subscriptionWireLimit,
        'protected': false,
        'bypass': false,
      });
      expect(response.status, 200);
      expect(response.headers, {
        'x-test': ['ok'],
      });
      expect(utf8.decode(response.bytes), 'profile bytes');
      await handler.fetchSubscription(
        'request-bypass',
        Uri.parse('https://example.com/profile'),
        bypass: true,
      );
      expect(
        (handler.calls[CoreMethod.fetchSubscription] as Map)['bypass'],
        isTrue,
      );
      expect(await handler.cancelSubscriptionFetch('request-1'), isTrue);
    },
  );

  test('compileRuleSet sends only validated resource headers', () async {
    final handler = _RecordingCoreHandler();

    final info = await handler.compileRuleSet(
      'abc',
      url: 'https://example.com/r.list',
      headers: const {'Authorization': 'Bearer source-token'},
    );

    expect(handler.calls[CoreMethod.compileRuleSet], {
      'name': 'abc',
      'url': 'https://example.com/r.list',
      'headers': {'authorization': 'Bearer source-token'},
    });
    expect(info, (
      behavior: RuleProviderBehavior.ipcidr,
      format: RuleProviderFormat.text,
    ));
  });

  test('event contract accepts batches and legacy single events', () async {
    final fixture =
        json.decode(
              await File('test/fixtures/core_protocol.json').readAsString(),
            )
            as Map<String, dynamic>;
    final call = CoreMethodCall.fromJson(
      Map<String, Object?>.from(fixture['eventCall'] as Map),
    );

    final events = coreEventsFromData(call.arguments);
    expect(events, hasLength(2));
    expect(events.first.type, CoreEventType.loaded);
    expect(events.last.type, CoreEventType.delay);

    final legacy = coreEventsFromData({'type': 'loaded', 'data': 'provider-b'});
    expect(legacy.single.data, 'provider-b');
  });

  test('event contract decodes the dns query the Core sends', () {
    final events = coreEventsFromData([
      {
        'type': 'dns',
        'data': {
          'domain': 'www.example.com',
          'type': 'A',
          'initiator': 'app',
          'answers': ['93.184.216.34'],
          'rcode': 'NOERROR',
          'delay': 0,
          'time': '2026-09-18T12:30:01.123456789+08:00',
        },
      },
      {
        'type': 'dns',
        'data': {
          'domain': 'missing.test',
          'type': 'AAAA',
          'initiator': 'unknown-initiator',
          'upstream': 'tls://1.1.1.1:853',
          'cached': true,
          'answers': <String>[],
          'error': 'i/o timeout',
          'delay': 5000,
          'time': '2026-09-18T04:30:02Z',
        },
      },
    ]);

    expect(events.map((event) => event.type), [
      CoreEventType.dns,
      CoreEventType.dns,
    ]);
    final queries = [
      for (final event in events)
        DnsQuery.fromJson(Map<String, Object?>.from(event.data as Map)),
    ];
    expect(queries.first.initiator, DnsQueryInitiator.app);
    expect(queries.first.upstream, isEmpty);
    expect(queries.first.cached, isFalse);
    expect(queries.first.answers, ['93.184.216.34']);
    expect(
      queries.first.time.toUtc(),
      DateTime.utc(2026, 9, 18, 4, 30, 1, 123, 456),
    );
    expect(queries.first.isFailed, isFalse);
    expect(queries.last.initiator, isNull);
    expect(queries.last.upstream, 'tls://1.1.1.1:853');
    expect(queries.last.cached, isTrue);
    expect(queries.last.rcode, isEmpty);
    expect(queries.last.isFailed, isTrue);
  });

  test('event contract skips malformed entries without dropping the batch', () {
    final events = coreEventsFromData([
      {'type': 'loaded', 'data': 'provider-a'},
      {'type': 'invalid-event', 'data': null},
      {'type': 'loaded', 'data': 'provider-b'},
    ]);

    expect(events.map((event) => event.data), ['provider-a', 'provider-b']);
  });

  test('core interface converts structured method results', () async {
    final handler = _RecordingCoreHandler();

    expect(await handler.getTraffic(false), const Traffic(up: 12, down: 34));
    expect(
      await handler.getTotalTraffic(false),
      const Traffic(up: 12, down: 34),
    );
    expect(
      await handler.asyncTestDelay(
        'https://example.com',
        'DIRECT',
        const Duration(seconds: 8),
      ),
      const Delay(name: 'DIRECT', url: 'https://example.com', value: 42),
    );
    expect(
      await handler.probe(
        const ProbeParams(url: 'https://example.com', timeout: 1000),
      ),
      const ProbeResult(
        statusCode: 204,
        delay: 17,
        url: 'https://example.com/',
        chains: ['DIRECT'],
        rule: 'Match',
        coreEpoch: 2,
        routeVersion: 7,
        hits: [RouteHit(host: 'example.com', proxy: 'DIRECT', exit: 'DIRECT')],
      ),
    );
    expect((await handler.getConnections()).single.id, 'connection-1');
    expect(await handler.getConnectionCount(), 3);
    expect((await handler.getExternalProviders()).single.name, 'provider-1');
    expect(
      (await handler.getExternalProvider('provider-1'))?.name,
      'provider-1',
    );
    expect(await handler.getConfig('/config.yaml'), {
      'mode': 'rule',
      'rule': ['MATCH,DIRECT'],
    });
    final memory = await handler.getMemoryStats();
    expect(memory?.rss, 2048);
    expect(memory?.runtimeTotal, 1024 + 256 + 64 + 32);
  });

  test('getProfileBase sends the path and reads what the Core kept', () async {
    final handler = _RecordingCoreHandler();

    final base = await handler.getProfileBase('/profiles/1.yaml');

    expect(handler.calls[CoreMethod.getProfileBase], '/profiles/1.yaml');
    expect(
      base,
      const ProfileBase(
        config: {'mode': 'rule', 'rule': null},
        digest: 'abc',
        matchRules: ['MATCH,DIRECT'],
        proxies: 2,
        proxyGroups: 1,
        rules: 3,
      ),
    );
  });

  test('the outbounds and the built profile cross as plain JSON', () async {
    final handler = _RecordingCoreHandler();
    const base = SetupBase(path: '/profiles/1.yaml', overlay: 'mode: rule');

    final outbounds = await handler.getProfileOutbounds('/profiles/1.yaml');
    final built = await handler.buildProfile(base);

    expect(handler.calls[CoreMethod.getProfileOutbounds], '/profiles/1.yaml');
    expect(outbounds['proxies'], [
      {'name': 'a', 'type': 'ss'},
    ]);
    expect(handler.calls[CoreMethod.buildProfile], base.toJson());
    expect(built, '/home/responses/1.yaml');
  });

  test('a chain report and inspection cross with exact names', () async {
    final handler = _RecordingCoreHandler();

    final reports = await handler.getChainReport();
    final inspection = await handler.inspectChain(
      const InspectChainParams(hops: ['A', 'B'], slot: 1),
    );

    expect(handler.calls[CoreMethod.inspectChain], {
      'hops': ['A', 'B'],
      'slot': 1,
    });
    final report = reports.single;
    expect(report.status, ChainStatus.broken);
    expect(report.udp, ChainUdp.lost);
    expect(report.target, 'Proxy');
    expect(report.members.values.single.leaf, 'B');
    expect(report.issues.first.code, ChainIssueCode.missingHop);
    expect(report.issues.first.fingerprint?.port, 443);
    expect(report.issues.first.suggest, ['A2']);
    expect(report.issues.last.code, ChainIssueCode.unknown);
    expect(report.errors.map((issue) => issue.hop), [0]);
    expect(inspection.leaves, ['B']);
    expect(inspection.udp, [true, false]);
    expect(inspection.blocked, {
      'Proxy': ChainIssueCode.loop,
      'C': ChainIssueCode.unknown,
    });
  });

  test('setup params carry chains only when there are some', () {
    const params = SetupParams(selectedMap: {}, testUrl: 'https://t.test');
    final json =
        jsonDecode(
              jsonEncode(
                params
                    .copyWith(
                      chains: [
                        const ProxyChain(
                          id: 3,
                          profileId: 1,
                          name: 'A → B',
                          hops: ['A', 'B'],
                          fingerprints: [
                            HopFingerprint(
                              type: 'ss',
                              server: 'a.test',
                              port: 1,
                            ),
                            null,
                          ],
                        ).toSpec(),
                      ],
                      mainGroupHint: 'Proxy',
                    )
                    .toJson(),
              ),
            )
            as Map<String, Object?>;

    expect(params.toJson().keys, isNot(contains('chains')));
    expect(params.toJson().keys, isNot(contains('main-group-hint')));
    expect(json['main-group-hint'], 'Proxy');
    expect(json['chains'], [
      {
        'id': 3,
        'name': 'A → B',
        'hops': ['A', 'B'],
        'offered': true,
        'target-group': null,
        'fingerprints': [
          {'type': 'ss', 'server': 'a.test', 'port': 1},
          null,
        ],
      },
    ]);
  });

  test('a proxy definition crosses as a nested mapping or null', () async {
    final handler = _RecordingCoreHandler();

    final definition = await handler.getProxyDefinition('a');
    final missing = await handler.getProxyDefinition('from-provider');

    expect(handler.calls[CoreMethod.getProxyDefinition], 'from-provider');
    expect(definition, {
      'name': 'a',
      'type': 'ss',
      'plugin-opts': {'mode': 'websocket'},
    });
    expect(missing, isNull);
  });

  test('setupConfig names a base only when the Core applies one', () async {
    final handler = _RecordingCoreHandler();
    const params = SetupParams(selectedMap: {}, testUrl: 'test');
    Object? sent() =>
        json.decode(json.encode(handler.calls[CoreMethod.setupConfig]));

    await handler.setupConfig(params);
    expect(sent(), isNot(contains('base')));

    await handler.setupConfig(
      params.copyWith(
        base: const SetupBase(path: '/profiles/1.yaml', overlay: 'mode: rule'),
      ),
    );
    expect((sent()! as Map)['base'], {
      'path': '/profiles/1.yaml',
      'overlay': 'mode: rule',
    });
  });

  test('getConfig preserves structured core errors', () async {
    final handler = _FailingConfigCoreHandler();

    await expectLater(
      handler.getConfig('/missing.yaml'),
      throwsA(
        isA<CoreMethodException>()
            .having((error) => error.code, 'code', 'core_error')
            .having((error) => error.details, 'details', {
              'path': '/missing.yaml',
            }),
      ),
    );
  });

  test('getConfig rejects empty transport results', () async {
    final handler = _EmptyConfigCoreHandler();

    await expectLater(
      handler.getConfig('/config.yaml'),
      throwsA(
        isA<CoreMethodException>().having(
          (error) => error.code,
          'code',
          'empty_result',
        ),
      ),
    );
  });

  test('method response separates result and structured errors', () async {
    final fixture =
        json.decode(
              await File('test/fixtures/core_protocol.json').readAsString(),
            )
            as Map<String, dynamic>;
    final success = CoreMethodResponse.fromJson(
      Map<String, Object?>.from(fixture['successResponse'] as Map),
    );
    final structured = CoreMethodResponse.fromJson(
      Map<String, Object?>.from(fixture['structuredResponse'] as Map),
    );
    final failure = CoreMethodResponse.fromJson(
      Map<String, Object?>.from(fixture['errorResponse'] as Map),
    );
    final spilled = CoreMethodResponse.fromJson(
      Map<String, Object?>.from(fixture['spilledResponse'] as Map),
    );

    expect(success.unwrap<String>(), '');
    expect(success.toJson(), containsPair('result', ''));
    expect(structured.result, isA<Map>());
    expect(structured.result, isNot(isA<String>()));
    expect(structured.unwrap<Map<String, dynamic>>()?['up'], 12);
    expect(
      () => failure.unwrap<Object?>(),
      throwsA(
        isA<CoreMethodException>()
            .having((error) => error.code, 'code', 'core_error')
            .having((error) => error.message, 'message', 'config not found'),
      ),
    );
    expect(failure.toJson(), contains('error'));
    expect(failure.toJson(), isNot(contains('code')));
    expect(failure.file, isNull);
    expect(failure.toJson(), isNot(contains('file')));
    expect(spilled.file, '/home/responses/1234.json');
    expect(spilled.toJson(), containsPair('file', '/home/responses/1234.json'));
  });
}

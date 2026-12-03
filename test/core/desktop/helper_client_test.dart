import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:rainclash/common/constant.dart';
import 'package:rainclash/core/desktop/helper_client.dart';
import 'package:rainclash/core/desktop/lifecycle.dart';
import 'package:rainclash/core/desktop/model.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/site_lock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

const _sessionId = '0123456789abcdef0123456789abcdef';
const _coreSha256 =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

void main() {
  test('reads the port from the key the Windows service publishes it in', () {
    final peer = File('services/helper/src/service/peer.rs').readAsStringSync();

    expect(peer, contains('const PORT_KEY: &str = r"$helperPortKey";'));
    expect(peer, contains('const PORT_VALUE: &str = "$helperPortValue";'));
  });

  test(
    'start returns a Helper lease identity with matching session and PID',
    () async {
      final adapter = _ResponseAdapter((options) {
        expect(options.path, endsWith('/start'));
        expect(options.data, {
          'address': r'\\.\pipe\RainClashCore_abc',
          'sessionId': _sessionId,
        });
        return _jsonResponse({'sessionId': _sessionId, 'pid': 6456});
      });
      final client = _client(adapter);

      final response = await client.start(
        address: r'\\.\pipe\RainClashCore_abc',
        sessionId: _sessionId,
      );

      expect(response.pid, 6456);
      expect(response.sessionId, _sessionId);
    },
  );

  test('start waits longer than a ping for the Helper to answer', () async {
    Duration? receiveTimeout;
    final client = _client(
      _ResponseAdapter((options) {
        receiveTimeout = options.receiveTimeout;
        return _jsonResponse({'sessionId': _sessionId, 'pid': 6456});
      }),
    );

    await client.start(address: 'test-address', sessionId: _sessionId);

    expect(receiveTimeout, HelperClient.startTimeout);
    expect(receiveTimeout, greaterThan(const Duration(seconds: 2)));
  });

  test('start surfaces the OS error the Helper attaches', () async {
    final client = _client(
      _ResponseAdapter(
        (_) => _jsonResponse({
          'code': 'processLaunchFailed',
          'message': 'spawn failed (os error 577)',
          'details': {'osError': 577},
        }, statusCode: 500),
      ),
    );

    await expectLater(
      client.start(address: 'test-address', sessionId: _sessionId),
      throwsA(
        isA<HelperException>()
            .having((error) => error.code, 'code', 'processLaunchFailed')
            .having((error) => error.details, 'details', {'osError': 577}),
      ),
    );
  });

  test('start rejects a response for another session', () async {
    final client = _client(
      _ResponseAdapter(
        (_) => _jsonResponse({
          'sessionId': 'fedcba9876543210fedcba9876543210',
          'pid': 6456,
        }),
      ),
    );

    await expectLater(
      client.start(address: 'test-address', sessionId: _sessionId),
      throwsA(
        isA<HelperException>().having(
          (error) => error.code,
          'code',
          'invalidResponse',
        ),
      ),
    );
  });

  test('stop waits out the Helper exit budget before giving up', () async {
    Duration? receiveTimeout;
    final client = _client(
      _ResponseAdapter((options) {
        receiveTimeout = options.receiveTimeout;
        return _jsonResponse({'sessionId': _sessionId, 'stopped': true});
      }),
    );

    await client.stop(_sessionId);

    expect(receiveTimeout, HelperClient.stopTimeout);
    expect(receiveTimeout, greaterThan(const Duration(milliseconds: 4500)));
  });

  test('matching stop parses a confirmed response', () async {
    final adapter = _ResponseAdapter((options) {
      expect(options.path, endsWith('/stop'));
      expect(options.data, {'sessionId': _sessionId});
      return _jsonResponse({'sessionId': _sessionId, 'stopped': true});
    });
    final client = _client(adapter);

    final response = await client.stop(_sessionId);

    expect(response.sessionId, _sessionId);
    expect(response.stopped, isTrue);
    expect(response.reason, isNull);
  });

  test('stop rejects an unknown unconfirmed reason', () async {
    final client = _client(
      _ResponseAdapter(
        (_) => _jsonResponse({
          'sessionId': _sessionId,
          'stopped': false,
          'reason': 'unknown',
        }),
      ),
    );

    await expectLater(
      client.stop(_sessionId),
      throwsA(
        isA<HelperException>().having(
          (error) => error.code,
          'code',
          'invalidResponse',
        ),
      ),
    );
  });

  test('session mismatch is typed and never reported as stopped', () async {
    final client = _client(
      _ResponseAdapter(
        (_) => _jsonResponse({
          'sessionId': _sessionId,
          'stopped': false,
          'reason': 'sessionMismatch',
        }, statusCode: 409),
      ),
    );

    await expectLater(
      client.stop(_sessionId),
      throwsA(
        isA<HelperException>().having(
          (error) => error.code,
          'code',
          'sessionMismatch',
        ),
      ),
    );
  });

  test('Helper lease stops only its immutable session', () async {
    final requestedSessions = <Object?>[];
    final client = _client(
      _ResponseAdapter((options) {
        if (options.path.endsWith('/start')) {
          return _jsonResponse({'sessionId': _sessionId, 'pid': 6456});
        }
        requestedSessions.add(options.data);
        return _jsonResponse({
          'sessionId': _sessionId,
          'stopped': false,
          'reason': 'notRunning',
        });
      }),
    );
    final launcher = HelperLauncher(client);
    final lease = await launcher.start(
      sessionId: _sessionId,
      address: 'test-address',
    );

    final result = await lease.stop(const Duration(seconds: 1));

    expect(lease.owner, CoreProcessOwner.helper);
    expect(lease.pid, 6456);
    expect(requestedSessions, [
      {'sessionId': _sessionId},
    ]);
    expect(result.stopped, isFalse);
    expect(result.exitConfirmed, isTrue);
  });

  test('Helper lease retries stop after a transport failure', () async {
    var stopRequests = 0;
    final client = _client(
      _ResponseAdapter((options) {
        if (options.path.endsWith('/start')) {
          return _jsonResponse({'sessionId': _sessionId, 'pid': 6456});
        }
        stopRequests++;
        if (stopRequests == 1) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        return _jsonResponse({
          'sessionId': _sessionId,
          'stopped': false,
          'reason': 'notRunning',
        });
      }),
    );
    final launcher = HelperLauncher(client, livenessProbe: (_) async => true);
    final lease = await launcher.start(
      sessionId: _sessionId,
      address: 'test-address',
    );

    await expectLater(
      lease.stop(const Duration(seconds: 1)),
      throwsA(
        isA<HelperException>().having(
          (error) => error.code,
          'code',
          'transportError',
        ),
      ),
    );
    final result = await lease.stop(const Duration(seconds: 1));

    expect(stopRequests, 2);
    expect(result.stopped, isFalse);
    expect(result.exitConfirmed, isTrue);
  });

  test(
    'Helper lease confirms the exit of a Core whose Helper is gone',
    () async {
      var stopRequests = 0;
      final probedPids = <int>[];
      final client = _client(
        _ResponseAdapter((options) {
          if (options.path.endsWith('/start')) {
            return _jsonResponse({'sessionId': _sessionId, 'pid': 6456});
          }
          stopRequests++;
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }),
      );
      final launcher = HelperLauncher(
        client,
        livenessProbe: (pid) async {
          probedPids.add(pid);
          return false;
        },
      );
      final lease = await launcher.start(
        sessionId: _sessionId,
        address: 'test-address',
      );

      final result = await lease.stop(const Duration(seconds: 1));
      final repeated = await lease.stop(const Duration(seconds: 1));

      expect(probedPids, [6456]);
      expect(stopRequests, 1);
      expect(result.stopped, isFalse);
      expect(result.exitConfirmed, isTrue);
      expect(repeated, result);
    },
  );

  test(
    'Helper lease keeps owning a live Core when only the Helper is gone',
    () async {
      final client = _client(
        _ResponseAdapter((options) {
          if (options.path.endsWith('/start')) {
            return _jsonResponse({'sessionId': _sessionId, 'pid': 6456});
          }
          return _jsonResponse({
            'code': 'coreStopFailed',
            'message': 'Helper could not stop the Core',
          }, statusCode: HttpStatus.conflict);
        }),
      );
      final launcher = HelperLauncher(
        client,
        livenessProbe: (_) async => false,
      );
      final lease = await launcher.start(
        sessionId: _sessionId,
        address: 'test-address',
      );

      await expectLater(
        lease.stop(const Duration(seconds: 1)),
        throwsA(
          isA<HelperException>().having(
            (error) => error.code,
            'code',
            'coreStopFailed',
          ),
        ),
      );
    },
  );

  test(
    'Helper launcher compensates an uncertain start with exact stop',
    () async {
      final requests = <RequestOptions>[];
      final client = _client(
        _ResponseAdapter((options) {
          requests.add(options);
          if (options.path.endsWith('/start')) {
            throw DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
            );
          }
          return _jsonResponse({
            'sessionId': _sessionId,
            'stopped': false,
            'reason': 'notRunning',
          });
        }),
      );
      final launcher = HelperLauncher(client);

      await expectLater(
        launcher.start(sessionId: _sessionId, address: 'test-address'),
        throwsA(isA<HelperException>()),
      );

      expect(requests.map((request) => request.path), [
        endsWith('/start'),
        endsWith('/stop'),
      ]);
      expect(requests.last.data, {'sessionId': _sessionId});
    },
  );

  test(
    'uncertain Helper cleanup blocks replacement until stop succeeds',
    () async {
      var canStop = false;
      final stoppedSessions = <String>[];
      final client = _client(
        _ResponseAdapter((options) {
          if (options.path.endsWith('/stop')) {
            stoppedSessions.add((options.data as Map)['sessionId'] as String);
            if (canStop) {
              return _jsonResponse({
                'sessionId': _sessionId,
                'stopped': false,
                'reason': 'notRunning',
              });
            }
          }
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }),
      );
      final transport = FakeDesktopCoreTransport();
      final resolver = MutableLauncherResolver(HelperLauncher(client));
      final lifecycle = DesktopCoreLifecycle(
        transportFactory: () => transport,
        launcherResolver: resolver,
        sessionIdFactory: () => _sessionId,
        timeouts: const DesktopCoreTimeouts(
          connection: Duration(milliseconds: 10),
          disconnection: Duration(milliseconds: 10),
        ),
      );
      addTearDown(lifecycle.close);
      final start = lifecycle.start();
      transport.ready();
      await expectLater(start, throwsA(isA<DesktopCoreFailure>()));

      final direct = FakeLauncher(owner: CoreProcessOwner.direct, pid: 42);
      resolver.launcher = direct;
      await expectLater(lifecycle.start(), throwsA(isA<DesktopCoreFailure>()));
      expect(direct.startCount, 0);
      expect(stoppedSessions, [_sessionId, _sessionId]);

      canStop = true;
      final retry = lifecycle.start();
      await direct.started;
      transport.connect(pid: 42, generation: 1);
      expect((await retry).session?.pid, 42);
      expect(stoppedSessions, [_sessionId, _sessionId, _sessionId]);
      final closing = lifecycle.close();
      await direct.lease.stopStarted;
      transport.disconnect(1);
      await closing;
    },
  );

  test('home lookup failure never attempts a Helper request', () async {
    final adapter = _ResponseAdapter(
      (_) => throw StateError('unexpected request'),
    );
    final launcher = HelperLauncher(
      _client(adapter),
      homeDirectory: () async => throw StateError('home unavailable'),
    );
    await expectLater(
      launcher.start(sessionId: _sessionId, address: 'test-address'),
      throwsStateError,
    );
    expect(adapter.requestCount, 0);
  });

  test(
    'ping requires the current protocol and the expected Helper path',
    () async {
      final adapter = _ResponseAdapter((options) {
        expect(options.queryParameters, {'coreSha256': _coreSha256});
        return ResponseBody.fromString(
          r'C:\Program Files\RainClash\RainClashHelperService.exe',
          200,
          headers: {
            helperProtocolVersionHeader: [helperProtocolVersion],
            Headers.contentTypeHeader: ['text/plain'],
          },
        );
      });
      final client = _client(
        adapter,
        expectedHelperPath: () =>
            r'C:\Program Files\RainClash\RainClashHelperService.exe',
      );

      expect(await client.readiness(), HelperReadiness.ready);
    },
  );

  test('connection refusal reports a not-ready Helper', () async {
    final client = _client(
      _ResponseAdapter(
        (options) => throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        ),
      ),
    );

    expect(await client.readiness(), HelperReadiness.notReady);
  });

  test('ping rejects a Helper with the wrong protocol', () async {
    final client = _client(
      _ResponseAdapter(
        (_) => ResponseBody.fromString(
          r'C:\Helper.exe',
          HttpStatus.ok,
          headers: {
            helperProtocolVersionHeader: ['5'],
            Headers.contentTypeHeader: ['text/plain'],
          },
        ),
      ),
    );

    expect(await client.readiness(logFailure: false), HelperReadiness.notReady);
    expect(client.readinessFailure?.code, 'protocolMismatch');
  });

  test('ping rejects a Helper at the wrong path', () async {
    final client = _client(
      _ResponseAdapter(
        (_) => ResponseBody.fromString(
          r'C:\OtherHelper.exe',
          HttpStatus.ok,
          headers: {
            helperProtocolVersionHeader: [helperProtocolVersion],
            Headers.contentTypeHeader: ['text/plain'],
          },
        ),
      ),
    );

    expect(await client.readiness(), HelperReadiness.notReady);
  });

  test(
    'ping rejects a Helper built for another Core without hashing',
    () async {
      final client = _client(
        _ResponseAdapter(
          (_) => _jsonResponse({
            'code': 'coreSha256Mismatch',
            'message': 'Core SHA256 mismatch',
          }, statusCode: HttpStatus.conflict),
        ),
      );

      expect(await client.readiness(), HelperReadiness.notReady);
    },
  );

  test(
    'ping reports a not-ready Helper when the Core is inaccessible',
    () async {
      final client = _client(
        _ResponseAdapter(
          (_) => ResponseBody.fromString(
            'Core executable not found',
            HttpStatus.conflict,
            headers: {
              helperProtocolVersionHeader: [helperProtocolVersion],
              Headers.contentTypeHeader: ['text/plain'],
            },
          ),
        ),
      );

      expect(await client.readiness(), HelperReadiness.notReady);
    },
  );

  test(
    'ping reports notReady for a conflict with an unknown protocol',
    () async {
      final client = _client(
        _ResponseAdapter(
          (_) => ResponseBody.fromString(
            'unrecognized conflict body',
            HttpStatus.conflict,
            headers: {
              helperProtocolVersionHeader: ['5'],
              Headers.contentTypeHeader: ['text/plain'],
            },
          ),
        ),
      );

      expect(await client.readiness(), HelperReadiness.notReady);
    },
  );

  test(
    'a protocol conflict remains diagnostic without enabling ping logs',
    () async {
      var compatible = false;
      final client = _client(
        _ResponseAdapter(
          (_) => ResponseBody.fromString(
            compatible ? r'C:\Helper.exe' : '{"code":"coreSha256Mismatch"}',
            compatible ? HttpStatus.ok : HttpStatus.conflict,
            headers: {
              helperProtocolVersionHeader: [
                compatible ? helperProtocolVersion : '6',
              ],
              Headers.contentTypeHeader: ['text/plain'],
            },
          ),
        ),
      );
      expect(
        await client.readiness(logFailure: false),
        HelperReadiness.notReady,
      );
      expect(client.readinessFailure?.code, 'protocolMismatch');
      compatible = true;
      expect(await client.readiness(logFailure: false), HelperReadiness.ready);
      expect(client.readinessFailure, isNull);
    },
  );

  test('missing manifest never probes the Helper', () async {
    final adapter = _ResponseAdapter(
      (_) => throw StateError('ping should not be sent'),
    );
    final client = _client(adapter, readCoreSha256: () async => '');

    expect(await client.readiness(), HelperReadiness.manifestMissing);
    expect(adapter.requestCount, 0);
  });

  test('the bundled manifest SHA is read only once across probes', () async {
    var reads = 0;
    final client = _client(
      _ResponseAdapter(
        (_) => ResponseBody.fromString(
          r'C:\Helper.exe',
          HttpStatus.ok,
          headers: {
            helperProtocolVersionHeader: [helperProtocolVersion],
            Headers.contentTypeHeader: ['text/plain'],
          },
        ),
      ),
      readCoreSha256: () async {
        reads++;
        return _coreSha256;
      },
    );

    expect(await client.readiness(), HelperReadiness.ready);
    expect(await client.readiness(), HelperReadiness.ready);
    expect(reads, 1);
  });

  test('an unreadable manifest is retried on the next probe', () async {
    var reads = 0;
    final client = _client(
      _ResponseAdapter(
        (_) => ResponseBody.fromString(
          r'C:\Helper.exe',
          HttpStatus.ok,
          headers: {
            helperProtocolVersionHeader: [helperProtocolVersion],
            Headers.contentTypeHeader: ['text/plain'],
          },
        ),
      ),
      readCoreSha256: () async {
        reads++;
        return reads == 1 ? '' : _coreSha256;
      },
    );

    expect(await client.readiness(), HelperReadiness.manifestMissing);
    expect(await client.readiness(), HelperReadiness.ready);
    expect(reads, 2);
  });

  test('a throwing manifest read reports a missing manifest', () async {
    final adapter = _ResponseAdapter(
      (_) => throw StateError('ping should not be sent'),
    );
    final client = _client(
      adapter,
      readCoreSha256: () async => throw const FileSystemException('locked'),
    );

    expect(await client.readiness(), HelperReadiness.manifestMissing);
    expect(adapter.requestCount, 0);
  });

  test('an HTTP Helper response reports notReady', () async {
    final client = _client(
      _ResponseAdapter(
        (_) => ResponseBody.fromString('broken helper', HttpStatus.badGateway),
      ),
    );

    expect(await client.readiness(), HelperReadiness.notReady);
  });

  group('site lock', () {
    test(
      'putSiteLock sends the policy to /site-lock with a nft budget',
      () async {
        late RequestOptions seen;
        final client = _client(
          _ResponseAdapter((options) {
            seen = options;
            return _jsonResponse({'active': true, 'addresses': 2});
          }),
        );

        await client.putSiteLock(
          tun: 'tun0',
          addresses: ['198.51.100.0/24'],
          fake: ['198.18.0.0/16'],
          names: const SiteLockNames(suffix: ['example.com']),
          guarded: const [
            SiteLockGuardedNames(
              names: SiteLockNames(suffix: ['example.org']),
              except: SiteLockNames(full: ['free.example.org']),
            ),
          ],
        );

        expect(seen.method, 'PUT');
        expect(seen.path, endsWith('/site-lock'));
        expect(seen.data, {
          'tun': 'tun0',
          'addresses': ['198.51.100.0/24'],
          'fake': ['198.18.0.0/16'],
          'names': {
            'full': <String>[],
            'suffix': ['example.com'],
            'keyword': <String>[],
            'regex': <String>[],
          },
          'guarded': [
            {
              'names': {
                'full': <String>[],
                'suffix': ['example.org'],
                'keyword': <String>[],
                'regex': <String>[],
              },
              'except': {
                'full': ['free.example.org'],
                'suffix': <String>[],
                'keyword': <String>[],
                'regex': <String>[],
              },
            },
          ],
        });
        expect(seen.receiveTimeout, HelperClient.siteLockTimeout);
      },
    );

    test('deleteSiteLock issues DELETE /site-lock', () async {
      late RequestOptions seen;
      final client = _client(
        _ResponseAdapter((options) {
          seen = options;
          return _jsonResponse({'active': false});
        }),
      );

      await client.deleteSiteLock();

      expect(seen.method, 'DELETE');
      expect(seen.path, endsWith('/site-lock'));
    });

    test(
      'siteLock parses the extended state and defaults absent fields',
      () async {
        var body = <String, Object?>{
          'active': true,
          'tun': 'tun0',
          'addresses': 3,
          'names': 2,
          'fake': 1,
          'layer': 'nftables',
          'problem': 'queueStopped',
          'table': 'inet rainclash_sitelock_1000',
          'dnsQueue': 7,
          'dnsFilter': true,
          'ruleset': 'table inet x {}',
        };
        final client = _client(_ResponseAdapter((_) => _jsonResponse(body)));

        final full = await client.siteLock();
        expect(full.names, 2);
        expect(full.fake, 1);
        expect(full.layer, 'nftables');
        expect(full.problem, 'queueStopped');
        expect(full.table, 'inet rainclash_sitelock_1000');
        expect(full.dnsQueue, 7);
        expect(full.dnsFilter, isTrue);
        expect(full.ruleset, 'table inet x {}');

        body = {'active': true, 'addresses': 3};
        final bare = await client.siteLock();
        expect(bare.names, 0);
        expect(bare.fake, 0);
        expect(bare.layer, '');
        expect(bare.problem, isNull);
        expect(bare.dnsQueue, isNull);
        expect(bare.dnsFilter, isFalse);
        expect(bare.ruleset, isNull);

        body = {'active': true, 'addresses': 3, 'fake': 'many'};
        await expectLater(
          client.siteLock(),
          throwsA(
            isA<HelperException>().having(
              (e) => e.code,
              'code',
              'invalidResponse',
            ),
          ),
        );
      },
    );

    test('killSwitch parses the state and rejects wrong types', () async {
      var body = <String, Object?>{
        'configured': true,
        'mode': 'always',
        'allowLan': true,
        'tun': 'tun0',
        'armed': true,
        'active': true,
        'layer': 'wfp',
        'problem': 'wfpFailed',
        'ruleset': 'filters',
      };
      late RequestOptions seen;
      final client = _client(
        _ResponseAdapter((options) {
          seen = options;
          return _jsonResponse(body);
        }),
      );

      final state = await client.killSwitch();
      expect(seen.method, 'GET');
      expect(seen.path, endsWith('/kill-switch'));
      expect(state.configured, isTrue);
      expect(state.mode, KillSwitchMode.always);
      expect(state.allowLan, isTrue);
      expect(state.tun, 'tun0');
      expect(state.armed, isTrue);
      expect(state.active, isTrue);
      expect(state.layer, 'wfp');
      expect(state.problem, 'wfpFailed');
      expect(state.ruleset, 'filters');

      body = {'configured': false, 'mode': null, 'tun': null};
      final bare = await client.killSwitch();
      expect(bare.mode, isNull);
      expect(bare.allowLan, isFalse);
      expect(bare.armed, isFalse);

      for (final bad in [
        {'configured': 'yes'},
        {'configured': true, 'mode': 'sometimes'},
        {'configured': true, 'armed': 1},
      ]) {
        body = bad;
        await expectLater(
          client.killSwitch(),
          throwsA(
            isA<HelperException>().having(
              (e) => e.code,
              'code',
              'invalidResponse',
            ),
          ),
        );
      }
    });

    test('kill switch writes use the contract paths and body', () async {
      final seen = <RequestOptions>[];
      final client = _client(
        _ResponseAdapter((options) {
          seen.add(options);
          return _jsonResponse({'ok': true, 'armed': false});
        }),
      );

      await client.putKillSwitch(
        mode: KillSwitchMode.standard,
        tun: 'tun0',
        allowLan: true,
      );
      await client.deleteKillSwitch();
      final armed = await client.disarmKillSwitch();
      await client.armKillSwitch();

      expect(seen[0].method, 'PUT');
      expect(seen[0].path, endsWith('/kill-switch'));
      expect(seen[0].data, {
        'mode': 'standard',
        'tun': 'tun0',
        'allowLan': true,
      });
      expect(seen[0].receiveTimeout, HelperClient.siteLockTimeout);
      expect(seen[1].method, 'DELETE');
      expect(seen[1].path, endsWith('/kill-switch'));
      expect(seen[2].method, 'POST');
      expect(seen[2].path, endsWith('/kill-switch/disarm'));
      expect(armed, isFalse);
      expect(seen[3].method, 'POST');
      expect(seen[3].path, endsWith('/kill-switch/arm'));
    });

    test('siteLock parses the reported state', () async {
      final client = _client(
        _ResponseAdapter((options) {
          expect(options.method, 'GET');
          return _jsonResponse({'active': true, 'tun': 'tun0', 'addresses': 3});
        }),
      );

      final state = await client.siteLock();

      expect(state.active, isTrue);
      expect(state.tun, 'tun0');
      expect(state.addresses, 3);
    });

    test(
      'siteLock accepts a null device and rejects a malformed body',
      () async {
        var body = <String, Object?>{
          'active': false,
          'tun': null,
          'addresses': 0,
        };
        final client = _client(_ResponseAdapter((_) => _jsonResponse(body)));

        expect((await client.siteLock()).tun, isNull);
        body = {'active': 'yes', 'addresses': 0};
        await expectLater(
          client.siteLock(),
          throwsA(
            isA<HelperException>().having(
              (error) => error.code,
              'code',
              'invalidResponse',
            ),
          ),
        );
      },
    );

    test('Helper error codes and transport failures are mapped', () async {
      final coded = _client(
        _ResponseAdapter(
          (_) => _jsonResponse({
            'code': 'nftMissing',
            'message': 'nft is not installed',
          }, statusCode: 500),
        ),
      );
      await expectLater(
        coded.putSiteLock(
          tun: '',
          addresses: const [],
          names: const SiteLockNames(),
        ),
        throwsA(
          isA<HelperException>().having(
            (error) => error.code,
            'code',
            'nftMissing',
          ),
        ),
      );

      final broken = _client(
        _ResponseAdapter(
          (options) => throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ),
        ),
      );
      for (final call in [broken.deleteSiteLock, broken.siteLock]) {
        await expectLater(
          call(),
          throwsA(
            isA<HelperException>().having(
              (error) => error.code,
              'code',
              'transportError',
            ),
          ),
        );
      }
    });
  });

  test('invalid session IDs are rejected before the request', () async {
    final adapter = _ResponseAdapter(
      (_) => _jsonResponse({'sessionId': _sessionId, 'pid': 1}),
    );
    final client = _client(adapter);

    await expectLater(
      client.start(address: 'test-address', sessionId: 'ABCDEF'),
      throwsA(isA<HelperException>()),
    );
    expect(adapter.requestCount, 0);
  });

  test('launcher resolver uses Helper only while it is ready', () async {
    final direct = FakeLauncher(owner: CoreProcessOwner.direct, pid: 1);
    final helper = FakeLauncher(owner: CoreProcessOwner.helper, pid: 2);
    var helperReadiness = HelperReadiness.ready;
    final resolver = HelperLauncherResolver(
      hasHelper: true,
      directLauncher: direct,
      helperLauncher: helper,
      helperReady: () async => helperReadiness,
    );

    final resolved = await resolver.resolve();
    expect(resolved, isA<FallbackCoreLauncher>());
    final fallback = resolved as FallbackCoreLauncher;
    expect(fallback.primary, same(helper));
    expect(fallback.fallback, same(direct));
    helperReadiness = HelperReadiness.notReady;
    expect(await resolver.resolve(), same(direct));
    helperReadiness = HelperReadiness.manifestMissing;
    expect(await resolver.resolve(), same(direct));
  });

  test('launcher resolver never probes Helper without one installed', () async {
    final direct = FakeLauncher(owner: CoreProcessOwner.direct, pid: 1);
    final helper = FakeLauncher(owner: CoreProcessOwner.helper, pid: 2);
    var readyCalls = 0;
    final resolver = HelperLauncherResolver(
      hasHelper: false,
      directLauncher: direct,
      helperLauncher: helper,
      helperReady: () async {
        readyCalls++;
        return HelperReadiness.ready;
      },
    );

    expect(await resolver.resolve(), same(direct));
    expect(readyCalls, 0);
  });

  group('FallbackCoreLauncher', () {
    test('returns the Helper lease when the Helper starts the Core', () async {
      final helper = FakeLauncher(owner: CoreProcessOwner.helper, pid: 2);
      final direct = FakeLauncher(owner: CoreProcessOwner.direct, pid: 3);
      final launcher = FallbackCoreLauncher(primary: helper, fallback: direct);

      final lease = await launcher.start(
        sessionId: _sessionId,
        address: 'test-address',
      );

      expect(lease, same(helper.lease));
      expect(helper.startCount, 1);
      expect(direct.startCount, 0);
    });

    test(
      'falls back to the direct Core when the Helper cannot verify the Core',
      () async {
        final helper = FakeLauncher(owner: CoreProcessOwner.helper, pid: 2)
          ..startError = const HelperException(
            code: 'coreVerificationFailed',
            message: 'Core executable SHA256 mismatch',
          );
        final direct = FakeLauncher(owner: CoreProcessOwner.direct, pid: 3);
        final launcher = FallbackCoreLauncher(
          primary: helper,
          fallback: direct,
        );

        final lease = await launcher.start(
          sessionId: _sessionId,
          address: 'test-address',
        );

        expect(lease, same(direct.lease));
        expect(lease.owner, CoreProcessOwner.direct);
        expect(helper.startCount, 1);
        expect(direct.startCount, 1);
      },
    );

    test(
      'falls back to the direct Core when the Helper fails to spawn the Core',
      () async {
        final helper = FakeLauncher(owner: CoreProcessOwner.helper, pid: 2)
          ..startError = const HelperException(
            code: 'processLaunchFailed',
            message: 'unable to spawn the Core',
          );
        final direct = FakeLauncher(owner: CoreProcessOwner.direct, pid: 3);
        final launcher = FallbackCoreLauncher(
          primary: helper,
          fallback: direct,
        );

        final lease = await launcher.start(
          sessionId: _sessionId,
          address: 'test-address',
        );

        expect(lease, same(direct.lease));
        expect(lease.owner, CoreProcessOwner.direct);
        expect(helper.startCount, 1);
        expect(direct.startCount, 1);
      },
    );

    test('does not fall back for ambiguous Helper start failures', () async {
      final helper = FakeLauncher(owner: CoreProcessOwner.helper, pid: 2)
        ..startError = const HelperException(
          code: 'transportError',
          message: 'Helper start request failed',
        );
      final direct = FakeLauncher(owner: CoreProcessOwner.direct, pid: 3);
      final launcher = FallbackCoreLauncher(primary: helper, fallback: direct);

      await expectLater(
        launcher.start(sessionId: _sessionId, address: 'test-address'),
        throwsA(isA<HelperException>()),
      );
      expect(helper.startCount, 1);
      expect(direct.startCount, 0);
    });
  });
}

HelperClient _client(
  _ResponseAdapter adapter, {
  String Function()? expectedHelperPath,
  Future<String> Function()? readCoreSha256,
}) {
  final dio = Dio()..httpClientAdapter = adapter;
  return HelperClient(
    dio: dio,
    expectedHelperPath: expectedHelperPath ?? () => r'C:\Helper.exe',
    readCoreSha256: readCoreSha256 ?? () async => _coreSha256,
  );
}

ResponseBody _jsonResponse(Map<String, Object?> body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

final class _ResponseAdapter implements HttpClientAdapter {
  final ResponseBody Function(RequestOptions options) response;
  int requestCount = 0;

  _ResponseAdapter(this.response);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestCount++;
    return response(options);
  }

  @override
  void close({bool force = false}) {}
}

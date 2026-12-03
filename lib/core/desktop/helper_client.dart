import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:rainclash/common/constant.dart';
import 'package:rainclash/common/print.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/site_lock.dart';
import 'package:path/path.dart' as p;
import 'package:win32_registry/win32_registry.dart';

import 'core_manifest.dart';
import 'launcher.dart';
import 'linux_helper.dart';
import 'model.dart';
import 'process_probe.dart';

enum HelperReadiness { ready, notReady, manifestMissing }

final class HelperStartResponse {
  final String sessionId;
  final int pid;

  const HelperStartResponse({required this.sessionId, required this.pid});
}

final class HelperStopResponse {
  final String sessionId;
  final bool stopped;
  final String? reason;

  const HelperStopResponse({
    required this.sessionId,
    required this.stopped,
    this.reason,
  });
}

final class HelperSiteLock {
  final bool active;
  final String? tun;
  final int addresses;
  final int names;
  final int fake;
  final String layer;
  final String? problem;
  final String? table;
  final int? dnsQueue;
  final bool dnsFilter;
  final String? ruleset;

  const HelperSiteLock({
    required this.active,
    required this.tun,
    required this.addresses,
    this.names = 0,
    this.fake = 0,
    this.layer = '',
    this.problem,
    this.table,
    this.dnsQueue,
    this.dnsFilter = false,
    this.ruleset,
  });
}

final class HelperKillSwitch {
  final bool configured;
  final KillSwitchMode? mode;
  final bool allowLan;
  final String? tun;
  final bool armed;
  final bool active;
  final String layer;
  final String? problem;
  final String? ruleset;

  const HelperKillSwitch({
    required this.configured,
    required this.mode,
    required this.allowLan,
    required this.tun,
    required this.armed,
    required this.active,
    this.layer = '',
    this.problem,
    this.ruleset,
  });
}

final class HelperException implements Exception {
  final String code;
  final String message;
  final Object? details;

  const HelperException({
    required this.code,
    required this.message,
    this.details,
  });

  @override
  String toString() => 'HelperException($code, $message, $details)';
}

final class HelperClient {
  final Dio _dio;
  final FutureOr<String> Function() _expectedHelperPath;
  final Future<String> Function() _readCoreSha256;
  final String Function() _baseUrl;
  String? _coreSha256Cache;
  HelperException? readinessFailure;

  HelperClient({
    Dio? dio,
    FutureOr<String> Function()? expectedHelperPath,
    Future<String> Function()? readCoreSha256,
    String? baseUrl,
    String? socketPath,
  }) : _dio = dio ?? _createDio(socketPath: socketPath),
       _baseUrl = baseUrl == null ? _defaultBaseUrl : (() => baseUrl),
       _expectedHelperPath = expectedHelperPath ?? _defaultHelperPath,
       _readCoreSha256 = readCoreSha256 ?? _readBundledCoreSha256;

  // The bundled manifest.json is a fixed build artifact; a usable value is read
  // once. An empty result means it is unusable now, so the Helper is skipped.
  Future<String> _readCoreSha256Once() async {
    final cached = _coreSha256Cache;
    if (cached != null) {
      return cached;
    }
    String coreSha256;
    try {
      coreSha256 = await _readCoreSha256();
    } catch (_) {
      coreSha256 = '';
    }
    if (coreSha256.isNotEmpty) {
      _coreSha256Cache = coreSha256;
    }
    return coreSha256;
  }

  // The Helper protocol never leaves the machine; never route it through a
  // proxy. Linux carries it over a Unix socket the systemd unit owns, so the
  // authority in the URL is a placeholder the connection factory ignores.
  static Dio _createDio({String? socketPath}) {
    return Dio()
      ..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient();
          client.findProxy = (uri) => 'DIRECT';
          if (Platform.isLinux) {
            client.connectionFactory = (uri, proxyHost, proxyPort) {
              return Socket.startConnect(
                InternetAddress(
                  socketPath ?? helperSocketPath,
                  type: InternetAddressType.unix,
                ),
                0,
              );
            };
          }
          return client;
        },
      );
  }

  String get baseUrl => _baseUrl();

  static String _defaultBaseUrl() {
    return Platform.isLinux
        ? 'http://$appHelperService'
        : 'http://$localhost:${_readHelperPort()}';
  }

  /// Helpers installed before the port was published listen on [helperPort].
  static int _readHelperPort() {
    if (!Platform.isWindows) {
      return helperPort;
    }
    try {
      final key = LOCAL_MACHINE.open(helperPortKey);
      try {
        return key.getInt(helperPortValue) ?? helperPort;
      } finally {
        key.close();
      }
    } catch (_) {
      return helperPort;
    }
  }

  static Future<String> _readBundledCoreSha256() async {
    return (await CoreManifest.readCoreSha256()) ?? '';
  }

  static p.Context get _pathContext {
    return p.Context(
      style: Platform.isWindows ? p.Style.windows : p.Style.posix,
    );
  }

  static String _defaultHelperPath() {
    final context = _pathContext;
    return context.join(
      context.dirname(Platform.resolvedExecutable),
      Platform.isWindows ? windowsServiceExecutable : appHelperService,
    );
  }

  Future<HelperReadiness> readiness({
    Duration? timeout,
    bool logFailure = true,
  }) async {
    readinessFailure = null;
    if (timeout != null && timeout <= Duration.zero) {
      return HelperReadiness.notReady;
    }
    final cancelToken = CancelToken();
    final timeoutTimer = timeout == null
        ? null
        : Timer(
            timeout,
            () => cancelToken.cancel('helper ping deadline exceeded'),
          );
    try {
      final coreSha256 = await _readCoreSha256Once();
      if (coreSha256.isEmpty) {
        _logPingFailure(
          'Core manifest is missing or invalid',
          logFailure,
          code: 'manifestMissing',
        );
        return HelperReadiness.manifestMissing;
      }
      final response = await _dio.get<Object?>(
        '$baseUrl/ping',
        queryParameters: {'coreSha256': coreSha256},
        cancelToken: cancelToken,
        options: _options(ResponseType.plain, acceptAnyStatus: true),
      );
      return await (response.statusCode == HttpStatus.ok
          ? _readyFromOk(response, logFailure)
          : _notReadyFromPing(response, logFailure));
    } catch (error) {
      _logPingFailure(
        'helper ping failed: $error',
        logFailure,
        code: 'unreachable',
      );
      return HelperReadiness.notReady;
    } finally {
      timeoutTimer?.cancel();
    }
  }

  Future<HelperReadiness> _readyFromOk(
    Response<Object?> response,
    bool logFailure,
  ) async {
    final protocolVersion = response.headers.value(helperProtocolVersionHeader);
    final helperPath = response.data;
    if (helperPath is! String) {
      _logPingFailure('helper ping returned invalid response', logFailure);
      return HelperReadiness.notReady;
    }
    if (protocolVersion != helperProtocolVersion) {
      _logPingFailure(
        'helper protocol mismatch: $protocolVersion (expected $helperProtocolVersion)',
        logFailure,
        code: 'protocolMismatch',
      );
      return HelperReadiness.notReady;
    }
    final matches = _pathContext.equals(
      helperPath.trim(),
      await _expectedHelperPath(),
    );
    if (!matches) {
      _logPingFailure('helper executable path mismatch', logFailure);
      return HelperReadiness.notReady;
    }
    return HelperReadiness.ready;
  }

  HelperReadiness _notReadyFromPing(
    Response<Object?> response,
    bool logFailure,
  ) {
    final statusCode = response.statusCode;
    final protocolVersion = response.headers.value(helperProtocolVersionHeader);
    if (protocolVersion != helperProtocolVersion) {
      _logPingFailure(
        'helper protocol mismatch: $protocolVersion (expected $helperProtocolVersion, HTTP $statusCode)',
        logFailure,
        code: 'protocolMismatch',
      );
      return HelperReadiness.notReady;
    }
    if (statusCode == HttpStatus.conflict) {
      final code = _mapFrom(response.data)?['code'];
      if (code == 'coreSha256Mismatch') {
        _logPingFailure(
          'Helper Core SHA256 mismatch',
          logFailure,
          code: 'coreSha256Mismatch',
        );
        return HelperReadiness.notReady;
      }
      _logPingFailure(
        'helper could not access the Core executable',
        logFailure,
      );
      return HelperReadiness.notReady;
    }
    _logPingFailure(
      'helper ping returned HTTP $statusCode '
      '(protocol $protocolVersion)',
      logFailure,
    );
    return HelperReadiness.notReady;
  }

  void _logPingFailure(
    String message,
    bool enabled, {
    String code = 'notReady',
  }) {
    readinessFailure = HelperException(code: code, message: message);
    if (enabled) {
      commonPrint.log(message, logLevel: LogLevel.warning);
    }
  }

  /// /start hashes the whole Core binary before spawning it, and Smart App
  /// Control adds a cloud reputation lookup inside CreateProcess; the ping
  /// budget cut those off as a transport error and hid the Helper's answer.
  static const startTimeout = Duration(seconds: 15);

  /// Covers the Helper's graceful-exit wait plus its forced kill, so a Core
  /// slow to tear down its TUN reports as stopped rather than as a transport error.
  static const stopTimeout = Duration(seconds: 6);

  Future<HelperStartResponse> start({
    required String address,
    required String sessionId,
    String? home,
  }) async {
    _validateSessionId(sessionId);
    try {
      final response = await _dio.post<Object?>(
        '$baseUrl/start',
        data: {'address': address, 'sessionId': sessionId, 'home': ?home},
        options: _options(ResponseType.json, receiveTimeout: startTimeout),
      );
      final data = _responseMap(response, operation: 'start');
      final returnedSession = data['sessionId'];
      final pid = data['pid'];
      if (returnedSession != sessionId || pid is! int || pid <= 0) {
        throw const HelperException(
          code: 'invalidResponse',
          message: 'Helper returned an invalid start response',
        );
      }
      return HelperStartResponse(
        sessionId: returnedSession as String,
        pid: pid,
      );
    } on HelperException {
      rethrow;
    } on DioException catch (error) {
      throw _mapDioException(error, operation: 'start');
    } catch (error) {
      throw HelperException(
        code: 'transportError',
        message: 'Unable to start Core through Helper',
        details: error.toString(),
      );
    }
  }

  Future<HelperStopResponse> stop(String sessionId) async {
    _validateSessionId(sessionId);
    try {
      final response = await _dio.post<Object?>(
        '$baseUrl/stop',
        data: {'sessionId': sessionId},
        options: _options(ResponseType.json, receiveTimeout: stopTimeout),
      );
      return _parseStopResponse(response, sessionId);
    } on HelperException {
      rethrow;
    } on DioException catch (error) {
      final response = error.response;
      if (response?.statusCode == HttpStatus.conflict) {
        final data = _mapFrom(response?.data);
        final reason = data?['reason'];
        if (reason is String) {
          throw HelperException(
            code: reason,
            message: 'Helper refused to stop the requested Core session',
            details: data,
          );
        }
      }
      throw _mapDioException(error, operation: 'stop');
    } catch (error) {
      throw HelperException(
        code: 'transportError',
        message: 'Unable to stop Core through Helper',
        details: error.toString(),
      );
    }
  }

  /// The Helper loads a firewall ruleset of up to the address and name limits
  /// inside these requests, so they wait far longer than a ping.
  static const siteLockTimeout = Duration(seconds: 20);

  Future<void> putSiteLock({
    required String tun,
    required List<String> addresses,
    List<String> fake = const [],
    required SiteLockNames names,
    List<SiteLockGuardedNames> guarded = const [],
  }) async {
    try {
      final response = await _dio.put<Object?>(
        '$baseUrl/site-lock',
        data: {
          'tun': tun,
          'addresses': addresses,
          'fake': fake,
          'names': names.toJson(),
          'guarded': [
            for (final lock in guarded)
              {'names': lock.names.toJson(), 'except': lock.except.toJson()},
          ],
        },
        options: _options(ResponseType.json, receiveTimeout: siteLockTimeout),
      );
      _responseMap(response, operation: 'site lock');
    } on HelperException {
      rethrow;
    } on DioException catch (error) {
      throw _mapDioException(error, operation: 'site lock');
    } catch (error) {
      throw HelperException(
        code: 'transportError',
        message: 'Unable to apply the site lock through Helper',
        details: error.toString(),
      );
    }
  }

  Future<void> deleteSiteLock() async {
    try {
      final response = await _dio.delete<Object?>(
        '$baseUrl/site-lock',
        options: _options(ResponseType.json, receiveTimeout: siteLockTimeout),
      );
      _responseMap(response, operation: 'site lock');
    } on HelperException {
      rethrow;
    } on DioException catch (error) {
      throw _mapDioException(error, operation: 'site lock');
    } catch (error) {
      throw HelperException(
        code: 'transportError',
        message: 'Unable to lift the site lock through Helper',
        details: error.toString(),
      );
    }
  }

  Future<HelperSiteLock> siteLock() async {
    try {
      final response = await _dio.get<Object?>(
        '$baseUrl/site-lock',
        options: _options(ResponseType.json),
      );
      final data = _responseMap(response, operation: 'site lock');
      final active = data['active'];
      final tun = data['tun'];
      final addresses = data['addresses'];
      final names = data['names'] ?? 0;
      final fake = data['fake'] ?? 0;
      final layer = data['layer'] ?? '';
      final problem = data['problem'];
      final table = data['table'];
      final dnsQueue = data['dnsQueue'];
      final dnsFilter = data['dnsFilter'] ?? false;
      final ruleset = data['ruleset'];
      if (active is! bool ||
          (tun != null && tun is! String) ||
          addresses is! int ||
          names is! int ||
          fake is! int ||
          layer is! String ||
          (problem != null && problem is! String) ||
          (table != null && table is! String) ||
          (dnsQueue != null && dnsQueue is! int) ||
          dnsFilter is! bool ||
          (ruleset != null && ruleset is! String)) {
        throw const HelperException(
          code: 'invalidResponse',
          message: 'Helper returned an invalid site lock response',
        );
      }
      return HelperSiteLock(
        active: active,
        tun: tun as String?,
        addresses: addresses,
        names: names,
        fake: fake,
        layer: layer,
        problem: problem as String?,
        table: table as String?,
        dnsQueue: dnsQueue as int?,
        dnsFilter: dnsFilter,
        ruleset: ruleset as String?,
      );
    } on HelperException {
      rethrow;
    } on DioException catch (error) {
      throw _mapDioException(error, operation: 'site lock');
    } catch (error) {
      throw HelperException(
        code: 'transportError',
        message: 'Unable to read the site lock through Helper',
        details: error.toString(),
      );
    }
  }

  Future<void> putKillSwitch({
    required KillSwitchMode mode,
    required String tun,
    required bool allowLan,
  }) async {
    try {
      final response = await _dio.put<Object?>(
        '$baseUrl/kill-switch',
        data: {'mode': mode.name, 'tun': tun, 'allowLan': allowLan},
        options: _options(ResponseType.json, receiveTimeout: siteLockTimeout),
      );
      _responseMap(response, operation: 'kill switch');
    } on HelperException {
      rethrow;
    } on DioException catch (error) {
      throw _mapDioException(error, operation: 'kill switch');
    } catch (error) {
      throw HelperException(
        code: 'transportError',
        message: 'Unable to apply the kill switch through Helper',
        details: error.toString(),
      );
    }
  }

  Future<void> deleteKillSwitch() async {
    try {
      final response = await _dio.delete<Object?>(
        '$baseUrl/kill-switch',
        options: _options(ResponseType.json, receiveTimeout: siteLockTimeout),
      );
      _responseMap(response, operation: 'kill switch');
    } on HelperException {
      rethrow;
    } on DioException catch (error) {
      throw _mapDioException(error, operation: 'kill switch');
    } catch (error) {
      throw HelperException(
        code: 'transportError',
        message: 'Unable to lift the kill switch through Helper',
        details: error.toString(),
      );
    }
  }

  /// Returns whether the kill switch is armed afterwards.
  Future<bool> armKillSwitch() => _postKillSwitch('arm');

  /// Returns whether the kill switch is still armed afterwards.
  Future<bool> disarmKillSwitch() => _postKillSwitch('disarm');

  Future<bool> _postKillSwitch(String action) async {
    try {
      final response = await _dio.post<Object?>(
        '$baseUrl/kill-switch/$action',
        options: _options(ResponseType.json, receiveTimeout: siteLockTimeout),
      );
      final armed = _responseMap(response, operation: 'kill switch')['armed'];
      if (armed is! bool) {
        throw const HelperException(
          code: 'invalidResponse',
          message: 'Helper returned an invalid kill switch response',
        );
      }
      return armed;
    } on HelperException {
      rethrow;
    } on DioException catch (error) {
      throw _mapDioException(error, operation: 'kill switch');
    } catch (error) {
      throw HelperException(
        code: 'transportError',
        message: 'Unable to $action the kill switch through Helper',
        details: error.toString(),
      );
    }
  }

  Future<HelperKillSwitch> killSwitch() async {
    try {
      final response = await _dio.get<Object?>(
        '$baseUrl/kill-switch',
        options: _options(ResponseType.json),
      );
      final data = _responseMap(response, operation: 'kill switch');
      final configured = data['configured'];
      final modeName = data['mode'];
      final allowLan = data['allowLan'] ?? false;
      final tun = data['tun'];
      final armed = data['armed'] ?? false;
      final active = data['active'] ?? false;
      final layer = data['layer'] ?? '';
      final problem = data['problem'];
      final ruleset = data['ruleset'];
      final mode = modeName is String
          ? KillSwitchMode.values.asNameMap()[modeName]
          : null;
      if (configured is! bool ||
          (modeName != null && mode == null) ||
          allowLan is! bool ||
          (tun != null && tun is! String) ||
          armed is! bool ||
          active is! bool ||
          layer is! String ||
          (problem != null && problem is! String) ||
          (ruleset != null && ruleset is! String)) {
        throw const HelperException(
          code: 'invalidResponse',
          message: 'Helper returned an invalid kill switch response',
        );
      }
      return HelperKillSwitch(
        configured: configured,
        mode: mode,
        allowLan: allowLan,
        tun: tun as String?,
        armed: armed,
        active: active,
        layer: layer,
        problem: problem as String?,
        ruleset: ruleset as String?,
      );
    } on HelperException {
      rethrow;
    } on DioException catch (error) {
      throw _mapDioException(error, operation: 'kill switch');
    } catch (error) {
      throw HelperException(
        code: 'transportError',
        message: 'Unable to read the kill switch through Helper',
        details: error.toString(),
      );
    }
  }

  HelperStopResponse _parseStopResponse(
    Response<Object?> response,
    String sessionId,
  ) {
    final data = _responseMap(response, operation: 'stop');
    final returnedSession = data['sessionId'];
    final stopped = data['stopped'];
    final reason = data['reason'];
    if (returnedSession != sessionId ||
        stopped is! bool ||
        (stopped && reason != null) ||
        (!stopped && reason != 'notRunning')) {
      throw const HelperException(
        code: 'invalidResponse',
        message: 'Helper returned an invalid stop response',
      );
    }
    return HelperStopResponse(
      sessionId: returnedSession as String,
      stopped: stopped,
      reason: reason as String?,
    );
  }

  Map<String, Object?> _responseMap(
    Response<Object?> response, {
    required String operation,
  }) {
    if (response.statusCode != HttpStatus.ok) {
      throw HelperException(
        code: 'unexpectedStatus',
        message: 'Helper $operation returned HTTP ${response.statusCode}',
        details: response.data,
      );
    }
    final data = _mapFrom(response.data);
    if (data == null) {
      throw HelperException(
        code: 'invalidResponse',
        message: 'Helper returned an invalid $operation response',
        details: response.data,
      );
    }
    return data;
  }

  HelperException _mapDioException(
    DioException error, {
    required String operation,
  }) {
    final data = _mapFrom(error.response?.data);
    final code = data?['code'];
    final message = data?['message'];
    if (code is String && message is String) {
      return HelperException(
        code: code,
        message: message,
        details: data?['details'],
      );
    }
    return HelperException(
      code: 'transportError',
      message: 'Helper $operation request failed',
      details: error.toString(),
    );
  }

  Map<String, Object?>? _mapFrom(Object? data) {
    if (data is String) {
      try {
        data = jsonDecode(data);
      } on FormatException {
        return null;
      }
    }
    if (data is! Map) {
      return null;
    }
    return Map<String, Object?>.from(data);
  }

  void _validateSessionId(String sessionId) {
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(sessionId)) {
      throw const HelperException(
        code: 'invalidSessionId',
        message: 'Core session ID must be 128-bit lowercase hexadecimal',
      );
    }
  }

  Options _options(
    ResponseType responseType, {
    bool acceptAnyStatus = false,
    Duration receiveTimeout = const Duration(seconds: 2),
  }) {
    return Options(
      responseType: responseType,
      connectTimeout: const Duration(milliseconds: 300),
      receiveTimeout: receiveTimeout,
      // The Helper reports readiness via non-2xx (400, 409, ...), so only
      // transport errors should surface as DioExceptions.
      validateStatus: acceptAnyStatus ? (_) => true : null,
    );
  }
}

final class HelperLauncher implements CoreProcessLauncher {
  final HelperClient client;
  final ProcessLivenessProbe livenessProbe;

  /// The Windows service runs its Core as SYSTEM, which confines itself to the
  /// home it is given; the Linux Helper's Core runs as the owner and takes none.
  final Future<String> Function()? homeDirectory;

  const HelperLauncher(
    this.client, {
    this.livenessProbe = isProcessAlive,
    this.homeDirectory,
  });

  @override
  Future<CoreProcessLease> start({
    required String sessionId,
    required String address,
  }) async {
    final home = await homeDirectory?.call();
    try {
      final response = await client.start(
        address: address,
        sessionId: sessionId,
        home: home,
      );
      return HelperCoreLease(
        sessionId: response.sessionId,
        pid: response.pid,
        client: client,
        livenessProbe: livenessProbe,
      );
    } catch (error, stackTrace) {
      try {
        await client.stop(sessionId);
      } catch (releaseError) {
        commonPrint.log(
          'Failed to release Helper session $sessionId after a start failure: '
          '${compactError(releaseError)}',
          logLevel: LogLevel.warning,
        );
        if (error is! HelperException ||
            !_preSpawnHelperErrors.contains(error.code)) {
          Error.throwWithStackTrace(
            CoreLaunchCleanupFailure(
              sessionId: sessionId,
              cause: error,
              retryCleanup: () async {
                await client.stop(sessionId);
              },
            ),
            stackTrace,
          );
        }
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }
}

// The Helper reports these codes before it spawns a Core, and /start releases
// the previously managed Core first, so no Helper-managed Core is left behind
// and a direct launch is safe to retry.
const _preSpawnHelperErrors = {'coreVerificationFailed', 'processLaunchFailed'};

final class FallbackCoreLauncher implements CoreProcessLauncher {
  final CoreProcessLauncher primary;
  final CoreProcessLauncher fallback;

  const FallbackCoreLauncher({required this.primary, required this.fallback});

  @override
  Future<CoreProcessLease> start({
    required String sessionId,
    required String address,
  }) async {
    try {
      return await primary.start(sessionId: sessionId, address: address);
    } on HelperException catch (error) {
      if (!_preSpawnHelperErrors.contains(error.code)) rethrow;
      commonPrint.log(
        'Helper could not start the Core ($error); '
        'falling back to direct Core',
        logLevel: LogLevel.warning,
      );
      return fallback.start(sessionId: sessionId, address: address);
    }
  }
}

typedef HelperReadinessProbe = Future<HelperReadiness> Function();

final class HelperLauncherResolver implements DesktopCoreLauncherResolver {
  final bool hasHelper;
  final CoreProcessLauncher directLauncher;
  final CoreProcessLauncher helperLauncher;
  final HelperReadinessProbe helperReady;

  const HelperLauncherResolver({
    required this.hasHelper,
    required this.directLauncher,
    required this.helperLauncher,
    required this.helperReady,
  });

  @override
  Future<CoreProcessLauncher> resolve() async {
    if (!hasHelper) return directLauncher;
    final readiness = await helperReady();
    if (readiness == HelperReadiness.ready) {
      return FallbackCoreLauncher(
        primary: helperLauncher,
        fallback: directLauncher,
      );
    }
    return directLauncher;
  }
}

final class HelperCoreLease implements CoreProcessLease {
  @override
  final String sessionId;

  @override
  final int pid;

  final HelperClient _client;
  final ProcessLivenessProbe _livenessProbe;
  Future<CoreProcessStopResult>? _stopOperation;

  HelperCoreLease({
    required this.sessionId,
    required this.pid,
    required HelperClient client,
    ProcessLivenessProbe livenessProbe = isProcessAlive,
  }) : _client = client,
       _livenessProbe = livenessProbe;

  @override
  CoreProcessOwner get owner => CoreProcessOwner.helper;

  @override
  Future<CoreProcessStopResult> stop(Duration timeout) {
    final stopOperation = _stopOperation;
    if (stopOperation != null) {
      return stopOperation;
    }
    final nextOperation = _stop().onError((
      Object error,
      StackTrace stackTrace,
    ) {
      _stopOperation = null;
      Error.throwWithStackTrace(error, stackTrace);
    });
    _stopOperation = nextOperation;
    return nextOperation;
  }

  // A dead Helper takes its Core with it; the OS is then the only witness.
  Future<CoreProcessStopResult> _stop() async {
    final HelperStopResponse response;
    try {
      response = await _client.stop(sessionId);
    } on HelperException catch (error) {
      if (error.code != 'transportError' || await _livenessProbe(pid)) {
        rethrow;
      }
      commonPrint.log(
        'Helper is unreachable and Core $pid has already exited; '
        'session $sessionId is released',
        logLevel: LogLevel.warning,
      );
      return const CoreProcessStopResult(stopped: false, exitConfirmed: true);
    }
    return CoreProcessStopResult(
      stopped: response.stopped,
      exitConfirmed: true,
    );
  }
}

/// The path an elevated `install` copies the verified service pair to; the
/// SCM runs it from there, never from the app directory.
Future<String> windowsInstalledServicePath() async {
  final core = await CoreManifest.readCoreSha256();
  final helper = await CoreManifest.readHelperSha256();
  if (core == null || helper == null) {
    throw const FormatException('Windows service manifest is invalid');
  }
  return p.windows.join(
    Platform.environment['ProgramFiles'] ?? r'C:\Program Files',
    'RainClash Service',
    '$core-$helper',
    windowsServiceExecutable,
  );
}

HelperClient _createHelperClient() {
  if (Platform.isWindows) {
    return HelperClient(expectedHelperPath: windowsInstalledServicePath);
  }
  if (!Platform.isLinux) return HelperClient();
  final environment = LinuxHelperEnvironment();
  return HelperClient(
    socketPath: environment.socketPath,
    expectedHelperPath: environment.installedHelperPath,
    readCoreSha256: () async =>
        (await CoreManifest.readCoreSha256(path: environment.manifestPath)) ??
        '',
  );
}

final helperClient = _createHelperClient();

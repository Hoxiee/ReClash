import 'dart:async';
import 'dart:convert';

import 'package:rainclash/common/common.dart';
import 'package:rainclash/core/event.dart';
import 'package:rainclash/core/method.dart';
import 'package:rainclash/core/spill.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

final _utf8JsonDecoder = utf8.decoder.fuse(json.decoder);

Object? _decodeUtf8Json(Uint8List data) => _utf8JsonDecoder.convert(data);

Map<String, Object?> _decodeResponseOf((Uint8List, CoreResultModel?) request) {
  final (data, model) = request;
  final decoded = _decodeUtf8Json(data);
  return withResultModel(model, Map<String, Object?>.from(decoded as Map));
}

Future<Map<String, Object?>> _decodeResponse(
  Uint8List data,
  CoreResultModel? model,
) async {
  if (data.length < coreIsolateDecodeBytes) {
    return _decodeResponseOf((data, model));
  }
  return compute(_decodeResponseOf, (data, model));
}

abstract mixin class ServiceListener {
  void onServiceEvent(CoreEvent event) {}

  void onServiceStopped() {}

  void onOnDemandPause(bool paused) {}

  void onTelegramProxyStopped() {}
}

class Service {
  static Service? _instance;
  late MethodChannel methodChannel;
  static const _coreChannel = MethodChannel('$packageName/core');

  final ObserverList<ServiceListener> _listeners =
      ObserverList<ServiceListener>();

  int _commandRevision = 0;
  bool _startRequested = false;

  factory Service() {
    _instance ??= Service._internal();
    return _instance!;
  }

  Service._internal() {
    methodChannel = const MethodChannel('$packageName/service');
    methodChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'event':
          final methodCall = CoreMethodCall.fromJson(
            Map<String, Object?>.from(
              _decodeUtf8Json(call.arguments as Uint8List) as Map,
            ),
          );
          for (final event in coreEventsFromData(methodCall.arguments)) {
            _dispatch(
              'Core event ${event.type.name}',
              (listener) => listener.onServiceEvent(event),
            );
          }
          break;
        case 'onDemandPaused':
          _dispatch(
            'on-demand pause',
            (listener) => listener.onOnDemandPause(call.arguments == true),
          );
          break;
        case 'telegramProxyStopped':
          _dispatch(
            'Telegram proxy stop',
            (listener) => listener.onTelegramProxyStopped(),
          );
          break;
        case 'stopped':
          // A report stamped before the newest command no longer describes it.
          if (call.arguments != _commandRevision || !_startRequested) {
            break;
          }
          _startRequested = false;
          _dispatch('stop report', (listener) => listener.onServiceStopped());
          break;
        default:
          throw MissingPluginException();
      }
    });
  }

  Future<CoreMethodResponse?> invokeMethod(CoreMethodCall call) async {
    final data = await _coreChannel.invokeMethod<Uint8List>(
      'invokeMethod',
      json.encode(call),
    );
    if (data == null) {
      return null;
    }
    final model = coreResultModelOf(call.method);
    return resolveSpilledResponse(
      CoreMethodResponse.fromJson(await _decodeResponse(data, model)),
      model: model,
    );
  }

  void _dispatch(String label, void Function(ServiceListener) deliver) {
    for (final listener in List.of(_listeners)) {
      try {
        deliver(listener);
      } catch (error) {
        commonPrint.log(
          'Unable to dispatch Android $label: $error',
          logLevel: LogLevel.error,
        );
      }
    }
  }

  Future<bool> start() async {
    _startRequested = true;
    return await methodChannel.invokeMethod<bool>(
          'start',
          ++_commandRevision,
        ) ??
        false;
  }

  Future<bool> stop() async {
    _startRequested = false;
    return await methodChannel.invokeMethod<bool>('stop', ++_commandRevision) ??
        false;
  }

  /// An engine that attaches to a run it did not start still has to hear the
  /// native stop report for it.
  void adoptRunning() {
    _startRequested = true;
  }

  Future<void> setTelegramProxy(String? params, {required bool autostart}) =>
      methodChannel.invokeMethod<void>('setTelegramProxy', {
        'params': params,
        'autostart': autostart,
      });

  Future<bool> consumeTelegramProxyStop() async =>
      await methodChannel.invokeMethod<bool>('consumeTelegramProxyStop') ??
      false;

  Future<void> setOnDemandPaused(bool paused) =>
      methodChannel.invokeMethod<void>('setOnDemandPaused', paused);

  Future<bool> getOnDemandPaused() async =>
      await methodChannel.invokeMethod<bool>('getOnDemandPaused') ?? false;

  Future<String> init() async {
    return await methodChannel.invokeMethod<String>('init') ?? '';
  }

  Future<String> syncState(SharedState state) async {
    return await methodChannel.invokeMethod<String>(
          'syncState',
          json.encode(state),
        ) ??
        '';
  }

  Future<bool> shutdown() async {
    return await methodChannel.invokeMethod<bool>('shutdown') ?? true;
  }

  Future<DateTime?> getRunTime() async {
    final ms = await methodChannel.invokeMethod<int>('getRunTime') ?? 0;
    if (ms == 0) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  bool get hasListeners {
    return _listeners.isNotEmpty;
  }

  void addListener(ServiceListener listener) {
    _listeners.add(listener);
  }

  void removeListener(ServiceListener listener) {
    _listeners.remove(listener);
  }
}

Service? get service => system.isAndroid ? Service() : null;

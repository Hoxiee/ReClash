import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:rainclash/common/app_localizations.dart';
import 'package:rainclash/common/exception.dart';
import 'package:rainclash/common/network_error.dart';
import 'package:rainclash/common/webdav.dart';
import 'package:rainclash/core/desktop/helper_client.dart';
import 'package:rainclash/core/desktop/launch_policy.dart';
import 'package:rainclash/core/desktop/model.dart';
import 'package:rainclash/core/desktop/privilege.dart';
import 'package:rainclash/core/method.dart';
import 'package:rainclash/subscriptions/transport/transport.dart';
import 'package:rainclash/l10n/l10n.dart';
import 'package:rainclash/models/profile.dart';
import 'package:rainclash/subscriptions/compatibility/policy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppLocalizations appLocalizations;

  setUpAll(() async {
    appLocalizations = await AppLocalizations.load(const Locale('en'));
  });

  DioException dioError(
    DioExceptionType type, {
    int? statusCode,
    Object? cause,
  }) {
    final options = RequestOptions(path: '/');
    return DioException(
      requestOptions: options,
      type: type,
      error: cause,
      response: statusCode == null
          ? null
          : Response<void>(requestOptions: options, statusCode: statusCode),
    );
  }

  test('Linux Helper failures give actionable, distinct messages', () {
    for (final entry in {
      'linux_registrationConflict':
          appLocalizations.desktopHelperRegistrationConflict,
      'linux_systemdFailed': appLocalizations.desktopHelperSystemdFailed,
      'linux_protocolMismatch': appLocalizations.desktopHelperProtocolMismatch,
      'linux_systemdUnavailable': appLocalizations.desktopHelperSystemdRequired,
      'linux_installBusy': appLocalizations.desktopLaunchPending,
      'linux_stopFailed': appLocalizations.desktopLaunchPending,
      'linux_cancelled': appLocalizations.desktopAuthorizationCancelled,
    }.entries) {
      final failure = DesktopCoreFailure(
        code: 'start_failed',
        phase: DesktopCorePhase.starting,
        revision: 1,
        cause: DesktopPrivilegeException(
          entry.key,
          detail: 'technical details',
        ),
      );
      expect(
        desktopPrivilegeErrorMessage(failure, appLocalizations),
        entry.value,
      );
    }
  });

  test('subscription device limits read as a next step, not a crash', () {
    expect(
      userFacingErrorMessage(
        const SubscriptionException(SubscriptionFailure.deviceLimit),
        appLocalizations,
      ),
      appLocalizations.subscriptionDeviceLimit,
    );
  });

  test('unknown errors get a localized sentence with the compact detail', () {
    expect(
      userFacingErrorMessage(StateError('boom'), appLocalizations),
      appLocalizations.unexpectedErrorTip(StateError('boom').toString()),
    );
    expect(
      userFacingErrorMessage(const MessageException('plain'), appLocalizations),
      'plain',
    );
  });

  test('compatibility rejection reasons use user-facing categories', () {
    expect(
      userFacingErrorMessage(
        const SubscriptionUpdateRejected(
          SubscriptionRetryReason.deviceLimitReached,
        ),
        appLocalizations,
      ),
      appLocalizations.subscriptionDeviceLimit,
    );
    expect(
      userFacingErrorMessage(
        const SubscriptionUpdateRejected(SubscriptionRetryReason.timeout),
        appLocalizations,
      ),
      appLocalizations.subscriptionCompatibilityTimeout,
    );
  });

  test('device registration is distinct from the device limit', () {
    expect(
      userFacingErrorMessage(
        const SubscriptionException(SubscriptionFailure.deviceRequired),
        appLocalizations,
      ),
      appLocalizations.subscriptionDeviceRequired,
    );
  });

  test('subscription failures do not expose enum or exception strings', () {
    expect(
      userFacingErrorMessage(
        const SubscriptionException(
          SubscriptionFailure.unauthorized,
          status: 403,
        ),
        appLocalizations,
      ),
      appLocalizations.subscriptionCompatibilityAuthorization,
    );
  });

  group('Dio failures name their cause', () {
    final cases = <String, (DioException, String Function(AppLocalizations))>{
      'timeout': (
        dioError(DioExceptionType.receiveTimeout),
        (l) => l.networkTimeoutError,
      ),
      'host lookup': (
        dioError(
          DioExceptionType.connectionError,
          cause: const SocketException("Failed host lookup: 'sub.example'"),
        ),
        (l) => l.networkHostLookupError,
      ),
      'refused connection': (
        dioError(
          DioExceptionType.connectionError,
          cause: const SocketException('Connection refused'),
        ),
        (l) => l.networkConnectionError,
      ),
      'TLS handshake': (
        dioError(
          DioExceptionType.unknown,
          cause: const HandshakeException('CERTIFICATE_VERIFY_FAILED'),
        ),
        (l) => l.networkTlsError,
      ),
      'bad certificate': (
        dioError(DioExceptionType.badCertificate),
        (l) => l.networkTlsError,
      ),
      'HTTP 403': (
        dioError(DioExceptionType.badResponse, statusCode: 403),
        (l) => l.networkAccessDeniedError(403),
      ),
      'HTTP 404': (
        dioError(DioExceptionType.badResponse, statusCode: 404),
        (l) => l.networkNotFoundError(404),
      ),
      'HTTP 429': (
        dioError(DioExceptionType.badResponse, statusCode: 429),
        (l) => l.networkRateLimitedError,
      ),
      'HTTP 502': (
        dioError(DioExceptionType.badResponse, statusCode: 502),
        (l) => l.networkServerError(502),
      ),
      'HTTP 400': (
        dioError(DioExceptionType.badResponse, statusCode: 400),
        (l) => l.networkBadResponseError(400),
      ),
    };
    for (final MapEntry(key: name, value: (error, expected)) in cases.entries) {
      test(name, () {
        expect(
          networkErrorMessage(error, appLocalizations),
          expected(appLocalizations),
        );
      });
    }
  });

  test('keeps the detail of an unclassified Dio failure', () {
    final error = DioException(
      requestOptions: RequestOptions(path: '/'),
      error: const FormatException('bad body'),
      message: 'bad body',
    );
    expect(
      networkErrorMessage(error, appLocalizations),
      appLocalizations.networkRequestFailed('bad body'),
    );
  });

  test('leaves bare socket and timeout errors to the caller', () {
    expect(
      networkErrorMessage(const SocketException('refused'), appLocalizations),
      isNull,
    );
    expect(
      networkErrorMessage(TimeoutException('core'), appLocalizations),
      isNull,
    );
    expect(networkErrorMessage(StateError('boom'), appLocalizations), isNull);
  });

  test('maps WebDAV status failures like any HTTP response', () {
    expect(
      networkErrorMessage(
        const DAVException(method: 'PUT', path: '/a', statusCode: 401),
        appLocalizations,
      ),
      appLocalizations.networkAccessDeniedError(401),
    );
  });

  test('maps Core request failures by their reason and status', () {
    expect(
      networkErrorMessage(
        const CoreMethodException(
          code: 'request_bad_response',
          message: '403 Forbidden',
          details: {'providerName': 'sub', 'statusCode': 403},
        ),
        appLocalizations,
      ),
      appLocalizations.networkAccessDeniedError(403),
    );
    expect(
      networkErrorMessage(
        const CoreMethodException(
          code: 'request_bad_response',
          message: '503 Service Unavailable',
        ),
        appLocalizations,
      ),
      appLocalizations.networkServerError(503),
    );
    expect(
      networkErrorMessage(
        const CoreMethodException(
          code: 'request_error',
          message: 'context deadline exceeded',
          details: {'reason': 'timeout'},
        ),
        appLocalizations,
      ),
      appLocalizations.networkTimeoutError,
    );
    expect(
      networkErrorMessage(
        const CoreMethodException(code: 'request_error', message: 'odd'),
        appLocalizations,
      ),
      appLocalizations.networkRequestFailed('odd'),
    );
  });

  test('uses the Core message for non-request failures', () {
    expect(
      userFacingErrorMessage(
        const CoreMethodException(
          code: 'provider_update_error',
          message: 'proxy 0: unsupported type',
        ),
        appLocalizations,
      ),
      'proxy 0: unsupported type',
    );
  });

  group('policy-blocked Core launch', () {
    const blocked = DesktopCoreFailure(
      code: 'start_failed',
      phase: DesktopCorePhase.starting,
      revision: 1,
      cause: HelperException(
        code: 'processLaunchFailed',
        message: 'spawn failed',
        details: {'osError': 577},
      ),
    );

    tearDown(() {
      smartAppControlStateReader = readSmartAppControlState;
    });

    test('names Smart App Control when it is on', () {
      smartAppControlStateReader = () => SmartAppControlState.on;

      expect(
        userFacingErrorMessage(blocked, appLocalizations),
        appLocalizations.coreBlockedBySmartAppControlTip,
      );
    });

    test('names the generic policy with its error code otherwise', () {
      smartAppControlStateReader = () => SmartAppControlState.off;

      expect(
        userFacingErrorMessage(blocked, appLocalizations),
        appLocalizations.coreBlockedByPolicyTip(577),
      );
    });

    test('wraps other start failures in the generic sentence', () {
      smartAppControlStateReader = () => SmartAppControlState.on;
      const timedOut = DesktopCoreFailure(
        code: 'start_failed',
        phase: DesktopCorePhase.starting,
        revision: 1,
        cause: HelperException(
          code: 'transportError',
          message: 'Helper start request failed',
        ),
      );

      expect(
        userFacingErrorMessage(timedOut, appLocalizations),
        appLocalizations.unexpectedErrorTip(timedOut.toString()),
      );
    });
  });
}

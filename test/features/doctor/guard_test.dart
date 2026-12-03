import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rainclash/features/doctor/account/guard.dart';
import 'package:rainclash/features/doctor/account/standing.dart';
import 'package:rainclash/features/doctor/cause.dart';
import 'package:rainclash/features/doctor/journal.dart';
import 'package:rainclash/features/doctor/kernel.dart';
import 'package:rainclash/features/doctor/probes/scheduler.dart';
import 'package:rainclash/features/doctor/remedies/connection.dart';
import 'package:rainclash/features/doctor/rules/rules.dart';
import 'package:rainclash/features/doctor/snapshot.dart';
import 'package:rainclash/features/doctor/supervisor/health.dart';
import 'package:rainclash/models/models.dart';

final _start = DateTime(2026, 11, 9, 12);

class _Config implements ConfigAccess {
  Config config = const Config(
    themeProps: defaultThemeProps,
    patchClashConfig: defaultClashConfig,
  );

  @override
  Config read() => config;

  @override
  void write(Config next) => config = next;
}

class _Store implements AccountStore {
  String? memo;

  @override
  Future<String?> load() async => memo;

  @override
  Future<void> save(String next) async => memo = next;
}

class _Rig {
  _Rig(this.async, {String? memo}) {
    store.memo = memo;
    kernel = DoctorKernel(
      engine: const RuleEngine(defaultRules),
      scheduler: ProbeScheduler(clock: now),
      journal: DiagnosticJournal(MemoryIncidentStore()),
      config: _Config(),
      remedies: [
        for (final id in [
          'profile.update',
          ConnectionRemedy.stopForAccount,
          ConnectionRemedy.resumeAfterRenewal,
        ])
          ConnectionRemedy(id, () async {
            applied.add(id);
            final gate = this.gate;
            if (id == 'profile.update' && gate != null) await gate.future;
            onRemedy[id]?.call();
          }),
      ],
      clock: now,
    );
    guard = AccountGuard(
      kernel: kernel,
      health: health.stream,
      store: store,
      reevaluate: () async => reevaluations++,
      clock: now,
    );
    guard.notices.listen(notices.add);
    unawaited(guard.start());
    async.flushMicrotasks();
  }

  final FakeAsync async;
  final store = _Store();
  final health = StreamController<ConnectionHealth>.broadcast(sync: true);
  late final DoctorKernel kernel;
  late final AccountGuard guard;
  final applied = <String>[];
  final onRemedy = <String, void Function()>{};
  Completer<void>? gate;
  final notices = <AccountNotice>[];
  int reevaluations = 0;

  DateTime now() => _start.add(async.elapsed);

  AccountStanding get standing => guard.standing;

  void plan({
    int profileId = 1,
    DateTime? expiresAt,
    Duration expiresIn = const Duration(days: -1),
    Duration fetchedAgo = Duration.zero,
    int used = 0,
    int total = 0,
  }) => kernel.put(
    Facts.subscription,
    SubscriptionFact(
      profileId: profileId,
      expiresAt: expiresAt ?? now().add(expiresIn),
      used: used,
      total: total,
      fetchedAt: now().subtract(fetchedAgo),
    ),
  );

  void broken([FailureCause cause = FailureCause.authRejected]) =>
      health.add(ConnectionHealth(phase: ConnectionPhase.broken, cause: cause));

  /// A broken connection that a later check still finds broken.
  void failing([FailureCause cause = FailureCause.authRejected]) {
    broken(cause);
    async.elapse(const Duration(seconds: 45));
    broken(cause);
  }

  void verified() =>
      health.add(const ConnectionHealth(phase: ConnectionPhase.verified));

  void settle() => async.flushMicrotasks();

  void dispose() {
    unawaited(guard.dispose());
    unawaited(kernel.dispose());
    unawaited(health.close());
    async.flushMicrotasks();
  }
}

void _test(String name, void Function(_Rig rig) body, {String? memo}) {
  test(name, () {
    fakeAsync((async) {
      final rig = _Rig(async, memo: memo);
      body(rig);
      rig.dispose();
    });
  });
}

void main() {
  group('lock', () {
    _test('a fresh ended plan and a failed connection stop the tunnel', (rig) {
      rig
        ..guard.setRunning(true)
        ..plan()
        ..failing()
        ..settle();
      expect(rig.applied, [ConnectionRemedy.stopForAccount]);
      expect(rig.standing.lock, AccountLock.expired);
      expect(rig.standing.stoppedByUs, isTrue);
      expect(rig.notices.single.kind, AccountNoticeKind.stopped);
      expect(AccountMemo.decode(rig.store.memo).lock, AccountLock.expired);
    });

    _test('used traffic past the total locks as exhausted', (rig) {
      rig
        ..guard.setRunning(true)
        ..plan(expiresIn: const Duration(days: 3), used: 10, total: 10)
        ..failing(FailureCause.timeout)
        ..settle();
      expect(rig.standing.lock, AccountLock.exhausted);
    });

    _test('a missing network is no evidence against the account', (rig) {
      rig
        ..guard.setRunning(true)
        ..plan()
        ..broken(FailureCause.noNetwork)
        ..settle();
      expect(rig.applied, isEmpty);
      expect(rig.standing, AccountStanding.clear);
    });

    _test('a working connection never locks an ended plan', (rig) {
      rig
        ..guard.setRunning(true)
        ..plan()
        ..verified()
        ..settle();
      expect(rig.applied, isEmpty);
      expect(rig.standing.lock, AccountLock.none);
    });

    _test('a failure that passes within the hold never stops the tunnel', (
      rig,
    ) {
      rig
        ..guard.setRunning(true)
        ..plan()
        ..broken();
      rig.async.elapse(const Duration(seconds: 30));
      rig
        ..verified()
        ..broken();
      rig.async.elapse(const Duration(seconds: 30));
      rig
        ..broken()
        ..settle();
      expect(rig.applied, isEmpty);
      expect(rig.standing.lock, AccountLock.none);
      rig.async.elapse(const Duration(seconds: 15));
      rig
        ..broken()
        ..settle();
      expect(rig.applied, [ConnectionRemedy.stopForAccount]);
    });

    _test('a stale ended plan is fetched once for the same figures', (rig) {
      final ended = _start.subtract(const Duration(minutes: 30));
      rig
        ..guard.setRunning(true)
        ..plan(expiresAt: ended, fetchedAgo: const Duration(hours: 1))
        ..settle();
      expect(rig.applied, ['profile.update']);
      expect(rig.standing.checking, isFalse);
      expect(rig.standing.lock, AccountLock.none);
      for (var hour = 0; hour < 12; hour++) {
        rig.async.elapse(const Duration(hours: 1));
        rig
          ..plan(expiresAt: ended, fetchedAgo: const Duration(hours: 2))
          ..verified()
          ..guard.setVisible(false)
          ..guard.setVisible(true)
          ..settle();
      }
      expect(rig.applied, ['profile.update']);
      rig
        ..plan(expiresIn: const Duration(minutes: -5))
        ..settle();
      expect(rig.applied, ['profile.update']);
    });

    _test(
      'figures fetched before a restart are not fetched again',
      (rig) {
        rig
          ..plan(
            expiresAt: _start.subtract(const Duration(days: 1)),
            fetchedAgo: const Duration(hours: 2),
          )
          ..settle();
        expect(rig.applied, isEmpty);
      },
      memo: AccountMemo(
        checkedFingerprint:
            '1|${_start.subtract(const Duration(days: 1)).millisecondsSinceEpoch}|0',
        checkedAt: _start.subtract(const Duration(hours: 1)),
      ).encode(),
    );

    _test('a failed connection fetches the figures again after 30 min', (rig) {
      final ended = _start.subtract(const Duration(minutes: 30));
      rig
        ..guard.setRunning(true)
        ..plan(expiresAt: ended, fetchedAgo: const Duration(hours: 1))
        ..settle()
        ..failing()
        ..settle();
      expect(rig.applied, ['profile.update']);
      expect(rig.standing.lock, AccountLock.none);
      rig.async.elapse(const Duration(minutes: 30));
      rig
        ..broken()
        ..settle();
      expect(rig.applied, ['profile.update', 'profile.update']);
    });

    _test('checking is published while the refresh runs', (rig) {
      rig
        ..gate = Completer<void>()
        ..plan(
          expiresIn: const Duration(minutes: -30),
          fetchedAgo: const Duration(hours: 1),
        )
        ..settle();
      expect(rig.standing.checking, isTrue);
      rig.onRemedy['profile.update'] = () =>
          rig.plan(expiresIn: const Duration(days: 30));
      rig
        ..gate!.complete()
        ..settle();
      expect(rig.standing.checking, isFalse);
      expect(rig.standing.lock, AccountLock.none);
    });

    _test('recheck refreshes a locked plan regardless of the gap', (rig) {
      rig
        ..guard.setRunning(true)
        ..plan()
        ..failing()
        ..settle();
      bool? clear;
      unawaited(rig.guard.recheck().then((value) => clear = value));
      rig.settle();
      expect(rig.applied.last, 'profile.update');
      expect(clear, isFalse);
      rig.onRemedy['profile.update'] = () =>
          rig.plan(expiresIn: const Duration(days: 30));
      unawaited(rig.guard.recheck().then((value) => clear = value));
      rig.settle();
      expect(clear, isTrue);
    });
  });

  group('resume', () {
    _test('a renewed plan starts the tunnel the guard stopped', (rig) {
      rig
        ..guard.setRunning(true)
        ..plan()
        ..failing()
        ..settle()
        ..guard.setRunning(false)
        ..plan(expiresIn: const Duration(days: 30))
        ..settle();
      expect(rig.applied.last, ConnectionRemedy.resumeAfterRenewal);
      expect(rig.notices.last.kind, AccountNoticeKind.resumed);
      expect(rig.notices.last.lock, AccountLock.expired);
      expect(rig.standing, AccountStanding.clear);
      rig.guard.setRunning(true);
      expect(rig.standing.stoppedByUs, isFalse);
    });

    _test('a start by the user drops the pending resume', (rig) {
      rig
        ..guard.setRunning(true)
        ..plan()
        ..failing()
        ..settle()
        ..guard.setRunning(false)
        ..guard.setRunning(true);
      expect(rig.standing.stoppedByUs, isFalse);
      rig
        ..guard.setRunning(false)
        ..plan(expiresIn: const Duration(days: 30))
        ..settle();
      expect(rig.applied, isNot(contains(ConnectionRemedy.resumeAfterRenewal)));
    });

    _test(
      'a stop restored from the store resumes after the process died',
      (rig) {
        rig
          ..plan(expiresIn: const Duration(days: 30))
          ..settle();
        expect(rig.applied, [ConnectionRemedy.resumeAfterRenewal]);
      },
      memo: const AccountMemo(
        stoppedProfile: 1,
        lockFingerprint: '1|0|0',
        lock: AccountLock.expired,
      ).encode(),
    );

    _test('a restored lock without an ended plan is cleared', (rig) {
      expect(rig.standing.lock, AccountLock.none);
    }, memo: const AccountMemo(lock: AccountLock.expired).encode());
  });

  group('connect anyway', () {
    _test('an override holds for the same figures only', (rig) {
      rig
        ..guard.setRunning(true)
        ..plan()
        ..failing()
        ..settle();
      unawaited(rig.guard.connectAnyway());
      rig
        ..guard.setRunning(false)
        ..guard.setRunning(true)
        ..broken()
        ..settle();
      expect(rig.standing.overridden, isTrue);
      expect(rig.standing.lock, AccountLock.none);
      expect(
        rig.applied.where((id) => id == ConnectionRemedy.stopForAccount),
        hasLength(1),
      );
      rig
        ..plan(expiresIn: const Duration(days: -2))
        ..failing()
        ..settle();
      expect(rig.standing.overridden, isFalse);
      expect(rig.standing.lock, AccountLock.expired);
    });

    _test('an override ends after 24 hours', (rig) {
      rig
        ..guard.setRunning(true)
        ..plan()
        ..settle();
      unawaited(rig.guard.connectAnyway());
      rig.settle();
      expect(rig.standing.overridden, isTrue);
      rig.async.elapse(const Duration(hours: 24));
      rig.verified();
      expect(rig.standing.overridden, isFalse);
    });
  });

  _test('the expiry moment re-evaluates without a fetch', (rig) {
    rig
      ..plan(expiresIn: const Duration(hours: 1))
      ..settle();
    expect(rig.reevaluations, 0);
    rig.async.elapse(const Duration(hours: 1));
    expect(rig.reevaluations, 1);
  });

  test('the memo survives an encode round trip', () {
    final memo = AccountMemo(
      overrideFingerprint: '1|2|3',
      overrideUntil: _start,
      stoppedProfile: 4,
      lockFingerprint: '4|5|6',
      lock: AccountLock.exhausted,
      checkedFingerprint: '4|5|6',
      checkedAt: _start,
    );
    expect(AccountMemo.decode(memo.encode()), memo);
    expect(AccountMemo.decode('not json'), const AccountMemo());
    expect(AccountMemo.decode(null), const AccountMemo());
  });

  test('the fingerprint ignores used traffic', () {
    final fact = SubscriptionFact(profileId: 1, expiresAt: _start, total: 9);
    expect(
      accountFingerprint(fact),
      accountFingerprint(
        SubscriptionFact(profileId: 1, expiresAt: _start, used: 5, total: 9),
      ),
    );
  });
}

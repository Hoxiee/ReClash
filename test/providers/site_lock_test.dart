import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rainclash/core/controller.dart';
import 'package:rainclash/core/interface.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/providers.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

class _SeededReport extends SiteLockReportState {
  _SeededReport(this.seed);

  final SiteLockReport seed;

  @override
  SiteLockReport? build() => seed;
}

void main() {
  test('a profile inherits legacy locks until its own list is edited', () {
    const legacy = SiteLock(id: 'old');
    const claude = SiteLock(id: 'claude');
    final container = ProviderContainer(
      overrides: [
        ...buildConfigOverrides(
          const Config(
            themeProps: defaultThemeProps,
            siteLocks: [legacy],
            currentProfileId: 1,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(configProvider, (_, _) {});
    final editor = container.read(profileSiteLocksProvider.notifier);
    expect(container.read(activeSiteLocksProvider), [legacy]);
    editor.setFor(1, [claude]);
    expect(container.read(activeSiteLocksProvider), [claude]);
    container.read(currentProfileIdProvider.notifier).value = 2;
    expect(container.read(activeSiteLocksProvider), [legacy]);
    editor.setFor(2, []);
    final saved = Config.fromJson(
      jsonDecode(jsonEncode(container.read(configProvider)))
          as Map<String, Object?>,
    );
    expect(saved.siteLocks, [legacy]);
    expect(saved.profileSiteLocks, {
      '1': [claude],
      '2': <SiteLock>[],
    });
    expect(container.read(activeSiteLocksProvider), isEmpty);
    container.read(currentProfileIdProvider.notifier).value = 1;
    expect(container.read(activeSiteLocksProvider), [claude]);
  });

  test('an unanswered push keeps the last report', () async {
    final core = _MockCore();
    const lock = SiteLock(
      id: 'lock',
      match: ['claude.ai'],
      exits: [SiteLockExit(type: 'ss', server: 'a.example', port: 443)],
    );
    const report = SiteLockReport(
      applied: true,
      locks: [SiteLockState(id: 'lock', status: SiteLockStatus.ready)],
    );
    when(
      () => core.setSiteLocks([lock], profileScope: '-'),
    ).thenAnswer((_) async => null);
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        siteLockReportStateProvider.overrideWith(() => _SeededReport(report)),
      ],
    );
    addTearDown(container.dispose);

    final state = container.read(siteLockReportStateProvider.notifier);

    expect(await state.push([lock]), isNull);
    verify(() => core.setSiteLocks([lock], profileScope: '-')).called(1);
    expect(state.state, report);
  });
}

import 'package:rainclash/common/common.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/pages/editor.dart';
import 'package:rainclash/providers/app.dart';
import 'package:rainclash/providers/database.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/views/config/sniffer.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

const _profileId = 1;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  Future<void> pumpView(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(
          () => TestProfiles([
            const Profile(
              id: _profileId,
              type: ProfileType.custom,
              autoUpdateDuration: Duration.zero,
            ),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container
        .read(viewSizeProvider.notifier)
        .update((_) => const Size(1200, 1000));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(child: SnifferView(_profileId)),
      ),
    );
    await tester.pump();
  }

  ProfileOverrides config() =>
      container.read(profilesProvider).getProfile(_profileId)!.overrides;

  void setKeys(Set<SnifferOverrideKey> keys) {
    container
        .read(profilesProvider.notifier)
        .updateProfile(
          _profileId,
          (profile) => profile.copyWith.overrides(snifferOverrideKeys: keys),
        );
  }

  void setSniffer(Sniffer sniffer) {
    container
        .read(profilesProvider.notifier)
        .updateProfile(
          _profileId,
          (profile) => profile.copyWith.overrides(sniffer: sniffer),
        );
  }

  String emptyLabel() =>
      currentAppLocalizations.nullTip(currentAppLocalizations.settingEntries);

  testWidgets('a fresh profile lists no entry', (tester) async {
    await pumpView(tester);

    expect(config().snifferOverrideKeys, isEmpty);
    expect(find.text(emptyLabel()), findsOneWidget);
  });

  testWidgets('a protocol picked from the sheet leaves its ports to mihomo', (
    tester,
  ) async {
    await pumpView(tester);

    await tester.tap(find.text(currentAppLocalizations.addSettingEntry));
    await tester.pumpAndSettle();
    expect(find.text(currentAppLocalizations.sniffProtocols), findsOneWidget);

    await Scrollable.ensureVisible(
      tester.element(find.text('QUIC')),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('QUIC'));
    await tester.pumpAndSettle();

    expect(config().snifferOverrideKeys, {SnifferOverrideKey.sniffQuic});
    expect(
      config().sniffer.sniffOf(SnifferOverrideKey.sniffQuic),
      const SnifferConfig(),
    );
    expect(find.text(emptyLabel()), findsNothing);
    expect(find.text(currentAppLocalizations.defaultText), findsOneWidget);
  });

  testWidgets('a toggle entry writes its value and can be removed', (
    tester,
  ) async {
    await pumpView(tester);
    setKeys({SnifferOverrideKey.enable});
    await tester.pump();

    expect(find.text(currentAppLocalizations.status), findsOneWidget);
    await tester.tap(find.byType(CommonSwitch).last);
    await tester.pump();
    expect(config().sniffer.enable, isTrue);

    await tester.tap(find.byTooltip(currentAppLocalizations.remove));
    await tester.pumpAndSettle();
    expect(config().snifferOverrideKeys, isEmpty);
    expect(find.text(emptyLabel()), findsOneWidget);
  });

  testWidgets('adds the skip threshold at the core default', (tester) async {
    await pumpView(tester);
    setSniffer(const Sniffer(skipThreshold: 9));
    await tester.pump();

    await tester.tap(find.text(currentAppLocalizations.addSettingEntry));
    await tester.pumpAndSettle();
    await tester.tap(find.text(currentAppLocalizations.skipThreshold));
    await tester.pumpAndSettle();

    expect(config().snifferOverrideKeys, {SnifferOverrideKey.skipThreshold});
    expect(config().sniffer.skipThreshold, 5);
  });

  testWidgets('a skip threshold entry writes the integer it is given', (
    tester,
  ) async {
    await pumpView(tester);
    setKeys({SnifferOverrideKey.skipThreshold});
    await tester.pump();

    await tester.tap(find.text(currentAppLocalizations.skipThreshold));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).keyboardType,
      const TextInputType.numberWithOptions(signed: true),
    );
    await tester.enterText(find.byType(TextField), '-1');
    await tester.tap(find.text(currentAppLocalizations.submit));
    await tester.pumpAndSettle();

    expect(config().sniffer.skipThreshold, -1);
    expect(find.text('-1'), findsOneWidget);
  });

  testWidgets('rejects a skip threshold above the core maximum', (
    tester,
  ) async {
    await pumpView(tester);
    setKeys({SnifferOverrideKey.skipThreshold});
    await tester.pump();

    await tester.tap(find.text(currentAppLocalizations.skipThreshold));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '255');
    await tester.tap(find.text(currentAppLocalizations.submit));
    await tester.pumpAndSettle();

    expect(config().sniffer.skipThreshold, 5);
    expect(
      find.text(
        currentAppLocalizations.numberRangeTip(
          currentAppLocalizations.skipThreshold,
          '-1',
          '$maxSnifferSkipThreshold',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('an emptied skip threshold is taken off and reset', (
    tester,
  ) async {
    await pumpView(tester);
    setSniffer(const Sniffer(skipThreshold: 9));
    setKeys({SnifferOverrideKey.skipThreshold});
    await tester.pump();

    await tester.tap(find.text(currentAppLocalizations.skipThreshold));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), ' ');
    await tester.tap(find.text(currentAppLocalizations.submit));
    await tester.pumpAndSettle();

    expect(config().snifferOverrideKeys, isEmpty);
    expect(config().sniffer, defaultSniffer);
    expect(find.text(currentAppLocalizations.skipThreshold), findsNothing);
  });

  testWidgets('a protocol page sets its own override destination', (
    tester,
  ) async {
    await pumpView(tester);
    setKeys({SnifferOverrideKey.sniffTls});
    await tester.pump();

    await tester.tap(find.text('TLS'));
    await tester.pumpAndSettle();
    expect(find.text(currentAppLocalizations.ports), findsOneWidget);
    expect(find.text(currentAppLocalizations.defaultText), findsNWidgets(2));

    await tester.tap(find.text(currentAppLocalizations.overrideDestination));
    await tester.pumpAndSettle();
    await tester.tap(find.text(currentAppLocalizations.disabled));
    await tester.pumpAndSettle();

    expect(
      config().sniffer.sniffOf(SnifferOverrideKey.sniffTls),
      const SnifferConfig(overrideDest: false),
    );
    expect(find.text(currentAppLocalizations.disabled), findsOneWidget);
  });

  testWidgets('a BITTORRENT page edits ports without a destination override', (
    tester,
  ) async {
    await pumpView(tester);
    setKeys({SnifferOverrideKey.sniffBittorrent});
    await tester.pump();

    await tester.tap(find.text('BITTORRENT'));
    await tester.pumpAndSettle();
    expect(find.text(currentAppLocalizations.ports), findsOneWidget);
    expect(
      find.text(currentAppLocalizations.overrideDestination),
      findsNothing,
    );

    final ports = find.ancestor(
      of: find.text(currentAppLocalizations.ports),
      matching: find.byType(ConfigListEditItem),
    );
    tester.widget<ConfigListEditItem>(ports).onChanged(
      tester.element(ports) as WidgetRef,
      const ['6881'],
    );
    await tester.pumpAndSettle();

    expect(config().sniffer.sniffOf(SnifferOverrideKey.sniffBittorrent).ports, [
      '6881',
    ]);
  });

  testWidgets('a protocol keeps its entry once its ports are emptied', (
    tester,
  ) async {
    await pumpView(tester);
    setKeys({SnifferOverrideKey.sniffTls});
    container
        .read(profilesProvider.notifier)
        .updateProfile(
          _profileId,
          (profile) => profile.copyWith.overrides(
            sniffer: profile.overrides.sniffer.withSniff(
              SnifferOverrideKey.sniffTls,
              const SnifferConfig(ports: ['443']),
            ),
          ),
        );
    await tester.pump();

    await tester.tap(find.text('TLS'));
    await tester.pumpAndSettle();
    final ports = find.ancestor(
      of: find.text(currentAppLocalizations.ports),
      matching: find.byType(ConfigListEditItem),
    );
    tester
        .widget<ConfigListEditItem>(ports)
        .onChanged(tester.element(ports) as WidgetRef, const []);
    await tester.pumpAndSettle();

    expect(config().snifferOverrideKeys, {SnifferOverrideKey.sniffTls});
    expect(
      config().sniffer.sniffOf(SnifferOverrideKey.sniffTls),
      const SnifferConfig(),
    );
  });

  testWidgets('quick edit opens the override document and applies it on exit', (
    tester,
  ) async {
    await pumpView(tester);
    setKeys({SnifferOverrideKey.parsePureIp});
    await tester.pump();

    await tester.tap(find.byTooltip(currentAppLocalizations.quickEdit));
    await tester.pumpAndSettle();
    final editor = tester.widget<EditorPage>(find.byType(EditorPage));
    expect(editor.content, contains('parse-pure-ip: true'));
    expect(editor.schema, EditorSchema.sniffer);

    final context = tester.element(find.byType(EditorPage));
    final popped = await editor.onPop!(
      context,
      currentAppLocalizations.sniffer,
      const EditorContent.text('sniff:\n  http:\n    ports: [80]\n'),
    );
    expect(popped, isTrue);
    expect(config().snifferOverrideKeys, {SnifferOverrideKey.sniffHttp});
    expect(
      config().sniffer.sniffOf(SnifferOverrideKey.sniffHttp),
      const SnifferConfig(ports: ['80']),
    );
  });
}

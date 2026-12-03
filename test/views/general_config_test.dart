import 'package:rainclash/common/common.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/app.dart';
import 'package:rainclash/providers/config.dart';
import 'package:rainclash/providers/database.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/views/config/general.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(1000, 3000);
  });

  tearDown(() => container.dispose());

  Future<void> pumpGeneralView(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: GeneralView()),
      ),
    );
    await tester.pumpAndSettle();
  }

  PatchClashConfig config() => container.read(patchClashConfigProvider);

  testWidgets('process lookup offers strict, always and off without a reload', (
    tester,
  ) async {
    await pumpGeneralView(tester);
    final l = currentAppLocalizations;
    final setupOnly = config().setupOnly;

    for (final (label, mode) in [
      (l.findProcessStrict, FindProcessMode.strict),
      (l.findProcessAlways, FindProcessMode.always),
      (l.findProcessOff, FindProcessMode.off),
    ]) {
      await tester.tap(find.text(l.findProcessMode));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(config().findProcessMode, mode);
      expect(config().setupOnly, setupOnly);
    }
    expect(find.text(l.findProcessModeDesc), findsOneWidget);
  });

  testWidgets('lists no override until one is added', (tester) async {
    await pumpGeneralView(tester);
    final l = currentAppLocalizations;

    expect(find.text(l.tcpConcurrent), findsNothing);
    expect(find.text(l.testUrl), findsNothing);
    expect(find.textContaining(l.generalOverrideDesc), findsOneWidget);

    await tester.tap(find.text(l.addOverrideEntry));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.tcpConcurrent));
    await tester.pumpAndSettle();
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    expect(config().generalOverrideKeys, {GeneralOverrideKey.tcpConcurrent});
    expect(config().tcpConcurrent, defaultClashConfig.tcpConcurrent);
    expect(find.text(l.tcpConcurrent), findsOneWidget);
  });

  testWidgets('removing an override resets its value', (tester) async {
    container
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) => state.copyWith(
            ipv6: true,
            generalOverrideKeys: {GeneralOverrideKey.ipv6},
          ),
        );
    await pumpGeneralView(tester);
    final l = currentAppLocalizations;
    expect(find.text('IPv6'), findsOneWidget);
    expect(find.textContaining(l.ipv6Desc), findsOneWidget);

    await tester.tap(find.byTooltip(l.remove));
    await tester.pumpAndSettle();

    expect(config().generalOverrideKeys, isEmpty);
    expect(config().ipv6, defaultClashConfig.ipv6);
    expect(find.text('IPv6'), findsNothing);
  });

  testWidgets('the test URL takes only a URL', (tester) async {
    container
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) =>
              state.copyWith(generalOverrideKeys: {GeneralOverrideKey.testUrl}),
        );
    await pumpGeneralView(tester);
    final l = currentAppLocalizations;

    await tester.tap(find.text(l.testUrl));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'not a url');
    await tester.tap(find.text(l.submit));
    await tester.pumpAndSettle();
    expect(find.text(l.urlTip(l.testUrl)), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'https://probe.test/204');
    await tester.tap(find.text(l.submit));
    await tester.pumpAndSettle();
    expect(config().testUrl, 'https://probe.test/204');
  });
}

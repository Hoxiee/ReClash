import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rainclash/common/app_ports.dart';
import 'package:rainclash/core/desktop/privilege.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/ui/ui.dart';
import 'package:rainclash/widgets/tun_privilege_setup_dialog.dart';

import '../helpers/test_app.dart';

class _Window extends Mock implements WindowPort {}

class _FakeSetupAction extends SetupAction {
  final List<Completer<Object?>> authorizations = [];
  final List<bool> tunChanges = [];

  @override
  Future<Object?> authorizeTun() {
    final completer = Completer<Object?>();
    authorizations.add(completer);
    return completer.future;
  }

  @override
  Future<void> setTunEnabled(bool enabled) async => tunChanges.add(enabled);
}

void main() {
  late _FakeSetupAction setupAction;
  late ProviderContainer container;
  late _Window window;
  WindowPort? previousWindow;

  setUp(() {
    window = _Window();
    when(window.show).thenAnswer((_) async {});
    previousWindow = windowPort;
    windowPort = window;
    setupAction = _FakeSetupAction();
    container = ProviderContainer(
      overrides: [setupActionProvider.overrideWith(() => setupAction)],
    );
  });

  tearDown(() {
    windowPort = previousWindow;
    container.dispose();
  });

  Future<void> open(
    WidgetTester tester, {
    DesktopPrivilegeSetup setup = DesktopPrivilegeSetup.install,
    String platform = 'linux',
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showTunPrivilegeSetup(
                  ref: ref,
                  setup: setup,
                  platform: platform,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('explains a Linux install before any system prompt', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Set up TUN'), findsOneWidget);
    expect(
      find.text('The administrator password is needed once for this version'),
      findsOneWidget,
    );
    expect(setupAction.authorizations, isEmpty);
  });

  for (final platform in ['windows', 'linux', 'macos']) {
    testWidgets('a $platform update authorizes without a setup dialog', (
      tester,
    ) async {
      await open(
        tester,
        setup: DesktopPrivilegeSetup.update,
        platform: platform,
      );
      verify(window.show).called(1);
      expect(setupAction.authorizations, hasLength(1));
      expect(find.byType(TunPrivilegeSetupDialog), findsNothing);
      setupAction.authorizations.single.complete(null);
      await tester.pumpAndSettle();
      expect(find.byType(CommonDialog), findsNothing);
    });

    for (final throws in [false, true]) {
      testWidgets('a $platform update failure is visible (throws: $throws)', (
        tester,
      ) async {
        await open(
          tester,
          setup: DesktopPrivilegeSetup.update,
          platform: platform,
        );
        final error = DesktopPrivilegeException('${platform}_cancelled');
        if (throws) {
          setupAction.authorizations.single.completeError(error);
        } else {
          setupAction.authorizations.single.complete(error);
        }
        await tester.pumpAndSettle();
        expect(find.byType(CommonDialog), findsOneWidget);
        expect(find.byType(TunPrivilegeSetupDialog), findsNothing);
      });
    }
  }

  testWidgets(
    'a hidden window opens before initial Linux setup asks for input',
    (tester) async {
      final shown = Completer<void>();
      when(window.show).thenAnswer((_) => shown.future);
      await open(tester);
      expect(find.byType(TunPrivilegeSetupDialog), findsNothing);
      shown.complete();
      await tester.pumpAndSettle();
      expect(find.byType(TunPrivilegeSetupDialog), findsOneWidget);
      expect(setupAction.authorizations, isEmpty);
    },
  );

  testWidgets('a Windows install keeps Without TUN and the one-time point', (
    tester,
  ) async {
    await open(tester, platform: 'windows');
    expect(find.text('Without TUN'), findsOneWidget);
    expect(
      find.text('Windows asks for confirmation once for this version'),
      findsOneWidget,
    );
  });

  testWidgets('confirming locks the dialog until the setup settles', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Set up'));
    await tester.pump();
    expect(setupAction.authorizations, hasLength(1));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Not now'))
          .onPressed,
      isNull,
    );
    setupAction.authorizations.single.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(TunPrivilegeSetupDialog), findsNothing);
  });

  testWidgets('a failed setup stays open with its reason and a retry', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Set up'));
    await tester.pump();
    setupAction.authorizations.single.complete(
      const DesktopPrivilegeException('linux_cancelled'),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TunPrivilegeSetupDialog), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(setupAction.authorizations, hasLength(2));
    setupAction.authorizations.last.complete(null);
    await tester.pumpAndSettle();
  });

  testWidgets('not now quiets the prompt until TUN is asked for again', (
    tester,
  ) async {
    container
        .read(tunPrivilegeSetupProvider.notifier)
        .request(DesktopPrivilegeSetup.install, explicit: false);
    await open(tester);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    final setup = container.read(tunPrivilegeSetupProvider.notifier);
    expect(container.read(tunPrivilegeSetupProvider), isNull);
    setup.request(DesktopPrivilegeSetup.install, explicit: false);
    expect(container.read(tunPrivilegeSetupProvider), isNull);
    setup.request(DesktopPrivilegeSetup.install, explicit: true);
    expect(
      container.read(tunPrivilegeSetupProvider),
      DesktopPrivilegeSetup.install,
    );
    expect(setupAction.authorizations, isEmpty);
  });

  testWidgets('without TUN turns TUN off instead of installing', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Without TUN'));
    await tester.pumpAndSettle();
    expect(setupAction.tunChanges, [false]);
    expect(setupAction.authorizations, isEmpty);
  });

  testWidgets('an unavailable backend offers no setup', (tester) async {
    await open(tester, setup: DesktopPrivilegeSetup.unavailable);
    expect(find.text('Set up'), findsNothing);
    expect(find.text('Without TUN'), findsOneWidget);
  });
}

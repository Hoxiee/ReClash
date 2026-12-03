import 'dart:io';

import 'package:rainclash/common/common.dart';
import 'package:rainclash/l10n/l10n.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/subscriptions/metadata/preferences.dart';
import 'package:rainclash/ui/prism_theme.dart';
import 'package:rainclash/views/profiles/edit.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

/// The edit page disposes the profile by scheduling an auto-apply; keep that a
/// no-op so the setup machinery never runs in a widget test.
class _NoopSetupAction extends SetupAction {
  @override
  void autoApplyProfile() {}
}

Profile _urlProfile() =>
    Profile.normal(label: 'test', url: 'https://example.com/sub');

/// Pumps [EditProfileView] inside a page route, with an
/// outside focus node so escape behavior can be asserted.
Future<FocusNode> pumpEditProfile(
  WidgetTester tester, {
  Profile? profile,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(900, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer(
    overrides: [
      setupActionProvider.overrideWith(() => _NoopSetupAction()),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  // Unmount the widget tree before the container is disposed so State.dispose
  // (which reads a provider) runs against a live container. Teardowns run LIFO,
  // so this must be registered after `container.dispose`.
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
  });
  globalState.container = container;
  container.read(viewSizeProvider.notifier).value = const Size(900, 800);

  final outsideFocus = FocusNode();
  addTearDown(outsideFocus.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: globalState.navigatorKey,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          AppUiLocalizations.delegate,
          AppPrismUiLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        builder: (context, child) {
          return PrismThemeBridge(child: wrapAppScopes(context, child!));
        },
        home: Scaffold(
          body: Column(
            children: [
              Focus(focusNode: outsideFocus, child: const SizedBox()),
              Expanded(
                child: Navigator(
                  pages: [
                    MaterialPage(
                      child: Builder(
                        builder: (context) => Scaffold(
                          body: EditProfileView(
                            profile: profile ?? _urlProfile(),
                          ),
                        ),
                      ),
                    ),
                  ],
                  onDidRemovePage: (_) {},
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();

  outsideFocus.requestFocus();
  await tester.pump();
  return outsideFocus;
}

bool _isInAppBar() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context?.findAncestorWidgetOfExactType<AppBar>() != null;
}

bool _isTextFieldFocused() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context?.findAncestorWidgetOfExactType<EditableText>() != null;
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('edit_profile_focus_test');
    await useAppPaths(tempDir);
    globalState.packageInfo = PackageInfo(
      appName: 'RainClash',
      packageName: 'com.rainclash',
      version: '1.0.0',
      buildNumber: '1',
    );
  });

  tearDownAll(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('tabbing into the edit page reaches the form past its bar', (
    tester,
  ) async {
    final outsideFocus = await pumpEditProfile(tester);
    expect(FocusManager.instance.primaryFocus, outsideFocus);

    for (var i = 0; i < 4 && !_isTextFieldFocused(); i++) {
      if (i > 0) {
        expect(_isInAppBar(), isTrue);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(_isTextFieldFocused(), isTrue);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byTooltip('Save'), findsOneWidget);
  });

  testWidgets(
    'the profile file row shows its size and update time without chips',
    (tester) async {
      await pumpEditProfile(tester);
      final row = find.widgetWithText(
        DecorationListItem,
        currentAppLocalizations.profile,
      );
      final listView = find
          .descendant(
            of: find.byType(EditProfileView),
            matching: find.byType(ListView),
          )
          .first;
      for (var scroll = 0; scroll < 20 && row.evaluate().isEmpty; scroll++) {
        await tester.drag(listView, const Offset(0, -300));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.byType(LastUpdateTimeText)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text(0.traffic.show)),
        findsOneWidget,
      );
      expect(find.byType(MetaChip), findsNothing);
    },
  );

  testWidgets(
    'provider interval is enabled by default with the shared switch',
    (tester) async {
      await pumpEditProfile(tester);
      final providerSwitch = find.descendant(
        of: find.byKey(const ValueKey(#providerInterval)),
        matching: find.byType(CommonSwitch),
      );
      expect(tester.widget<CommonSwitch>(providerSwitch).value, isTrue);
      expect(find.byType(Switch), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final intervalOverride in [true, false]) {
    for (final tapRow in [true, false]) {
      testWidgets(
        'provider interval ${tapRow ? 'row' : 'switch'} toggles and saves '
        'an override of $intervalOverride without changing auto update',
        (tester) async {
          final profile = _urlProfile().copyWith(
            subscriptionPreferences: SubscriptionPreferences(
              intervalOverride: intervalOverride,
            ),
          );
          await pumpEditProfile(
            tester,
            profile: profile,
            overrides: [
              profilesProvider.overrideWith(() => TestProfiles([profile])),
            ],
          );
          final row = find.byKey(const ValueKey(#providerInterval));
          final providerSwitch = find.descendant(
            of: row,
            matching: find.byType(CommonSwitch),
          );
          final autoUpdateSwitch = find.descendant(
            of: find.byKey(const ValueKey(#autoUpdate)),
            matching: find.byType(CommonSwitch),
          );
          expect(
            tester.widget<CommonSwitch>(providerSwitch).value,
            !intervalOverride,
          );
          await tester.ensureVisible(providerSwitch);
          await tester.tap(
            tapRow
                ? find.descendant(
                    of: row,
                    matching: find.text(
                      currentAppLocalizations.subscriptionUseProviderInterval,
                    ),
                  )
                : providerSwitch,
          );
          await tester.pump();
          expect(
            tester.widget<CommonSwitch>(providerSwitch).value,
            intervalOverride,
          );
          expect(tester.widget<CommonSwitch>(autoUpdateSwitch).value, isTrue);
          await tester.tap(find.byTooltip('Save'));
          await tester.pump();

          final saved = globalState.container.read(profilesProvider).single;
          expect(
            saved.subscriptionPreferences.intervalOverride,
            !intervalOverride,
          );
          expect(saved.autoUpdate, profile.autoUpdate);
          expect(saved.autoUpdateDuration, profile.autoUpdateDuration);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('saving with auto update off ignores an emptied interval', (
    tester,
  ) async {
    final profile = _urlProfile();
    await pumpEditProfile(
      tester,
      profile: profile,
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
      ],
    );
    final interval = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.controller?.text == '${profile.autoUpdateDuration.inMinutes}',
    );

    await tester.enterText(interval, '');
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey(#autoUpdate)),
        matching: find.byType(CommonSwitch),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Save'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final saved = globalState.container.read(profilesProvider).single;
    expect(saved.autoUpdate, isFalse);
    expect(saved.autoUpdateDuration, profile.autoUpdateDuration);
  });
}

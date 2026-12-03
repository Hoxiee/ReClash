import 'dart:async';

import 'package:rainclash/widgets/settings/setting_target.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/l10n/l10n.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/action.dart';
import 'package:rainclash/providers/app.dart';
import 'package:rainclash/providers/config.dart';
import 'package:rainclash/providers/database.dart';
import 'package:rainclash/providers/provider_settings.dart';
import 'package:rainclash/providers/state.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/views/access.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

Package _package(
  String name, {
  String? label,
  bool system = false,
  bool internet = true,
  int lastUpdateTime = 0,
}) {
  return Package(
    packageName: name,
    label: label ?? name.split('.').last,
    system: system,
    internet: internet,
    lastUpdateTime: lastUpdateTime,
  );
}

final _packages = [
  _package('com.example.browser', label: 'Browser'),
  _package('com.example.chat', label: 'Chat'),
  _package('com.android.settings', label: 'Settings', system: true),
  _package('com.example.offline', label: 'Offline', internet: false),
];

class _TestSystemAction extends SystemAction {
  bool installedAppsPermissionGranted = true;
  bool grantOnRequest = true;
  int requestCount = 0;
  int loadCount = 0;
  List<Package> grantedPackages = const [];
  Future<List<String>> Function(String region) match = (_) async => [];
  int matchCount = 0;

  @override
  Future<List<String>> getDomesticPackageNames(String regionCode) {
    matchCount++;
    return match(regionCode);
  }

  @override
  Future<List<Package>> getPackages() async {
    loadCount++;
    if (installedAppsPermissionGranted && grantedPackages.isNotEmpty) {
      ref.read(packagesProvider.notifier).value = grantedPackages;
    }
    return ref.read(packagesProvider);
  }

  @override
  Future<bool> isInstalledAppsPermissionGranted() async =>
      installedAppsPermissionGranted;

  @override
  Future<bool> requestInstalledAppsPermission() async {
    requestCount++;
    installedAppsPermissionGranted = grantOnRequest;
    return grantOnRequest;
  }
}

Future<void> openBarMenu(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(AppBar),
      matching: find.byGlyph(AppGlyphs.more),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late _TestSystemAction systemAction;
  late Set<String> requiredApps;
  late Set<String> providedApps;

  setUp(() {
    systemAction = _TestSystemAction();
    requiredApps = {};
    providedApps = {};
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        providerRequiredAppsProvider.overrideWith((_) => requiredApps),
        providerAppsProvider.overrideWith(
          (_) async => ProviderApps(excluded: providedApps),
        ),
        systemActionProvider.overrideWith(() => systemAction),
      ],
    );
    globalState.container = container;
    container.listen(appSettingProvider, (_, _) {}, fireImmediately: true);
    container.listen(vpnSettingProvider, (_, _) {}, fireImmediately: true);
    container.listen(
      accessControlStateProvider,
      (_, _) {},
      fireImmediately: true,
    );
    container.listen(packagesProvider, (_, _) {}, fireImmediately: true);
    container.read(packagesProvider.notifier).value = _packages;
  });

  tearDown(() => container.dispose());

  void seedAccessControl(AccessControlProps props) {
    container.read(vpnSettingProvider.notifier).value = const VpnProps()
        .copyWith(accessControlProps: props);
  }

  Future<void> pumpAccessView(
    WidgetTester tester, {
    String? settingId,
    Size size = const Size(1400, 1400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    container.read(viewSizeProvider.notifier).update((_) => size);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: SettingsRevealScope(
            targetId: settingId,
            child: const AccessView(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 301));
  }

  Finder smartSelectButton() => find.widgetWithText(
    TonalButton,
    AppLocalizations.current.intelligentSelected,
  );

  Finder selectionDialog() => find.widgetWithText(
    CommonDialog,
    AppLocalizations.current.intelligentSelected,
  );

  Future<void> teardownView(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
  }

  for (final mode in AccessControlMode.values) {
    testWidgets('required apps stay locked in $mode', (tester) async {
      requiredApps = {'com.example.browser'};
      seedAccessControl(
        AccessControlProps(
          enable: true,
          mode: mode,
          acceptList: ['com.example.browser'],
          rejectReleased: ['com.example.browser'],
        ),
      );
      await pumpAccessView(tester);
      await tester.pumpAndSettle();
      final row = tester.widget<PackageListItem>(
        find.byKey(const Key('com.example.browser')),
      );
      expect(row.requiredByProvider, isTrue);
      expect(row.onChanged, isNull);
      expect(row.value, mode == AccessControlMode.rejectSelected);
      expect(
        find.text(AppLocalizations.current.providerPolicyRequired),
        findsOneWidget,
      );
      expect(
        find.text(AppLocalizations.current.providerPolicyAppsNotice),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip(AppLocalizations.current.selectAll));
      await tester.pumpAndSettle();
      final after = tester.widget<PackageListItem>(
        find.byKey(const Key('com.example.browser')),
      );
      expect(after.value, mode == AccessControlMode.rejectSelected);
      expect(after.onChanged, isNull);
      await teardownView(tester);
    });
  }

  testWidgets(
    'a deep setting opens its existing panel without changing access',
    (tester) async {
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester, settingId: 'access.noNetworkApp');
      await tester.pumpAndSettle();
      expect(find.byType(AccessControlPanel), findsOneWidget);
      final anchor = find.byWidgetPredicate(
        (widget) =>
            widget is SettingTarget && widget.spec.id == 'access.noNetworkApp',
      );
      expect(anchor, findsOneWidget);
      expect(tester.getRect(anchor).bottom, lessThanOrEqualTo(1400));
      expect(
        container.read(accessControlStateProvider).isFilterNonInternetApp,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  group('visible package list', () {
    testWidgets('hides system and offline apps by default', (tester) async {
      seedAccessControl(const AccessControlProps(enable: true));

      await pumpAccessView(tester);

      expect(find.text('Browser'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('Settings'), findsNothing);
      expect(find.text('Offline'), findsNothing);

      await teardownView(tester);
    });

    testWidgets('shows system apps once the filter is disabled', (
      tester,
    ) async {
      seedAccessControl(
        const AccessControlProps(enable: true, isFilterSystemApp: false),
      );

      await pumpAccessView(tester);

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Offline'), findsNothing);

      await teardownView(tester);
    });

    testWidgets('shows offline apps once the internet filter is disabled', (
      tester,
    ) async {
      seedAccessControl(
        const AccessControlProps(enable: true, isFilterNonInternetApp: false),
      );

      await pumpAccessView(tester);

      expect(find.text('Offline'), findsOneWidget);
      expect(find.text('Settings'), findsNothing);

      await teardownView(tester);
    });

    testWidgets('the settings sub menu shows system apps from a check', (
      tester,
    ) async {
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester);
      final l10n = AppLocalizations.current;
      Finder inMenu(Finder finder) =>
          find.descendant(of: find.byType(CommonPopupMenu), matching: finder);

      await openBarMenu(tester);
      await tester.tap(inMenu(find.text(l10n.settings)).last);
      await tester.pumpAndSettle();
      expect(inMenu(find.text(l10n.source)), findsOneWidget);
      await tester.tap(inMenu(find.text(l10n.systemApp)));
      await tester.pumpAndSettle();

      final state = container.read(accessControlStateProvider);
      expect(state.isFilterSystemApp, isFalse);
      expect(state.isFilterNonInternetApp, isTrue);
      expect(find.byType(CommonPopupMenu), findsNothing);
      expect(find.text('Settings'), findsOneWidget);

      await teardownView(tester);
    });

    testWidgets('the settings sub menu switches the mode', (tester) async {
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester);
      final l10n = AppLocalizations.current;
      Finder inMenu(Finder finder) =>
          find.descendant(of: find.byType(CommonPopupMenu), matching: finder);

      await openBarMenu(tester);
      await tester.tap(inMenu(find.text(l10n.settings)).last);
      await tester.pumpAndSettle();
      await tester.tap(inMenu(find.text(l10n.whitelistMode)));
      await tester.pumpAndSettle();

      expect(
        container.read(accessControlStateProvider).mode,
        AccessControlMode.acceptSelected,
      );
      await openBarMenu(tester);
      expect(inMenu(find.text(l10n.whitelistMode)), findsOneWidget);

      await teardownView(tester);
    });

    testWidgets('sorts by name when the name sort is selected', (tester) async {
      seedAccessControl(
        const AccessControlProps(enable: true, sort: AccessSortType.name),
      );

      await pumpAccessView(tester);

      final labels = tester
          .widgetList<PackageListItem>(find.byType(PackageListItem))
          .map((item) => item.package.label)
          .toList();
      expect(labels, ['Browser', 'Chat']);

      await teardownView(tester);
    });
  });

  group('search', () {
    testWidgets('filters by label and by package name', (tester) async {
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester);

      container.read(queryProvider(QueryTag.access).notifier).value = 'chat';
      await tester.pump();
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('Browser'), findsNothing);

      container.read(queryProvider(QueryTag.access).notifier).value =
          'com.example.browser';
      await tester.pump();
      expect(find.text('Browser'), findsOneWidget);
      expect(find.text('Chat'), findsNothing);

      await teardownView(tester);
    });

    testWidgets('ignores case and needs every term to match', (tester) async {
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester);

      container.read(queryProvider(QueryTag.access).notifier).value = 'CHAT';
      await tester.pump();
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('Browser'), findsNothing);

      container.read(queryProvider(QueryTag.access).notifier).value =
          'EXAMPLE browser';
      await tester.pump();
      expect(find.text('Browser'), findsOneWidget);
      expect(find.text('Chat'), findsNothing);

      await teardownView(tester);
    });

    testWidgets('the app bar search field filters the list', (tester) async {
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester);

      await tester.tap(find.byGlyph(AppGlyphs.search));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'nothing matches');
      await tester.pumpAndSettle();

      expect(find.text('Browser'), findsNothing);
      expect(
        find.text(AppLocalizations.current.noSearchResults),
        findsOneWidget,
      );

      await teardownView(tester);
    });
  });

  group('selection', () {
    testWidgets('tapping a package adds and removes it from the list', (
      tester,
    ) async {
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester);
      final l10n = AppLocalizations.current;
      expect(smartSelectButton(), findsOneWidget);
      expect(find.text(l10n.accessControlSelectedCount(0)), findsNothing);

      await tester.tap(find.text('Browser'));
      await tester.pump();
      expect(container.read(accessControlStateProvider).currentList, [
        'com.example.browser',
      ]);
      expect(smartSelectButton(), findsNothing);
      expect(find.text(l10n.accessControlSelectedCount(1)), findsOneWidget);

      await tester.tap(find.text('Browser'));
      await tester.pump();
      expect(container.read(accessControlStateProvider).currentList, isEmpty);
      expect(smartSelectButton(), findsOneWidget);
      expect(find.text(l10n.accessControlSelectedCount(0)), findsNothing);

      await teardownView(tester);
    });

    testWidgets('a provider app the user took out offers a tag to hand it '
        'back', (tester) async {
      providedApps = {'com.example.browser'};
      seedAccessControl(
        const AccessControlProps(
          enable: true,
          rejectReleased: ['com.example.browser'],
        ),
      );
      await pumpAccessView(tester);
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.current;
      expect(find.text(l10n.providerSettingManaged), findsNothing);

      await tester.tap(find.text(l10n.providerSettingReturn));
      await tester.pumpAndSettle();
      expect(
        container.read(accessControlStateProvider).rejectReleased,
        isEmpty,
      );
      expect(find.text(l10n.providerSettingReturn), findsNothing);
      expect(find.text(l10n.providerSettingManaged), findsOneWidget);
      await teardownView(tester);
    });

    testWidgets('the bar at the foot says access control is off and turns '
        'it on', (tester) async {
      seedAccessControl(const AccessControlProps());
      await pumpAccessView(tester);
      final l10n = AppLocalizations.current;

      expect(find.text(l10n.accessControlDisabledDesc), findsOneWidget);
      expect(smartSelectButton(), findsNothing);
      await tester.tap(find.widgetWithText(TonalButton, l10n.turnOn));
      await tester.pump();

      expect(container.read(accessControlStateProvider).enable, isTrue);
      expect(find.text(l10n.accessControlDisabledDesc), findsNothing);
      expect(find.text(l10n.accessControlNotAllowDesc), findsOneWidget);

      await teardownView(tester);
    });

    testWidgets('the bar at the foot follows the mode and counts the '
        'selected apps', (tester) async {
      seedAccessControl(
        const AccessControlProps(
          enable: true,
          rejectList: ['com.example.browser'],
        ),
      );
      await pumpAccessView(tester);
      final l10n = AppLocalizations.current;

      expect(find.text(l10n.accessControlNotAllowDesc), findsOneWidget);
      expect(find.text(l10n.accessControlSelectedCount(1)), findsOneWidget);

      await tester.tap(find.text('Chat'));
      await tester.pump();
      expect(find.text(l10n.accessControlSelectedCount(2)), findsOneWidget);

      container
          .read(accessControlStateProvider.notifier)
          .update(
            (state) => state.copyWith(mode: AccessControlMode.acceptSelected),
          );
      await tester.pump();
      expect(find.text(l10n.accessControlAllowDesc), findsOneWidget);
      expect(find.text(l10n.accessControlSelectedCount(0)), findsNothing);
      expect(smartSelectButton(), findsOneWidget);

      await teardownView(tester);
    });

    testWidgets('select all stands beside search, then folds for save', (
      tester,
    ) async {
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester);

      expect(
        find.ancestor(
          of: find.byTooltip('Select all'),
          matching: find.ancestor(
            of: find.byTooltip('Search'),
            matching: find.byType(TonalButtonGroup),
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(
        [...container.read(accessControlStateProvider).currentList]..sort(),
        ['com.example.browser', 'com.example.chat'],
      );

      expect(find.byTooltip('Save'), findsOneWidget);
      expect(find.byTooltip('Deselect all'), findsNothing);
      await openBarMenu(tester);
      await tester.tap(find.text('Deselect all'));
      await tester.pumpAndSettle();
      expect(container.read(accessControlStateProvider).currentList, isEmpty);

      await teardownView(tester);
    });

    testWidgets('regional app suggestions require a selected country', (
      tester,
    ) async {
      const initial = AccessControlProps(
        enable: true,
        rejectList: ['com.example.chat'],
      );
      seedAccessControl(initial);
      await pumpAccessView(tester);

      await openBarMenu(tester);
      await tester.tap(find.text('Action'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppLocalizations.current.intelligentSelected));
      await tester.pumpAndSettle();

      expect(container.read(appSettingProvider).regionCode, isNull);
      expect(container.read(accessControlStateProvider).currentList, [
        'com.example.chat',
      ]);
      await teardownView(tester);
    });

    testWidgets('the bar menu turns access control off and on', (tester) async {
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester);
      final l10n = AppLocalizations.current;
      Finder inMenu(Finder finder) =>
          find.descendant(of: find.byType(CommonPopupMenu), matching: finder);
      Finder checkOn(String label) => inMenu(
        find.descendant(
          of: find.ancestor(of: find.text(label), matching: find.byType(Row)),
          matching: find.byGlyph(AppGlyphs.check),
        ),
      );

      await openBarMenu(tester);
      expect(inMenu(find.text(l10n.accessControl)), findsOneWidget);
      expect(inMenu(find.text(l10n.blacklistMode)), findsOneWidget);
      expect(checkOn(l10n.turnOn), findsOneWidget);
      expect(checkOn(l10n.turnOff), findsNothing);

      await tester.tap(inMenu(find.text(l10n.turnOff)));
      await tester.pumpAndSettle();
      expect(container.read(accessControlStateProvider).enable, isFalse);

      await openBarMenu(tester);
      expect(checkOn(l10n.turnOn), findsNothing);
      expect(checkOn(l10n.turnOff), findsOneWidget);

      await tester.tap(inMenu(find.text(l10n.turnOn)));
      await tester.pumpAndSettle();
      expect(container.read(accessControlStateProvider).enable, isTrue);

      await teardownView(tester);
    });

    testWidgets('searching selects then clears only the matching apps', (
      tester,
    ) async {
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester);

      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'chat');
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(container.read(accessControlStateProvider).currentList, [
        'com.example.chat',
      ]);

      await tester.tap(find.byTooltip('Deselect all'));
      await tester.pumpAndSettle();
      expect(container.read(accessControlStateProvider).currentList, isEmpty);

      await teardownView(tester);
    });

    testWidgets('selection targets the accept list in accept mode', (
      tester,
    ) async {
      seedAccessControl(
        const AccessControlProps(
          enable: true,
          mode: AccessControlMode.acceptSelected,
        ),
      );
      await pumpAccessView(tester);

      await tester.tap(find.text('Chat'));
      await tester.pump();

      final state = container.read(accessControlStateProvider);
      expect(state.acceptList, ['com.example.chat']);
      expect(state.rejectList, isEmpty);

      await teardownView(tester);
    });
  });

  testWidgets('asks the platform for the app list on every entry', (
    tester,
  ) async {
    systemAction.grantedPackages = [
      ..._packages,
      _package('com.example.fresh', label: 'Fresh'),
    ];
    seedAccessControl(const AccessControlProps(enable: true));

    await pumpAccessView(tester);

    expect(systemAction.loadCount, 1);
    expect(find.text('Fresh'), findsOneWidget);

    await teardownView(tester);
  });

  group('regional app selection', () {
    const initial = AccessControlProps(
      enable: true,
      mode: AccessControlMode.acceptSelected,
      acceptList: ['com.example.chat'],
      rejectList: ['com.example.browser'],
    );

    Future<void> openSelection(WidgetTester tester) async {
      await openBarMenu(tester);
      await tester.tap(find.text('Action'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppLocalizations.current.intelligentSelected));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
    }

    Future<void> start(WidgetTester tester) async {
      seedAccessControl(initial);
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(regionCode: 'RU'));
      await pumpAccessView(tester);
      await openSelection(tester);
    }

    testWidgets('the empty selection shortcut confirms before replacing '
        'either list', (tester) async {
      final empty = initial.copyWith(acceptList: []);
      seedAccessControl(empty);
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(regionCode: 'RU'));
      systemAction.match = (_) async => ['com.example.chat'];
      await pumpAccessView(tester);
      final l10n = AppLocalizations.current;

      await tester.tap(smartSelectButton());
      await tester.pumpAndSettle();
      expect(selectionDialog(), findsOneWidget);
      final message = tester.widget<SelectableText>(
        find.descendant(
          of: selectionDialog(),
          matching: find.byType(SelectableText),
        ),
      );
      expect(
        message.textSpan!.toPlainText(),
        l10n.regionAppsPreview(l10n.regionRussia, 1, 3),
      );
      expect(container.read(accessControlStateProvider), empty);
      await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
      await tester.pumpAndSettle();
      expect(container.read(accessControlStateProvider), empty);
      expect(smartSelectButton(), findsOneWidget);

      await tester.tap(smartSelectButton());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, l10n.replace));
      await tester.pumpAndSettle();
      final selected = container.read(accessControlStateProvider);
      expect(selected.rejectList, ['com.example.chat']);
      expect(selected.acceptList, [
        'com.example.browser',
        'com.android.settings',
        'com.example.offline',
      ]);
      expect(selected.mode, empty.mode);
      expect(smartSelectButton(), findsNothing);
      expect(container.read(vpnSettingProvider).accessControlProps, empty);
      await teardownView(tester);
    });

    testWidgets('the shortcut is disabled during scanning and recovers '
        'after a failure', (tester) async {
      final empty = initial.copyWith(acceptList: []);
      seedAccessControl(empty);
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(regionCode: 'RU'));
      final gate = Completer<List<String>>();
      systemAction.match = (_) => gate.future;
      await pumpAccessView(tester);
      final picked = tester.widget<TonalButton>(smartSelectButton()).onPressed;

      await tester.tap(smartSelectButton());
      await tester.pump();
      expect(container.read(loadingProvider(LoadingTag.access)), isTrue);
      expect(tester.widget<TonalButton>(smartSelectButton()).onPressed, isNull);
      picked!();
      expect(systemAction.matchCount, 1);

      gate.completeError(PlatformException(code: 'unavailable'));
      await tester.pumpAndSettle();
      expect(selectionDialog(), findsNothing);
      expect(container.read(accessControlStateProvider), empty);
      expect(container.read(loadingProvider(LoadingTag.access)), isFalse);
      await tester.tap(
        find.widgetWithText(TextButton, AppLocalizations.current.confirm),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TonalButton>(smartSelectButton()).onPressed,
        isNotNull,
      );
      expect(smartSelectButton().hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await teardownView(tester);
    });

    testWidgets('the shortcut stays usable after scrolling a narrow page', (
      tester,
    ) async {
      seedAccessControl(const AccessControlProps(enable: true));
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(regionCode: 'RU'));
      container.read(packagesProvider.notifier).value = List.generate(
        30,
        (index) => _package('com.example.app$index'),
      );
      systemAction.match = (_) async => ['com.example.app0'];
      await pumpAccessView(tester, size: const Size(360, 640));

      expect(smartSelectButton().hitTestable(), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(smartSelectButton().hitTestable(), findsOneWidget);
      await tester.tap(smartSelectButton());
      await tester.pumpAndSettle();
      expect(selectionDialog(), findsOneWidget);
      await tester.tap(
        find.widgetWithText(TextButton, AppLocalizations.current.cancel),
      );
      await tester.pumpAndSettle();
      expect(container.read(accessControlStateProvider).currentList, isEmpty);
      await teardownView(tester);
    });

    testWidgets('replaces both draft lists only after confirmation', (
      tester,
    ) async {
      systemAction.match = (region) async {
        expect(region, 'RU');
        return ['com.example.browser', 'not.installed', 'com.example.browser'];
      };
      await start(tester);
      await tester.pumpAndSettle();
      expect(selectionDialog(), findsOneWidget);
      expect(container.read(accessControlStateProvider), initial);
      expect(container.read(vpnSettingProvider).accessControlProps, initial);
      await tester.tap(
        find.widgetWithText(TextButton, AppLocalizations.current.replace),
      );
      await tester.pumpAndSettle();
      final selected = container.read(accessControlStateProvider);
      expect(selected.rejectList, ['com.example.browser']);
      expect(selected.acceptList, [
        'com.example.chat',
        'com.android.settings',
        'com.example.offline',
      ]);
      expect(selected.mode, initial.mode);
      expect(selected.isFilterSystemApp, initial.isFilterSystemApp);
      expect(selected.isFilterNonInternetApp, initial.isFilterNonInternetApp);
      expect(container.read(vpnSettingProvider).accessControlProps, initial);
      expect(container.read(loadingProvider(LoadingTag.access)), isFalse);
      await teardownView(tester);
    });

    testWidgets('cancelling the preview preserves both lists', (tester) async {
      systemAction.match = (_) async => ['com.example.chat'];
      await start(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(container.read(accessControlStateProvider), initial);
      expect(container.read(vpnSettingProvider).accessControlProps, initial);
      await teardownView(tester);
    });

    for (final matches in <List<String>>[
      [],
      ['not.installed'],
    ]) {
      testWidgets('no installed matches preserve lists: $matches', (
        tester,
      ) async {
        systemAction.match = (_) async => matches;
        await start(tester);
        await tester.pumpAndSettle();
        expect(selectionDialog(), findsNothing);
        expect(container.read(accessControlStateProvider), initial);
        expect(container.read(loadingProvider(LoadingTag.access)), isFalse);
        await teardownView(tester);
      });
    }

    testWidgets('a native error preserves lists and releases loading', (
      tester,
    ) async {
      systemAction.match = (_) async =>
          throw PlatformException(code: 'unavailable');
      await start(tester);
      await tester.pumpAndSettle();
      expect(selectionDialog(), findsNothing);
      expect(container.read(accessControlStateProvider), initial);
      expect(container.read(loadingProvider(LoadingTag.access)), isFalse);
      await tester.tap(find.widgetWithText(TextButton, 'Confirm'));
      await tester.pumpAndSettle();
      await teardownView(tester);
    });

    testWidgets('changing region while scanning discards the old result', (
      tester,
    ) async {
      final gate = Completer<List<String>>();
      systemAction.match = (_) => gate.future;
      await start(tester);
      expect(container.read(loadingProvider(LoadingTag.access)), isTrue);
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(regionCode: 'IR'));
      gate.complete(['com.example.chat']);
      await tester.pumpAndSettle();
      expect(selectionDialog(), findsNothing);
      expect(container.read(accessControlStateProvider), initial);
      expect(container.read(loadingProvider(LoadingTag.access)), isFalse);
      await teardownView(tester);
    });

    testWidgets('changed access settings win over the pending preview', (
      tester,
    ) async {
      systemAction.match = (_) async => ['com.example.chat'];
      await start(tester);
      await tester.pumpAndSettle();
      final updated = initial.copyWith(rejectList: ['manual.app']);
      container.read(accessControlStateProvider.notifier).value = updated;
      await tester.tap(
        find.widgetWithText(TextButton, AppLocalizations.current.replace),
      );
      await tester.pumpAndSettle();
      expect(container.read(accessControlStateProvider), updated);
      await teardownView(tester);
    });

    testWidgets('an installed-package change invalidates the preview', (
      tester,
    ) async {
      systemAction.match = (_) async => ['com.example.chat'];
      await start(tester);
      await tester.pumpAndSettle();
      container.read(packagesProvider.notifier).value = [
        ..._packages,
        _package('new.app'),
      ];
      await tester.tap(
        find.widgetWithText(TextButton, AppLocalizations.current.replace),
      );
      await tester.pumpAndSettle();
      expect(container.read(accessControlStateProvider), initial);
      await teardownView(tester);
    });

    testWidgets('a repeated action does not start a second scan', (
      tester,
    ) async {
      final gate = Completer<List<String>>();
      systemAction.match = (_) => gate.future;
      seedAccessControl(initial);
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(regionCode: 'RU'));
      await pumpAccessView(tester);
      CommonPopupMenuItem selection() => tester
          .widget<CommonScaffold>(find.byType(CommonScaffold))
          .menuItems
          .firstWhere((item) => item.label == 'Action')
          .subItems
          .firstWhere(
            (item) =>
                item.label == AppLocalizations.current.intelligentSelected,
          );
      final picked = selection().onPressed;
      await openSelection(tester);
      expect(container.read(loadingProvider(LoadingTag.access)), isTrue);
      expect(selection().onPressed, isNull);
      picked!();
      expect(systemAction.matchCount, 1);
      gate.complete([]);
      await tester.pumpAndSettle();
      await teardownView(tester);
    });

    testWidgets(
      'leaving during a scan cannot mutate lists or reopen a dialog',
      (tester) async {
        final gate = Completer<List<String>>();
        systemAction.match = (_) => gate.future;
        await start(tester);
        await teardownView(tester);
        gate.complete(['com.example.chat']);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(container.read(accessControlStateProvider), initial);
        expect(container.read(loadingProvider(LoadingTag.access)), isFalse);
        expect(selectionDialog(), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('installed apps permission', () {
    testWidgets('prompts for the permission when the app list is empty', (
      tester,
    ) async {
      container.read(packagesProvider.notifier).value = [];
      systemAction.installedAppsPermissionGranted = false;
      seedAccessControl(const AccessControlProps(enable: true));

      await pumpAccessView(tester);

      expect(find.text('App list permission required'), findsOneWidget);
      expect(find.widgetWithText(TonalButton, 'Authorize'), findsOneWidget);
      expect(find.text('No data'), findsNothing);
      await openBarMenu(tester);
      expect(find.text('Select all'), findsNothing);

      await teardownView(tester);
    });

    testWidgets('keeps the plain empty status once the permission is held', (
      tester,
    ) async {
      container.read(packagesProvider.notifier).value = [];
      seedAccessControl(const AccessControlProps(enable: true));

      await pumpAccessView(tester);

      expect(find.text('No data'), findsOneWidget);
      expect(find.text('App list permission required'), findsNothing);

      await teardownView(tester);
    });

    testWidgets('reloads the app list once the permission is granted', (
      tester,
    ) async {
      container.read(packagesProvider.notifier).value = [];
      systemAction.installedAppsPermissionGranted = false;
      systemAction.grantedPackages = _packages;
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester);

      await tester.tap(find.widgetWithText(TonalButton, 'Authorize'));
      await tester.pumpAndSettle();

      expect(systemAction.requestCount, 1);
      expect(find.text('App list permission required'), findsNothing);
      expect(find.text('Browser'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);

      await teardownView(tester);
    });

    testWidgets('offers system settings when the permission stays denied', (
      tester,
    ) async {
      container.read(packagesProvider.notifier).value = [];
      systemAction.installedAppsPermissionGranted = false;
      systemAction.grantOnRequest = false;
      seedAccessControl(const AccessControlProps(enable: true));
      await pumpAccessView(tester);

      await tester.tap(find.widgetWithText(TonalButton, 'Authorize'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextButton, 'Settings'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      await teardownView(tester);
    });
  });

  group('save', () {
    testWidgets('offers no save action while nothing has changed', (
      tester,
    ) async {
      seedAccessControl(const AccessControlProps(enable: true));

      await pumpAccessView(tester);
      await openBarMenu(tester);

      expect(find.text('Save'), findsNothing);

      await teardownView(tester);
    });

    testWidgets('drops hidden packages and sorts what it persists', (
      tester,
    ) async {
      seedAccessControl(
        const AccessControlProps(
          enable: true,
          rejectList: ['com.android.settings'],
        ),
      );
      await pumpAccessView(tester);

      await tester.tap(find.text('Chat'));
      await tester.pump();
      await tester.tap(find.text('Browser'));
      await tester.pump();

      await tester.tap(find.byTooltip('Save'));
      await tester.pumpAndSettle();

      final saved = container
          .read(vpnSettingProvider)
          .accessControlProps
          .rejectList;
      expect(saved, ['com.example.browser', 'com.example.chat']);

      await teardownView(tester);
    });
  });
}

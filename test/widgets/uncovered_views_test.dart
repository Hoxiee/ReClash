import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:rainclash/common/l10n_labels.dart';
import 'package:rainclash/common/app_localizations.dart';
import 'package:rainclash/common/request.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/features/form/form.dart';
import 'package:rainclash/l10n/l10n.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/pages/editor.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/views/about.dart';
import 'package:rainclash/views/config/rules.dart';
import 'package:rainclash/views/config/scripts.dart';
import 'package:rainclash/views/profiles/extend/standard.dart';
import 'package:rainclash/views/proxies/proxies.dart';
import 'package:rainclash/widgets/update_sheet.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../helpers/context_menu.dart';
import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';
import '../plugins/code_forge/support.dart';

class _PendingAdapter implements HttpClientAdapter {
  final response = Completer<ResponseBody>();
  int requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests++;
    return response.future;
  }

  @override
  void close({bool force = false}) {}
}

class _TestScripts extends Scripts {
  _TestScripts(this.initial);

  final List<Script> initial;
  final orders = <(int, int)>[];

  @override
  Stream<List<Script>> build() => Stream.value(initial);

  @override
  void order(int oldIndex, int newIndex) {
    orders.add((oldIndex, newIndex));
  }
}

class _RecordingScriptsAction extends ScriptsAction {
  final updated = <Script>[];

  @override
  Future<void> updateScript(Script script) async {
    updated.add(script);
  }
}

class _TestGlobalRules extends GlobalRules {
  _TestGlobalRules(this.initial);

  final List<Rule> initial;

  @override
  Stream<List<Rule>> build() => Stream.value(initial);
}

class _TestProfileAddedRules extends ProfileRules {
  _TestProfileAddedRules(this.initial);

  final List<Rule> initial;

  @override
  Stream<List<Rule>> build(int profileId) => Stream.value(initial);

  @override
  void order(int oldIndex, int newIndex) {}
}

class _TestProfileDisabledRuleIds extends ProfileDisabledRuleIds {
  _TestProfileDisabledRuleIds(this.initial);

  final List<int> initial;

  @override
  Stream<List<int>> build(int profileId) => Stream.value(initial);
}

ProviderContainer _containerFor(
  WidgetTester tester, {
  List<Override> overrides = const [],
  List<Profile>? profiles,
  Size size = const Size(1400, 1000),
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer(
    overrides: [
      profilesProvider.overrideWith(
        profiles == null ? TestProfiles.new : () => TestProfiles(profiles),
      ),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  globalState.container = container;
  container.read(viewSizeProvider.notifier).update((_) => size);
  return container;
}

void main() {
  setUpAll(() {
    // AboutView reads globalState.packageInfo, which only the real app bootstrap
    // populates.
    globalState.packageInfo = PackageInfo(
      appName: 'RainClash',
      packageName: 'com.rainclash',
      version: '0.0.0',
      buildNumber: '1',
    );
  });

  Future<void> openProxiesMenu(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byGlyph(AppGlyphs.more),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder inMenu(Finder finder) =>
      find.descendant(of: find.byType(CommonPopupMenu), matching: finder);

  testWidgets('the proxies menu picks the style from a sub menu', (
    tester,
  ) async {
    final container = _containerFor(tester);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ProxiesView()),
      ),
    );
    await tester.pump();
    final l10n = AppLocalizations.current;

    await openProxiesMenu(tester);
    expect(inMenu(find.text(l10n.iconStyle)), findsOneWidget);

    await tester.tap(inMenu(find.text(l10n.style)));
    await tester.pumpAndSettle();
    await tester.tap(inMenu(find.text(ProxiesType.tab.label)));
    await tester.pumpAndSettle();

    expect(container.read(proxiesStyleSettingProvider).type, ProxiesType.tab);
    expect(find.byType(CommonPopupMenu), findsNothing);

    await openProxiesMenu(tester);
    expect(inMenu(find.text(l10n.iconStyle)), findsNothing);
    expect(inMenu(find.text(l10n.scrollToSelected)), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byTooltip(l10n.scrollToSelected),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), null);
  });

  testWidgets('the proxies menu sorts by delay and hides timed-out proxies', (
    tester,
  ) async {
    final container = _containerFor(tester);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ProxiesView()),
      ),
    );
    await tester.pump();
    final l10n = AppLocalizations.current;

    await openProxiesMenu(tester);
    await tester.tap(inMenu(find.text(l10n.sort)));
    await tester.pumpAndSettle();
    await tester.tap(inMenu(find.text(l10n.delay)));
    await tester.pumpAndSettle();

    expect(
      container.read(proxiesStyleSettingProvider).sortType,
      ProxiesSortType.delay,
    );

    await openProxiesMenu(tester);
    expect(
      inMenu(
        find.descendant(
          of: find.ancestor(
            of: find.text(l10n.hideTimeoutProxies),
            matching: find.byType(Row),
          ),
          matching: find.byGlyph(AppGlyphs.check),
        ),
      ),
      findsNothing,
    );
    await tester.tap(inMenu(find.text(l10n.hideTimeoutProxies)));
    await tester.pumpAndSettle();

    expect(
      container.read(proxiesStyleSettingProvider).hideTimeoutProxies,
      isTrue,
    );
    expect(find.byType(CommonPopupMenu), findsNothing);
  });

  testWidgets('about view renders version and link sections', (tester) async {
    final container = _containerFor(tester);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: AboutView()),
      ),
    );
    await tester.pump();

    expect(find.byType(AboutView), findsOneWidget);
    expect(find.text('Telegram'), findsOneWidget);
    final hero = find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == '_AboutHero',
    );
    expect(
      tester.getRect(hero).top,
      tester.getRect(find.byType(AppBar)).bottom + 12,
    );
    expect(tester.takeException(), null);

    final scrollables = find.byType(Scrollable);
    if (scrollables.evaluate().isNotEmpty) {
      for (var index = 0; index < 4; index++) {
        await tester.drag(scrollables.first, const Offset(0, -400));
        await tester.pump();
      }
    }
    expect(tester.takeException(), null);
  });

  testWidgets('about view shows progress while checking for updates', (
    tester,
  ) async {
    final container = _containerFor(tester);
    final originalAdapter = request.updateDio.httpClientAdapter;
    addTearDown(() => request.updateDio.httpClientAdapter = originalAdapter);
    final adapter = _PendingAdapter();
    request.updateDio.httpClientAdapter = adapter;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: AboutView()),
      ),
    );
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await tester.tap(find.text('Check for updates'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.byType(UpdateSheet), findsOneWidget);
    expect(find.byKey(const ValueKey('update-offer-accept')), findsNothing);

    await tester.pump(const Duration(milliseconds: 100));
    expect(adapter.requests, 1);

    adapter.response.complete(
      ResponseBody.fromString(
        jsonEncode(<Map<String, dynamic>>[]),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(
      find.text(currentAppLocalizations.updateCurrentTitle),
      findsOneWidget,
    );
    expect(tester.takeException(), null);
    await tester.tap(find.byTooltip(currentAppLocalizations.close));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateSheet), findsNothing);
  });

  testWidgets('scripts view lists scripts and offers the add menu', (
    tester,
  ) async {
    final scripts = List.generate(
      4,
      (index) => Script(
        id: index + 1,
        label: 'Script $index',
        lastUpdateTime: DateTime(2026, 1, index + 1),
      ),
    );
    final container = _containerFor(
      tester,
      overrides: [scriptsProvider.overrideWith(() => _TestScripts(scripts))],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ScriptsView()),
      ),
    );
    await tester.pump();

    expect(find.byType(ScriptsView), findsOneWidget);
    expect(find.text('Script 0'), findsOneWidget);
    expect(find.text('Script 3'), findsOneWidget);
    expect(find.byGlyph(AppGlyphs.more), findsNothing);
    expect(find.text('Local'), findsNWidgets(4));
    expect(tester.takeException(), null);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Start from scratch'), findsOneWidget);
    expect(find.text('Import from URL'), findsOneWidget);
    expect(find.text('Import from file'), findsOneWidget);
  });

  testWidgets('a new script asks before a name alone is discarded', (
    tester,
  ) async {
    await tester.runAsync(initEditorNative);
    final container = _containerFor(
      tester,
      overrides: [scriptsProvider.overrideWith(() => _TestScripts(const []))],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ScriptsView()),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start from scratch'));
    await settle(tester, 22);

    await tester.enterText(
      find.descendant(
        of: find.byType(EditorPage),
        matching: find.byType(TextField),
      ),
      'Named',
    );
    await tester.pump();
    await tester.binding.handlePopRoute();
    await settle(tester, 12);

    expect(find.text('Save the changes?'), findsOneWidget);
  });

  testWidgets('scripts view offers sync only for scripts with a source URL', (
    tester,
  ) async {
    const url = 'https://example.com/remote.js';
    final local = Script(
      id: 1,
      label: 'Local script',
      lastUpdateTime: DateTime(2026),
    );
    final remote = Script(
      id: 2,
      label: 'Remote script',
      lastUpdateTime: DateTime(2026),
      url: url,
    );
    final action = _RecordingScriptsAction();
    final container = _containerFor(
      tester,
      overrides: [
        scriptsProvider.overrideWith(() => _TestScripts([local, remote])),
        scriptsActionProvider.overrideWith(() => action),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ScriptsView()),
      ),
    );
    await tester.pump();

    expect(find.text(url), findsNothing);
    expect(find.byType(LastUpdateTimeText), findsNWidgets(2));
    expect(find.text('Local'), findsOneWidget);
    expect(find.text('Remote'), findsOneWidget);

    await rightClick(tester, find.text('Local script'));
    await tester.pumpAndSettle();
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Sync'), findsNothing);
    expect(find.text('URL'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Remote script'));
    await tester.pumpAndSettle();
    expect(find.text('Sync'), findsOneWidget);
    expect(find.text('URL'), findsOneWidget);

    await tester.tap(find.text('Sync'));
    await tester.pump();

    expect(action.updated, [remote]);
  });

  testWidgets('scripts view reorders a script by its handle in sort mode', (
    tester,
  ) async {
    final scripts = List.generate(
      3,
      (index) => Script(
        id: index + 1,
        label: 'Script $index',
        lastUpdateTime: DateTime(2026),
      ),
    );
    final notifier = _TestScripts(scripts);
    final container = _containerFor(
      tester,
      overrides: [scriptsProvider.overrideWith(() => notifier)],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ScriptsView()),
      ),
    );
    await tester.pump();

    final to = tester.getCenter(find.text('Script 2'));
    final pressed = await tester.startGesture(
      tester.getCenter(find.text('Script 0')),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await pressed.moveTo(to + const Offset(0, 100));
    await tester.pump();
    await pressed.up();
    await tester.pumpAndSettle();
    expect(notifier.orders, isEmpty);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(SortHandle).first),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.moveTo(
      Offset(tester.getCenter(find.byType(SortHandle).first).dx, to.dy + 100),
    );
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(notifier.orders, [(0, 2)]);
  });

  testWidgets('scripts view renders an empty state without scripts', (
    tester,
  ) async {
    final container = _containerFor(
      tester,
      overrides: [scriptsProvider.overrideWith(() => _TestScripts(const []))],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ScriptsView()),
      ),
    );
    await tester.pump();

    expect(find.byType(ScriptsView), findsOneWidget);
    expect(find.text('Script 0'), findsNothing);
    expect(tester.takeException(), null);
  });

  testWidgets('standard extension renders added rules and selection state', (
    tester,
  ) async {
    final profile = Profile.normal();
    final addedRules = List.generate(
      6,
      (index) => Rule(
        id: 300 + index,
        content: 'added$index.com',
        ruleTarget: 'DIRECT',
        order: index.toString(),
      ),
    );
    final globalRules = List.generate(
      3,
      (index) => Rule(
        id: 400 + index,
        content: 'global$index.com',
        ruleTarget: 'DIRECT',
        order: index.toString(),
      ),
    );
    final container = _containerFor(
      tester,
      profiles: [profile],
      overrides: [
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        profileRulesProvider.overrideWith2(
          (_) => _TestProfileAddedRules(addedRules),
        ),
        globalRulesProvider.overrideWith(() => _TestGlobalRules(globalRules)),
        profileDisabledRuleIdsProvider.overrideWith2(
          (_) => _TestProfileDisabledRuleIds(const []),
        ),
        clashConfigProvider(
          profile.id,
        ).overrideWithValue(const AsyncData(ClashConfig())),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: ProfileIdProvider(
            profileId: profile.id,
            child: const Scaffold(
              body: CustomScrollView(slivers: [StandardContent()]),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(StandardContent), findsOneWidget);
    expect(find.text('added0.com'), findsOneWidget);
    expect(tester.takeException(), null);

    final scrollables = find.byType(Scrollable);
    if (scrollables.evaluate().isNotEmpty) {
      for (var index = 0; index < 4; index++) {
        await tester.drag(scrollables.first, const Offset(0, -400));
        await tester.pump();
      }
    }
    expect(tester.takeException(), null);
  });

  testWidgets('standard extension picks a MATCH-TARGET from the profile', (
    tester,
  ) async {
    final profile = Profile.normal();
    final container = _containerFor(
      tester,
      profiles: [profile],
      overrides: [
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        profileRulesProvider.overrideWith2(
          (_) => _TestProfileAddedRules(const []),
        ),
        globalRulesProvider.overrideWith(() => _TestGlobalRules(const [])),
        profileDisabledRuleIdsProvider.overrideWith2(
          (_) => _TestProfileDisabledRuleIds(const []),
        ),
        clashConfigProvider(profile.id).overrideWithValue(
          const AsyncData(
            ClashConfig(
              proxies: [Proxy(name: 'HK', type: 'ss')],
              proxyGroups: [
                ProxyGroup(id: 1, name: 'Proxy', type: GroupType.Selector),
              ],
            ),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: ProfileIdProvider(
            profileId: profile.id,
            child: const Scaffold(
              body: CustomScrollView(slivers: [StandardContent()]),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final l10n = AppLocalizations.current;
    expect(
      find.descendant(
        of: find.widgetWithText(MoreActionButton, l10n.matchTarget),
        matching: find.text(l10n.followProfile),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text(l10n.matchTarget));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionSheet<String>), findsOneWidget);
    expect(find.text('Proxy'), findsOneWidget);

    await tester.tap(find.text('HK'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionSheet<String>), findsNothing);
    expect(container.read(profilesProvider).first.matchTarget, 'HK');
    expect(find.text('HK'), findsOneWidget);

    await tester.tap(find.text(l10n.unmatchedTraffic));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DIRECT'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionSheet<bool>), findsNothing);
    expect(container.read(profilesProvider).first.addedRulesOnly, isTrue);
    expect(tester.takeException(), null);
  });

  testWidgets('the global added rules page opens where they are added in a '
      'sheet over itself', (tester) async {
    final profile = Profile.normal();
    final container = _containerFor(
      tester,
      profiles: [profile],
      overrides: [
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        profileRulesProvider.overrideWith2(
          (_) => _TestProfileAddedRules(const []),
        ),
        globalRulesProvider.overrideWith(() => _TestGlobalRules(const [])),
        profileDisabledRuleIdsProvider.overrideWith2(
          (_) => _TestProfileDisabledRuleIds(const []),
        ),
        clashConfigProvider(
          profile.id,
        ).overrideWithValue(const AsyncData(ClashConfig())),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: ProfileIdProvider(
            profileId: profile.id,
            child: const Scaffold(
              body: CustomScrollView(slivers: [StandardContent()]),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final l10n = AppLocalizations.current;

    await tester.tap(find.text(l10n.controlGlobalAddedRules));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.goToConfigureAddedRules));
    await tester.pumpAndSettle();

    expect(find.byType(AddedRulesView), findsOneWidget);
    expect(find.text(l10n.editGlobalRules), findsOneWidget);
    expect(tester.takeException(), null);
  });
}

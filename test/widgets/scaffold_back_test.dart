import 'dart:async';

import 'package:rainclash/common/common.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/l10n/l10n.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/views/access.dart';
import 'package:rainclash/views/dashboard/dashboard.dart';
import 'package:rainclash/views/dashboard/edit.dart';
import 'package:rainclash/views/logs.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets('explicit route exit awaits guards without popping on refusal', (
    tester,
  ) async {
    final answer = Completer<bool>();
    late Route<dynamic> route;
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CommonPopScope(
          onPop: (_) {
            calls++;
            return answer.future;
          },
          child: Builder(
            builder: (context) {
              route = ModalRoute.of(context)!;
              return const Text('draft');
            },
          ),
        ),
      ),
    );
    var completed = false;
    final pending = canLeaveRoute(route).then((value) {
      completed = true;
      return value;
    });
    await tester.pump();
    expect(calls, 1);
    expect(completed, isFalse);
    answer.complete(false);
    expect(await pending, isFalse);
    expect(route.isActive, isTrue);
    expect(find.text('draft'), findsOneWidget);
  });

  testWidgets(
    'explicit route exit respects an unregistered blocking PopScope',
    (tester) async {
      late Route<dynamic> route;
      await tester.pumpWidget(
        MaterialApp(
          home: PopScope(
            canPop: false,
            child: Builder(
              builder: (context) {
                route = ModalRoute.of(context)!;
                return const Text('blocked');
              },
            ),
          ),
        ),
      );
      expect(await canLeaveRoute(route), isFalse);
      expect(route.isActive, isTrue);
    },
  );

  testWidgets('an explicitly approved pop runs its success cleanup once', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    late Route<dynamic> route;
    var cleanups = 0;
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const Text('origin')),
    );
    unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) => CommonPopScope(
            onPop: (_) async => true,
            onPopSuccess: () => cleanups++,
            child: Builder(
              builder: (context) {
                route = ModalRoute.of(context)!;
                return const Text('draft');
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(await canLeaveRoute(route), isTrue);
    expect(cleanups, 0);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(cleanups, 1);
    expect(find.text('origin'), findsOneWidget);
  });

  testWidgets('back layers are consumed from inner to outer', (tester) async {
    var innerActive = true;
    var outerActive = true;
    var innerBackCount = 0;
    var outerBackCount = 0;
    var rootBackCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => wrapAppScopes(context, child!),
        home: CommonPopScope(
          onPop: (_) {
            rootBackCount++;
            return false;
          },
          child: StatefulBuilder(
            builder: (context, setState) {
              Widget child = const SizedBox();
              if (innerActive) {
                child = BackLayerScope(
                  onBack: () {
                    innerBackCount++;
                    setState(() {
                      innerActive = false;
                    });
                  },
                  child: child,
                );
              }
              if (outerActive) {
                child = BackLayerScope(
                  onBack: () {
                    outerBackCount++;
                    setState(() {
                      outerActive = false;
                    });
                  },
                  child: child,
                );
              }
              return child;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect((innerBackCount, outerBackCount, rootBackCount), (1, 0, 0));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect((innerBackCount, outerBackCount, rootBackCount), (1, 1, 0));

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect((innerBackCount, outerBackCount, rootBackCount), (1, 1, 1));
  });

  testWidgets(
    'a pending inactive sync is cancelled when the page reactivates',
    (tester) async {
      final isActive = ValueNotifier(true);
      addTearDown(isActive.dispose);
      final pendingCallbacks = <void Function(Duration)>[];
      var backCount = 0;
      var rootBackCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => wrapAppScopes(context, child!),
          home: CommonPopScope(
            onPop: (_) {
              rootBackCount++;
              return false;
            },
            child: _PageActivityTestScope(
              isActive: isActive,
              child: BackLayerScope(
                onBack: () {
                  backCount++;
                },
                schedulePostFrameCallback: pendingCallbacks.add,
                child: const SizedBox(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(pendingCallbacks, hasLength(1));
      pendingCallbacks.removeAt(0)(Duration.zero);
      await tester.pump();

      isActive.value = false;
      await tester.pump();
      isActive.value = true;
      await tester.pump();
      expect(pendingCallbacks, hasLength(2));

      for (final callback in pendingCallbacks.toList()) {
        callback(Duration.zero);
      }
      pendingCallbacks.clear();
      await tester.pump();
      expect(backCount, 0);

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(backCount, 1);
      expect(rootBackCount, 0);

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(backCount, 1);
      expect(rootBackCount, 1);
    },
  );

  testWidgets('disposing a back layer does not invoke its callback', (
    tester,
  ) async {
    final showLayer = ValueNotifier(true);
    addTearDown(showLayer.dispose);
    var backCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => wrapAppScopes(context, child!),
        home: ValueListenableBuilder(
          valueListenable: showLayer,
          builder: (_, value, _) {
            if (!value) {
              return const SizedBox();
            }
            return BackLayerScope(
              onBack: () {
                backCount++;
              },
              child: const SizedBox(),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    showLayer.value = false;
    await tester.pumpAndSettle();

    expect(backCount, 0);
  });

  testWidgets('system back exits search without reaching the root fallback', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    globalState.container = container;
    var rootBackCount = 0;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => wrapAppScopes(context, child!),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            AppUiLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: CommonPopScope(
            onPop: (_) {
              rootBackCount++;
              return false;
            },
            child: CommonScaffold(
              title: 'Logs',
              searchState: AppBarSearchState(onSearch: (_) {}),
              body: const SizedBox(),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byGlyph(AppGlyphs.search));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
    expect(rootBackCount, 0);
  });

  testWidgets('inactive page scope exits the kept search layer', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    globalState.container = container;
    final isActive = ValueNotifier(true);
    addTearDown(isActive.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => wrapAppScopes(context, child!),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            AppUiLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: _PageActivityTestScope(
            isActive: isActive,
            child: const LogsView(),
          ),
        ),
      ),
    );

    await tester.tap(find.byGlyph(AppGlyphs.search));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);

    isActive.value = false;
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('inactive page scope exits dashboard edit layer', (tester) async {
    final container = ProviderContainer(
      overrides: [
        _phoneView(tester),
        dashboardStateProvider.overrideWithValue(
          const DashboardState(dashboardWidgets: []),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    final isActive = ValueNotifier(true);
    addTearDown(isActive.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _DashboardTestApp(
          child: _PageActivityTestScope(
            isActive: isActive,
            child: const DashboardView(platform: SupportPlatform.Android),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('Edit dashboard'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(DashboardEditor), findsOneWidget);

    isActive.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(DashboardEditor), findsNothing);
    expect(find.byTooltip('Edit dashboard'), findsOneWidget);
  });

  testWidgets('inactive page scope exits access search layer', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    globalState.container = container;
    final isActive = ValueNotifier(true);
    addTearDown(isActive.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _DashboardTestApp(
          child: _PageActivityTestScope(
            isActive: isActive,
            child: const AccessView(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 301));

    await tester.tap(find.byGlyph(AppGlyphs.search));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);

    isActive.value = false;
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('done and system back cannot re-enter dashboard edit mode', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        _phoneView(tester),
        dashboardStateProvider.overrideWithValue(
          const DashboardState(dashboardWidgets: []),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const _DashboardTestApp(),
      ),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('Edit dashboard'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(DashboardEditor), findsOneWidget);

    await tester.tap(find.byTooltip('Done'));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(DashboardEditor), findsNothing);
    expect(find.byTooltip('Edit dashboard'), findsOneWidget);
  });

  testWidgets('system back keeps a card removed in edit mode', (tester) async {
    final container = ProviderContainer(
      overrides: [
        _phoneView(tester),
        dashboardStateProvider.overrideWithValue(
          const DashboardState(
            dashboardWidgets: [
              DashboardWidget.networkSpeed,
              DashboardWidget.outboundMode,
            ],
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final appSettingSubscription = container.listen(
      appSettingProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(appSettingSubscription.close);
    globalState.container = container;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const _DashboardTestApp(),
      ),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('Edit dashboard'));
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byTooltip('Remove Network speed'));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(DashboardEditor), findsNothing);
    expect(container.read(appSettingProvider).dashboardWidgets, [
      DashboardWidget.outboundMode,
      DashboardWidget.networkTakeover,
    ]);
  });
}

const _phoneSize = Size(412, 915);

/// A phone's view, where the dashboard lays out the single column it edits.
Override _phoneView(WidgetTester tester) {
  tester.view.physicalSize = _phoneSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  return viewSizeProvider.overrideWithBuild((_, _) => _phoneSize);
}

class _DashboardTestApp extends StatelessWidget {
  final Widget child;

  const _DashboardTestApp({
    this.child = const DashboardView(platform: SupportPlatform.Android),
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        AppUiLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.delegate.supportedLocales,
      builder: (context, child) {
        return wrapAppScopes(context, child!);
      },
      home: child,
    );
  }
}

class _PageActivityTestScope extends StatelessWidget {
  final ValueNotifier<bool> isActive;
  final Widget child;

  const _PageActivityTestScope({required this.isActive, required this.child});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: isActive,
      builder: (_, value, child) {
        return PageActivityScope(isActive: value, child: child!);
      },
      child: child,
    );
  }
}

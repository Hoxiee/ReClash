import 'dart:async';
import 'dart:math';

import 'package:rainclash/common/common.dart';
import 'package:rainclash/common/service_probe.dart';
import 'package:rainclash/core/controller.dart';
import 'package:rainclash/core/interface.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/app.dart';
import 'package:rainclash/providers/config.dart';
import 'package:rainclash/providers/core.dart';
import 'package:rainclash/providers/ip_quality.dart';
import 'package:rainclash/providers/route_state.dart';
import 'package:rainclash/providers/routed_probe.dart';
import 'package:rainclash/providers/service_status.dart';
import 'package:rainclash/providers/state.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/views/dashboard/layout.dart';
import 'package:rainclash/views/dashboard/simple/services_card.dart';
import 'package:rainclash/views/dashboard/widget_registry.dart';
import 'package:rainclash/views/dashboard/widgets/card.dart';
import 'package:rainclash/views/dashboard/widgets/service_status.dart';
import 'package:rainclash/widgets/service_icon.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/common_button.dart' as prism;
import 'package:mocktail/mocktail.dart';

import '../../helpers/glyph_finders.dart';
import '../../helpers/test_app.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

class _MockRandom extends Mock implements Random {}

ServiceCheckItem _item(
  String name,
  ServiceProbeStatus status, {
  int delay = 0,
  List<String> chains = const [],
  String region = '',
  int coreEpoch = 1,
}) => ServiceCheckItem(
  name: name,
  status: status.id,
  delay: delay,
  chains: chains,
  region: region,
  checkedAt: 1700000000000,
  coreEpoch: coreEpoch,
  routeVersion: 1,
);

OutboundIpResult _address(String ip, String country) => OutboundIpResult(
  url: 'https://www.cloudflare.com/cdn-cgi/trace',
  body: 'ip=$ip\nloc=$country\n',
  coreEpoch: 1,
  routeVersion: 1,
);

void main() {
  setUpAll(() {
    registerFallbackValue(const ServiceCheckParams(timeout: 0));
    registerFallbackValue(const OutboundIpParams(timeout: 0));
  });

  late _MockCore core;

  setUp(() => core = _MockCore());

  void answer(
    FutureOr<List<ServiceCheckItem>> Function(ServiceCheckParams params) check,
  ) {
    when(() => core.serviceCheck(any())).thenAnswer(
      (invocation) async =>
          check(invocation.positionalArguments.single as ServiceCheckParams),
    );
  }

  Widget app({
    FutureOr<OutboundIpResult?> Function(OutboundIpParams params)? outboundIp,
    bool started = true,
    AppSettingProps settings = const AppSettingProps(),
    double width = 360,
    DashboardDensity density = DashboardDensity.mobile,
    Locale locale = const Locale('en'),
    Widget body = const ServiceStatusCard(),
    IpQuality? ipQuality,
  }) {
    when(() => core.outboundIp(any())).thenAnswer((invocation) async {
      if (outboundIp == null) return Completer<OutboundIpResult?>().future;
      return outboundIp(
        invocation.positionalArguments.single as OutboundIpParams,
      );
    });
    return TestApp(
      locale: locale,
      overrides: [
        viewSizeProvider.overrideWithBuild((_, _) => const Size(400, 800)),
        appSettingProvider.overrideWithBuild((_, _) => settings),
        runTimeProvider.overrideWithBuild((_, _) => started ? 1 : null),
        routeTrackerProvider.overrideWithBuild(
          (ref, _) => RouteState(
            coreEpoch: 1,
            routeVersion: 1,
            hostEpoch: 1,
            proxied: ref.watch(isStartProvider),
            synced: true,
            live: true,
          ),
        ),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        ipQualityProvider.overrideWith(
          (_, _) => ipQuality != null
              ? Future.value(ipQuality)
              : Completer<IpQuality>().future,
        ),
      ],
      child: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            height: density.isDesktop ? 176 : null,
            child: DashboardDensityScope(
              density: density,
              scale: 1,
              child: body,
            ),
          ),
        ),
      ),
    );
  }

  AppSettingProps only(List<ServiceTarget> targets) => AppSettingProps(
    enabledServices: [for (final target in targets) target.id],
    disabledServices: [
      for (final target in ServiceTarget.values)
        if (!targets.contains(target)) target.id,
    ],
  );

  Finder tile(ServiceTarget target) => find.descendant(
    of: find.byType(ServiceStatusCard),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Semantics && widget.properties.label == target.label,
    ),
  );

  test('service status is registered as a dashboard card', () {
    expect(DashboardWidget.serviceStatus.card, isA<ServiceStatusCard>());
  });

  Future<void> settleChecks(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  SvgPicture artworkOf(WidgetTester tester, ServiceTarget target) {
    final icon = find.byWidgetPredicate(
      (widget) => widget is ServiceIcon && widget.target == target,
    );
    return tester.widget<SvgPicture>(
      find.descendant(of: icon, matching: find.byType(SvgPicture)),
    );
  }

  for (final (name, makeCard) in <(String, Widget Function(Random))>[
    ('dashboard', (random) => ServiceStatusCard(random: random)),
    ('simple dashboard', (random) => SimpleServicesCard(random: random)),
  ]) {
    testWidgets('$name artwork stays stable while mounted', (tester) async {
      final random = _MockRandom();
      var samples = 0;
      when(
        () => random.nextInt(100),
      ).thenAnswer((_) => samples++ == 0 ? 0 : 99);
      answer(
        (params) => [
          for (final name in params.names)
            _item(name, ServiceProbeStatus.available, delay: 30),
        ],
      );
      Widget host({int opening = 0}) => app(
        settings: only([ServiceTarget.gosuslugi, ServiceTarget.google]),
        body: KeyedSubtree(key: ValueKey(opening), child: makeCard(random)),
      );
      await tester.pumpWidget(host());
      await settleChecks(tester);
      final loader = artworkOf(tester, ServiceTarget.gosuslugi).bytesLoader;
      expect(loader, isA<SvgStringLoader>());
      expect(
        artworkOf(tester, ServiceTarget.google).bytesLoader,
        isA<SvgAssetLoader>(),
      );
      expect(find.byType(ServiceStatusSheet), findsNothing);
      expect(samples, 1);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(ServiceIcon).first),
      );
      container.read(serviceStatusProvider.notifier).refresh([
        ServiceTarget.gosuslugi,
      ]);
      await settleChecks(tester);
      expect(artworkOf(tester, ServiceTarget.gosuslugi).bytesLoader, loader);
      expect(samples, 1);

      container
          .read(appSettingProvider.notifier)
          .update(
            (settings) =>
                settings.copyWith(serviceOrder: ['gosuslugi', 'google']),
          );
      await settleChecks(tester);
      expect(artworkOf(tester, ServiceTarget.gosuslugi).bytesLoader, loader);
      expect(samples, 1);

      await tester.pumpWidget(host());
      await settleChecks(tester);
      expect(artworkOf(tester, ServiceTarget.gosuslugi).bytesLoader, loader);
      expect(samples, 1);

      await tester.pumpWidget(host(opening: 1));
      await settleChecks(tester);
      expect(
        artworkOf(tester, ServiceTarget.gosuslugi).bytesLoader,
        isA<SvgAssetLoader>().having(
          (value) => value.assetName,
          'asset',
          'assets/images/services/gosuslugi.svg',
        ),
      );
      expect(samples, 2);
      expect(tester.takeException(), isNull);
    });
  }

  for (final sample in [0, 1, 2, 3, 99]) {
    testWidgets('service artwork sample $sample stays local to its row', (
      tester,
    ) async {
      final random = _MockRandom();
      when(() => random.nextInt(100)).thenReturn(sample);
      answer((_) => const []);
      await tester.pumpWidget(
        app(
          started: false,
          settings: only([ServiceTarget.gosuslugi, ServiceTarget.google]),
          body: ServiceStatusSheet(random: random),
        ),
      );
      await settleChecks(tester);

      final loader = artworkOf(tester, ServiceTarget.gosuslugi).bytesLoader;
      expect(
        loader,
        sample < 3 ? isA<SvgStringLoader>() : isA<SvgAssetLoader>(),
      );
      expect(
        artworkOf(tester, ServiceTarget.google).bytesLoader,
        isA<SvgAssetLoader>().having(
          (value) => value.assetName,
          'asset',
          'assets/images/services/google.svg',
        ),
      );
      final data = await tester.runAsync(
        () => loader.loadBytes(tester.element(find.byType(ServiceStatusSheet))),
      );
      expect(data?.lengthInBytes, greaterThan(0));
      verify(() => random.nextInt(100)).called(1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('service artwork stays stable until the sheet is reopened', (
    tester,
  ) async {
    final random = _MockRandom();
    var samples = 0;
    when(() => random.nextInt(100)).thenAnswer((_) => samples++ == 0 ? 0 : 99);
    answer(
      (params) => [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.available, delay: 30),
      ],
    );
    Widget host({int opening = 0}) => app(
      settings: only([ServiceTarget.gosuslugi, ServiceTarget.google]),
      body: ServiceStatusSheet(key: ValueKey(opening), random: random),
    );
    await tester.pumpWidget(host());
    await settleChecks(tester);
    final loader = artworkOf(tester, ServiceTarget.gosuslugi).bytesLoader;
    expect(loader, isA<SvgStringLoader>());
    expect(samples, 1);

    await tester.tap(find.text(ServiceTarget.gosuslugi.label));
    await settleChecks(tester);
    expect(artworkOf(tester, ServiceTarget.gosuslugi).bytesLoader, loader);
    expect(samples, 1);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ServiceStatusSheet)),
    );
    container
        .read(appSettingProvider.notifier)
        .update(
          (settings) =>
              settings.copyWith(serviceOrder: ['google', 'gosuslugi']),
        );
    await settleChecks(tester);
    expect(artworkOf(tester, ServiceTarget.gosuslugi).bytesLoader, loader);
    expect(samples, 1);

    await tester.pumpWidget(host());
    await settleChecks(tester);
    expect(artworkOf(tester, ServiceTarget.gosuslugi).bytesLoader, loader);
    expect(samples, 1);

    await tester.pumpWidget(host(opening: 1));
    await settleChecks(tester);
    expect(
      artworkOf(tester, ServiceTarget.gosuslugi).bytesLoader,
      isA<SvgAssetLoader>().having(
        (value) => value.assetName,
        'asset',
        'assets/images/services/gosuslugi.svg',
      ),
    );
    expect(samples, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('holds the latency with a skeleton until checked', (
    tester,
  ) async {
    final completion = Completer<List<ServiceCheckItem>>();
    answer((_) => completion.future);
    await tester.pumpWidget(app(settings: only([ServiceTarget.google])));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(commonDuration);
    expect(find.byType(SkeletonText), findsOneWidget);

    completion.complete([
      _item('google', ServiceProbeStatus.available, delay: 123),
    ]);
    await settleChecks(tester);
    expect(find.byType(SkeletonText), findsNothing);
    expect(find.text('123 ms'), findsOneWidget);
    expect(find.text('All available'), findsOneWidget);
  });

  testWidgets('checks all enabled services while showing two on mobile', (
    tester,
  ) async {
    final asked = <String>[];
    answer((params) {
      asked.addAll(params.names);
      return [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.available, delay: 45),
      ];
    });
    await tester.pumpWidget(app());
    await settleChecks(tester);

    expect(
      asked,
      unorderedEquals(ServiceTarget.values.map((target) => target.id)),
    );
    for (final target in ServiceTarget.values.take(2)) {
      expect(tile(target), findsOneWidget);
    }
    expect(tile(ServiceTarget.values[2]), findsNothing);
    expect(find.text('45 ms'), findsNWidgets(2));
    expect(find.text(ServiceTarget.google.label), findsNothing);
  });

  testWidgets('a desktop card checks all enabled services', (tester) async {
    final asked = <String>[];
    answer((params) {
      asked.addAll(params.names);
      return const [];
    });
    await tester.pumpWidget(
      app(width: 320, density: DashboardDensity.standard),
    );
    await settleChecks(tester);

    expect(
      asked,
      unorderedEquals(ServiceTarget.values.map((target) => target.id)),
    );
    expect(find.byTooltip('Check all'), findsOneWidget);
    expect(find.text('Check all'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  Rect cellOf(WidgetTester tester, ServiceTarget target) => tester.getRect(
    find.descendant(of: tile(target), matching: find.byType(DashboardBlock)),
  );

  double rowWidth(WidgetTester tester) =>
      tester.getSize(find.byType(DashboardCardHeader)).width;

  testWidgets('a lone last service takes the whole row', (tester) async {
    answer((_) => const []);
    final [first, second, third, ...] = ServiceTarget.values;
    await tester.pumpWidget(
      app(
        settings: only([first, second, third]),
        density: DashboardDensity.standard,
      ),
    );
    await settleChecks(tester);

    expect(cellOf(tester, first).width, lessThan(rowWidth(tester) / 2));
    expect(cellOf(tester, third).width, rowWidth(tester));
  });

  testWidgets('a narrow desktop card stacks two services under a bare title', (
    tester,
  ) async {
    final asked = <String>[];
    answer((params) {
      asked.addAll(params.names);
      return [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.unsupportedRegion),
      ];
    });
    final [first, second, ...] = ServiceTarget.values;
    await tester.pumpWidget(
      app(
        width: 212,
        density: DashboardDensity.standard,
        body: const ServiceStatusCard(columns: 1),
      ),
    );
    await settleChecks(tester);

    expect(
      asked,
      unorderedEquals(ServiceTarget.values.map((target) => target.id)),
    );
    expect(cellOf(tester, first).left, cellOf(tester, second).left);
    expect(cellOf(tester, second).top, greaterThan(cellOf(tester, first).top));
    expect(cellOf(tester, first).width, rowWidth(tester));
    expect(find.byTooltip('Check all'), findsNothing);
    expect(find.byType(DashboardChip), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a desktop card grows a single row of services into tiles', (
    tester,
  ) async {
    answer((_) => const []);
    final [first, second, ...] = ServiceTarget.values;
    await tester.pumpWidget(
      app(
        settings: only([first, second]),
        width: 320,
        density: DashboardDensity.standard,
      ),
    );
    await settleChecks(tester);

    Rect cell(ServiceTarget target) => cellOf(tester, target);
    expect(cell(first).top, cell(second).top);
    expect(cell(first).height, 46 * 2 + 8);
    expect(
      cell(second).right - cell(first).left,
      closeTo(rowWidth(tester), 0.01),
    );
    expect(
      tester
          .getTopLeft(
            find.descendant(of: tile(first), matching: find.byType(Text)),
          )
          .dy,
      greaterThan(cell(first).center.dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the desktop header buttons stay round', (tester) async {
    answer((_) => const []);
    await tester.pumpWidget(
      app(width: 320, density: DashboardDensity.standard),
    );
    await settleChecks(tester);

    final button = tester.getSize(
      find.ancestor(
        of: find.byTooltip('Check all'),
        matching: find.byType(IconButton),
      ),
    );
    expect(button.width, button.height);
  });

  testWidgets('a problem keeps its place and counts in the verdict', (
    tester,
  ) async {
    answer(
      (params) => [
        for (final name in params.names)
          _item(
            name,
            name == 'google'
                ? ServiceProbeStatus.unsupportedRegion
                : ServiceProbeStatus.available,
            delay: 30,
          ),
      ],
    );
    await tester.pumpWidget(app());
    await settleChecks(tester);

    final google = tester.getTopLeft(tile(ServiceTarget.google));
    final github = tester.getTopLeft(tile(ServiceTarget.github));
    expect(google.dx, lessThan(github.dx));
    expect(google.dy, github.dy);
    expect(find.text('Region not supported'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Tooltip &&
            widget.message == 'Google\nRegion not supported',
      ),
      findsOneWidget,
    );
    expect(find.text('1 issue'), findsOneWidget);
    expect(find.text('All available'), findsNothing);
  });

  testWidgets('checks directly when connected-only is disabled', (
    tester,
  ) async {
    final asked = <ServiceCheckParams>[];
    answer((params) {
      asked.add(params);
      return [_item('google', ServiceProbeStatus.available, delay: 45)];
    });
    await tester.pumpWidget(
      app(
        started: false,
        settings: only([
          ServiceTarget.google,
        ]).copyWith(serviceCheckOnlyWhenConnected: false),
      ),
    );
    await settleChecks(tester);

    expect(asked.single.proxyName, directOutbound);
    expect(find.text('45 ms'), findsOneWidget);
  });

  Future<Finder> openCheckedSheet(
    WidgetTester tester, {
    required FutureOr<OutboundIpResult?> Function(OutboundIpParams params)
    outboundIp,
  }) async {
    answer(
      (params) => [
        for (final name in params.names)
          _item(
            name,
            ServiceProbeStatus.available,
            region: 'JP',
            chains: ['HK-01'],
          ),
      ],
    );
    await tester.pumpWidget(app(outboundIp: outboundIp));
    await settleChecks(tester);

    await tester.tap(find.byType(ServiceStatusCard));
    await settleChecks(tester);
    await tester.tap(find.byTooltip('Check all'));
    await settleChecks(tester);
    return find.byType(ServiceStatusSheet);
  }

  testWidgets(
    'the sheet shows the flag and the address each node leaves from',
    (tester) async {
      final outboundIps = <String>[];
      final sheet = await openCheckedSheet(
        tester,
        outboundIp: (params) {
          outboundIps.add(params.proxyName);
          return _address('203.0.113.7', 'US');
        },
      );

      expect(outboundIps, ['HK-01']);
      expect(
        find.descendant(of: sheet, matching: find.text('203.0.113.7')),
        findsWidgets,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('\u{1F1FA}\u{1F1F8}')),
        findsWidgets,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('HK-01')),
        findsNothing,
      );
    },
  );

  testWidgets('an address in the sheet opens its quality as a page of it', (
    tester,
  ) async {
    final sheet = await openCheckedSheet(
      tester,
      outboundIp: (_) => _address('203.0.113.7', 'US'),
    );

    await tester.tap(
      find.descendant(of: sheet, matching: find.text('203.0.113.7')).first,
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(commonDuration * 2);
    final title = find.text('Outbound IP');
    expect(title, findsOneWidget);
    expect(find.byType(ServiceStatusSheet), findsNothing);
    expect(
      Navigator.of(tester.element(title)).widget,
      isA<SheetPagesNavigator>(),
    );

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(commonDuration * 2);
    expect(find.byType(ServiceStatusSheet), findsOneWidget);
    expect(title, findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });

  const quality = IpQuality(
    ip: '203.0.113.7',
    source: IpQualitySource.ipApiIs,
    type: IpType.residential,
    organization: 'Example Broadband',
    asn: 64500,
  );

  for (final loaded in [false, true]) {
    testWidgets(
      'a quality page settles the sheet once at the short sheet height '
      '${loaded ? 'when loaded' : 'while loading'}',
      (tester) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        answer(
          (params) => [
            for (final name in params.names)
              _item(name, ServiceProbeStatus.available, chains: ['HK-01']),
          ],
        );
        await tester.pumpWidget(
          app(
            outboundIp: (_) => _address('203.0.113.7', 'US'),
            ipQuality: loaded ? quality : null,
          ),
        );
        await settleChecks(tester);
        await tester.tap(find.byType(ServiceStatusCard));
        await settleChecks(tester);
        final sheet = find.byType(ServiceStatusSheet);
        double height() => tester.getSize(find.byType(PagedSheet)).height;

        await tester.tap(
          find.descendant(of: sheet, matching: find.text('203.0.113.7')).first,
        );
        final heights = <double>[];
        for (var frame = 0; frame < 12; frame++) {
          await tester.pump(const Duration(milliseconds: 50));
          heights.add(height());
        }
        for (var i = 1; i < heights.length; i++) {
          expect(heights[i], lessThanOrEqualTo(heights[i - 1]));
        }
        expect(heights.last, 800 * snapSheetDetents.first);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  testWidgets('the address sheet is as tall loading as loaded', (tester) async {
    tester.view.physicalSize = const Size(600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<double> heightOf(IpQuality? ipQuality) async {
      answer(
        (_) => [
          _item('google', ServiceProbeStatus.available, chains: ['HK-01']),
        ],
      );
      await tester.pumpWidget(
        app(
          outboundIp: (_) => _address('203.0.113.7', 'US'),
          ipQuality: ipQuality,
          settings: only([ServiceTarget.google]),
        ),
      );
      await settleChecks(tester);
      await tester.tap(find.byType(ServiceStatusCard));
      await settleChecks(tester);
      await tester.tap(find.text('\u{1F1FA}\u{1F1F8}').first);
      await tester.pump();
      await tester.pump(commonDuration * 2);
      final height = tester
          .getSize(
            find
                .ancestor(
                  of: find.text('Outbound IP'),
                  matching: find.byType(CommonScaffold),
                )
                .first,
          )
          .height;
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      return height;
    }

    final loading = await heightOf(null);
    expect(find.text('Residential'), findsNothing);
    expect(await heightOf(quality), loading);
  });

  testWidgets('a sheet row falls back to the node without an address', (
    tester,
  ) async {
    final sheet = await openCheckedSheet(tester, outboundIp: (_) => null);

    expect(
      find.descendant(of: sheet, matching: find.text('HK-01')),
      findsWidgets,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('\u{1F1EF}\u{1F1F5}')),
      findsWidgets,
    );
  });

  testWidgets('tapping the card lists every service in a sheet', (
    tester,
  ) async {
    final asked = <String>[];
    answer((params) {
      asked.addAll(params.names);
      return [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.available, delay: 30),
      ];
    });
    await tester.pumpWidget(app());
    await settleChecks(tester);

    await tester.tap(find.byType(ServiceStatusCard));
    await settleChecks(tester);

    expect(find.byType(ServiceStatusSheet), findsOneWidget);
    expect(
      asked,
      unorderedEquals(ServiceTarget.values.map((target) => target.id)),
    );
    expect(find.text('Not checked'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(ServiceStatusSheet),
        matching: find.text(ServiceTarget.github.label),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ServiceStatusSheet),
        matching: find.text('30 ms'),
      ),
      findsWidgets,
    );
    expect(
      find.text(
        DateTime.fromMillisecondsSinceEpoch(1700000000000).showTime.trim(),
      ),
      findsNothing,
    );
    final list = tester.widget<SliverList>(
      find.descendant(
        of: find.byType(ServiceStatusSheet),
        matching: find.byType(SliverList),
      ),
    );
    final delegate = list.delegate as SliverChildBuilderDelegate;
    expect(delegate.childCount, ServiceTarget.values.length);
    for (final tooltip in ['Check all', 'Manage services']) {
      expect(
        find.ancestor(
          of: find.byTooltip(tooltip),
          matching: find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(TonalButtonGroup),
          ),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('the sheet is only as tall as the services it lists', (
    tester,
  ) async {
    answer((params) => const []);
    await tester.pumpWidget(
      app(
        settings: AppSettingProps(
          disabledServices: [
            for (final target in ServiceTarget.values)
              if (target != ServiceTarget.google) target.id,
          ],
        ),
      ),
    );
    await settleChecks(tester);
    await tester.tap(find.byType(ServiceStatusCard));
    await settleChecks(tester);

    final sheet = tester.getSize(find.byType(ServiceStatusSheet)).height;
    final row = tester.getSize(find.byType(DecorationListItem)).height;
    expect(sheet, lessThan(sheetAppBarHeight + row * 3));
  });

  Finder checkAllButton() => find.ancestor(
    of: find.byTooltip('Check all'),
    matching: find.byType(prism.IconButton),
  );

  testWidgets('the sheet checks every service, each on its own', (
    tester,
  ) async {
    final asked = <List<String>>[];
    final sweep = Completer<void>();
    answer((params) async {
      asked.add(params.names);
      if (asked.length > ServiceTarget.values.length) await sweep.future;
      return [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.available, delay: 30),
      ];
    });
    await tester.pumpWidget(app());
    await settleChecks(tester);
    await tester.tap(find.byType(ServiceStatusCard));
    await settleChecks(tester);
    expect(
      asked.expand((names) => names),
      unorderedEquals(ServiceTarget.values.map((target) => target.id)),
    );

    await tester.tap(checkAllButton());
    await tester.pump();
    expect(asked.skip(ServiceTarget.values.length), [
      for (final target in ServiceTarget.values) [target.id],
    ]);
    expect(tester.widget<prism.IconButton>(checkAllButton()).onPressed, isNull);

    sweep.complete();
    await settleChecks(tester);
    expect(asked, hasLength(ServiceTarget.values.length * 2));
    expect(find.text('Not checked'), findsNothing);
    expect(
      tester.widget<prism.IconButton>(checkAllButton()).onPressed,
      isNotNull,
    );
  });

  testWidgets('tapping a sheet row checks its service again', (tester) async {
    final asked = <String>[];
    answer((params) {
      asked.addAll(params.names);
      return [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.available, delay: 30),
      ];
    });
    await tester.pumpWidget(app());
    await settleChecks(tester);
    await tester.tap(find.byType(ServiceStatusCard));
    await settleChecks(tester);

    await tester.tap(
      find.descendant(
        of: find.byType(ServiceStatusSheet),
        matching: find.text(ServiceTarget.chatgpt.label),
      ),
    );
    await settleChecks(tester);

    expect(find.byType(ServiceStatusSheet), findsOneWidget);
    expect(asked.skip(ServiceTarget.values.length), [ServiceTarget.chatgpt.id]);
  });
  testWidgets('a route change checks the shown service again once', (
    tester,
  ) async {
    final asked = <String>[];
    var epoch = 1;
    answer((params) {
      asked.addAll(params.names);
      return [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.available, coreEpoch: epoch),
      ];
    });
    await tester.pumpWidget(app(settings: only([ServiceTarget.google])));
    await settleChecks(tester);
    expect(asked, ['google']);

    epoch = 2;
    ProviderScope.containerOf(tester.element(find.byType(ServiceStatusCard)))
        .read(routeTrackerProvider.notifier)
        .applySnapshot(const RouteSnapshot(coreEpoch: 2, routeVersion: 1));
    await settleChecks(tester);

    expect(asked, ['google', 'google']);
    expect(find.text('Available'), findsOneWidget);
  });

  testWidgets('tapping a row re-checks its service', (tester) async {
    final asked = <String>[];
    answer((params) {
      asked.addAll(params.names);
      return [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.available, delay: 30),
      ];
    });
    await tester.pumpWidget(
      app(settings: only([ServiceTarget.google, ServiceTarget.github])),
    );
    await settleChecks(tester);
    await tester.tap(find.byType(ServiceStatusCard));
    await settleChecks(tester);
    expect(asked, unorderedEquals(['google', 'github']));

    await tester.tap(
      find.widgetWithText(DecorationListItem, ServiceTarget.github.label),
    );
    await settleChecks(tester);
    expect(asked, hasLength(3));
    expect(asked.last, 'github');
  });

  testWidgets('a row keeps its height through a check', (tester) async {
    final claude = Completer<void>();
    var claudeChecks = 0;
    answer((params) async {
      if (params.names.contains('claude') && ++claudeChecks > 1) {
        await claude.future;
      }
      return [
        for (final name in params.names)
          _item(
            name,
            ServiceProbeStatus.available,
            delay: 30,
            chains: const ['Node A'],
          ),
      ];
    });
    await tester.pumpWidget(
      app(
        outboundIp: (_) => _address('203.0.113.7', 'US'),
        settings: only(ServiceTarget.values.take(5).toList()),
      ),
    );
    await settleChecks(tester);
    await tester.tap(find.byType(ServiceStatusCard));
    await settleChecks(tester);

    final row = find.widgetWithText(
      DecorationListItem,
      ServiceTarget.claude.label,
    );
    await tester.ensureVisible(row);
    await settleChecks(tester);
    final unchecked = tester.getSize(row).height;
    await tester.tap(
      find.descendant(of: row, matching: find.text(ServiceTarget.claude.label)),
    );
    await tester.pump();
    expect(tester.getSize(row).height, unchecked);

    claude.complete();
    await settleChecks(tester);
    expect(
      find.descendant(of: row, matching: find.text('203.0.113.7')),
      findsOne,
    );
    expect(tester.getSize(row).height, unchecked);
  });

  testWidgets('the sheet still offers checks while the proxy is off', (
    tester,
  ) async {
    answer((params) => const []);
    await tester.pumpWidget(app(started: false));
    await settleChecks(tester);
    await tester.tap(find.byType(ServiceStatusCard));
    await settleChecks(tester);

    final rows = tester.widgetList<DecorationListItem>(
      find.descendant(
        of: find.byType(ServiceStatusSheet),
        matching: find.byType(DecorationListItem),
      ),
    );
    expect(rows, isNotEmpty);
    expect(rows.every((row) => row.onPressed != null), isTrue);
    expect(
      tester.widget<prism.IconButton>(checkAllButton()).onPressed,
      isNotNull,
    );
  });

  AppSettingProps settingsOf(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.byType(ServiceStatusCard)),
  ).read(appSettingProvider);

  Future<void> openManage(WidgetTester tester) async {
    await tester.tap(find.byType(ServiceStatusCard));
    await settleChecks(tester);
    await tester.tap(find.byTooltip('Manage services'));
    await settleChecks(tester);
  }

  Finder switchOf(ServiceTarget target) => find.descendant(
    of: find.widgetWithText(DecorationListItem, target.label),
    matching: find.byType(CommonSwitch),
  );

  testWidgets(
    'an empty regional selection stays off and can be enabled from manage',
    (tester) async {
      final asked = <String>[];
      answer((params) {
        asked.addAll(params.names);
        return [
          for (final name in params.names)
            _item(name, ServiceProbeStatus.available),
        ];
      });
      await tester.pumpWidget(
        app(
          settings: AppSettingProps(
            regionCode: 'RU',
            disabledServices: [
              for (final target in ServiceTarget.values) target.id,
            ],
          ),
        ),
      );
      await settleChecks(tester);
      expect(find.text('Service checks are off'), findsOneWidget);
      expect(find.text('All available'), findsNothing);
      expect(asked, isEmpty);
      await tester.tap(find.byType(ServiceStatusCard));
      await settleChecks(tester);
      expect(find.text('Service checks are off'), findsNWidgets(2));
      expect(
        tester.widget<prism.IconButton>(checkAllButton()).onPressed,
        isNull,
      );
      await tester.tap(find.byTooltip('Manage services'));
      await settleChecks(tester);
      await tester.tap(switchOf(ServiceTarget.google));
      await settleChecks(tester);
      final settings = settingsOf(tester);
      expect(settings.enabledServices, ['google']);
      expect(settings.disabledServices, isNot(contains('google')));
      expect(find.text('Service checks are off'), findsNothing);
    },
  );

  testWidgets('the tile and the sheet follow the saved order', (tester) async {
    final asked = <String>[];
    answer((params) {
      asked.addAll(params.names);
      return [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.available),
      ];
    });
    await tester.pumpWidget(
      app(
        settings: const AppSettingProps(
          serviceOrder: ['claude', 'google'],
          disabledServices: ['github'],
        ),
      ),
    );
    await settleChecks(tester);
    expect(asked.take(4), ['claude', 'google', 'youtube', 'chatgpt']);
    expect(asked, hasLength(ServiceTarget.values.length - 1));
    expect(
      tester.getCenter(tile(ServiceTarget.claude)).dx,
      lessThan(tester.getCenter(tile(ServiceTarget.google)).dx),
    );

    await tester.tap(find.byType(ServiceStatusCard));
    await settleChecks(tester);
    final labels = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(ServiceStatusSheet),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Text &&
                  ServiceTarget.values.any(
                    (target) => target.label == widget.data,
                  ),
            ),
          ),
        )
        .map((text) => text.data)
        .take(3);
    expect(labels, ['Claude', 'Google', 'YouTube']);
    expect(find.text(ServiceTarget.github.label), findsNothing);
  });

  testWidgets('services are turned off from a page pushed inside the sheet', (
    tester,
  ) async {
    answer((params) => const []);
    await tester.pumpWidget(app());
    await settleChecks(tester);
    await openManage(tester);

    expect(find.text('Manage services'), findsOneWidget);
    expect(find.byType(ServiceStatusSheet), findsNothing);
    await tester.tap(switchOf(ServiceTarget.youtube));
    await settleChecks(tester);
    expect(settingsOf(tester).disabledServices, ['youtube']);

    await tester.tap(find.byTooltip('Back'));
    await settleChecks(tester);
    expect(find.byType(ServiceStatusSheet), findsOneWidget);
    expect(find.text(ServiceTarget.youtube.label), findsNothing);

    await tester.tap(find.byTooltip('Close'));
    await settleChecks(tester);
    expect(find.byType(ServiceStatusSheet), findsNothing);
    expect(find.byType(ServiceStatusCard), findsOneWidget);
  });

  testWidgets('the manage page marks the services the card shows', (
    tester,
  ) async {
    answer((params) => const []);
    await tester.pumpWidget(
      app(settings: const AppSettingProps(disabledServices: ['github'])),
    );
    await settleChecks(tester);
    await openManage(tester);

    Finder marked(ServiceTarget target) => find.descendant(
      of: find.widgetWithText(DecorationListItem, target.label),
      matching: find.text('Shown on the dashboard'),
    );
    for (final target in [ServiceTarget.google, ServiceTarget.youtube]) {
      expect(marked(target), findsOneWidget, reason: target.label);
    }
    for (final target in [
      ServiceTarget.github,
      ServiceTarget.chatgpt,
      ServiceTarget.claude,
    ]) {
      expect(marked(target), findsNothing, reason: target.label);
    }
  });

  testWidgets('the manage page follows the card as its columns change', (
    tester,
  ) async {
    answer((params) => const []);
    final columns = ValueNotifier(2);
    addTearDown(columns.dispose);
    await tester.pumpWidget(
      app(
        width: 320,
        density: DashboardDensity.standard,
        body: ValueListenableBuilder(
          valueListenable: columns,
          builder: (_, columns, _) => ServiceStatusCard(columns: columns),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Service status'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Manage services'));
    await tester.pumpAndSettle();
    final marked = find.text('Shown on the dashboard');
    expect(marked, findsNWidgets(4));

    columns.value = 1;
    await tester.pumpAndSettle();
    expect(marked, findsNWidgets(2));
  });

  testWidgets('the more menu persists automatic check options', (tester) async {
    answer((_) => const []);
    await tester.pumpWidget(app());
    await settleChecks(tester);
    await openManage(tester);

    Future<void> toggleOption(String label) async {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Automatically check enabled services'), findsOneWidget);
      expect(find.text('Check all services'), findsOneWidget);
      expect(find.text('Only check when connected'), findsOneWidget);
      await tester.tap(find.text(label));
      await settleChecks(tester);
    }

    expect(settingsOf(tester).autoCheckActiveServices, isTrue);
    expect(settingsOf(tester).autoCheckAllServices, isFalse);
    expect(settingsOf(tester).serviceCheckOnlyWhenConnected, isTrue);
    await toggleOption('Automatically check enabled services');
    expect(settingsOf(tester).autoCheckActiveServices, isFalse);
    await toggleOption('Check all services');
    expect(settingsOf(tester).autoCheckAllServices, isTrue);
    await toggleOption('Only check when connected');
    expect(settingsOf(tester).serviceCheckOnlyWhenConnected, isFalse);
  });

  testWidgets('the last enabled service cannot be turned off', (tester) async {
    answer((params) => const []);
    await tester.pumpWidget(
      app(
        settings: AppSettingProps(
          disabledServices: [
            for (final target in ServiceTarget.values)
              if (target != ServiceTarget.google) target.id,
          ],
        ),
      ),
    );
    await settleChecks(tester);
    await openManage(tester);

    expect(
      tester.widget<CommonSwitch>(switchOf(ServiceTarget.google)).onChanged,
      isNull,
    );
    expect(
      tester.widget<CommonSwitch>(switchOf(ServiceTarget.github)).onChanged,
      isNotNull,
    );
  });

  testWidgets('long pressing a service in the manage page drags it', (
    tester,
  ) async {
    answer((params) => const []);
    await tester.pumpWidget(app());
    await settleChecks(tester);
    await openManage(tester);

    expect(find.byGlyph(AppGlyphs.dragHandle), findsNothing);
    final row = find.widgetWithText(
      DecorationListItem,
      ServiceTarget.google.label,
    );
    final rowHeight = tester.getSize(row).height;
    final gesture = await tester.startGesture(
      tester.getCenter(
        find.descendant(
          of: row,
          matching: find.text(ServiceTarget.google.label),
        ),
      ),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    for (var step = 0; step < 4; step++) {
      await gesture.moveBy(Offset(0, rowHeight * 0.3));
      await tester.pump();
    }
    await gesture.up();
    await settleChecks(tester);

    expect(settingsOf(tester).serviceOrder.take(2), ['github', 'google']);
  });

  testWidgets('a turned off service leaves the tiles to the next one', (
    tester,
  ) async {
    final asked = <String>[];
    answer((params) {
      asked.addAll(params.names);
      return [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.available),
      ];
    });
    await tester.pumpWidget(app());
    await settleChecks(tester);
    expect(
      asked,
      unorderedEquals(ServiceTarget.values.map((target) => target.id)),
    );

    ProviderScope.containerOf(
      tester.element(find.byType(ServiceStatusCard)),
    ).read(appSettingProvider.notifier).value = const AppSettingProps(
      disabledServices: ['google'],
    );
    await settleChecks(tester);

    expect(tile(ServiceTarget.google), findsNothing);
    expect(asked.skip(ServiceTarget.values.length), [
      for (final target in ServiceTarget.values)
        if (target != ServiceTarget.google) target.id,
    ]);
  });

  testWidgets('an unexpected error shows the check as failed', (tester) async {
    answer(
      (params) => [
        for (final name in params.names) _item(name, ServiceProbeStatus.failed),
      ],
    );
    await tester.pumpWidget(app(settings: only([ServiceTarget.google])));
    await settleChecks(tester);
    expect(find.text('Check failed'), findsOneWidget);
  });

  testWidgets('a check without a node keeps the status in place', (
    tester,
  ) async {
    final completion = Completer<List<ServiceCheckItem>>();
    answer((_) => completion.future);
    await tester.pumpWidget(app(settings: only([ServiceTarget.google])));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(commonDuration);
    final checking = tester.getCenter(find.byType(SkeletonText)).dy;

    completion.complete([_item('google', ServiceProbeStatus.failed)]);
    await settleChecks(tester);
    expect(find.text('Check failed'), findsOneWidget);
    expect(tester.getCenter(find.text('Check failed')).dy, checking);
  });

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(ServiceStatusCard)));

  void setStarted(WidgetTester tester, bool started) {
    final runTime = containerOf(tester).read(runTimeProvider.notifier);
    runTime.value = started ? 1 : null;
  }

  ProbePhase checkPhase(WidgetTester tester) => containerOf(
    tester,
  ).read(serviceStatusProvider).entryOf(ServiceTarget.google).phase;

  testWidgets('a check that fails as the proxy starts shows as checking', (
    tester,
  ) async {
    var epoch = 1;
    answer(
      (params) => [
        for (final name in params.names)
          _item(
            name,
            params.proxyName == directOutbound || epoch > 1
                ? ServiceProbeStatus.available
                : ServiceProbeStatus.failed,
            coreEpoch: epoch,
          ),
      ],
    );
    await tester.pumpWidget(
      app(started: false, settings: only([ServiceTarget.google])),
    );
    await settleChecks(tester);

    setStarted(tester, true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(commonDuration);
    expect(checkPhase(tester), ProbePhase.failed);
    expect(find.text('Check failed'), findsNothing);
    expect(find.byType(SkeletonText), findsWidgets);

    epoch = 2;
    containerOf(tester)
        .read(routeTrackerProvider.notifier)
        .applySnapshot(const RouteSnapshot(coreEpoch: 2, routeVersion: 1));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(commonDuration);
    expect(find.text('Available'), findsOneWidget);
    expect(find.byType(SkeletonText), findsNothing);
  });

  testWidgets('a failure that outlasts the start is shown', (tester) async {
    answer(
      (params) => [
        for (final name in params.names)
          _item(
            name,
            params.proxyName == directOutbound
                ? ServiceProbeStatus.available
                : ServiceProbeStatus.failed,
          ),
      ],
    );
    await tester.pumpWidget(
      app(started: false, settings: only([ServiceTarget.google])),
    );
    await settleChecks(tester);

    setStarted(tester, true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(checkPhase(tester), ProbePhase.failed);
    expect(find.text('Check failed'), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Check failed'), findsOneWidget);
  });

  testWidgets('stopping the proxy drops its stale failure', (tester) async {
    answer(
      (params) => [
        for (final name in params.names) _item(name, ServiceProbeStatus.failed),
      ],
    );
    await tester.pumpWidget(
      app(started: false, settings: only([ServiceTarget.google])),
    );
    await settleChecks(tester);

    setStarted(tester, true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(commonDuration);
    expect(checkPhase(tester), ProbePhase.failed);
    expect(find.text('Check failed'), findsNothing);

    setStarted(tester, false);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(commonDuration);
    expect(find.text('Check failed'), findsNothing);
  });

  testWidgets('leaving the dashboard releases the shown services', (
    tester,
  ) async {
    final asked = <String>[];
    answer((params) {
      asked.addAll(params.names);
      return [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.available),
      ];
    });
    await tester.pumpWidget(app(settings: only([ServiceTarget.google])));
    await settleChecks(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ServiceStatusCard)),
    );

    await tester.pumpWidget(app(body: const SizedBox.shrink()));
    container.read(routeTrackerProvider.notifier).bumpHostEpoch();
    await tester.pump();

    expect(asked, ['google']);
    expect(container.read(serviceStatusProvider).entries, isEmpty);
  });

  testWidgets('fits its card at narrow and wide sizes in every locale', (
    tester,
  ) async {
    answer(
      (params) => [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.unsupportedRegion, delay: 1234),
      ],
    );
    for (final locale in [
      const Locale('en'),
      const Locale('zh', 'CN'),
      const Locale('ja'),
      const Locale('ru'),
    ]) {
      for (final (width, density) in [
        (288.0, DashboardDensity.mobile),
        (552.0, DashboardDensity.mobile),
        (252.0, DashboardDensity.compact),
        (290.0, DashboardDensity.standard),
      ]) {
        await tester.pumpWidget(
          app(width: width, density: density, locale: locale),
        );
        await settleChecks(tester);
        expect(tester.takeException(), isNull, reason: '$locale at $width');
      }
    }
  });
}

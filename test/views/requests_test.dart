import 'package:rainclash/common/common.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/features/features.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/views/connection/requests.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/connected_button.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

const _wide = Size(1400, 1000);
const _phone = Size(420, 900);

TrackerInfo _tracker({
  required String id,
  String host = 'example.com',
  String process = 'curl',
  DateTime? start,
  DateTime? closedAt,
  ConnectionFailure? failure,
  int download = 0,
}) {
  return TrackerInfo(
    id: id,
    download: download,
    start: start ?? DateTime.utc(2026),
    closedAt: closedAt,
    failure: failure,
    metadata: Metadata(
      network: 'tcp',
      host: host,
      destinationIP: '1.1.1.1',
      destinationPort: '443',
      process: process,
    ),
    chains: const ['Proxy'],
    rule: 'DOMAIN',
    rulePayload: host,
  );
}

DnsQuery _dnsQuery({required String domain}) => DnsQuery(
  domain: domain,
  type: 'A',
  upstream: 'system',
  answers: const ['1.1.1.1'],
  delay: 12,
  time: DateTime.utc(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
    container
        .read(viewSizeProvider.notifier)
        .update((_) => const Size(1400, 1000));
  });

  tearDown(() => container.dispose());

  void seed(List<TrackerInfo> requests, {List<DnsQuery> dns = const []}) {
    final notifier = container.read(requestsProvider.notifier);
    notifier.value = ConnectionLog(500);
    for (final request in requests) {
      notifier.addRequest(request);
    }
    final dnsNotifier = container.read(dnsQueriesProvider.notifier);
    dnsNotifier.value = FixedList(maxDnsQueriesLength);
    for (final query in dns) {
      dnsNotifier.addQuery(query);
    }
  }

  void addRequest(TrackerInfo request) {
    container.read(requestsProvider.notifier).addRequest(request);
  }

  Future<void> pumpRequests(
    WidgetTester tester, {
    Size size = _wide,
    RequestsSegment segment = RequestsSegment.connections,
    ConnectionStatus status = ConnectionStatus.all,
    List<TrackerInfo> open = const [],
  }) async {
    container.read(viewSizeProvider.notifier).update((_) => size);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: RequestsView(
            segment: segment,
            status: status,
            connectionsReader: () async => open,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> teardownView(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  }

  testWidgets('shows the empty state without any request', (tester) async {
    seed(const []);

    await pumpRequests(tester);

    expect(find.byType(NullStatus), findsWidgets);
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('renders the requests already in the store on mount', (
    tester,
  ) async {
    final request = _tracker(id: 'a');
    seed([request]);

    await pumpRequests(tester, open: [request]);

    expect(find.textContaining('example.com'), findsWidgets);
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('a request arriving after mount reaches the list', (
    tester,
  ) async {
    seed(const []);
    await pumpRequests(tester);

    addRequest(_tracker(id: 'new', host: 'arrived.test'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.textContaining('arrived.test'), findsWidgets);
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('traffic after a request opened reaches its row', (tester) async {
    final request = _tracker(id: 'a');
    seed([request]);
    final open = [request];
    await pumpRequests(tester, open: open);

    const traffic = (upload: 512, download: 1024);
    open[0] = request.copyWith(upload: 512, download: 1024);
    container.read(requestsProvider.notifier).updateTraffic({'a': traffic});
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    final lines = tester
        .widgetList<PlainTextLines>(find.byType(PlainTextLines))
        .expand((lines) => lines.lines)
        .map((line) => line.text)
        .toList();
    expect(lines.join('|'), contains('KB'));
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('the status given on mount filters the list', (tester) async {
    final active = _tracker(id: 'active', host: 'active.test');
    final closed = _tracker(
      id: 'closed',
      host: 'closed.test',
      closedAt: DateTime.utc(2026),
    );
    seed([active, closed]);
    await pumpRequests(tester, status: ConnectionStatus.active, open: [active]);

    expect(find.textContaining('active.test'), findsWidgets);
    expect(find.textContaining('closed.test'), findsNothing);
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('the status menu counts each state and filters to it', (
    tester,
  ) async {
    final active = _tracker(id: 'active');
    final failed = _tracker(
      id: 'failed',
      host: 'failed.test',
      closedAt: DateTime.utc(2026),
      failure: const ConnectionFailure(kind: ConnectionFailureKind.timeout),
    );
    seed([active, failed]);
    await pumpRequests(tester, open: [active]);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('Failed'), findsWidgets);
    await tester.tap(find.text('Failed').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('failed.test'), findsWidgets);
    expect(find.textContaining('example.com'), findsNothing);
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('the DNS segment lists queries and opens one', (tester) async {
    seed(const [], dns: [_dnsQuery(domain: 'resolved.test')]);

    await pumpRequests(tester, segment: RequestsSegment.dns);

    expect(find.text('resolved.test'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('a phone DNS query opens its detail', (tester) async {
    seed(const [], dns: [_dnsQuery(domain: 'resolved.test')]);

    await pumpRequests(tester, size: _phone, segment: RequestsSegment.dns);
    await tester.tap(find.text('resolved.test'));
    await tester.pumpAndSettle();

    expect(find.text('Answers 1'), findsOneWidget);
    expect(find.text('1.1.1.1'), findsWidgets);
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('a phone row opens the connection detail in a sheet', (
    tester,
  ) async {
    final request = _tracker(id: 'a');
    seed([request]);

    await pumpRequests(tester, size: _phone, open: [request]);
    await tester.tap(find.textContaining('example.com').first);
    await tester.pumpAndSettle();

    expect(find.text('Timeline'), findsOneWidget);
    expect(find.text('Info'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('a sideways swipe moves between connections and DNS', (
    tester,
  ) async {
    seed(
      [_tracker(id: 'a')],
      dns: [_dnsQuery(domain: 'resolved.test')],
    );

    await pumpRequests(tester, size: _phone);
    expect(find.textContaining('example.com'), findsWidgets);
    expect(find.text('Connections'), findsWidgets);

    await tester.timedDragFrom(
      tester.getCenter(find.textContaining('example.com').first),
      const Offset(-320, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('resolved.test'), findsOneWidget);
    expect(find.textContaining('example.com'), findsNothing);
    expect(find.text('DNS'), findsWidgets);

    await tester.timedDragFrom(
      tester.getCenter(find.text('resolved.test')),
      const Offset(320, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('example.com'), findsWidgets);
    expect(find.text('resolved.test'), findsNothing);
    expect(find.text('Connections'), findsWidgets);
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('a wide page switches its segments under the title', (
    tester,
  ) async {
    seed(
      [_tracker(id: 'a')],
      dns: [_dnsQuery(domain: 'resolved.test')],
    );

    await pumpRequests(tester);
    expect(find.text('Requests'), findsOneWidget);
    expect(find.text('Requests • '), findsNothing);
    expect(find.byType(ConnectedButtonBar<RequestsSegment>), findsOneWidget);
    expect(find.byType(GlyphSegmentedControl<RequestsSegment>), findsNothing);
    expect(find.text('Connections'), findsWidgets);

    await tester.tap(
      find.descendant(
        of: find.byType(ConnectedButtonBar<RequestsSegment>),
        matching: find.text('DNS'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('resolved.test'), findsOneWidget);
    expect(
      tester
          .widget<ConnectedButtonBar<RequestsSegment>>(
            find.byType(ConnectedButtonBar<RequestsSegment>),
          )
          .value,
      RequestsSegment.dns,
    );
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('a wide page still swipes between its segments', (tester) async {
    seed(
      [_tracker(id: 'a')],
      dns: [_dnsQuery(domain: 'resolved.test')],
    );

    await pumpRequests(tester);
    await tester.timedDragFrom(
      tester.getCenter(find.textContaining('example.com').first),
      const Offset(-260, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('resolved.test'), findsOneWidget);
    expect(
      tester
          .widget<ConnectedButtonBar<RequestsSegment>>(
            find.byType(ConnectedButtonBar<RequestsSegment>),
          )
          .value,
      RequestsSegment.dns,
    );
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('a phone keeps its segment tabs in the app bar', (tester) async {
    seed([_tracker(id: 'a')]);

    await pumpRequests(tester, size: _phone);
    expect(find.byType(GlyphSegmentedControl<RequestsSegment>), findsOneWidget);
    expect(find.byType(ConnectedButtonBar<RequestsSegment>), findsNothing);
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('a sideways swipe moves between the detail tabs', (tester) async {
    final request = _tracker(id: 'a');
    seed([request]);

    await pumpRequests(tester, size: _phone, open: [request]);
    await tester.tap(find.textContaining('example.com').first);
    await tester.pumpAndSettle();
    expect(find.text('Traffic'), findsNothing);

    await tester.timedDragFrom(
      tester.getCenter(find.textContaining('DOMAIN').first),
      const Offset(-320, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Traffic'), findsOneWidget);

    await tester.timedDragFrom(
      tester.getCenter(find.text('Traffic')),
      const Offset(320, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Traffic'), findsNothing);
    expect(find.textContaining('DOMAIN'), findsWidgets);
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('a wide page shows the selected row in a pane beside the list', (
    tester,
  ) async {
    final request = _tracker(id: 'a');
    seed([request]);

    await pumpRequests(tester, open: [request]);
    await tester.tap(find.textContaining('example.com').first);
    await tester.pumpAndSettle();

    expect(find.text('Timeline'), findsOneWidget);
    expect(find.byType(RequestsDetailPane), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(RequestsDetailPane),
        matching: find.text('Info'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FigureCard), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(FigureCard),
        matching: find.byType(CommonCard),
      ),
      findsNWidgets(2),
    );
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });

  testWidgets('a wide detail switch sizes to its labels', (tester) async {
    final request = _tracker(id: 'a');
    seed([request]);

    await pumpRequests(tester, open: [request]);
    await tester.tap(find.textContaining('example.com').first);
    await tester.pumpAndSettle();

    final tabs = find.byKey(const ValueKey('detail-tabs'));
    expect(tabs, findsOneWidget);
    expect(
      tester.getSize(tabs).width,
      lessThan(tester.getSize(find.byType(RequestsDetailPane)).width / 2),
    );
    expect(tester.takeException(), isNull);

    await teardownView(tester);
  });
}

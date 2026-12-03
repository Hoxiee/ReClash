import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/features/doctor/finding.dart';
import 'package:rainclash/features/doctor/journal.dart';
import 'package:rainclash/views/doctor/doctor.dart';

import '../../helpers/context_menu.dart';
import '../../helpers/preferences.dart';
import '../../helpers/test_app.dart';
import 'doctor_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => mockPreferences());

  Future<FakeDoctorKernel> pumpSheet(
    WidgetTester tester, {
    List<Finding> findings = const [],
    List<DiagnosticEvent> history = const [],
  }) async {
    final kernel = FakeDoctorKernel();
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        overrides: doctorOverrides(
          kernel: kernel,
          findings: findings,
          history: history,
        ),
        child: const DoctorSheet(),
      ),
    );
    await tester.pumpAndSettle();
    return kernel;
  }

  testWidgets('lists the path and the issues', (tester) async {
    await pumpSheet(tester, findings: [directModeFinding]);
    final l = currentAppLocalizations;

    expect(find.text(l.doctorPathTitle), findsOneWidget);
    expect(find.text(l.doctorIssues), findsOneWidget);
    expect(find.text(l.doctorDirectModeTitle), findsOneWidget);
  });

  testWidgets('shows the empty history from the header', (tester) async {
    await pumpSheet(tester);
    final l = currentAppLocalizations;

    expect(find.text(l.doctorHistoryEmpty), findsNothing);

    await tester.tap(find.byTooltip(l.rcxHistory));
    await tester.pumpAndSettle();
    expect(find.text(l.doctorHistoryEmpty), findsOneWidget);
  });

  testWidgets('opens incidents from the header and shows newest first', (
    tester,
  ) async {
    final now = DateTime.now();
    await pumpSheet(
      tester,
      history: [
        DiagnosticEvent(
          kind: DiagnosticEventKind.findingRaised,
          at: now.subtract(const Duration(minutes: 1)),
          subject: 'device.batteryOptimization',
          detail: 'Older incident',
        ),
        DiagnosticEvent(
          kind: DiagnosticEventKind.findingCleared,
          at: now,
          subject: 'device.batteryOptimization',
          detail: 'Latest incident',
        ),
      ],
    );
    final l = currentAppLocalizations;
    expect(find.text('Latest incident'), findsNothing);

    await tester.tap(find.byTooltip(l.rcxHistory));
    await tester.pumpAndSettle();
    expect(find.text('Older incident'), findsOneWidget);
    expect(find.text('Latest incident'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Latest incident')).dy,
      lessThan(tester.getTopLeft(find.text('Older incident')).dy),
    );
  });

  testWidgets('snoozes a warning for a week from its menu', (tester) async {
    final kernel = await pumpSheet(tester, findings: [directModeFinding]);
    final l = currentAppLocalizations;

    await rightClick(tester, find.text(l.doctorDirectModeTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.doctorSnoozeWeek));
    await tester.pumpAndSettle();

    expect(kernel.snoozes, hasLength(1));
    expect(kernel.snoozes.single.id, 'config.directMode');
    final until = kernel.snoozes.single.until;
    expect(until, isNotNull);
    expect(until!.isAfter(DateTime.now().add(const Duration(days: 6))), isTrue);
  });

  testWidgets('offers no snooze menu for a critical finding', (tester) async {
    final kernel = await pumpSheet(tester, findings: [clockSkewFinding]);
    final l = currentAppLocalizations;

    await rightClick(tester, find.text(l.doctorCauseClockSkew));
    await tester.pumpAndSettle();

    expect(find.text(l.doctorSnoozeWeek), findsNothing);
    expect(find.text(l.doctorSnoozeForever), findsNothing);
    expect(kernel.snoozes, isEmpty);
  });
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/pages/editor.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/views/proxies/routing_strategy.dart';
import 'package:rainclash/views/proxies/routing_country.dart';
import 'package:rainclash/widgets/widgets.dart';

import '../../helpers/preferences.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

const _hold = 'version: 1\nlevels:\n  - pick: hold\n';
const _complex = '''version: 1
exclude: {members: [blocked]}
levels:
  - match: {countries: [DE]}
    pick: latency
  - pick: hold
''';

class _DraftAction extends RcxRoutingAction {
  Map<String, Object?>? lastRequest;
  final saves = <(String, String?)>[];
  final localSaves = <(String, RcxLocalStrategyGroup?, String?)>[];
  bool localApplied = false;
  RcxStudioResult? result = const RcxStudioResult(
    strategyLevels: [
      ['DE * Fast'],
      ['DE * Fast', 'NL Standard'],
    ],
  );
  bool throws = false;
  Completer<bool>? savePending;
  Completer<RcxStudioResult?>? pending;

  @override
  Future<bool> setStrategy(String name, String? source) async {
    saves.add((name, source));
    return savePending == null ? false : await savePending!.future;
  }

  @override
  Future<bool> setLocalStrategyGroup(
    String name,
    RcxLocalStrategyGroup? group,
    String? source,
  ) async {
    localSaves.add((name, group, source));
    return localApplied;
  }

  @override
  Future<RcxStudioResult?> studio(Map<String, Object?> request) async {
    lastRequest = request;
    if (throws) throw StateError('unavailable');
    return pending == null ? result : await pending!.future;
  }
}

class _OfferedStatus extends RcxStatusState {
  @override
  RcxStatus? build() => const RcxStatus(
    strategySupport: true,
    strategies: {'Main': RcxStrategyReport(source: 'provider', offered: true)},
  );
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUpAll(mockPreferences);

  Future<ProviderContainer> pumpEditor(
    WidgetTester tester,
    _DraftAction action, {
    ScriptedGroupEditor editor = const ScriptedGroupEditor(),
    bool asSheet = false,
    double width = 412,
  }) async {
    tester.view.physicalSize = Size(width, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        overrides: [
          viewModeProvider.overrideWithValue(
            width < 600 ? ViewMode.mobile : ViewMode.desktop,
          ),
          profilesProvider.overrideWith(
            () => TestProfiles(const [
              Profile(id: 1, autoUpdateDuration: Duration.zero),
              Profile(id: 2, autoUpdateDuration: Duration.zero),
            ]),
          ),
          currentProfileIdProvider.overrideWithBuild((_, _) => 1),
          rcxRoutingActionProvider.overrideWith(() => action),
        ],
        child: asSheet
            ? Builder(
                builder: (context) => TextButton(
                  onPressed: () => unawaited(showNewStrategyGroup(context)),
                  child: const Text('open'),
                ),
              )
            : editor,
      ),
    );
    await tester.pumpAndSettle();
    if (asSheet) {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ScriptedGroupEditor)),
    );
    final hold = container.listen(currentProfileProvider, (_, _) {});
    addTearDown(hold.close);
    return container;
  }

  Future<void> preview(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Preview'));
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
  }

  testWidgets('builds a group from one subscription with an ordered draft', (
    tester,
  ) async {
    final action = _DraftAction();
    await pumpEditor(tester, action);
    await tester.enterText(find.byType(TextField).first, 'Main');
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), '*');
    await preview(tester);

    final request = action.lastRequest!;
    expect(request['group'], 'Main');
    expect(request['create'], true);
    expect((request['localGroup'] as Map)['includeAll'], true);
    expect(request['text'], contains('name-contains: "*"'));
    expect(find.text('DE * Fast', findRichText: true), findsOneWidget);
  });

  testWidgets('saving creates the local group and closes the form', (
    tester,
  ) async {
    final action = _DraftAction()..localApplied = true;
    await pumpEditor(tester, action, asSheet: true);
    await tester.enterText(find.byType(TextField).first, 'Main');
    await tester.pump();
    await tester.tap(find.byTooltip('Add group'));
    await tester.pumpAndSettle();
    expect(action.localSaves, [
      ('Main', const RcxLocalStrategyGroup(includeAll: true), _hold),
    ]);
    expect(find.byType(ScriptedGroupEditor), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  for (final width in [412.0, 1280.0]) {
    testWidgets('creation opens a form and the YAML editor at $width dp', (
      tester,
    ) async {
      final action = _DraftAction();
      await pumpEditor(tester, action, asSheet: true, width: width);
      await tester.tap(find.byTooltip('Edit YAML'));
      await _frames(tester);
      final page = tester.widget<EditorPage>(find.byType(EditorPage));
      expect(page.content, _hold);
      expect(page.schema, EditorSchema.groupStrategy);
      await page.onSave!(
        tester.element(find.byType(EditorPage)),
        page.title,
        const EditorContent.text(_complex),
      );
      await _frames(tester);
      expect(find.byType(EditorPage), findsNothing);
      expect(find.text('Keep the working server'), findsNothing);
      await tester.enterText(find.byType(TextField).first, 'Main');
      await preview(tester);
      expect(action.lastRequest?['text'], _complex);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('simple YAML keeps its comments until a form control changes', (
    tester,
  ) async {
    const source = '# keep this comment\nversion: 1\nlevels: [{pick: hold}]\n';
    final action = _DraftAction();
    await pumpEditor(
      tester,
      action,
      editor: const ScriptedGroupEditor(group: 'Main', source: source),
    );
    expect(find.text('Keep the working server'), findsOneWidget);
    await preview(tester);
    expect(action.lastRequest?['text'], source);
    await tester.tap(find.text('Prefer lower measured latency'));
    await preview(tester);
    expect(action.lastRequest?['text'], contains('pick: latency'));
  });

  testWidgets('server and provider lists use the shared list editor', (
    tester,
  ) async {
    final action = _DraftAction();
    await pumpEditor(tester, action);
    await tester.enterText(find.byType(TextField).first, 'Main');
    await tester.tap(find.byType(CommonSwitch));
    await tester.pumpAndSettle();
    for (final (title, names) in [
      ('Servers', ['DE-1', 'NL-2']),
      ('Proxy providers', ['subscription']),
    ]) {
      await tester.tap(find.text(title).last);
      await tester.pumpAndSettle();
      final page = find.byType(ListEditView);
      expect(page, findsOneWidget);
      Navigator.of(tester.element(page)).pop(names);
      await tester.pumpAndSettle();
    }
    await preview(tester);
    expect(action.lastRequest?['localGroup'], {
      'includeAll': false,
      'members': ['DE-1', 'NL-2'],
      'providers': ['subscription'],
    });
  });

  testWidgets('country exclusions use the shared picker and enter the draft', (
    tester,
  ) async {
    final action = _DraftAction();
    await pumpEditor(tester, action);
    await tester.enterText(find.byType(TextField).first, 'Main');
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All but these countries'));
    await tester.pumpAndSettle();
    final picker = find.byType(CountryPicker);
    expect(picker, findsOneWidget);
    Navigator.of(tester.element(picker)).pop(['RU']);
    await tester.pumpAndSettle();
    await preview(tester);
    expect(action.lastRequest?['text'], contains('countries: ["RU"]'));
  });

  testWidgets('lint errors keep the draft without applying it', (tester) async {
    final action = _DraftAction()
      ..result = const RcxStudioResult(
        errors: [RcxIssue(message: 'Bad level')],
      );
    await pumpEditor(
      tester,
      action,
      editor: const ScriptedGroupEditor(group: 'Main', source: _complex),
    );
    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();
    expect(action.saves, isEmpty);
    expect(find.text('Bad level'), findsOneWidget);
    expect(find.byType(ScriptedGroupEditor), findsOneWidget);
    expect(action.lastRequest?['text'], _complex);
  });

  testWidgets('keeps the editor open when the core rejects a live save', (
    tester,
  ) async {
    final action = _DraftAction();
    await pumpEditor(
      tester,
      action,
      editor: const ScriptedGroupEditor(group: 'Main'),
    );
    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(ScriptedGroupEditor), findsOneWidget);
    expect(find.text('Could not apply the strategy'), findsOneWidget);
    expect(action.saves, [('Main', _hold)]);
  });

  testWidgets('does not save a draft checked against another profile', (
    tester,
  ) async {
    final action = _DraftAction()..pending = Completer();
    final container = await pumpEditor(
      tester,
      action,
      editor: const ScriptedGroupEditor(group: 'Main'),
    );
    await tester.tap(find.byTooltip('Save'));
    await tester.pump();
    container.read(currentProfileIdProvider.notifier).value = 2;
    action.pending!.complete(const RcxStudioResult());
    await tester.pumpAndSettle();
    expect(action.saves, isEmpty);
    expect(
      find.text('The active profile changed. Reopen the editor to save.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'provider choices serialize changes and recover after rejection',
    (tester) async {
      final action = _DraftAction()..savePending = Completer();
      await tester.pumpWidget(
        TestApp(
          locale: const Locale('en'),
          overrides: [
            profilesProvider.overrideWith(
              () => TestProfiles(const [
                Profile(id: 1, autoUpdateDuration: Duration.zero),
              ]),
            ),
            currentProfileIdProvider.overrideWithBuild((_, _) => 1),
            groupsProvider.overrideWithValue(const [
              Group(name: 'Main', type: GroupType.Selector, all: []),
            ]),
            rcxStatusStateProvider.overrideWith(_OfferedStatus.new),
            rcxRoutingActionProvider.overrideWith(() => action),
          ],
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => unawaited(showGroupBehaviour(context, 'Main')),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('From provider'), findsOneWidget);
      await tester.tap(find.text('Manual'));
      await tester.pump();
      await tester.tap(find.text('Auto-select server'));
      expect(action.saves, [('Main', '')]);
      action.savePending!.complete(false);
      await tester.pumpAndSettle();
      expect(find.text('Could not apply the strategy'), findsOneWidget);
      action.savePending = null;
      await tester.tap(find.text('Auto-select server'));
      await tester.pumpAndSettle();
      expect(action.saves, [('Main', ''), ('Main', _hold)]);
      expect(tester.takeException(), isNull);
    },
  );

  for (final throws in [false, true]) {
    testWidgets('recovers from a ${throws ? 'throwing' : 'missing'} core', (
      tester,
    ) async {
      final action = _DraftAction()
        ..result = null
        ..throws = throws;
      await pumpEditor(
        tester,
        action,
        editor: const ScriptedGroupEditor(group: 'Main'),
      );
      await tester.tap(find.byTooltip('Save'));
      await tester.pumpAndSettle();
      expect(action.saves, isEmpty);
      expect(find.byType(ScriptedGroupEditor), findsOneWidget);
      action.throws = false;
      action.result = const RcxStudioResult();
      await tester.tap(find.byTooltip('Save'));
      await tester.pumpAndSettle();
      expect(action.saves, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }
}

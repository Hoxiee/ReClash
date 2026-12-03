import 'dart:async';

import 'package:rainclash/common/common.dart';
import 'package:rainclash/l10n/l10n.dart';
import 'package:rainclash/manager/status_manager.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/app.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/ui/ui.dart';
import 'package:rainclash/subscriptions/compatibility/clients.dart';
import 'package:rainclash/subscriptions/external_link.dart';
import 'package:rainclash/subscriptions/metadata/metadata.dart';
import 'package:rainclash/subscriptions/page_preview.dart';
import 'package:rainclash/subscriptions/transport/transport.dart';
import 'package:rainclash/views/disclaimer.dart';
import 'package:rainclash/widgets/profile_import_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';

Future<ProviderContainer> _pumpHost(
  WidgetTester tester, {
  Widget Function(Widget child)? homeBuilder,
  Size size = const Size(1000, 800),
  bool remote = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer();
  addTearDown(container.dispose);
  globalState.container = container;
  container.read(viewSizeProvider.notifier).update((_) => size);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: RemoteFocusAdapter(
        enabled: remote,
        child: TestApp(
          homeBuilder: homeBuilder ?? (child) => child,
          child: const Scaffold(body: SizedBox.shrink()),
        ),
      ),
    ),
  );
  await tester.pump();
  return container;
}

SubscriptionPagePreview _preview({String? announce, String? type}) =>
    SubscriptionPagePreview(
      label: 'Acme Home',
      metadata: SubscriptionMetadata({
        'provider.name': 'Acme VPN',
        'account.title': 'Account Alice',
        'provider.supportUrl': 'https://support.example/help',
        'provider.announce': ?announce,
        'subscription.type': ?type,
      }),
      info: const SubscriptionInfo(download: 1 << 30, total: 100 << 30),
    );

FilledButton _disclaimerAgreeButton(WidgetTester tester) {
  return tester.widget<FilledButton>(
    find.descendant(
      of: find.byType(DisclaimerView),
      matching: find.byType(FilledButton),
    ),
  );
}

Future<void> _scrollDisclaimerTo(WidgetTester tester, Offset offset) async {
  await tester.drag(
    find
        .descendant(
          of: find.byType(DisclaimerView),
          matching: find.byType(Scrollable),
        )
        .first,
    offset,
  );
  await tester.pumpAndSettle();
}

Future<void> _agree(WidgetTester tester) async {
  await tester.tap(find.text('Agree'));
  await tester.pumpAndSettle();
}

/// The real manager stack mounts [StatusManager] above the app navigator, so
/// [Dialogs.showNotifier] can reach it from `navigatorKey.currentContext`.
Future<void> _pumpStatusManagerHost(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1000, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer();
  addTearDown(container.dispose);
  globalState.container = container;
  container
      .read(viewSizeProvider.notifier)
      .update((_) => const Size(1000, 800));

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: globalState.navigatorKey,
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        builder: (context, child) {
          globalState.measure = Measure.of(context, 1);
          return StatusManager(child: child!);
        },
        home: const Scaffold(body: SizedBox.shrink()),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  for (final scheme in ['happ', 'incy']) {
    testWidgets(
      '$scheme import offers its own format beside the RainClash one',
      (tester) async {
        await _pumpHost(tester);
        final l10n = currentAppLocalizations;
        const url = 'https://sub.example/private?token=secret';
        final source = await tester.runAsync(
          () => resolveProfileLink(
            '$scheme://add/${Uri.encodeComponent(url)}?name=Home',
          ),
        );
        final result = showProfileImportDialog(source!);
        await tester.pumpAndSettle();

        expect(find.text('Home'), findsWidgets);
        expect(find.text('sub.example'), findsWidgets);
        expect(find.textContaining('secret'), findsNothing);
        final native = scheme == 'happ'
            ? l10n.subscriptionClientHapp
            : l10n.subscriptionClientIncy;
        expect(find.text(native), findsOneWidget);
        expect(find.text(l10n.profileImportFormatClient(native)), findsOne);
        await tester.ensureVisible(find.text(l10n.subscriptionClientRainClash));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.subscriptionClientRainClash));
        await tester.pump();
        await tester.tap(find.text(l10n.add));
        await tester.pumpAndSettle();

        final choice = await result;
        expect(choice?.clientSettings.preset, SubscriptionClientPreset.auto);
        expect(choice?.label, 'Home');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'import previews only page metadata and switches clients locally',
    (tester) async {
      await _pumpHost(tester);
      final l10n = currentAppLocalizations;
      var requests = 0;
      final pending = Completer<SubscriptionPagePreview>();
      final preview = _preview(announce: 'Welcome aboard', type: 'test');
      final result = showProfileImportDialog(
        const ProfileLinkSource(
          url: 'https://sub.example/private?token=secret',
          preset: SubscriptionClientPreset.happ,
        ),
        preview: (source, {cancellation}) {
          requests++;
          return pending.future;
        },
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(requests, 1);
      expect(find.text(l10n.profileImportChecking), findsWidgets);

      pending.complete(preview);
      await tester.pumpAndSettle();

      expect(find.text('Acme VPN'), findsNWidgets(2));
      expect(find.text('Account Alice'), findsOneWidget);
      expect(find.byTooltip(l10n.subscriptionProviderSupport), findsOneWidget);
      expect(find.text('Welcome aboard'), findsOneWidget);
      expect(find.text(l10n.subscriptionKindTest), findsOneWidget);
      expect(find.text(l10n.profileImportServers), findsNothing);
      await tester.ensureVisible(find.text(l10n.subscriptionClientRainClash));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.subscriptionClientRainClash));
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'Acme VPN',
      );
      await tester.enterText(find.byType(EditableText), 'Work');
      await tester.tap(find.text(l10n.add));
      await tester.pumpAndSettle();

      final choice = await result;
      expect(choice?.label, 'Work');
      expect(choice?.clientSettings.preset, SubscriptionClientPreset.auto);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('provider name fills the profile name without an account label', (
    tester,
  ) async {
    await _pumpHost(tester);
    final pending = Completer<SubscriptionPagePreview>();
    final result = showProfileImportDialog(
      const ProfileLinkSource(url: 'https://sub.example/private'),
      preview: (source, {cancellation}) => pending.future,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    pending.complete(
      const SubscriptionPagePreview(
        metadata: SubscriptionMetadata({'provider.name': 'Provider VPN'}),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      'Provider VPN',
    );
    await tester.tap(find.text(currentAppLocalizations.add));
    await tester.pumpAndSettle();
    expect((await result)?.label, 'Provider VPN');
  });

  testWidgets('late provider name preserves a manually edited profile name', (
    tester,
  ) async {
    await _pumpHost(tester);
    final pending = Completer<SubscriptionPagePreview>();
    final result = showProfileImportDialog(
      const ProfileLinkSource(url: 'https://sub.example/private'),
      preview: (source, {cancellation}) => pending.future,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(EditableText), 'Personal');
    pending.complete(_preview());
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      'Personal',
    );
    await tester.tap(find.text(currentAppLocalizations.add));
    await tester.pumpAndSettle();
    expect((await result)?.label, 'Personal');
  });

  testWidgets('a failed preview can be retried and still imports', (
    tester,
  ) async {
    await _pumpHost(tester);
    final l10n = currentAppLocalizations;
    var calls = 0;
    final result = showProfileImportDialog(
      const ProfileLinkSource(url: 'https://sub.example/sub'),
      preview: (source, {cancellation}) async {
        calls++;
        throw const SubscriptionUpdateCancelled();
      },
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.profileImportPreviewFailed), findsOneWidget);
    await tester.tap(find.text(l10n.retry));
    await tester.pumpAndSettle();
    expect(calls, 2);

    await tester.tap(find.text(l10n.add));
    await tester.pumpAndSettle();
    final choice = await result;
    expect(choice?.clientSettings.preset, SubscriptionClientPreset.auto);
  });

  testWidgets('closing import cancels the page request and ignores late data', (
    tester,
  ) async {
    await _pumpHost(tester);
    final pending = Completer<SubscriptionPagePreview>();
    SubscriptionCancellation? requestCancellation;
    final result = showProfileImportDialog(
      const ProfileLinkSource(url: 'https://sub.example/sub'),
      preview: (source, {cancellation}) {
        requestCancellation = cancellation;
        return pending.future;
      },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text(currentAppLocalizations.cancel));
    await tester.pumpAndSettle();
    expect(await result, isNull);
    expect(requestCancellation?.cancelled, isTrue);
    pending.complete(_preview());
    await tester.pumpAndSettle();
    expect(find.text('Acme VPN'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an already added subscription is not fetched or offered', (
    tester,
  ) async {
    await _pumpHost(tester);
    final l10n = currentAppLocalizations;
    var calls = 0;
    final result = showProfileImportDialog(
      const ProfileLinkSource(url: 'https://sub.example/sub'),
      duplicateOf: 'Home',
      preview: (source, {cancellation}) async {
        calls++;
        return _preview();
      },
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.profileImportAlreadyAdded('Home')), findsOneWidget);
    expect(find.text(l10n.add), findsNothing);
    expect(calls, 0);
    await tester.tap(find.text(l10n.close));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  testWidgets('import stays open while the commit runs, then closes', (
    tester,
  ) async {
    await _pumpHost(tester);
    final l10n = currentAppLocalizations;
    final gate = Completer<void>();
    BuildContext? commitContext;
    final result = showProfileImportDialog(
      const ProfileLinkSource(url: 'https://sub.example/sub', name: 'Home'),
      commit: (choice, {reviewContext, cancellation}) {
        commitContext = reviewContext;
        return gate.future;
      },
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.add));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text(l10n.profileImportDownloading), findsOneWidget);
    expect(commitContext?.mounted, isTrue);
    final add = find.widgetWithText(FilledButton, l10n.add);
    expect(tester.widget<FilledButton>(add).onPressed, isNull);

    gate.complete();
    await tester.pumpAndSettle();
    expect((await result)?.label, 'Home');
    expect(find.text(l10n.profileImportDownloading), findsNothing);
  });

  testWidgets('a declined review keeps the sheet to retry in another format', (
    tester,
  ) async {
    await _pumpHost(tester);
    final l10n = currentAppLocalizations;
    final presets = <SubscriptionClientPreset>[];
    final result = showProfileImportDialog(
      const ProfileLinkSource(
        url: 'https://sub.example/sub',
        preset: SubscriptionClientPreset.happ,
      ),
      commit: (choice, {reviewContext, cancellation}) async {
        presets.add(choice.clientSettings.preset);
        if (presets.length == 1) throw const SubscriptionUpdateCancelled();
      },
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.add));
    await tester.pumpAndSettle();

    expect(find.text(l10n.profileImportTryOtherFormat), findsOneWidget);
    await tester.ensureVisible(find.text(l10n.subscriptionClientRainClash));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.subscriptionClientRainClash));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.add));
    await tester.pumpAndSettle();

    expect(presets, [
      SubscriptionClientPreset.happ,
      SubscriptionClientPreset.auto,
    ]);
    expect(
      (await result)?.clientSettings.preset,
      SubscriptionClientPreset.auto,
    );
  });

  testWidgets('a failed commit is shown in the sheet and can be retried', (
    tester,
  ) async {
    await _pumpHost(tester);
    final l10n = currentAppLocalizations;
    var calls = 0;
    final result = showProfileImportDialog(
      const ProfileLinkSource(url: 'https://sub.example/sub'),
      commit: (choice, {reviewContext, cancellation}) async {
        if (++calls == 1) throw const MessageException('Server is down');
      },
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.add));
    await tester.pumpAndSettle();

    expect(find.text('Server is down'), findsOneWidget);
    await tester.tap(find.text(l10n.retry));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(await result, isNotNull);
  });

  testWidgets('closing during the commit cancels it', (tester) async {
    await _pumpHost(tester);
    final l10n = currentAppLocalizations;
    final gate = Completer<void>();
    SubscriptionCancellation? commitCancellation;
    final result = showProfileImportDialog(
      const ProfileLinkSource(url: 'https://sub.example/sub'),
      commit: (choice, {reviewContext, cancellation}) {
        commitCancellation = cancellation;
        return gate.future;
      },
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.add));
    await tester.pump();
    await tester.tap(find.text(l10n.cancel));
    expect(commitCancellation?.cancelled, isTrue);
    gate.complete();
    await tester.pumpAndSettle();
    expect(await result, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile import dialog fits a narrow viewport', (tester) async {
    await _pumpHost(tester, size: const Size(320, 640));
    final result = showProfileImportDialog(
      const ProfileLinkSource(
        url: 'https://sub.example/private?token=secret',
        preset: SubscriptionClientPreset.incy,
      ),
      preview: (source, {cancellation}) async =>
          _preview(announce: 'A long provider message ' * 6),
    );
    await tester.pumpAndSettle();

    expect(find.text('Acme VPN'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    Navigator.of(globalState.navigatorKey.currentContext!).pop();
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  testWidgets('Telegram links use a destination-aware dialog', (tester) async {
    await _pumpHost(tester);
    final l10n = currentAppLocalizations;
    final result = dialogs.openUrl('tg://resolve?domain=RainClash');
    await tester.pumpAndSettle();

    expect(find.text(l10n.telegramLinkTitle), findsOneWidget);
    expect(find.text('RainClash'), findsOneWidget);
    expect(find.text(l10n.telegramOpen), findsOneWidget);
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    await result;
  });

  testWidgets('showMessage resolves true when confirmed', (tester) async {
    await _pumpHost(tester);

    final result = dialogs.showMessage(message: const TextSpan(text: 'body'));
    await tester.pumpAndSettle();

    expect(find.text('body'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(await result, isTrue);
    expect(tester.takeException(), null);
  });

  testWidgets('showMessage resolves false when cancelled', (tester) async {
    await _pumpHost(tester);

    final result = dialogs.showMessage(message: const TextSpan(text: 'body'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(await result, isFalse);
  });

  testWidgets('showAlert offers a single acknowledging action', (tester) async {
    await _pumpHost(tester);

    final result = dialogs.showAlert(message: const TextSpan(text: 'body'));
    await tester.pumpAndSettle();

    expect(find.text('body'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextButton),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    await result;
    expect(find.text('body'), findsNothing);
  });

  testWidgets('showMessage scrolls a long message only once the window is '
      'out of room', (tester) async {
    await _pumpHost(tester, size: const Size(1000, 1400));

    final result = dialogs.showMessage(
      message: TextSpan(
        text: List.filled(30, 'a line of the message').join(' '),
      ),
    );
    await tester.pumpAndSettle();

    final scrollables = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(Scrollable),
    );
    expect(scrollables, findsWidgets);
    for (final element in scrollables.evaluate()) {
      final state = (element as StatefulElement).state as ScrollableState;
      expect(state.position.maxScrollExtent, 0);
    }
    expect(
      tester.getSize(find.byType(SelectableText)).height,
      greaterThan(500),
    );

    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
  });

  testWidgets('showMessage honours custom title and action labels', (
    tester,
  ) async {
    await _pumpHost(tester);

    final result = dialogs.showMessage(
      message: const TextSpan(text: 'body'),
      title: 'Custom title',
      confirmText: 'Go',
      cancelText: 'Back',
    );
    await tester.pumpAndSettle();

    expect(find.text('Custom title'), findsOneWidget);
    expect(find.text('Go'), findsOneWidget);
    expect(find.text('Back'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
  });

  testWidgets('showCommonDialog returns the value the child pops', (
    tester,
  ) async {
    await _pumpHost(tester);

    final result = dialogs.showCommonDialog<String>(
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).pop('picked'),
          child: const Text('pick'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('pick'));
    await tester.pumpAndSettle();

    expect(await result, 'picked');
  });

  testWidgets('a dialog stacked on a dialog brings its own scrim', (
    tester,
  ) async {
    await _pumpHost(tester);

    final result = dialogs.showCommonDialog<void>(
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () {
            dialogs.showCommonDialog<void>(
              context: context,
              child: const Text('inner'),
            );
          },
          child: const Text('open inner'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final outer = tester.element(find.text('open inner'));
    final scrim = outer.colorScheme.alertScrim;
    expect(ModalRoute.of(outer)!.barrierColor, scrim);

    await tester.tap(find.text('open inner'));
    await tester.pumpAndSettle();
    final inner = tester.element(find.text('inner'));
    expect(ModalRoute.of(inner)!.barrierColor, scrim);
    expect(find.byType(BackdropFilter), findsNothing);

    Navigator.of(inner).pop();
    await tester.pumpAndSettle();
    Navigator.of(outer).pop();
    await tester.pumpAndSettle();
    await result;
  });

  testWidgets('showFailureDetails groups failures under their reason', (
    tester,
  ) async {
    await _pumpHost(tester);

    const longMessage =
        'failed to update provider because the Go core returned a very long '
        'error message that cannot fit on a single line';
    final result = dialogs.showFailureDetails(const [
      UpdatingMessage(label: 'profile-a', message: 'updated'),
      UpdatingMessage(label: 'profile-b', message: longMessage),
      UpdatingMessage(label: 'profile-c', message: longMessage),
    ]);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Error details'), findsOneWidget);
    expect(find.text('profile-a'), findsOneWidget);
    expect(find.text('profile-b'), findsOneWidget);
    expect(find.text('profile-c'), findsOneWidget);
    final messageText = tester.widget<Text>(find.text(longMessage));
    expect(messageText.maxLines, isNull);
    expect(
      tester.getTopLeft(find.text('profile-c')).dy,
      lessThan(tester.getTopLeft(find.text(longMessage)).dy),
    );
    expect(find.byGlyph(AppGlyphs.error), findsNothing);

    Navigator.of(tester.element(find.text('profile-a'))).pop();
    await tester.pumpAndSettle();
    await result;
    expect(find.text('profile-a'), findsNothing);
  });

  testWidgets(
    'requestDisclaimerConsent maps agree, exit, and back to a boolean',
    (tester) async {
      await _pumpHost(tester);

      final agreed = requestDisclaimerConsent();
      await tester.pumpAndSettle();
      expect(find.text('Data collection and privacy'), findsOneWidget);
      await _scrollDisclaimerTo(tester, const Offset(0, -100000));
      await _agree(tester);
      expect(await agreed, isTrue);

      final declined = requestDisclaimerConsent();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exit'));
      await tester.pumpAndSettle();
      expect(await declined, isFalse);

      final dismissed = requestDisclaimerConsent();
      await tester.pumpAndSettle();
      rootNavigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(await dismissed, isFalse);
    },
  );

  testWidgets('disclaimer agree unlocks only once the terms reach the end', (
    tester,
  ) async {
    await _pumpHost(tester);

    final agreed = requestDisclaimerConsent();
    await tester.pumpAndSettle();
    expect(find.text('Read to the end'), findsOneWidget);
    expect(_disclaimerAgreeButton(tester).onPressed, isNull);

    await _scrollDisclaimerTo(tester, const Offset(0, -300));
    expect(_disclaimerAgreeButton(tester).onPressed, isNull);

    await _scrollDisclaimerTo(tester, const Offset(0, -100000));
    await _scrollDisclaimerTo(tester, const Offset(0, 100000));
    expect(_disclaimerAgreeButton(tester).onPressed, isNotNull);
    expect(find.text('Read to the end'), findsNothing);

    await _agree(tester);
    expect(await agreed, isTrue);
  });

  testWidgets('disclaimer consent on mobile labels the locked button', (
    tester,
  ) async {
    await _pumpHost(tester, size: const Size(400, 800));

    final agreed = requestDisclaimerConsent();
    await tester.pumpAndSettle();
    expect(find.text('Agree'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(FilledButton),
        matching: find.text('Read to the end'),
      ),
      findsOneWidget,
    );

    await _scrollDisclaimerTo(tester, const Offset(0, -100000));
    await _agree(tester);
    expect(await agreed, isTrue);
  });

  testWidgets(
    'disclaimer consent on desktop keeps the title clear of the window corner',
    (tester) async {
      await _pumpHost(tester);

      final agreed = requestDisclaimerConsent();
      await tester.pumpAndSettle();

      final view = find.byType(DisclaimerView);
      expect(
        find.descendant(of: view, matching: find.byType(AppBar)),
        findsNothing,
        reason:
            'the macOS traffic lights sit over the top-left corner, where an '
            'app bar puts its back button, and backing out declines anyway',
      );
      expect(
        tester
            .getTopLeft(
              find.descendant(of: view, matching: find.text('Disclaimer')),
            )
            .dy,
        greaterThanOrEqualTo(macOSTrafficLightsArea.height),
      );
      expect(
        find.descendant(
          of: find.byType(FilledButton),
          matching: find.text('Agree'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Exit'));
      await tester.pumpAndSettle();
      expect(await agreed, isFalse);
    },
  );

  testWidgets('disclaimer Agree accepts without a restatement dialog', (
    tester,
  ) async {
    await _pumpHost(tester);

    final agreed = requestDisclaimerConsent();
    await tester.pumpAndSettle();
    await _scrollDisclaimerTo(tester, const Offset(0, -100000));
    await _agree(tester);

    expect(await agreed, isTrue);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Restate the statement'), findsNothing);
  });

  testWidgets('DisclaimerView without consent shows no agree or exit', (
    tester,
  ) async {
    await _pumpHost(tester, homeBuilder: (_) => const DisclaimerView());

    expect(find.text('Disclaimer'), findsWidgets);
    expect(find.text('Agree'), findsNothing);
    expect(find.text('Exit'), findsNothing);
  });

  testWidgets('batch import reports added, skipped, and failed counts', (
    tester,
  ) async {
    await _pumpStatusManagerHost(tester);
    final l10n = currentAppLocalizations;
    dialogs.showBatchImportSummary(
      added: 2,
      skipped: 1,
      failures: const [UpdatingMessage(label: 'bad', message: 'Invalid input')],
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text(l10n.profileBatchResult(2, 1, 1)), findsOneWidget);
    expect(find.text(l10n.view), findsOneWidget);
  });

  testWidgets('showNotifier delivers text through the StatusManager host', (
    tester,
  ) async {
    await _pumpStatusManagerHost(tester);

    dialogs.showNotifier('something happened');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('something happened'), findsOneWidget);
    expect(tester.takeException(), null);
  });

  testWidgets('showNotifier drops empty text before reaching the host', (
    tester,
  ) async {
    await _pumpStatusManagerHost(tester);

    dialogs.showNotifier('');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text(''), findsNothing);
    expect(tester.takeException(), null);
  });

  testWidgets('showNotifier is inert without a StatusManager ancestor', (
    tester,
  ) async {
    await _pumpHost(tester);

    dialogs.showNotifier('no host listening');
    await tester.pumpAndSettle();

    expect(find.text('no host listening'), findsNothing);
    expect(tester.takeException(), null);
  });
}

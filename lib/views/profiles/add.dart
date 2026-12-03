import 'dart:async';

import 'package:rainclash/common/common.dart';
import 'package:rainclash/pages/scan.dart';
import 'package:rainclash/plugins/app.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/subscriptions/external_link.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/views/profiles/custom/custom.dart';
import 'package:rainclash/features/form/form.dart';
import 'package:rainclash/subscriptions/compatibility/clients.dart';
import 'package:rainclash/subscriptions/compatibility/settings_form.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:rainclash/widgets/profile_import_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The ways to add a profile, in a menu out of the control [builder] makes.
class AddProfileMenu extends ConsumerWidget {
  const AddProfileMenu({super.key, required this.builder});

  final Widget Function(PopupOpen open) builder;

  Future<void> _handleAddProfileFormFile(WidgetRef ref) async {
    unawaited(ref.read(profilesActionProvider.notifier).addProfileFormFile());
  }

  Future<void> _toScan(BuildContext context, WidgetRef ref) async {
    final profilesAction = ref.read(profilesActionProvider.notifier);
    if (system.isDesktop) {
      unawaited(profilesAction.addProfileFormQrCode());
      return;
    }
    final url = await BaseNavigator.push(context, const ScanPage());
    if (url == null) {
      return;
    }
    if (context.mounted) {
      await whenRouteUncovered(context);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(profilesAction.addProfileFromLink(url));
    });
  }

  Future<void> _pasteLink(BuildContext context, WidgetRef ref) async {
    final l10n = context.appLocalizations;
    await globalState.safeRun(() async {
      final String? text;
      try {
        text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      } catch (_) {
        throw MessageException(l10n.urlSchemePasteFailed);
      }
      if (!context.mounted) return;
      if (text == null || text.trim().isEmpty) {
        throw MessageException(l10n.emptyTip(l10n.link));
      }
      final source = await resolveProfileLink(text);
      if (!context.mounted) return;
      final profiles = ref.read(profilesActionProvider.notifier);
      await showProfileImportDialog(
        source,
        preview: profiles.previewProfileLinkSource,
        duplicateOf: profiles.duplicateProfileLabel(source),
        commit: (choice, {reviewContext, cancellation}) async {
          if (!context.mounted) return;
          await profiles.addConfirmedLinkSource(
            source,
            label: choice.label,
            clientSettings: choice.clientSettings,
            reviewContext: reviewContext,
            cancellation: cancellation,
          );
        },
      );
    });
  }

  Future<void> _toAdd(BuildContext context, WidgetRef ref) async {
    final profilesAction = ref.read(profilesActionProvider.notifier);
    final appLocalizations = context.appLocalizations;
    var clientSettings = const SubscriptionClientSettings.forNewProfile();
    var clientSettingsExplicit = false;
    var skippedExisting = 0;
    final preventDuplicates = ref
        .read(appSettingProvider)
        .preventDuplicateProfiles;
    final res = await showNamedUrlsForm(
      context,
      title: appLocalizations.importFromLink,
      urlLabel: appLocalizations.link,
      batchTip: appLocalizations.batchLinkInputTip,
      urlValidator: (value) {
        if (value == null || value.isEmpty) {
          return appLocalizations.emptyTip(appLocalizations.link);
        }
        if (!isProfileLinkInput(value)) {
          return appLocalizations.invalidLinkTip;
        }
        return null;
      },
      existingUrls: preventDuplicates
          ? {
              for (final profile in ref.read(profilesProvider))
                if (profile.url.isNotEmpty) profile.url.trim(),
            }
          : const {},
      allowDuplicates: !preventDuplicates,
      withAgeSecretKey: true,
      urlMaxLength: urlSchemeMaxLength,
      onBatchSkipped: (value) => skippedExisting = value,
      ageFollowUpBuilder: (context, rebuild) => SubscriptionSendHwidRow(
        value: clientSettings.sendDeviceIdentity,
        onChanged: (value) {
          clientSettings = clientSettings.copyWith(sendDeviceIdentity: value);
          clientSettingsExplicit = true;
          rebuild();
        },
      ),
      additionalValidator: () => clientSettings.isValid
          ? null
          : appLocalizations.subscriptionClientCustomUserAgentInvalid,
      additionalSectionsBuilder: (context, onChanged) =>
          SubscriptionClientSettingsSection(
            initial: clientSettings,
            onChanged: (value) {
              clientSettings = value;
              clientSettingsExplicit = true;
            },
            onFormChanged: onChanged,
          ),
    );
    switch (res) {
      case null:
        return;
      case [final single]:
        unawaited(
          profilesAction.addProfileFromLink(
            single.url,
            label: single.label,
            ageSecretKey: single.ageSecretKey,
            clientSettings: single.url.isShareLink || !clientSettingsExplicit
                ? null
                : clientSettings,
          ),
        );
      default:
        unawaited(
          profilesAction.addProfilesFromLinks(
            res,
            clientSettings: clientSettingsExplicit ? clientSettings : null,
            skippedExisting: skippedExisting,
          ),
        );
    }
  }

  Future<void> _toSendFromPhone(WidgetRef ref) async {
    final profilesAction = ref.read(profilesActionProvider.notifier);
    if (!(await app?.requestLocalNetworkPermission() ?? true)) {
      final appLocalizations = currentAppLocalizations;
      final res = await dialogs.showMessage(
        message: TextSpan(text: appLocalizations.sendFromPhonePermissionDenied),
        confirmText: appLocalizations.settings,
      );
      if (res == true) {
        await app?.openAppSettings();
      }
      return;
    }
    final link = await dialogs.showCommonDialog<String>(
      child: const _SendFromPhoneDialog(),
    );
    if (link == null) {
      return;
    }
    final appLocalizations = currentAppLocalizations;
    final confirmed = await dialogs.showMessage(
      title: appLocalizations.sendFromPhoneConfirmTitle,
      message: TextSpan(text: link),
      confirmText: appLocalizations.import,
    );
    if (confirmed == true) {
      unawaited(profilesAction.addProfileFromLink(link));
    }
  }

  void _toAddCustom(BuildContext context, WidgetRef ref) {
    final profileId = ref
        .read(profilesActionProvider.notifier)
        .addCustomProfile(context.appLocalizations.unnamed);
    unawaited(
      BaseNavigator.push(
        context,
        CustomProfileView(profileId: profileId, isNew: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    return CommonPopupBox(
      targetBuilder: builder,
      popupBuilder: (_) => CommonPopupMenu(
        items: [
          CommonPopupMenuItem(
            glyph: AppGlyphs.qrCode,
            label: appLocalizations.qrcode,
            onPressed: () => _toScan(context, ref),
          ),
          CommonPopupMenuItem(
            glyph: AppGlyphs.importFile,
            label: appLocalizations.file,
            onPressed: () => _handleAddProfileFormFile(ref),
          ),
          CommonPopupMenuItem(
            glyph: AppGlyphs.cloudDownload,
            label: appLocalizations.link,
            onPressed: () => _toAdd(context, ref),
          ),
          CommonPopupMenuItem(
            glyph: AppGlyphs.paste,
            label: appLocalizations.profilePasteFromClipboard,
            onPressed: () => unawaited(_pasteLink(context, ref)),
          ),
          if (system.isTV)
            CommonPopupMenuItem(
              glyph: AppGlyphs.devices,
              label: appLocalizations.sendFromPhone,
              onPressed: () => _toSendFromPhone(ref),
            ),
          CommonPopupMenuItem(
            section: const CommonPopupMenuSection(),
            glyph: AppGlyphs.customize,
            label: appLocalizations.customProfile,
            onPressed: () => _toAddCustom(context, ref),
          ),
        ],
      ),
    );
  }
}

class _SendFromPhoneDialog extends ConsumerStatefulWidget {
  const _SendFromPhoneDialog();

  @override
  ConsumerState<_SendFromPhoneDialog> createState() =>
      _SendFromPhoneDialogState();
}

class _SendFromPhoneDialogState extends ConsumerState<_SendFromPhoneDialog> {
  LinkReceiver? _receiver;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final appLocalizations = currentAppLocalizations;
    final receiver = await LinkReceiver.start(
      (
        title: appLocalizations.sendFromPhonePageTitle,
        hint: appLocalizations.sendFromPhonePageHint,
        send: appLocalizations.send,
        sent: appLocalizations.sendFromPhonePageSent,
        invalid: appLocalizations.invalidLinkTip,
      ),
      palette: (
        light: ref.read(genColorSchemeProvider(Brightness.light)),
        dark: ref.read(genColorSchemeProvider(Brightness.dark)),
      ),
    ).catchError((Object _) => null);
    if (!mounted) {
      unawaited(receiver?.close());
      return;
    }
    setState(() {
      _receiver = receiver;
      _failed = receiver == null;
    });
    final link = await receiver?.link;
    if (link != null && mounted) {
      Navigator.of(context).pop(link);
    }
  }

  @override
  void dispose() {
    unawaited(_receiver?.close());
    super.dispose();
  }

  Widget _buildContent(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    if (_failed) {
      return Text(
        appLocalizations.sendFromPhoneNoNetwork,
        textAlign: TextAlign.center,
      );
    }
    final address = _receiver?.address.toString();
    if (address == null) {
      return const SizedBox.square(
        dimension: 96,
        child: Center(child: CommonCircleLoading()),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 16,
      children: [
        QrCodeView(data: address, size: 200),
        SelectableText(address, textAlign: TextAlign.center),
        Text(appLocalizations.sendFromPhoneTip, textAlign: TextAlign.center),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return CommonDialog(
      title: context.appLocalizations.sendFromPhone,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.appLocalizations.cancel),
        ),
      ],
      child: _buildContent(context),
    );
  }
}

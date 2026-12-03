import 'package:rainclash/common/url_scheme.dart';
import 'package:rainclash/l10n/l10n.dart';
import 'package:rainclash/ui/icons/icons.dart';

String urlSchemeCommandLabel(RainClashCommand command, AppLocalizations l) =>
    switch (command) {
      RainClashCommand.connect => l.urlSchemeConnect,
      RainClashCommand.disconnect => l.urlSchemeDisconnect,
      RainClashCommand.toggle => l.urlSchemeToggle,
      RainClashCommand.open => l.urlSchemeOpen,
      RainClashCommand.close => l.urlSchemeClose,
      RainClashCommand.add => l.urlSchemeAdd,
      RainClashCommand.importProfile => l.urlSchemeImport,
      RainClashCommand.installConfig => l.urlSchemeInstallConfig,
      RainClashCommand.routing => l.rcxImportTitle,
      RainClashCommand.doctor => l.toolsObservation,
      RainClashCommand.fix => l.fixLinkTitle,
    };

String urlSchemeCommandDescription(
  RainClashCommand command,
  AppLocalizations l,
) => switch (command) {
  RainClashCommand.connect => l.urlSchemeConnectDesc,
  RainClashCommand.disconnect => l.urlSchemeDisconnectDesc,
  RainClashCommand.toggle => l.urlSchemeToggleDesc,
  RainClashCommand.open => l.urlSchemeOpenDesc,
  RainClashCommand.close => l.urlSchemeCloseDesc,
  RainClashCommand.add => l.urlSchemeAddDesc,
  RainClashCommand.importProfile => l.urlSchemeImportDesc,
  RainClashCommand.installConfig => l.urlSchemeInstallConfigDesc,
  RainClashCommand.routing => l.rcxImportTitle,
  RainClashCommand.doctor => l.urlSchemeDoctorDesc,
  RainClashCommand.fix => l.urlSchemeFixDesc,
};

Glyph urlSchemeCommandGlyph(RainClashCommand command) => switch (command) {
  RainClashCommand.connect => AppGlyphs.vpn,
  RainClashCommand.disconnect => AppGlyphs.close,
  RainClashCommand.toggle => AppGlyphs.toggle,
  RainClashCommand.open => AppGlyphs.eye,
  RainClashCommand.close => AppGlyphs.eyeOff,
  RainClashCommand.add => AppGlyphs.cloudDownload,
  RainClashCommand.importProfile => AppGlyphs.importFile,
  RainClashCommand.installConfig => AppGlyphs.link,
  RainClashCommand.routing => AppGlyphs.shuffle,
  RainClashCommand.doctor => AppGlyphs.verified,
  RainClashCommand.fix => AppGlyphs.wrench,
};

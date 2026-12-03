import 'package:material_ui/material_ui.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/tools.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'generated/tool_commands.g.dart';

@Riverpod(keepAlive: true)
class ToolCommands extends _$ToolCommands {
  @override
  Set<ToolCommand> build() => const {};

  bool available(ToolCommand command) =>
      command == ToolCommand.checkUpdates ||
      ref.read(coreStatusProvider) == CoreStatus.connected;

  Future<bool> execute(
    ToolCommand command, {
    required Future<bool> Function() confirm,
    BuildContext? context,
  }) async {
    if (state.contains(command) || !available(command)) return false;
    state = {...state, command};
    try {
      if (command != ToolCommand.checkUpdates && !await confirm()) return false;
      if (!ref.mounted || !available(command)) return false;
      switch (command) {
        case ToolCommand.checkUpdates:
          await ref
              .read(commonActionProvider.notifier)
              .checkForUpdates(
                context != null && context.mounted ? context : null,
              );
        case ToolCommand.updateResources:
          final failures = await ref
              .read(resourcesActionProvider.notifier)
              .updateAll();
          dialogs.showFailures(failures);
          return failures.isEmpty;
        case ToolCommand.closeConnections:
          await ref.read(coreActionProvider.notifier).closeConnections();
        case ToolCommand.restartCore:
          return await ref.read(coreActionProvider.notifier).restartCore();
      }
      return true;
    } finally {
      if (ref.mounted) state = {...state}..remove(command);
    }
  }
}

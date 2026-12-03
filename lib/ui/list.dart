import 'package:rainclash/common/input_limits.dart';
import 'package:rainclash/ui/context.dart';
import 'package:rainclash/ui/dialog.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/ui/inherited.dart';
import 'package:rainclash/ui/input.dart';
import 'package:rainclash/ui/item_position.dart';
import 'package:rainclash/ui/metrics.dart';
import 'package:rainclash/ui/models.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/list.dart' as prism;
import 'package:prism_ui/metrics.dart' as prism_metrics;
import 'package:prism_ui/models.dart' as prism_models;

import 'open_container.dart';
import 'popup.dart';
import 'sheet.dart';
import 'switch.dart';

part 'list_selected.dart';

sealed class _ListItemAction {
  const _ListItemAction();
}

final class _DefaultAction extends _ListItemAction {
  const _DefaultAction();
}

final class _ToggleAction extends _ListItemAction {
  final bool value;
  final ValueChanged<bool>? onChanged;

  const _ToggleAction({required this.value, this.onChanged});
}

final class _CheckboxAction extends _ListItemAction {
  final bool value;
  final ValueChanged<bool?>? onChanged;

  const _CheckboxAction({required this.value, this.onChanged});
}

final class _OpenAction extends _ListItemAction {
  final Widget widget;
  final ValueChanged<dynamic>? onChanged;
  final bool forceFull;
  final bool preferSheet;

  const _OpenAction({
    required this.widget,
    this.onChanged,
    required this.forceFull,
    required this.preferSheet,
  });
}

final class _NextAction extends _ListItemAction {
  final Widget widget;

  const _NextAction({required this.widget});
}

final class _OptionsAction<T> extends _ListItemAction {
  final List<T> options;
  final T value;
  final String Function(T value) textBuilder;
  final ValueChanged<T> onChanged;

  const _OptionsAction({
    required this.options,
    required this.textBuilder,
    required this.value,
    required this.onChanged,
  });
}

final class _InputAction extends _ListItemAction {
  final String title;
  final String value;
  final String? suffixText;
  final ValueChanged<String?> onChanged;
  final FormFieldValidator<String>? validator;
  final int? maxLength;
  final TextInputType? keyboardType;
  final String? resetValue;

  const _InputAction({
    required this.title,
    required this.value,
    this.suffixText,
    required this.onChanged,
    this.resetValue,
    this.validator,
    this.maxLength,
    this.keyboardType,
  });
}

class ListItem<T> extends StatelessWidget {
  final Widget? leading;
  final Widget title;
  final Widget? subtitle;
  final EdgeInsets padding;
  final ListTileTitleAlignment tileTitleAlignment;
  final Widget? trailing;
  final _ListItemAction _action;
  final double? horizontalTitleGap;
  final double minVerticalPadding;
  final Color? color;
  final bool isSelected;
  final bool holdsSelection;
  final double? minTileHeight;
  final void Function()? onTap;

  const ListItem({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.trailing,
    this.horizontalTitleGap,
    this.onTap,
    this.color,
    this.isSelected = false,
    this.holdsSelection = false,
    this.minTileHeight,
    this.minVerticalPadding = listRowVerticalPadding,
    this.tileTitleAlignment = ListTileTitleAlignment.center,
  }) : _action = const _DefaultAction();

  ListItem.open({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.trailing,
    required Widget widget,
    ValueChanged<dynamic>? onChanged,
    bool forceFull = true,
    bool preferSheet = false,
    this.horizontalTitleGap,
    this.color,
    this.isSelected = false,
    this.holdsSelection = false,
    this.minTileHeight,
    this.minVerticalPadding = listRowVerticalPadding,
    this.tileTitleAlignment = ListTileTitleAlignment.center,
  }) : _action = _OpenAction(
         widget: widget,
         onChanged: onChanged,
         forceFull: forceFull,
         preferSheet: preferSheet,
       ),
       onTap = null;

  ListItem.next({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.trailing,
    required Widget widget,
    this.horizontalTitleGap,
    this.color,
    this.isSelected = false,
    this.holdsSelection = false,
    this.minTileHeight,
    this.minVerticalPadding = listRowVerticalPadding,
    this.tileTitleAlignment = ListTileTitleAlignment.center,
  }) : _action = _NextAction(widget: widget),
       onTap = null;

  ListItem.options({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.padding = const EdgeInsets.only(left: 16, right: 8),
    required List<T> options,
    required T value,
    required String Function(T value) textBuilder,
    required ValueChanged<T> onChanged,
    this.horizontalTitleGap,
    this.color,
    this.isSelected = false,
    this.holdsSelection = false,
    this.minTileHeight,
    this.minVerticalPadding = listRowVerticalPadding,
    this.tileTitleAlignment = ListTileTitleAlignment.center,
  }) : _action = _OptionsAction<T>(
         options: options,
         value: value,
         textBuilder: textBuilder,
         onChanged: onChanged,
       ),
       trailing = null,
       onTap = null;

  ListItem.input({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.trailing,
    required String dialogTitle,
    required String value,
    String? suffixText,
    required ValueChanged<String?> onChanged,
    FormFieldValidator<String>? validator,
    int? maxLength,
    TextInputType? keyboardType,
    String? resetValue,
    this.horizontalTitleGap,
    this.color,
    this.isSelected = false,
    this.holdsSelection = false,
    this.minTileHeight,
    this.minVerticalPadding = listRowVerticalPadding,
    this.tileTitleAlignment = ListTileTitleAlignment.center,
  }) : _action = _InputAction(
         title: dialogTitle,
         value: value,
         suffixText: suffixText,
         onChanged: onChanged,
         validator: validator,
         maxLength: maxLength,
         keyboardType: keyboardType,
         resetValue: resetValue,
       ),
       onTap = null;

  ListItem.checkbox({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.padding = const EdgeInsets.only(left: 16, right: 8),
    bool value = false,
    ValueChanged<bool?>? onChanged,
    this.horizontalTitleGap,
    this.color,
    this.isSelected = false,
    this.holdsSelection = false,
    this.minTileHeight,
    this.minVerticalPadding = listRowVerticalPadding,
    this.tileTitleAlignment = ListTileTitleAlignment.center,
  }) : _action = _CheckboxAction(value: value, onChanged: onChanged),
       trailing = null,
       onTap = null;

  ListItem.toggle({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.padding = const EdgeInsets.only(left: 16, right: 8),
    required bool value,
    ValueChanged<bool>? onChanged,
    this.horizontalTitleGap,
    this.color,
    this.isSelected = false,
    this.holdsSelection = false,
    this.minTileHeight,
    this.minVerticalPadding = listRowVerticalPadding,
    this.tileTitleAlignment = ListTileTitleAlignment.center,
  }) : _action = _ToggleAction(value: value, onChanged: onChanged),
       trailing = null,
       onTap = null;

  Widget _buildListTile(
    BuildContext context, {
    required ItemPosition? position,
    void Function()? onTap,
    Widget? trailing,
    Widget? leading,
  }) {
    if (position != null) {
      // OpenContainer reparents the closed tile out of the section's provider.
      return ItemPositionProvider(
        position: position,
        child: DecorationListItem(
          leading: leading ?? this.leading,
          title: title,
          subtitle: subtitle,
          trailing: trailing ?? this.trailing,
          contentPadding: padding,
          horizontalTitleGap: horizontalTitleGap,
          isSelected: isSelected,
          fillsSelection: isSelected && !holdsSelection,
          holdsSelection: holdsSelection,
          onPressed: onTap,
        ),
      );
    }
    return ListTile(
      key: key,
      tileColor: isSelected
          ? holdsSelection
                ? context.colorScheme.secondaryContainer.withValues(alpha: 0.8)
                : color ?? Theme.of(context).colorScheme.primaryContainer
          : color,
      selected: isSelected && !holdsSelection,
      titleTextStyle: context.listTitleStyle,
      subtitleTextStyle: context.listSubtitleStyle,
      leading: leading ?? this.leading,
      horizontalTitleGap: horizontalTitleGap,
      title: title,
      minTileHeight: minTileHeight ?? listRowMinHeight,
      minVerticalPadding: minVerticalPadding,
      subtitle: subtitle,
      titleAlignment: tileTitleAlignment,
      onTap: onTap,
      trailing: trailing ?? this.trailing,
      contentPadding: padding,
    );
  }

  Widget get _pageTrailing =>
      trailing ?? const GlyphIcon(AppGlyphs.chevronForward);

  @override
  Widget build(BuildContext context) {
    final position = ItemPositionProvider.of(context)?.position;
    switch (_action) {
      case final _OpenAction openDelegate:
        final child = openDelegate.widget;
        final onChanged = openDelegate.onChanged;
        final navigation = PageNavigationScope.of(context);
        if (onChanged == null &&
            !openDelegate.preferSheet &&
            navigation != null &&
            navigation.canOpen(child)) {
          return _buildListTile(
            context,
            position: position,
            trailing: _pageTrailing,
            onTap: () => navigation.open(child),
          );
        }
        if (!context.isMobileView) {
          return _buildListTile(
            context,
            position: position,
            trailing: _pageTrailing,
            onTap: () async {
              final result = await showExtend<dynamic>(
                context,
                props: ExtendProps(forceFull: openDelegate.forceFull),
                builder: (_) => child,
              );
              onChanged?.call(result);
            },
          );
        }
        return OpenContainer<dynamic>(
          clipBehavior: Clip.none,
          closedBuilder: (context, action) {
            return _buildListTile(
              context,
              position: position,
              trailing: _pageTrailing,
              onTap: action,
            );
          },
          onClosed: onChanged,
          openBuilder: (_, action) {
            return child;
          },
        );
      case final _NextAction nextDelegate:
        final child = nextDelegate.widget;

        return _buildListTile(
          context,
          position: position,
          trailing: _pageTrailing,
          onTap: () {
            final navigation = PageNavigationScope.of(context);
            if (navigation != null && navigation.canOpen(child)) {
              navigation.open(child);
              return;
            }
            showExtend(context, builder: (_) => child);
          },
        );
      case final _OptionsAction options:
        final optionsDelegate = options as _OptionsAction<T>;
        PopupOpen? openMenu;
        return _buildListTile(
          context,
          position: position,
          // As an iOS pop-up row does, a tap anywhere on the row opens the
          // menu out of its value.
          onTap: () => openMenu?.call(),
          trailing: CommonPopupBox(
            targetBuilder: (open) {
              openMenu = open;
              return _OptionsValueButton(
                label: optionsDelegate.textBuilder(optionsDelegate.value),
                onPressed: open,
              );
            },
            popupBuilder: (_) => CommonPopupMenu(
              items: [
                for (final option in optionsDelegate.options)
                  CommonPopupMenuItem(
                    label: optionsDelegate.textBuilder(option),
                    checked: option == optionsDelegate.value,
                    onPressed: () => optionsDelegate.onChanged(option),
                  ),
              ],
            ),
          ),
        );
      case final _InputAction inputDelegate:
        return _buildListTile(
          context,
          position: position,
          onTap: () async {
            final value = await showFloatingDialog<String>(
              context: Navigator.of(context, rootNavigator: true).context,
              child: InputDialog(
                title: inputDelegate.title,
                value: inputDelegate.value,
                suffixText: inputDelegate.suffixText,
                resetValue: inputDelegate.resetValue,
                inputFormatters: inputDelegate.maxLength == null
                    ? null
                    : TextInputLimits.limit(inputDelegate.maxLength!),
                keyboardType: inputDelegate.keyboardType,
                validator: inputDelegate.validator,
              ),
            );
            inputDelegate.onChanged(value);
          },
        );
      case final _CheckboxAction checkboxDelegate:
        return _buildListTile(
          context,
          position: position,
          onTap: checkboxDelegate.onChanged == null
              ? null
              : () {
                  checkboxDelegate.onChanged!(!checkboxDelegate.value);
                },
          trailing: CommonCheckBox(
            value: checkboxDelegate.value,
            onChanged: checkboxDelegate.onChanged,
          ),
        );
      case final _ToggleAction toggleAction:
        return _buildListTile(
          context,
          position: position,
          onTap: toggleAction.onChanged == null
              ? null
              : () {
                  toggleAction.onChanged!(!toggleAction.value);
                },
          trailing: CommonSwitch(
            value: toggleAction.value,
            onChanged: toggleAction.onChanged,
          ),
        );
      case _DefaultAction():
        return _buildListTile(context, position: position, onTap: onTap);
    }
  }
}

const _optionsValueMaxWidth = 160.0;

class _OptionsValueButton extends StatelessWidget {
  const _OptionsValueButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: context.colorScheme.onSurfaceVariant,
        textStyle: context.listTitleStyle,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: _optionsValueMaxWidth,
              ),
              child: PopupValueText(
                label,
                alignment: AlignmentDirectional.centerEnd,
              ),
            ),
          ),
          const GlyphIcon(AppGlyphs.picker),
        ],
      ),
    );
  }
}

class ListSectionGap extends StatelessWidget {
  const ListSectionGap({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(height: listHeaderPaddingOf(context).top);
  }
}

/// A section's footnote, set on the leading inset of the rows above it.
class ListFooter extends StatelessWidget {
  final String text;

  const ListFooter({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final leading = prism_metrics.ListInsets.of(context).leading;
    return Container(
      alignment: AlignmentDirectional.centerStart,
      padding: listFooterPaddingOf(context, leading: leading),
      child: Text(text, style: context.listCaptionStyle),
    );
  }
}

/// A section's title, as tall as its action buttons with or without them.
class ListHeader extends StatelessWidget {
  final String title;
  final String? caption;
  final List<IconButtonData> actions;
  final Widget? trailing;
  final EdgeInsets? padding;
  final bool atTop;

  const ListHeader({
    super.key,
    required this.title,
    this.caption,
    this.padding,
    this.actions = const [],
    this.trailing,
    this.atTop = false,
  });

  /// Prism's header takes its own [prism_models.IconButtonData]; the app's
  /// model is the source every call site builds.
  static prism_models.IconButtonData _action(IconButtonData data) =>
      prism_models.IconButtonData(
        glyph: data.glyph,
        onPressed: data.onPressed,
        tooltip: data.tooltip,
        isLoading: data.isLoading,
        isSelected: data.isSelected,
      );

  @override
  Widget build(BuildContext context) {
    return prism.ListHeader(
      title: title,
      caption: caption,
      padding: padding ?? listHeaderPaddingOf(context),
      trailing: trailing,
      atTop: atTop,
      actions: [for (final data in actions) _action(data)],
    );
  }
}

/// A section's rows alone, for a group under a header its caller lays out.
Widget generateGroup(Iterable<Widget> items) => prism.generateGroup(items);

Widget generateSection({
  String? title,
  required Iterable<Widget> items,
  List<IconButtonData> actions = const [],
  String? footer,
  bool atTop = false,
}) {
  return Column(
    children: [
      if (items.isNotEmpty)
        if (title != null)
          ListHeader(title: title, actions: actions, atTop: atTop)
        else if (!atTop)
          const ListSectionGap(),
      generateGroup(items),
      if (items.isNotEmpty && footer != null) ListFooter(text: footer),
    ],
  );
}

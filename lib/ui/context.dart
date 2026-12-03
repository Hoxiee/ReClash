import 'dart:math' as math;

import 'package:rainclash/ui/color.dart';
import 'package:rainclash/ui/inherited.dart';
import 'package:rainclash/ui/metrics.dart';
import 'package:rainclash/ui/scaffold.dart';
import 'package:rainclash/ui/typography.dart';
import 'package:rainclash/ui/view_scope.dart';
import 'package:prism_ui/metrics.dart' show ListInsets;
import 'package:material_ui/material_ui.dart';

extension BuildContextExtension on BuildContext {
  CommonScaffoldState? get commonScaffoldState {
    return findAncestorStateOfType<CommonScaffoldState>();
  }

  bool get isMobileView => ViewScope.isMobileOf(this, listen: false);

  void safeNestedPop<T extends Object?>([T? result]) {
    final nestedPop = SheetProvider.of(this)?.nestedNavigatorPop;
    if (nestedPop != null) {
      return nestedPop(result);
    } else {
      return Navigator.of(this).pop(result);
    }
  }

  bool get isInCompactSheet => SheetProvider.of(this)?.type.isCompact ?? false;

  /// Where a page's app bar ends, for a body built outside the scaffold's.
  double get appBarInset =>
      FloatingBarScope.of(this) ??
      (isInCompactSheet
          ? sheetAppBarHeight
          : MediaQuery.paddingOf(this).top + pageToolbarHeight);

  /// A compact sheet's header already trails its own gap.
  double get contentTopPadding =>
      TopInsetScope.of(this) ??
      (isInCompactSheet ? sheetAppBarHeight : appBarInset + 12);

  /// For a page that opens on a section: the section's own gap above it then
  /// lands it where [contentTopPadding] puts any other page's content.
  double get sectionsTopPadding =>
      math.max(0, contentTopPadding - listHeaderPaddingOf(this).top);

  /// What the end of a body scrolls clear of: the system bar the body runs
  /// under and what floats over its foot. A docked search only counts below
  /// the scaffold that docks it.
  double get bottomInset =>
      BottomInsetScope.of(this) + MediaQuery.paddingOf(this).bottom;
  EdgeInsets get bodyInsets =>
      EdgeInsets.symmetric(horizontal: BodyInsetScope.of(this));

  ListInsets get listInsets => ListInsets.of(this);

  ColorScheme get colorScheme => Theme.of(this).colorScheme;

  /// A value at a row's end, set apart from the row's title.
  TextStyle get listValueStyle => AppTextStyle.subheadline
      .of(this)
      .copyWith(color: colorScheme.onSurfaceVariant);

  bool get disableAnimations => MediaQuery.disableAnimationsOf(this);

  Duration motionDuration(Duration duration) =>
      disableAnimations ? Duration.zero : duration;

  TextStyle get listTitleStyle =>
      AppTextStyle.body.of(this).copyWith(color: colorScheme.onSurface);

  TextStyle get listSubtitleStyle => AppTextStyle.subheadline
      .of(this)
      .copyWith(color: colorScheme.onSurfaceVariant);

  TextStyle get listCaptionStyle => AppTextStyle.footnote
      .of(this)
      .copyWith(color: colorScheme.onSurfaceVariant);

  TextStyle get cardHeaderStyle => AppTextStyle.headline
      .of(this)
      .copyWith(color: colorScheme.onSurfaceVariant.opacity80);
}

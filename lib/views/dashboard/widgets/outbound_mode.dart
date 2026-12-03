import 'dart:async';

import 'package:rainclash/common/common.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/ui/ui.dart';
import 'package:rainclash/views/dashboard/layout.dart';
import 'package:rainclash/views/dashboard/style.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'card.dart';

Glyph outboundModeGlyph(Mode? mode) => switch (mode) {
  null => AppGlyphs.sparkle,
  Mode.rule => AppGlyphs.rules,
  Mode.global => AppGlyphs.proxies,
  Mode.direct => AppGlyphs.target,
};

/// The mode choices; null is Auto, offered while a scenario sets the mode
/// on some network.
typedef OutboundModeChoices = ({List<Mode?> items, Mode? selected});

OutboundModeChoices watchOutboundModeChoices(WidgetRef ref) {
  final own = ref.watch(patchClashConfigProvider.select((state) => state.mode));
  final scenario = ref.watch(
    rcxStatusStateProvider.select(
      (status) => (
        offered: status?.scenario?.holdsMode ?? false,
        auto: status?.autoMode ?? false,
      ),
    ),
  );
  return (
    items: [if (scenario.offered) null, ...ref.watch(availableModesProvider)],
    selected: scenario.auto ? null : own,
  );
}

String _labelOf(BuildContext context, Mode? mode) =>
    mode?.label ?? context.appLocalizations.rcxModeScenario;

void changeOutboundMode(WidgetRef ref, Mode? mode, Mode? selected) {
  if (mode == selected) return;
  if (mode == null) {
    unawaited(ref.read(rcxRoutingActionProvider.notifier).setManualMode(false));
    return;
  }
  ref.read(setupActionProvider.notifier).changeMode(mode);
}

class OutboundModeCard extends ConsumerWidget {
  const OutboundModeCard({super.key});

  static const _outer = 26.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:items, :selected) = watchOutboundModeChoices(ref);
    final tone = DashboardColors.of(context).tone;
    final style = AppTextStyle.footnote.of(context, emphasized: true);
    return DashboardCard(
      semanticLabel: context.appLocalizations.outboundMode,
      child: Column(
        children: [
          DashboardCardHeader(
            glyph: AppGlyphs.split,
            title: context.appLocalizations.outboundMode,
          ),
          const SizedBox(height: 12),
          DashboardConnectedGroup(
            children: [
              for (final (index, item) in items.indexed)
                Expanded(
                  child: DashboardConnectedButton(
                    selected: item == selected,
                    first: index == 0,
                    last: index == items.length - 1,
                    outer: _outer,
                    inner: 12,
                    background: tone,
                    semanticLabel: _labelOf(context, item),
                    onTap: () => changeOutboundMode(ref, item, selected),
                    builder: (foreground) => SizedBox(
                      height: 52,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: 2,
                        children: [
                          GlyphIcon(
                            outboundModeGlyph(item),
                            size: 18,
                            color: foreground,
                          ),
                          Text(
                            _labelOf(context, item),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style.copyWith(color: foreground),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The desktop control row's mode switch; its buttons sit as far in from the
/// card's ends as from its edges so their corners stay concentric.
class OutboundModeBar extends ConsumerWidget {
  const OutboundModeBar({super.key});

  static const _inset = 8.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final density = DashboardDensityScope.of(context);
    final (:items, :selected) = watchOutboundModeChoices(ref);
    final appLocalizations = context.appLocalizations;
    final outer = dashboardCardRadius(density) - _inset;
    final style = AppTextStyle.subheadline.of(context, emphasized: true);
    return DashboardCard(
      semanticLabel: appLocalizations.outboundMode,
      padding: EdgeInsetsDirectional.fromSTEB(
        dashboardCardPadding(density).left,
        _inset,
        _inset,
        _inset,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          spacing: 16,
          children: [
            GlyphIcon(
              AppGlyphs.split,
              size: 18,
              color: context.colorScheme.onSurfaceVariant,
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth / 4),
              child: Text(
                appLocalizations.outboundMode,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashboardText.cardTitle(context),
              ),
            ),
            Expanded(
              child: DashboardConnectedGroup(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, item) in items.indexed)
                    Expanded(
                      child: DashboardConnectedButton(
                        selected: item == selected,
                        first: index == 0,
                        last: index == items.length - 1,
                        outer: outer,
                        inner: 10,
                        background: DashboardColors.of(context).tone,
                        semanticLabel: _labelOf(context, item),
                        onTap: () => changeOutboundMode(ref, item, selected),
                        builder: (foreground) => Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          spacing: 6,
                          children: [
                            GlyphIcon(
                              outboundModeGlyph(item),
                              size: 18,
                              color: foreground,
                            ),
                            Flexible(
                              child: Text(
                                _labelOf(context, item),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: style.copyWith(color: foreground),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:rainclash/common/common.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/segmented_control.dart' as prism;

const _clearance = 20.0;
const _phoneHeaderGap = _clearance - 4;

/// Starts a tab's content [_clearance] under the tabs, for a first section
/// that passes `atTop` to add no gap of its own.
EdgeInsets detailTabPaddingOf(BuildContext context) {
  final margin = context.listInsets.margin;
  return EdgeInsets.fromLTRB(
    margin,
    _clearance,
    margin,
    margin + context.bottomInset,
  );
}

class DetailTabs extends StatefulWidget {
  final List<(String label, WidgetBuilder builder)> tabs;
  final int initialIndex;

  /// Stays above the control whichever tab shows.
  final Widget? header;

  const DetailTabs({
    super.key,
    required this.tabs,
    this.initialIndex = 0,
    this.header,
  });

  @override
  State<DetailTabs> createState() => _DetailTabsState();
}

class _DetailTabsState extends State<DetailTabs> with TickerProviderStateMixin {
  late final _pager = TabPager(
    vsync: this,
    pageCount: widget.tabs.length,
    initial: widget.initialIndex,
    onChanged: () => setState(() {}),
  );

  void _select(int index) => _pager.select(context, index);

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    final header = widget.header;
    if (tabs.length == 1 && header == null) {
      return tabs.single.$2(context);
    }
    final index = _pager.index;
    final margin = context.listInsets.margin;
    final compact = ViewScope.listInsetsOf(context) == null
        ? MediaQuery.sizeOf(context).width <= maxMobileWidth
        : ViewScope.isMobileOf(context);
    final control = prism.SegmentedControl<int>(
      key: const ValueKey('detail-tabs'),
      size: TonalButtonSize.section,
      stretches: compact,
      segments: [
        for (final (index, (label, _)) in tabs.indexed) (index, label),
      ],
      value: index,
      onChanged: _select,
    );
    return Padding(
      padding: EdgeInsets.only(top: context.contentTopPadding),
      child: MediaQuery.removePadding(
        context: context,
        removeTop: true,
        child: FloatingBarScope(
          inset: 0,
          child: TopInsetScope(
            inset: 0,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (header != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      margin,
                      0,
                      margin,
                      compact ? _phoneHeaderGap : _clearance,
                    ),
                    child: header,
                  ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: margin),
                  child: compact
                      ? control
                      : Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: control,
                          ),
                        ),
                ),
                Expanded(
                  child: ClipRect(
                    clipper: const _BelowClearance(),
                    child: Listener(
                      onPointerDown: (event) =>
                          _pager.handlePointerDown(context, event),
                      behavior: HitTestBehavior.translucent,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          for (final page in _pager.order)
                            TabPagerPage(
                              key: ValueKey(page),
                              pager: _pager,
                              page: page,
                              active: PageActivityScope.isActiveOf(context),
                              child: Builder(builder: tabs[page].$2),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BelowClearance extends CustomClipper<Rect> {
  const _BelowClearance();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, _clearance, size.width, size.height);

  @override
  bool shouldReclip(_BelowClearance oldClipper) => false;
}

import 'dart:async';

import 'package:rainclash/common/common.dart';
import 'package:rainclash/core/controller.dart';
import 'package:rainclash/core/method.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/features/features.dart';
import 'package:rainclash/models/models.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/state.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/connected_button.dart';

import 'connection_poller.dart';
import 'requests_detail_pane.dart';

export 'requests_detail_pane.dart' show RequestsDetailPane, RequestsSegment;

/// Every connection of this run, open or closed, newest first, and in a
/// segment of their own the DNS queries. The log the Core's events keep is
/// shown as it changes; polling the open connections adds their speeds and
/// settles what the events missed.
class RequestsView extends ConsumerStatefulWidget {
  final ScrollController? scrollController;
  final RequestsSegment segment;
  final ConnectionStatus status;
  final Future<List<TrackerInfo>> Function()? connectionsReader;

  const RequestsView({
    super.key,
    this.scrollController,
    this.segment = RequestsSegment.connections,
    this.status = ConnectionStatus.all,
    @visibleForTesting this.connectionsReader,
  });

  @override
  ConsumerState<RequestsView> createState() => _RequestsViewState();
}

class _RequestsViewState extends ConsumerState<RequestsView>
    with
        WidgetsBindingObserver,
        TickerProviderStateMixin,
        ActivePollingMixin<RequestsView>,
        RouteMotionHoldMixin<RequestsView> {
  final _rows = ConnectionRows();
  var _query = '';
  var _rowsQuery = '';
  final _filters = connectionFilters();
  final _selected = ValueNotifier<String?>(null);
  late var _segment = widget.segment;
  late final _pager = TabPager(
    vsync: this,
    pageCount: RequestsSegment.values.length,
    initial: _segment.index,
    onSelected: (index) => _segmentChanged(RequestsSegment.values[index]),
    onChanged: () => setState(() {}),
  );

  /// Each segment shown so far, kept as it was left while another shows.
  final _bodies = <RequestsSegment, Widget>{};
  final _scrollControllers = <RequestsSegment, ScrollController>{};

  /// Hidden segments that missed a change, brought up to date when shown.
  final _behind = <RequestsSegment>{};
  final _dnsFeed = DnsQueryFeed();
  final _dnsFilters = dnsFilters();
  final _dnsSelected = ValueNotifier<DnsQuery?>(null);
  List<DnsQuery>? _dnsOffered;

  BuildContext? _sheet;

  /// Whether the detail stands beside the list rather than in a sheet.
  var _split = false;
  late final _menuActions = TrackerMenuActions(
    close: _closeConnection,
    onlyApp: _onlyApp,
    hideHost: _hideHost,
  );
  final _poller = ConnectionPoller();

  CoreController get _core => ref.read(coreHandlerProvider);

  /// The dashboard's sheet can show over this page, each refreshing its own.
  late final _refreshTag = (FunctionTag.requests, this);
  late final _dnsRefreshTag = (FunctionTag.dnsQueries, this);

  @override
  void initState() {
    super.initState();
    _rows
      ..addListener(_offerCounts)
      ..addListener(_dropGone);
    _dnsFeed.addListener(_offerDns);
    _filters
      ..status = widget.status
      ..addListener(_showWhere);
    _showWhere();
    _follow();
    ref.listenManual(requestsProvider.select((state) => state.revision), (
      _,
      _,
    ) {
      _dropGone();
      _scheduleRefresh();
    });
    _setDnsQueries(ref.read(dnsQueriesProvider).list);
    ref.listenManual(dnsQueriesProvider.select((state) => state.revision), (
      _,
      _,
    ) {
      throttler.call(_dnsRefreshTag, () {
        if (!mounted) {
          return;
        }
        updateWhenRouteSettled(
          () => _setDnsQueries(ref.read(dnsQueriesProvider).list),
        );
      }, duration: renderThrottleDuration);
    });
  }

  void _followDns() {
    _dnsFeed.following = true;
    _setDnsQueries(ref.read(dnsQueriesProvider).list);
  }

  void _setDnsQueries(List<DnsQuery> dnsQueries) {
    if (_segment != RequestsSegment.dns) {
      _behind.add(RequestsSegment.dns);
      return;
    }
    _dnsFeed.offer(dnsQueries);
  }

  void _offerDns() {
    final shown = _dnsFeed.items;
    if (identical(shown, _dnsOffered)) {
      return;
    }
    _dnsOffered = shown;
    _dnsFilters.offer(shown);
    final selected = _dnsSelected.value;
    if (selected != null && !shown.any((query) => identical(query, selected))) {
      _dnsSelected.value = null;
    }
  }

  @override
  void dispose() {
    throttler.cancel(_refreshTag);
    throttler.cancel(_dnsRefreshTag);
    for (final controller in _scrollControllers.values) {
      if (controller != widget.scrollController) {
        controller.dispose();
      }
    }
    _rows.dispose();
    _filters.dispose();
    _selected.dispose();
    _dnsFeed.dispose();
    _dnsFilters.dispose();
    _dnsSelected.dispose();
    _pager.dispose();
    super.dispose();
  }

  @override
  Duration get pollInterval => const Duration(seconds: 1);

  @override
  Future<void> poll(PollGuard isCurrent) => _poller.read(
    ref,
    reader: widget.connectionsReader,
    mounted: () => mounted,
  );

  void _scheduleRefresh() {
    throttler.call(_refreshTag, () {
      if (!mounted) {
        return;
      }
      updateWhenRouteSettled(() {
        if (_segment != RequestsSegment.connections) {
          _behind.add(RequestsSegment.connections);
          return;
        }
        _rows.update(ref.read(requestsProvider));
      });
    }, duration: renderThrottleDuration);
  }

  void _follow() => _rows.follow(ref.read(requestsProvider));

  void _offerCounts() => _filters.offerCounts(_rows.counts, () => _rows.held);

  void _showWhere() {
    _rowsQuery = _query;
    final searched = trackerInfoQueryMatcher(_query);
    final filtered = _filters.shows;
    _rows.showWhere(
      searched == null
          ? filtered
          : filtered == null
          ? searched
          : (trackerInfo) => searched(trackerInfo) && filtered(trackerInfo),
      repeatKeyOf: _filters.mergesRepeats ? trackerRepeatKeyOf : null,
    );
  }

  Future<void> _close(Future<void> Function() close) async {
    await globalState.safeRun(close, title: 'close connections');
    if (mounted) {
      await _poller.read(
        ref,
        reader: widget.connectionsReader,
        mounted: () => mounted,
      );
    }
    if (mounted) {
      _scheduleRefresh();
    }
  }

  String get _detailTitle => _detailTitleOf(context);

  String _detailTitleOf(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return appLocalizations.details(appLocalizations.connection);
  }

  void _setSegment(RequestsSegment segment, {bool animate = true}) {
    if (segment == _segment) {
      return;
    }
    _pager.select(context, segment.index, animate: animate);
  }

  /// A tap or swipe settled on [segment]: the header and a hidden feed follow.
  void _segmentChanged(RequestsSegment segment) {
    _segment = segment;
    _searchShown();
    final behind = _behind.remove(segment);
    switch (segment) {
      case RequestsSegment.connections when behind:
        _rows.catchUp(ref.read(requestsProvider));
      case RequestsSegment.dns when behind:
        _setDnsQueries(ref.read(dnsQueriesProvider).list);
      case RequestsSegment.connections || RequestsSegment.dns:
        break;
    }
  }

  void _openConnection(TrackerInfo trackerInfo) {
    _setSegment(RequestsSegment.connections, animate: false);
    _selected.value = trackerInfo.id;
  }

  void _search(String query) {
    _query = query;
    _searchShown();
  }

  /// A hidden segment takes the search when shown.
  void _searchShown() {
    switch (_segment) {
      case RequestsSegment.connections:
        if (_rowsQuery != _query) {
          _showWhere();
        }
      case RequestsSegment.dns:
        _dnsFeed.search(_query);
    }
  }

  void _selectDns(DnsQuery dnsQuery) {
    if (ViewScope.isMobileOf(context, listen: false)) {
      showDnsQueryDetail(context, dnsQuery);
      return;
    }
    _dnsSelected.value = _split && identical(_dnsSelected.value, dnsQuery)
        ? null
        : dnsQuery;
    _showSelected();
  }

  void _showSelected() {
    if (!_split && _sheet == null) {
      _openSheet();
    }
  }

  Future<void> _clearDnsCache() async {
    final appLocalizations = context.appLocalizations;
    var cleared = false;
    try {
      cleared = await _core.clearDnsCache();
    } catch (error) {
      commonPrint.log(
        'clearDnsCache error: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
    if (!mounted) {
      return;
    }
    dialogs.showNotifier(
      cleared
          ? appLocalizations.dnsCacheCleared
          : appLocalizations.clearDnsCacheFailed,
      level: cleared ? MessageLevel.success : MessageLevel.error,
    );
  }

  /// Beside the list, choosing the selected row again empties the pane.
  void _select(TrackerInfo trackerInfo) {
    if (_split && _selected.value == trackerInfo.id) {
      _selected.value = null;
      return;
    }
    _selected.value = trackerInfo.id;
    _showSelected();
  }

  /// The selection of the segment shown, which closing the sheet drops.
  Future<void> _openSheet() async {
    final segment = _segment;
    final dnsQuery = _dnsSelected.value;
    await showInSheet<void>(
      context,
      builder: (context) {
        _sheet = context;
        return switch (segment) {
          RequestsSegment.connections => TrackerMenuScope(
            actions: _menuActions,
            child: TrackerClock(
              child: TrackerInfoDetailSheet(
                selected: _selected,
                rows: _rows,
                title: _detailTitle,
              ),
            ),
          ),
          RequestsSegment.dns => DnsQueryDetailSheet(dnsQuery: dnsQuery!),
        };
      },
    );
    _sheet = null;
    if (mounted && !_split) {
      _dropSelectionsBut(null);
    }
  }

  void _dropSelectionsBut(RequestsSegment? kept) {
    if (kept != RequestsSegment.connections) {
      _selected.value = null;
    }
    if (kept != RequestsSegment.dns) {
      _dnsSelected.value = null;
    }
  }

  bool get _hasSelection => switch (_segment) {
    RequestsSegment.connections => _selected.value != null,
    RequestsSegment.dns => _dnsSelected.value != null,
  };

  void _closeSheet() {
    final sheet = _sheet;
    if (sheet != null && sheet.mounted) {
      final route = ModalRoute.of(sheet);
      if (route == null || route.isActive) {
        sheet.safeNestedPop();
      }
    }
  }

  /// A filtered-out connection stays selected, as the log or the rows still
  /// hold it.
  void _dropGone() {
    final id = _selected.value;
    if (id != null && _infoOf(id) == null) {
      _selected.value = null;
      _closeSheet();
    }
  }

  TrackerInfo? _infoOf(String id) =>
      ref.read(requestsProvider)[id] ?? _rows.heldInfoOf(id);

  void _onlyApp(TrackerInfo trackerInfo) {
    _filters.only(RecordFacetKind.app, trackerInfo.metadata.process);
  }

  void _hideHost(TrackerInfo trackerInfo) {
    final host = trackerInfo.metadata.host;
    _filters.addCondition(
      ConnectionCondition(
        ConnectionField.host,
        host.isNotEmpty ? host : trackerInfo.title,
        excludes: true,
      ),
    );
  }

  Future<void> _closeConnection(TrackerInfo trackerInfo) =>
      _close(() => _core.closeConnection(trackerInfo.id));

  Future<void> _closeActiveConnections() async {
    final count = ref.read(requestsProvider).activeCount;
    if (count == 0) {
      return;
    }
    final appLocalizations = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      title: appLocalizations.closeActiveConnections,
      message: TextSpan(
        text: appLocalizations.closeActiveConnectionsTip(count),
      ),
      confirmText: appLocalizations.close,
      destructive: true,
    );
    if (confirmed == true && mounted) {
      await _close(_core.closeConnections);
    }
  }

  List<CommonPopupMenuItem> _buildMenuItems({required bool hasActive}) {
    final appLocalizations = context.appLocalizations;
    return switch (_segment) {
      RequestsSegment.connections => [
        CommonPopupMenuItem(
          label: appLocalizations.closeActiveConnections,
          danger: true,
          onPressed: hasActive ? _closeActiveConnections : null,
        ),
      ],
      RequestsSegment.dns => [
        CommonPopupMenuItem(
          label: appLocalizations.clearDnsCache,
          onPressed: _clearDnsCache,
        ),
      ],
    };
  }

  @override
  Widget build(BuildContext context) {
    final hasActive = ref.watch(
      requestsProvider.select((log) => log.activeCount > 0),
    );
    final active = PageActivityScope.isActiveOf(context);
    final body = Stack(
      fit: StackFit.expand,
      children: [
        for (final index in _pager.order)
          TabPagerPage(
            key: ValueKey(RequestsSegment.values[index]),
            pager: _pager,
            page: index,
            active: active,
            child: _bodies[RequestsSegment.values[index]] ??= _buildSegment(
              RequestsSegment.values[index],
            ),
          ),
      ],
    );
    final mobile = ViewScope.isMobileOf(context);
    return TrackerMenuScope(
      actions: _menuActions,
      child: TrackerClock(
        child: WidthBuilder(
          builder: (context, width) {
            final split = !mobile && width >= _splitMinWidth;
            if (split != _split) {
              _split = split;
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => _settleDetail(),
              );
            }
            return _buildPage(body, split: split, hasActive: hasActive);
          },
        ),
      ),
    );
  }

  Widget _buildSegment(RequestsSegment segment) {
    final scrollController = _scrollControllers[segment] =
        segment == widget.segment
        ? widget.scrollController ?? sheetScrollController(context)
        : sheetScrollController(context);
    return switch (segment) {
      RequestsSegment.connections => TrackerClock(
        child: RecordFilterScope(
          onFilter: _filters.add,
          child: ListenableBuilder(
            listenable: _rows,
            builder: (context, _) => _buildBody(context, scrollController),
          ),
        ),
      ),
      RequestsSegment.dns => _buildDns(scrollController),
    };
  }

  /// The selection moves between the sheet and the pane as the page's width
  /// crosses where the pane fits.
  void _settleDetail() {
    if (!mounted) {
      return;
    }
    if (_split) {
      _closeSheet();
      return;
    }
    _dropSelectionsBut(_segment);
    if (_hasSelection && _sheet == null) {
      _openSheet();
    }
  }

  Widget _buildPage(
    Widget body, {
    required bool split,
    required bool hasActive,
  }) {
    final mobile = ViewScope.isMobileOf(context);
    final l = context.appLocalizations;
    final segments = [
      GlyphSegment(
        value: RequestsSegment.connections,
        glyph: AppGlyphs.connections,
        label: l.connections,
      ),
      const GlyphSegment(
        value: RequestsSegment.dns,
        glyph: AppGlyphs.dns,
        label: 'DNS',
      ),
    ];
    final tabTitle = RollingTitle(
      labels: [for (final segment in segments) segment.label],
      position: _pager.position,
    );
    final section = segments[_segment.index].label;
    final wide = !mobile;
    final list = Builder(
      builder: (context) => Listener(
        onPointerDown: (event) => _pager.handlePointerDown(context, event),
        behavior: HitTestBehavior.translucent,
        child: mobile
            ? body
            : TrackerSelection(
                selected: _selected,
                onSelect: _select,
                child: body,
              ),
      ),
    );
    final header = _buildHeader();
    return CommonScaffold(
      title: wide ? PageLabel.requests.label : section,
      titleWidget: wide ? null : tabTitle,
      searchState: AppBarSearchState(onSearch: _search),
      header: split ? null : header,
      menuItems: _buildMenuItems(hasActive: hasActive),
      animateTrailingPress: false,
      trailing: wide
          ? null
          : GlyphSegmentedControl<RequestsSegment>(
              segments: segments,
              value: _segment,
              position: _pager.position,
              onChanged: _setSegment,
            ),
      body: split ? _buildSplit(header, list) : list,
    );
  }

  /// The bar spans both panes; the list keeps its header to itself, and the
  /// pane beside it starts level with the header.
  Widget _buildSplit(Widget header, Widget list) {
    return Builder(
      builder: (context) {
        final barInset = MediaQuery.paddingOf(context).top;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _listWidth,
              child: Padding(
                padding: EdgeInsets.only(top: barInset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    Expanded(
                      child: MediaQuery.removePadding(
                        context: context,
                        removeTop: true,
                        child: FloatingBarScope(
                          inset: 0,
                          child: TopInsetScope(inset: 0, child: list),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: RequestsDetailPane(
                segment: _segment,
                selected: _selected,
                rows: _rows,
                dnsSelected: _dnsSelected,
                detailTitle: _detailTitle,
                top: _headerTop,
                onOpenConnection: _openConnection,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeader() {
    final l = context.appLocalizations;
    final wide = !ViewScope.isMobileOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: _headerTop, bottom: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (wide)
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: context.listInsets.margin,
              ),
              child: ConnectedButtonBar<RequestsSegment>(
                segments: [
                  (RequestsSegment.connections, l.connections),
                  const (RequestsSegment.dns, 'DNS'),
                ],
                value: _segment,
                onChanged: _setSegment,
              ),
            ),
          switch (_segment) {
            RequestsSegment.connections => ConditionFilterRow(
              controller: _filters,
            ),
            RequestsSegment.dns => ConditionFilterRow(controller: _dnsFilters),
          },
        ],
      ),
    );
  }

  Widget _buildDns(ScrollController scrollController) {
    return ListenableBuilder(
      listenable: Listenable.merge([_dnsFeed, _dnsFilters]),
      builder: (context, _) {
        if (_segment != RequestsSegment.dns) {
          _behind.add(RequestsSegment.dns);
        }
        return DnsQueryList(
          feed: _dnsFeed,
          filters: _dnsFilters,
          scrollController: scrollController,
          selected: _dnsSelected,
          onSelect: _selectDns,
          onFollow: _followDns,
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, ScrollController scrollController) {
    final appLocalizations = context.appLocalizations;
    return TrackerRepeats(
      counts: _rows.repeats,
      child: RecordFeedView<String>(
        rows: _rows,
        isEmpty: _rows.shownCount == 0,
        isSearching:
            SearchQuery(_query).isNotEmpty || _filters.narrowsPastStatus,
        nullStatus: NullStatus(
          label: _filters.status.emptyLabel(appLocalizations),
          illustration: NullStatusIllustration.connections,
        ),
        controller: scrollController,
        timeAt: (fraction) => _rows.atFraction(fraction)?.start,
        following: _rows.following,
        onStopFollowing: () => _rows.following = false,
        onFollow: _follow,
        onHover: (hovered) => _rows.hovered = hovered,
        itemBuilder: trackerInfoRows(
          _rows,
          detailTitle: _detailTitleOf(context),
          onClose: _closeConnection,
        ),
        addAutomaticKeepAlives: false,
      ),
    );
  }
}

const _listWidth = 392.0;
const _headerTop = 4.0;
final _splitMinWidth = _listWidth + RequestsDetailPane.minWidth;

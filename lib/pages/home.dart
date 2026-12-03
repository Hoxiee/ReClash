import 'dart:async';

import 'package:rainclash/views/tools.dart';
import 'package:rainclash/views/tools/global_search.dart';
import 'package:rainclash/common/common.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:rainclash/manager/app_manager.dart';
import 'package:rainclash/models/common.dart';
import 'package:rainclash/plugins/app.dart';
import 'package:rainclash/providers/providers.dart';
import 'package:rainclash/ui/icons/icons.dart';
import 'package:rainclash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  static const _pageKeys = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ];

  PageSwipeArrival? _arrival;
  PageLabel? _arrivalLabel;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handlePageShortcut);
    ref.listenManual(currentPageLabelProvider, (_, next) {
      if (next == _arrivalLabel) return;
      _arrival = null;
      _arrivalLabel = null;
    });
  }

  bool _handlePageShortcut(KeyEvent event) {
    if (!system.isDesktop || event is! KeyDownEvent) return false;
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    final macOS = system.isMacOS;
    if (!(macOS ? keyboard.isMetaPressed : keyboard.isControlPressed) ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed ||
        (macOS ? keyboard.isControlPressed : keyboard.isMetaPressed)) {
      return false;
    }
    final index = _pageKeys.indexOf(event.logicalKey);
    final navigationItems = ref.read(currentNavigationItemsStateProvider).value;
    if (index < 0 || index >= navigationItems.length) return false;
    ref
        .read(currentPageLabelProvider.notifier)
        .toPage(navigationItems[index].label);
    return true;
  }

  void _swipePage(bool forward) {
    final items = ref.read(currentNavigationItemsStateProvider).value;
    final current = shownPageLabelOf(ref.read(currentPageLabelProvider), items);
    final target =
        items.indexWhere((item) => item.label == current) + (forward ? 1 : -1);
    if (target < 0 || target >= items.length) return;
    _arrival = PageSwipeArrival(forward: forward);
    _arrivalLabel = items[target].label;
    ref.read(currentPageLabelProvider.notifier).toPage(_arrivalLabel!);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handlePageShortcut);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasViewSize = ref.watch(
      viewSizeProvider.select((size) => !size.isEmpty),
    );
    if (!hasViewSize) {
      return const SizedBox.shrink();
    }
    return ToolsSearchLauncher(
      child: HomeBackScopeContainer(
        child: ShellScrimScope(
          child: AppSidebarContainer(
            child: PageViewport(
              child: _HomeShell(
                child: Consumer(
                  builder: (_, ref, _) {
                    final navigationItems = ref
                        .watch(currentNavigationItemsStateProvider)
                        .value;
                    final isMobile = ref.watch(isMobileViewProvider);
                    final pageSwipe = ref.watch(
                      appSettingProvider.select((state) => state.pageSwipe),
                    );
                    return PageSwipe(
                      enabled: isMobile && pageSwipe,
                      onSwipe: _swipePage,
                      child: _HomePageView(
                        navigationItems: navigationItems,
                        axis: isMobile ? Axis.horizontal : Axis.vertical,
                        pageBuilder: (_, index) {
                          final navigationItem = navigationItems[index];
                          return _NavigationPage(
                            key: ValueKey(navigationItem.label),
                            item: navigationItem,
                            isMobile: isMobile,
                            view: PageSwipeEntry(
                              arrival: navigationItem.label == _arrivalLabel
                                  ? _arrival
                                  : null,
                              child: navigationItem.builder(context),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeShell extends ConsumerStatefulWidget {
  const _HomeShell({required this.child});

  final Widget child;

  @override
  ConsumerState<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<_HomeShell> {
  // The Tools catalog takes the bar into its route, so moving between it and
  // the shell keeps one bar whose selection animations carry on.
  final _navigationKey = GlobalKey(debugLabel: 'navigation');

  void _handleToPage(PageLabel pageLabel, WidgetRef ref) {
    ref.read(currentPageLabelProvider.notifier).toPage(pageLabel);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(navigationStateProvider);
    final isMobile = state.viewMode == ViewMode.mobile;
    final navigationItems = state.navigationItems;
    final grouped =
        getViewMode(ref.watch(viewSizeProvider).width) != ViewMode.mobile;
    final floating = ref.watch(
      appSettingProvider.select((state) => state.floatingNavigationBar),
    );
    final labelBehavior = switch (ref.watch(
      appSettingProvider.select((state) => state.navigationLabels),
    )) {
      NavigationLabels.always => NavigationDestinationLabelBehavior.alwaysShow,
      NavigationLabels.selected =>
        NavigationDestinationLabelBehavior.onlyShowSelected,
      NavigationLabels.never => NavigationDestinationLabelBehavior.alwaysHide,
    };
    final tools =
        state.pageLabel == PageLabel.tools &&
        navigationItems.any(
          (item) =>
              item.label == PageLabel.tools &&
              item.builder(context) is ToolsView,
        );
    final showNavigation =
        isMobile && MediaQuery.viewInsetsOf(context).bottom == 0;
    final navigation = MediaQuery(
      key: _navigationKey,
      data: MediaQuery.of(context),
      child: AnimatedVisibility.bottomNavigation(
        visible: showNavigation,
        child: _NavigationPadding(
          child: floating
              ? NavigationDock(
                  destinations: [
                    for (final item in navigationItems)
                      NavigationDockDestination(
                        id: item.label,
                        glyph: item.glyph,
                        label: item.label.label,
                        group: grouped ? navigationGroupOf(item.label) : 0,
                      ),
                  ],
                  selectedIndex: state.currentIndex,
                  onSelected: (index) =>
                      _handleToPage(navigationItems[index].label, ref),
                  labelBehavior: labelBehavior,
                )
              : AnimatedNavigationBar(
                  destinations: [
                    for (final (index, item) in navigationItems.indexed)
                      NavigationBarEntry(
                        id: item.label,
                        icon: AnimatedGlyph(
                          glyph: item.glyph,
                          filled: index == state.currentIndex,
                        ),
                        label: item.label.label,
                        group: grouped ? navigationGroupOf(item.label) : 0,
                      ),
                  ],
                  selectedIndex: state.currentIndex,
                  onSelected: (index) =>
                      _handleToPage(navigationItems[index].label, ref),
                  labelBehavior: labelBehavior,
                ),
        ),
      ),
    );
    return Material(
      color: PageBackgroundRegistration.maybeOf(context) == null
          ? SurfaceLevel.page.colorOf(context.colorScheme)
          : Colors.transparent,
      child: Column(
        children: [
          Expanded(
            child: PageBackground(
              baseColor: SurfaceLevel.page.colorOf(context.colorScheme),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: FocusTraversalGroup(
                      policy: PageTraversalPolicy(),
                      child: NavigationDockScope(
                        navigation: navigation,
                        floating: floating,
                        held: false,
                        bottomPadding: MediaQuery.paddingOf(context).bottom,
                        child: BottomInsetScope(
                          inset: isMobile && floating
                              ? NavigationDock.insetOf(context)
                              : 0,
                          child: _BodyPadding(
                            isMobile: isMobile,
                            child: widget.child,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!tools && !floating) navigation,
        ],
      ),
    );
  }
}

class _BodyPadding extends StatelessWidget {
  const _BodyPadding({required this.isMobile, required this.child});

  final bool isMobile;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.removePadding(
      removeTop: false,
      removeBottom: isMobile,
      removeLeft: isMobile,
      removeRight: isMobile,
      context: context,
      child: child,
    );
  }
}

class _NavigationPadding extends StatelessWidget {
  const _NavigationPadding({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.removePadding(
      removeTop: true,
      removeBottom: false,
      removeLeft: true,
      removeRight: true,
      context: context,
      child: child,
    );
  }
}

class _NavigationPage extends StatelessWidget {
  const _NavigationPage({
    super.key,
    required this.item,
    required this.isMobile,
    required this.view,
  });

  final NavigationItem item;
  final bool isMobile;
  final Widget view;

  @override
  Widget build(BuildContext context) {
    final scopedView = PageFocusScope(child: view);
    final keptView = KeepScope(
      key: ValueKey(item.label),
      keep: item.keep,
      child: isMobile || item.label == PageLabel.tools
          ? scopedView
          : Navigator(
              key: ValueKey('${item.label.name}_navigator'),
              pages: [
                MaterialPage(
                  child: Builder(
                    builder: (context) =>
                        PageViewport.inherit(context, child: scopedView),
                  ),
                ),
              ],
              onDidRemovePage: (_) {},
            ),
    );
    return Consumer(
      builder: (_, ref, child) {
        final isActive = ref.watch(
          shownPageLabelProvider.select((label) => label == item.label),
        );
        // A kept-alive page off screen still ticks its animations, and
        // each tick asks for a frame.
        return PageActivityScope(
          isActive: isActive,
          child: TickerMode(
            enabled: isActive,
            child: ExcludeFocus(
              excluding: !isActive,
              child: KeyboardInsetHold(child: child!),
            ),
          ),
        );
      },
      child: keptView,
    );
  }
}

class _HomePageView extends ConsumerStatefulWidget {
  final IndexedWidgetBuilder pageBuilder;
  final List<NavigationItem> navigationItems;

  final Axis axis;

  const _HomePageView({
    required this.pageBuilder,
    required this.navigationItems,
    required this.axis,
  });

  @override
  ConsumerState createState() => _HomePageViewState();
}

class _HomePageViewState extends ConsumerState<_HomePageView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _transition = AnimationController(
    vsync: this,
    value: 1,
    duration: slideTabDuration,
  )..addStatusListener(_onTransitionStatus);

  final Set<PageLabel> _mounted = {};
  final _plan = TabMotionPlan<PageLabel>();
  PageLabel? _active;
  var _switch = 0;

  @override
  void initState() {
    super.initState();
    _active = _shownCurrent;
    if (_active != null) _mounted.add(_active!);
    ref.listenManual(currentPageLabelProvider, (_, _) => _syncCurrent());
    WidgetsBinding.instance.addPostFrameCallback((_) => _mountTools());
  }

  // Tools is the heaviest page to build, and a first visit that builds it
  // freezes the screen on the page being left.
  void _mountTools() {
    if (!mounted) return;
    for (final item in widget.navigationItems) {
      if (item.label != PageLabel.tools ||
          !item.keep ||
          _mounted.contains(item.label) ||
          item.builder(context) is! ToolsView) {
        continue;
      }
      setState(() => _mounted.add(item.label));
    }
  }

  PageLabel? get _shownCurrent => widget.navigationItems.isEmpty
      ? null
      : shownPageLabelOf(
          ref.read(currentPageLabelProvider),
          widget.navigationItems,
        );

  int _indexOf(PageLabel? label) =>
      widget.navigationItems.indexWhere((item) => item.label == label);

  void _pruneMounted() {
    final items = {for (final item in widget.navigationItems) item.label: item};
    _mounted.removeWhere(
      (label) =>
          !items.containsKey(label) ||
          (label != _active && !_plan.contains(label) && !items[label]!.keep),
    );
  }

  void _syncCurrent() {
    final target = _shownCurrent;
    if (target != _active) {
      _goTo(target);
    } else if (_plan.keys.any((label) => _indexOf(label) == -1)) {
      _finishTransition();
    }
    _pruneMounted();
  }

  void _goTo(PageLabel? target) {
    final previous = _active;
    final from = _indexOf(previous);
    final to = _indexOf(target);
    final instant =
        context.disableAnimations ||
        from == -1 ||
        to == -1 ||
        _plan.keys.any((label) => _indexOf(label) == -1);
    if (instant) {
      _plan.clear();
    } else {
      _plan.retarget(
        target!,
        current: previous!,
        value: _transition.value,
        forward: to > from,
        fade: ref.read(tabAnimationProvider) == TabAnimation.fade,
      );
    }
    _transition.stop();
    final fresh = target != null && !_mounted.contains(target);
    final serial = ++_switch;
    setState(() {
      _active = target;
      if (target != null) _mounted.add(target);
      _pruneMounted();
    });
    if (instant) {
      _transition.value = 1;
    } else {
      _transition.duration = _plan.duration;
      if (fresh) {
        // A first build swallows the start of a ticker begun beside it.
        _transition.value = 0;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && serial == _switch && _plan.isActive) {
            _transition.forward(from: 0);
          }
        });
      } else {
        _transition.forward(from: 0);
      }
    }
  }

  void _onTransitionStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _plan.isActive) {
      setState(() {
        _plan.clear();
        _pruneMounted();
      });
    }
  }

  void _finishTransition() {
    _transition.stop();
    _plan.clear();
    _pruneMounted();
    _transition.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.disableAnimations && _transition.isAnimating) {
      _finishTransition();
    }
  }

  @override
  void didUpdateWidget(covariant _HomePageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.axis != oldWidget.axis && _plan.isActive) _finishTransition();
    _syncCurrent();
  }

  @override
  void dispose() {
    _transition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        _buildPages(context, constraints.biggest),
  );

  Widget _buildPages(BuildContext context, Size extent) {
    final active = _active;
    final dock = NavigationDockScope.maybeOf(context);
    var toolsHolds = false;
    final idle = <Widget>[];
    final moving = <Widget>[];
    for (var index = 0; index < widget.navigationItems.length; index++) {
      final label = widget.navigationItems[index].label;
      final tools =
          label == PageLabel.tools &&
          widget.navigationItems[index].builder(context) is ToolsView;
      if (tools && active == label) toolsHolds = true;
      if (!_mounted.contains(label)) continue;
      final shown = label == active || _plan.contains(label);
      final content = widget.pageBuilder(context, index);
      TabFrame frame() =>
          _plan.frameOf(label, current: active!, value: _transition.value);
      final page = Offstage(
        key: ValueKey(label),
        offstage: !shown,
        // A swipe or tap on a page being left would act on it, not on the
        // page the user has already moved to.
        child: IgnorePointer(
          ignoring: label != active,
          child: Overlay.wrap(
            child: PageViewport(
              animation: _transition,
              child: tools
                  ? TabContentMotion(
                      extent: extent,
                      animation: _transition,
                      frame: frame,
                      axis: widget.axis,
                      child: dock == null
                          ? content
                          : NavigationDockScope(
                              navigation: dock.navigation,
                              floating: dock.floating,
                              held: active == label,
                              bottomPadding: dock.bottomPadding,
                              child: content,
                            ),
                    )
                  : TabMotionTransition(
                      animation: _transition,
                      frame: frame,
                      axis: widget.axis,
                      child: content,
                    ),
            ),
          ),
        ),
      );
      (shown ? moving : idle).add(page);
    }
    // Keep vertically sliding pages below the window header.
    return ClipRect(
      clipBehavior: _plan.isActive && widget.axis == Axis.vertical
          ? Clip.hardEdge
          : Clip.none,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ...idle,
          ...moving,
          if (dock != null && dock.floating && !toolsHolds)
            PositionedDirectional(
              start: 0,
              end: 0,
              bottom: 0,
              child: dock.navigation,
            ),
        ],
      ),
    );
  }
}

class HomeBackScopeContainer extends ConsumerStatefulWidget {
  final Widget child;
  final bool? isDesktop;
  final bool? isAndroid;
  final bool? isTV;

  const HomeBackScopeContainer({
    super.key,
    this.isDesktop,
    this.isAndroid,
    this.isTV,
    required this.child,
  });

  @override
  ConsumerState<HomeBackScopeContainer> createState() =>
      _HomeBackScopeContainerState();
}

class _HomeBackScopeContainerState
    extends ConsumerState<HomeBackScopeContainer> {
  Timer? _exitTimer;
  late final AppLifecycleListener _lifecycle;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) _resetExit();
      },
    );
  }

  void _resetExit() {
    _exitTimer?.cancel();
    _exitTimer = null;
  }

  Future<void> _handleRootBack(BuildContext context) async {
    if ((widget.isDesktop ?? system.isDesktop) || _closing) return;
    if ((widget.isAndroid ?? system.isAndroid) && _exitTimer == null) {
      _exitTimer = Timer(const Duration(seconds: 2), _resetExit);
      try {
        await App().tip(context.appLocalizations.pressBackAgainToExit);
      } catch (_) {
        _resetExit();
        rethrow;
      }
      return;
    }
    _resetExit();
    _closing = true;
    try {
      await ref.read(systemActionProvider.notifier).handleClose();
    } finally {
      _closing = false;
    }
  }

  @override
  void dispose() {
    _resetExit();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CommonPopScope(
      onPop: (context) async {
        final pageLabel = ref.read(shownPageLabelProvider);
        final realContext =
            GlobalObjectKey(pageLabel).currentContext ?? context;
        if (pageLabel == PageLabel.tools) {
          final host = const GlobalObjectKey(PageLabel.tools).currentState;
          if (host is ToolsViewState && await host.handleBack()) {
            _resetExit();
            return false;
          }
          if (!context.mounted) return false;
        }
        final canPop = Navigator.canPop(realContext);
        if (canPop) {
          _resetExit();
          Navigator.of(realContext).pop();
        } else if ((widget.isTV ?? system.isTV) &&
            pageLabel != PageLabel.dashboard) {
          _resetExit();
          ref
              .read(currentPageLabelProvider.notifier)
              .toPage(PageLabel.dashboard);
        } else {
          await _handleRootBack(context);
        }
        return false;
      },
      child: widget.child,
    );
  }
}

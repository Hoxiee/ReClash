import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'context.dart';
import 'inherited.dart';
import 'motion.dart';
import 'segmented_control.dart';
import 'tab_motion.dart';

/// The slide a row of tabs makes: [position] follows the finger for the
/// control and [transition] drives each page, while a sideways drag turns one
/// page into the next. A hidden page keeps its state for when it comes back.
class TabPager {
  TabPager({
    required TickerProvider vsync,
    required this.pageCount,
    required int initial,
    required this.onChanged,
    this.onSelected,
  }) : _index = initial,
       transition = AnimationController(
         vsync: vsync,
         value: 1,
         duration: slideTabDuration,
       ),
       position = AnimationController.unbounded(
         vsync: vsync,
         value: initial.toDouble(),
       ) {
    _visited.add(initial);
    transition.addStatusListener(_handleStatus);
    _swipe = _TabSwipeRecognizer(debugOwner: this)
      ..onlyAcceptDragOnThreshold = true
      ..onStart = _startSwipe
      ..onUpdate = _updateSwipe
      ..onEnd = _endSwipe
      ..onCancel = () => _finishSwipe(0, cancelled: true);
  }

  final int pageCount;

  final AnimationController transition;

  /// The selected page as a continuous position for a segmented control,
  /// between which a finger drags and a tap springs.
  final AnimationController position;

  final VoidCallback onChanged;
  final ValueChanged<int>? onSelected;

  late final _TabSwipeRecognizer _swipe;
  final _visited = <int>{};
  final _plan = TabMotionPlan<int>();

  int _index;
  int? _swipeTarget;
  double _swipeDistance = 0;
  BuildContext? _swipeContext;

  int get index => _index;

  /// The current page last, over every page shown so far.
  Iterable<int> get order => [
    ..._visited.where((page) => page != _index),
    _index,
  ];

  bool get isTransitioning => _plan.isActive;

  bool contains(int page) => page == _index || _plan.contains(page);

  TabFrame frameOf(int page) =>
      _plan.frameOf(page, current: _index, value: transition.value);

  /// Shows [page] without a slide, forgetting the pages before a restore.
  void jumpTo(int page) {
    _index = page;
    _visited
      ..clear()
      ..add(page);
    position.value = page.toDouble();
  }

  void select(
    BuildContext context,
    int page, {
    bool animate = true,
    bool fade = false,
  }) {
    if (_index == page) {
      return;
    }
    final previous = _index;
    final instant =
        !animate ||
        context.disableAnimations ||
        !PageActivityScope.isActiveOf(context);
    if (!instant) {
      _plan.retarget(
        page,
        current: previous,
        value: transition.value,
        forward: page > previous,
        fade: fade,
      );
    }
    _swipeTarget = null;
    transition.stop();
    springToSegment(position, page, instant: instant);
    _index = page;
    _visited.add(page);
    if (instant) {
      _settle();
      onSelected?.call(page);
      onChanged();
      return;
    }
    transition.duration = _plan.duration;
    transition.forward(from: 0);
    onSelected?.call(page);
    onChanged();
  }

  void settle() {
    _settle();
    onChanged();
  }

  /// At a page's first or last tab, a drag past that edge is rejected so it
  /// reaches what lies behind, as a route's swipe back.
  void handlePointerDown(BuildContext context, PointerDownEvent event) {
    if (_swipeTarget != null || !PageActivityScope.isActiveOf(context)) {
      return;
    }
    _swipeContext = context;
    _swipe
      ..canGoPrevious = _index > 0
      ..canGoNext = _index < pageCount - 1
      ..direction = Directionality.of(context)
      ..gestureSettings = MediaQuery.gestureSettingsOf(context)
      ..addPointer(event);
  }

  void dispose() {
    _swipe.dispose();
    transition.dispose();
    position.dispose();
  }

  double _logical(double value) =>
      Directionality.of(_swipeContext!) == TextDirection.rtl ? -value : value;

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        _swipeTarget == null &&
        _plan.isActive) {
      _plan.clear();
      onChanged();
    }
  }

  void _startSwipe(DragStartDetails details) {
    final target = _index + (_logical(_swipe.globalDistanceMoved) < 0 ? 1 : -1);
    if (target < 0 || target >= pageCount) {
      return;
    }
    _settle();
    _swipeTarget = target;
    _swipeDistance = 0;
    _visited.add(target);
    _plan.beginDrag(target, current: _index, forward: target > _index);
    transition.value = 0;
    onChanged();
  }

  void _updateSwipe(DragUpdateDetails details) {
    final target = _swipeTarget;
    if (target == null) {
      return;
    }
    final direction = target > _index ? -1.0 : 1.0;
    _swipeDistance += _logical(details.primaryDelta!);
    final progress = (_swipeDistance * direction / _swipeContext!.size!.width)
        .clamp(0.0, 1.0);
    transition.value = progress;
    position.value = _index + (target - _index) * progress;
  }

  void _endSwipe(DragEndDetails details) =>
      _finishSwipe(_logical(details.velocity.pixelsPerSecond.dx));

  void _finishSwipe(double velocity, {bool cancelled = false}) {
    final target = _swipeTarget;
    if (target == null) {
      return;
    }
    final forwardVelocity = velocity * (target > _index ? -1 : 1);
    final commit =
        !cancelled &&
        (forwardVelocity.abs() >= _swipeContext!.size!.width
            ? forwardVelocity > 0
            : transition.value > 0.5);
    _swipeTarget = null;
    if (commit) {
      _index = target;
      onSelected?.call(target);
    }
    springToSegment(
      position,
      _index,
      instant: _swipeContext!.disableAnimations,
    );
    if (_swipeContext!.disableAnimations ||
        transition.value == (commit ? 1 : 0)) {
      _settle();
    } else {
      transition.animateTo(
        commit ? 1 : 0,
        duration: slideTabDuration,
        curve: slideTabCurve,
      );
    }
    onChanged();
  }

  void _settle() {
    _swipeTarget = null;
    springToSegment(position, _index, instant: true);
    transition.stop();
    _plan.clear();
    transition.value = 1;
  }
}

/// One tab's page, kept for its return but doing no work while another shows.
class TabPagerPage extends StatelessWidget {
  const TabPagerPage({
    super.key,
    required this.pager,
    required this.page,
    required this.active,
    required this.child,
  });

  final TabPager pager;
  final int page;

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shown = pager.contains(page);
    final live = shown && page == pager.index && active;
    return Offstage(
      offstage: !shown,
      child: TickerMode(
        enabled: live,
        child: PageActivityScope(
          isActive: live,
          child: ExcludeFocus(
            excluding: !live,
            child: ExcludeSemantics(
              excluding: !live,
              child: IgnorePointer(
                ignoring: !live,
                child: TabMotionTransition(
                  animation: pager.transition,
                  frame: () => pager.frameOf(page),
                  axis: Axis.horizontal,
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Starts a page change only where another page waits; at an end it gives
/// the pointer back, so a route's swipe back wins.
class _TabSwipeRecognizer extends HorizontalDragGestureRecognizer {
  _TabSwipeRecognizer({super.debugOwner});

  bool canGoPrevious = false;
  bool canGoNext = false;
  TextDirection direction = TextDirection.ltr;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final sufficient = switch (defaultTargetPlatform) {
      TargetPlatform.linux || TargetPlatform.macOS || TargetPlatform.windows =>
        globalDistanceMoved.abs() >
            computePanSlop(pointerDeviceKind, gestureSettings),
      _ => super.hasSufficientGlobalDistanceToAccept(
        pointerDeviceKind,
        deviceTouchSlop,
      ),
    };
    if (!sufficient) {
      return false;
    }
    final delta = direction == TextDirection.rtl
        ? -globalDistanceMoved
        : globalDistanceMoved;
    if (delta < 0 ? canGoNext : canGoPrevious) {
      return true;
    }
    resolve(GestureDisposition.rejected);
    return false;
  }
}

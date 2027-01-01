import 'dart:async' show Timer;
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:pica_comic/components/input_mode.dart';
import 'package:pica_comic/components/motion.dart';
import 'gamepad_navigation.dart';
import 'gamepad_cover_tint.dart';
import 'pad_route_tracker.dart';
import 'xbox_gamepad_service.dart';

/// Excludes its subtree from [GamepadFocus] spatial collection (e.g. visual
/// key-hint bars that should never receive gamepad focus).
class PadFocusExclude extends SingleChildRenderObjectWidget {
  const PadFocusExclude({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _PadFocusExcludeBox();
}

class _PadFocusExcludeBox extends RenderProxyBox {}

/// Controller cards expose a single target even when composed of nested controls.
/// Supports console-style inner focus lift ([focusScale]) and press confirm pulse
/// without altering the outer [_PadBox] layout bounds used by [GamepadFocus].
class PadTile extends StatefulWidget {
  const PadTile({
    super.key,
    required this.onTap,
    this.onHold,
    this.onQuickPreview,
    this.onSpatialFocus,
    this.focusNode,
    this.focusId,
    this.tabIndex,
    this.coverTint,
    this.preferred = false,
    this.borderRadius,
    this.focusScale = 1.0,
    this.focusElevation = false,
    required this.child,
  });

  final VoidCallback onTap;
  final VoidCallback? onHold;
  final VoidCallback? onQuickPreview;
  final ValueChanged<bool>? onSpatialFocus;
  final FocusNode? focusNode;
  final Object? focusId;
  final int? tabIndex;
  final bool preferred;
  final double? borderRadius;
  final PadCoverTint? coverTint;
  final double focusScale;
  final bool focusElevation;
  final Widget child;

  @override
  State<PadTile> createState() => _PadTileState();
}

class _PadTileState extends State<PadTile> {
  bool _focused = false;
  bool _pressed = false;
  Timer? _pulseTimer;

  void _handleSpatialFocus(bool focused) {
    if (mounted && _focused != focused) {
      setState(() => _focused = focused);
    }
    widget.onSpatialFocus?.call(focused);
  }

  void _triggerConfirmPulse() {
    if (!mounted) return;
    _pulseTimer?.cancel();
    if (!_pressed) {
      setState(() => _pressed = true);
    }
    _pulseTimer = Timer(const Duration(milliseconds: 110), () {
      if (mounted && _pressed) {
        setState(() => _pressed = false);
      }
    });
  }

  @override
  void dispose() {
    _pulseTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = InteractionTheme.reduced(context);
    final radius = widget.borderRadius ?? 12.0;
    Widget content = widget.child;

    if (widget.focusElevation) {
      final scheme = Theme.of(context).colorScheme;
      final isDark = Theme.of(context).brightness == Brightness.dark;
      content = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: _focused
                ? Colors.white.withValues(alpha: isDark ? 0.22 : 0.45)
                : Colors.transparent,
            width: 1.0,
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            boxShadow: _focused
                ? [
                    BoxShadow(
                      color:
                          Colors.black.withValues(alpha: isDark ? 0.42 : 0.16),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                    BoxShadow(
                      color: scheme.primary
                          .withValues(alpha: isDark ? 0.16 : 0.10),
                      blurRadius: 14,
                      spreadRadius: 1,
                    ),
                  ]
                : const [],
          ),
          child: content,
        ),
      );
    }

    if (!reduced) {
      final focusFactor = widget.focusScale > 1.0 ? widget.focusScale : 1.0;
      final targetScale = _pressed ? 0.976 : (_focused ? focusFactor : 1.0);
      content = AnimatedScale(
        scale: targetScale,
        duration:
            _pressed ? AppMotion.micro(context) : AppMotion.quick(context),
        curve: AppMotion.morphIn,
        child: content,
      );
    }

    return _PadTileRender(
      tile: widget,
      onSpatialFocus: _handleSpatialFocus,
      onConfirmPulse: _triggerConfirmPulse,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _triggerConfirmPulse();
          widget.onTap();
        },
        onLongPress: widget.onHold,
        child: content,
      ),
    );
  }
}

class _PadTileRender extends SingleChildRenderObjectWidget {
  const _PadTileRender({
    required this.tile,
    required this.onSpatialFocus,
    required this.onConfirmPulse,
    required super.child,
  });

  final PadTile tile;
  final ValueChanged<bool> onSpatialFocus;
  final VoidCallback onConfirmPulse;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _PadBox(tile, onSpatialFocus, onConfirmPulse);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _PadBox)
      ..tile = tile
      ..onSpatialFocus = onSpatialFocus
      ..onConfirmPulse = onConfirmPulse;
  }
}

class _PadBox extends RenderProxyBox {
  _PadBox(this.tile, this.onSpatialFocus, this.onConfirmPulse);
  PadTile tile;
  ValueChanged<bool> onSpatialFocus;
  VoidCallback onConfirmPulse;
}

final padKeyboardRoot = GlobalKey();

typedef _Target = ({
  RenderBox box,
  Rect rect,
  VoidCallback? tap,
  VoidCallback? hold
});

typedef _FocusSnapshot = ({
  Object? focusId,
  FocusNode? focusNode,
  Offset? anchor,
  bool wasTabPill,
});

typedef _ScrollAdvance = ({
  RenderAbstractViewport viewport,
  Axis axis,
  int sign,
  Offset originCenter,
  RenderBox previousBox,
  ScrollPosition? position,
  double? targetPixels,
});

/// Spatial navigation also reaches cards built with GestureDetector that never
/// participate in Tab traversal. Keep keyboard focus on the active text field.
class GamepadFocus extends StatefulWidget {
  const GamepadFocus({super.key, @visibleForTesting this.enableBreathing});
  @visibleForTesting
  final bool? enableBreathing;

  static int _tabEventSeq = 0;
  static final ValueNotifier<
          ({int seq, int newTab, int? previousTab, bool resetScrollAndFocus})?>
      _tabChangeEvent = ValueNotifier(null);

  /// Synchronizes spatial focus when switching top-level console tabs via
  /// LB/RB or tab-bar selection so active pill and focus ring never split.
  static void notifyTabChanged(
    int newTab, {
    int? previousTab,
    bool resetScrollAndFocus = false,
  }) {
    _tabEventSeq++;
    _tabChangeEvent.value = (
      seq: _tabEventSeq,
      newTab: newTab,
      previousTab: previousTab,
      resetScrollAndFocus: resetScrollAndFocus,
    );
  }

  @override
  State<GamepadFocus> createState() => _GamepadFocusState();
}

class _GamepadFocusState extends State<GamepadFocus>
    with TickerProviderStateMixin {
  final pad = XboxGamepadService.instance;
  RenderBox? selected;
  RenderBox? _lastPaintedTarget;
  RenderAbstractViewport? _lastScrolledViewport;
  PadCoverTint? _tint;
  Rect? ring;
  Rect? _clipRect;
  double _ringRadius = 12.0;
  bool _sameTarget = false;
  Offset? anchor;
  Offset? _lastNonKeyboardAnchor;
  bool _wasKeyboardVisible = false;
  RenderObject? previousRoot;
  Duration? lastEmptyScan;

  // Interruptible spring magnetics for the focus ring.
  late final AnimationController _springCtrl =
      AnimationController.unbounded(vsync: this, value: 1.0);
  Rect? _fromRect;
  Rect? _toRect;
  double _fromRadius = 12.0;
  double _toRadius = 12.0;

  // Soft console breathing glow on the focused item.
  late final AnimationController _breathCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1900),
  );

  // One-shot crisp confirm pulse when A is pressed on the focused item.
  late final AnimationController _confirmCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
  );

  // Route-scoped & tab-scoped focus memory so closing a dialog/subpage or
  // returning to a tab restores the exact trigger tile instead of jumping top.
  final Expando<_FocusSnapshot> _routeSnapshots =
      Expando<_FocusSnapshot>('pad-route-focus');
  final List<_FocusSnapshot> _anchorStack = [];
  final Map<int, _FocusSnapshot> _tabMemory = {};
  _FocusSnapshot? _pendingRestore;
  _ScrollAdvance? _scrollAdvance;
  bool _parkedOnTopBar = false;
  bool _forcePreferredNext = false;
  int _lastProcessedTabSeq = 0;

  // Accumulative smooth scroll targets so rapid directional taps advance smoothly.
  final Map<ScrollPosition, double> _pendingScrollTargets = {};

  bool get _allowBreathing {
    if (widget.enableBreathing != null) return widget.enableBreathing!;
    try {
      return !Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return true;
    }
  }

  Rect? _currentSpringRect() {
    final to = _toRect;
    if (to == null) return null;
    final from = _fromRect;
    if (from == null) return to;
    return Rect.lerp(from, to, _springCtrl.value);
  }

  void _driveRingTo(Rect targetRect, double targetRadius,
      {required bool immediate, required bool sameTarget}) {
    final previousTo = _toRect;
    if (previousTo == targetRect && _toRadius == targetRadius) {
      // Exact same destination: keep any active spring running and avoid
      // redundant notifyListeners() scheduling extra frames.
      return;
    }
    if (immediate || previousTo == null || sameTarget) {
      _fromRect = targetRect;
      _toRect = targetRect;
      _fromRadius = targetRadius;
      _toRadius = targetRadius;
      if (_springCtrl.isAnimating) _springCtrl.stop();
      if (_springCtrl.value != 1.0) _springCtrl.value = 1.0;
      return;
    }
    final current = _currentSpringRect() ?? previousTo;
    final currentRadius =
        _fromRadius + (_toRadius - _fromRadius) * _springCtrl.value;
    // Preserve momentum across rapid retargets while clamping velocity safely.
    final prevVelocity = _springCtrl.isAnimating
        ? (_springCtrl.velocity * 0.45).clamp(-4.0, 4.0)
        : 0.0;
    _fromRect = current;
    _toRect = targetRect;
    _fromRadius = currentRadius;
    _toRadius = targetRadius;
    final sim = SpringSimulation(
      AppMotion.focusSpring,
      0.0,
      1.0,
      prevVelocity,
      tolerance: AppMotion.focusTolerance,
    );
    _springCtrl.animateWith(sim);
  }

  void _syncBreathing(bool active) {
    if (active) {
      if (!_breathCtrl.isAnimating) {
        _breathCtrl.repeat(reverse: true);
      }
    } else if (_breathCtrl.isAnimating || _breathCtrl.value != 0.0) {
      _breathCtrl.stop();
      _breathCtrl.value = 0.0;
    }
  }

  _FocusSnapshot _captureSnapshot() {
    final box = selected;
    final tile = box is _PadBox ? box.tile : null;
    final focusId = tile?.focusId ?? tile?.key;
    final focusNode = tile?.focusNode ?? FocusManager.instance.primaryFocus;
    return (
      focusId: focusId,
      focusNode: focusNode,
      anchor: anchor,
      wasTabPill: tile?.tabIndex != null,
    );
  }

  void _onRouteStackChanged() {
    final tracker = PadRouteTracker.instance;
    final event = tracker.lastEvent;
    if (event == PadRouteEvent.push) {
      final snap = _captureSnapshot();
      final prev = tracker.lastPreviousRoute;
      if (prev != null) {
        _routeSnapshots[prev] = snap;
      }
      _anchorStack.add(snap);
      _pendingRestore = null;
      _scrollAdvance = null;
      _parkedOnTopBar = false;
      _forcePreferredNext = true;
      final old = selected;
      if (old is _PadBox) old.onSpatialFocus(false);
      selected = null;
      anchor = null;
    } else if (event == PadRouteEvent.pop || event == PadRouteEvent.remove) {
      final prev = tracker.lastPreviousRoute;
      _FocusSnapshot? saved;
      if (prev != null) {
        saved = _routeSnapshots[prev];
        _routeSnapshots[prev] = null;
      }
      if (_anchorStack.isNotEmpty) {
        final popped = _anchorStack.removeLast();
        saved ??= popped;
      }
      _scrollAdvance = null;
      _parkedOnTopBar = false;
      if (saved != null) {
        _pendingRestore = saved;
        _forcePreferredNext = false;
        anchor = saved.anchor;
        final old = selected;
        if (old is _PadBox) old.onSpatialFocus(false);
        selected = null;
        lastEmptyScan = null;
      }
    }
  }

  void _onTabChangeEvent() {
    final ev = GamepadFocus._tabChangeEvent.value;
    if (ev == null || ev.seq == _lastProcessedTabSeq) return;
    _lastProcessedTabSeq = ev.seq;
    final previousTab = ev.previousTab;
    final newTab = ev.newTab;
    if (!_parkedOnTopBar &&
        previousTab != null &&
        previousTab != newTab &&
        (selected != null || anchor != null)) {
      _tabMemory[previousTab] = _captureSnapshot();
    }
    // Switching tabs via LB/RB parks focus on the active top tab pill and
    // hides the spatial ring until the user navigates into the tab content.
    _parkedOnTopBar = true;
    _scrollAdvance = null;
    if (ev.resetScrollAndFocus) {
      _tabMemory.remove(newTab);
      _pendingRestore = null;
      _forcePreferredNext = true;
      anchor = null;
    } else {
      final saved = _tabMemory[newTab];
      if (saved != null) {
        _pendingRestore = saved;
        _forcePreferredNext = false;
        anchor = saved.anchor;
      } else {
        _pendingRestore = null;
        _forcePreferredNext = true;
        anchor = null;
      }
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      select(null);
    } else {
      final old = selected;
      if (old is _PadBox) old.onSpatialFocus(false);
      selected = null;
      if (ring != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _parkedOnTopBar) {
            select(null);
          }
        });
      }
    }
    lastEmptyScan = null;
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void initState() {
    super.initState();
    _lastProcessedTabSeq = GamepadFocus._tabChangeEvent.value?.seq ?? 0;
    PadRouteTracker.instance.stackRevision.addListener(_onRouteStackChanged);
    GamepadFocus._tabChangeEvent.addListener(_onTabChangeEvent);
    pad.onNavigate = navigate;
    pad.modalCommands.addListener(_modalChanged);
    pad.keyboardVisible.addListener(_onPreviewLockChanged);
    pad.previewLocked.addListener(_onPreviewLockChanged);
    WidgetsBinding.instance.addPostFrameCallback(track);
  }

  bool _restoreTrigger = false;

  void _modalChanged() {
    final modalActive = pad.modalCommands.value != null;
    if (modalActive) {
      _parkedOnTopBar = false;
    }
    _restoreTrigger = !modalActive;
    _onPreviewLockChanged();
  }

  void _onPreviewLockChanged() {
    if (!mounted) return;
    if (pad.previewLocked.value) {
      _syncBreathing(false);
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      setState(() {});
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  @override
  void dispose() {
    PadRouteTracker.instance.stackRevision.removeListener(_onRouteStackChanged);
    GamepadFocus._tabChangeEvent.removeListener(_onTabChangeEvent);
    pad.previewLocked.removeListener(_onPreviewLockChanged);
    pad.modalCommands.removeListener(_modalChanged);
    pad.keyboardVisible.removeListener(_onPreviewLockChanged);
    _tint?.observe(null);
    if (pad.onNavigate == navigate) pad.onNavigate = null;
    _springCtrl.dispose();
    _breathCtrl.dispose();
    _confirmCtrl.dispose();
    _pendingScrollTargets.clear();
    super.dispose();
  }

  RenderObject? get root {
    if (pad.keyboardVisible.value) {
      return padKeyboardRoot.currentContext?.findRenderObject();
    }
    var node = context.findRenderObject();
    while (node?.parent != null) {
      node = node!.parent;
    }
    return node;
  }

  _Target? target(RenderBox box) {
    if (!box.attached || !box.hasSize) return null;
    final (tap, hold) = switch (box) {
      _PadBox b => (b.tile.onTap, b.tile.onHold),
      RenderSemanticsGestureHandler g => (g.onTap, g.onLongPress),
      RenderSemanticsAnnotations s => (
          s.properties.onTap,
          s.properties.onLongPress
        ),
      _ => (null, null),
    };
    if (tap == null && hold == null) return null;
    final rect = MatrixUtils.transformRect(
        box.getTransformTo(null), Offset.zero & box.size);
    final view = View.of(context);
    final screen = Offset.zero & (view.physicalSize / view.devicePixelRatio);
    if (!rect.isFinite ||
        rect.shortestSide < 6 ||
        !screen.contains(rect.center) ||
        rect.width * rect.height > screen.width * screen.height * .85) {
      return null;
    }
    // Reject offstage routes, clipped rows, ignored controls and covered cards.
    final hit = HitTestResult();
    WidgetsBinding.instance.hitTestInView(hit, rect.center, view.viewId);
    if (!hit.path.any((e) => e.target == box)) return null;
    return (box: box, rect: rect, tap: tap, hold: hold);
  }

  List<_Target> collect(RenderObject root) {
    final items = <Rect, _Target>{};
    void visit(RenderObject node) {
      if (!node.attached ||
          node is _PadFocusExcludeBox ||
          node is RenderOffstage && node.offstage ||
          node is RenderIgnorePointer && node.ignoring ||
          node is RenderOpacity && node.opacity == 0) {
        return;
      }
      if (node is RenderBox) {
        final item = target(node);
        if (item != null) items[item.rect] = item;
        if (node is _PadBox) return;
      }
      node.visitChildren(visit);
    }

    visit(root);
    return items.values.toList();
  }

  Axis? _viewportAxis(RenderAbstractViewport node) {
    if (node is RenderViewportBase) {
      final pos = node.offset;
      if (pos is ScrollPosition) return pos.axis;
      return axisDirectionToAxis(node.axisDirection);
    }
    RenderBox? child;
    node.visitChildren((c) {
      if (c is RenderBox && child == null) child = c;
    });
    if (child == null) return null;
    final c = child!.constraints;
    if (c.maxHeight.isInfinite && c.maxWidth.isFinite) return Axis.vertical;
    if (c.maxWidth.isInfinite && c.maxHeight.isFinite) return Axis.horizontal;
    if (node is RenderBox && child!.hasSize) {
      final vpBox = node as RenderBox;
      if (vpBox.hasSize) {
        final overflowY = child!.size.height > vpBox.size.height + 1.0;
        final overflowX = child!.size.width > vpBox.size.width + 1.0;
        if (overflowY && !overflowX) return Axis.vertical;
        if (overflowX && !overflowY) return Axis.horizontal;
      }
    }
    return null;
  }

  bool _canScrollViewport(RenderAbstractViewport node, Axis axis, int sign) {
    if (node is RenderViewportBase) {
      final pos = node.offset;
      if (pos is! ScrollPosition ||
          !pos.hasContentDimensions ||
          pos.axis != axis) {
        return false;
      }
      final deltaSign =
          axisDirectionIsReversed(pos.axisDirection) ? -sign : sign;
      return deltaSign > 0
          ? pos.pixels < pos.maxScrollExtent - 1.0
          : pos.pixels > pos.minScrollExtent + 1.0;
    }
    if (node is! RenderBox) return false;
    final vpBox = node as RenderBox;
    if (!vpBox.hasSize) return false;
    final vpAxis = _viewportAxis(node);
    if (vpAxis != axis) return false;
    RenderBox? child;
    node.visitChildren((c) {
      if (c is RenderBox && child == null) child = c;
    });
    if (child == null || !child!.hasSize) return false;
    final childRect = MatrixUtils.transformRect(
      child!.getTransformTo(vpBox),
      Offset.zero & child!.size,
    );
    final vpRect = Offset.zero & vpBox.size;
    if (axis == Axis.vertical) {
      return sign > 0
          ? childRect.bottom > vpRect.bottom + 1.0
          : childRect.top < vpRect.top - 1.0;
    }
    return sign > 0
        ? childRect.right > vpRect.right + 1.0
        : childRect.left < vpRect.left - 1.0;
  }

  RenderAbstractViewport? _nearestViewport(RenderBox box, Axis axis) {
    for (var node = box.parent; node != null; node = node.parent) {
      if (node is RenderAbstractViewport && node is RenderBox) {
        if (_viewportAxis(node) == axis) return node;
      }
    }
    return null;
  }

  bool _isDescendantOf(RenderObject child, RenderObject ancestor) {
    for (var node = child.parent; node != null; node = node.parent) {
      if (identical(node, ancestor)) return true;
    }
    return false;
  }

  void select(_Target? item) {
    final previous = selected;
    if (previous != item?.box) {
      if (previous is _PadBox) previous.onSpatialFocus(false);
      final next = item?.box;
      if (next is _PadBox) next.onSpatialFocus(true);
    }
    selected = item?.box;
    final box = selected;
    final tint = box is _PadBox ? box.tile.coverTint : null;
    if (_tint != tint) _tint?.observe(null);
    _tint = tint;
    tint?.observe(box);
    if (item != null) anchor = item.rect.center;
    final sameTarget =
        item != null && identical(item.box, _lastPaintedTarget);
    Rect? rect;
    Rect? clipRect;
    var radius = 12.0;
    if (item != null) {
      final targetBox = item.box;
      if (targetBox is _PadBox && targetBox.tile.borderRadius != null) {
        radius = targetBox.tile.borderRadius!;
      }
      final overlay = context.findRenderObject()! as RenderBox;
      rect = Rect.fromPoints(
        overlay.globalToLocal(item.rect.topLeft),
        overlay.globalToLocal(item.rect.bottomRight),
      );
      for (var node = targetBox.parent; node != null; node = node.parent) {
        if (node is RenderAbstractViewport && node is RenderBox) {
          final vpBox = node as RenderBox;
          if (!vpBox.hasSize) continue;
          final vpGlobal = MatrixUtils.transformRect(
            vpBox.getTransformTo(null),
            Offset.zero & vpBox.size,
          );
          final vpLocal = Rect.fromPoints(
            overlay.globalToLocal(vpGlobal.topLeft),
            overlay.globalToLocal(vpGlobal.bottomRight),
          );
          clipRect = vpLocal;
          rect = rect!.intersect(vpLocal);
          break;
        }
      }
      if (rect!.isEmpty || rect.shortestSide < 4) {
        rect = null;
      }
    }
    _lastPaintedTarget = rect == null ? null : item?.box;
    final isReduced = mounted ? InteractionTheme.reduced(context) : false;
    if (rect != null) {
      final isConsole = pad.console.value;
      final inflate = isConsole ? 5.0 : 3.0;
      final outerRect = rect.inflate(inflate);
      final outerRadius =
          radius >= 900 ? outerRect.shortestSide / 2 : radius + inflate;
      _driveRingTo(
        outerRect,
        outerRadius,
        immediate: isReduced,
        sameTarget: sameTarget,
      );
    } else if (_toRect != null || _fromRect != null || _springCtrl.isAnimating) {
      _toRect = null;
      _fromRect = null;
      if (_springCtrl.isAnimating) _springCtrl.stop();
      if (_springCtrl.value != 1.0) _springCtrl.value = 1.0;
    }
    if (ring != rect ||
        _clipRect != clipRect ||
        _ringRadius != radius ||
        _sameTarget != sameTarget) {
      setState(() {
        ring = rect;
        _clipRect = clipRect;
        _ringRadius = radius;
        _sameTarget = sameTarget;
      });
    }
  }

  void track(Duration stamp) {
    if (!mounted) return;
    // Follow animations only on frames the app already scheduled.
    WidgetsBinding.instance.addPostFrameCallback(track);
    if (pad.previewLocked.value || (pad.modalCommands.value != null && !pad.keyboardVisible.value)) return;
    final kbVisible = pad.keyboardVisible.value;
    if (kbVisible && !_wasKeyboardVisible) {
      _lastNonKeyboardAnchor = anchor;
    }
    final tree = root;
    if (tree != previousRoot) {
      final returningFromKb = !kbVisible && _wasKeyboardVisible;
      previousRoot = tree;
      _parkedOnTopBar = false;
      _scrollAdvance = null;
      final old = selected;
      if (old is _PadBox) old.onSpatialFocus(false);
      selected = null;
      anchor = returningFromKb ? _lastNonKeyboardAnchor : null;
      if (returningFromKb) _lastNonKeyboardAnchor = null;
      lastEmptyScan = null;
      _lastScrolledViewport = null;
      _lastPaintedTarget = null;
    }
    _wasKeyboardVisible = kbVisible;
    if (_parkedOnTopBar && !kbVisible) {
      return;
    }
    if (_scrollAdvance != null && tree != null && !kbVisible) {
      final adv = _scrollAdvance!;
      final vpBox = adv.viewport;
      final vpAttached = vpBox.attached;
      if (!vpAttached) {
        _scrollAdvance = null;
      } else {
        final isVert = adv.axis == Axis.vertical;
        final refBox = adv.previousBox;
        double refX = adv.originCenter.dx;
        double refY = adv.originCenter.dy;
        final refAttached = refBox.attached && refBox.hasSize;
        if (refAttached) {
          final r = MatrixUtils.transformRect(
              refBox.getTransformTo(null), Offset.zero & refBox.size);
          refX = r.center.dx;
          refY = r.center.dy;
        }
        final all = collect(tree);
        final inside = all
            .where((c) => _isDescendantOf(c.box, vpBox as RenderObject))
            .toList();
        final forwardCandidates = inside.where((c) {
          if (identical(c.box, refBox)) return false;
          if (!refAttached) return true;
          final delta =
              isVert ? c.rect.center.dy - refY : c.rect.center.dx - refX;
          return delta * adv.sign >= 5.0;
        }).toList();
        if (forwardCandidates.isNotEmpty) {
          forwardCandidates.sort((a, b) {
            final aFwd =
                ((isVert ? a.rect.center.dy - refY : a.rect.center.dx - refX) *
                        adv.sign)
                    .abs();
            final bFwd =
                ((isVert ? b.rect.center.dy - refY : b.rect.center.dx - refX) *
                        adv.sign)
                    .abs();
            final aCross = (isVert
                    ? a.rect.center.dx - adv.originCenter.dx
                    : a.rect.center.dy - adv.originCenter.dy)
                .abs();
            final bCross = (isVert
                    ? b.rect.center.dx - adv.originCenter.dx
                    : b.rect.center.dy - adv.originCenter.dy)
                .abs();
            return (aCross * 4.5 + aFwd).compareTo(bCross * 4.5 + bFwd);
          });
          _scrollAdvance = null;
          _lastScrolledViewport = null;
          select(forwardCandidates.first);
          return;
        }
        final pos = adv.position;
        final tgt = adv.targetPixels;
        if (pos != null &&
            tgt != null &&
            pos.hasContentDimensions &&
            (pos.pixels - tgt).abs() > 2.0) {
          // Keep waiting for scroll animation to expose new items instead of
          // falling back to initial() and jumping back to the top.
          return;
        }
        if (inside.isNotEmpty) {
          // Pick the candidate closest to the leading edge in scroll direction.
          inside.sort((a, b) {
            final aEdge = isVert
                ? a.rect.center.dy * adv.sign
                : a.rect.center.dx * adv.sign;
            final bEdge = isVert
                ? b.rect.center.dy * adv.sign
                : b.rect.center.dx * adv.sign;
            final edgeCmp = bEdge.compareTo(aEdge);
            if (edgeCmp != 0) return edgeCmp;
            final aCross = (isVert
                    ? a.rect.center.dx - adv.originCenter.dx
                    : a.rect.center.dy - adv.originCenter.dy)
                .abs();
            final bCross = (isVert
                    ? b.rect.center.dx - adv.originCenter.dx
                    : b.rect.center.dy - adv.originCenter.dy)
                .abs();
            return aCross.compareTo(bCross);
          });
          _scrollAdvance = null;
          _lastScrolledViewport = null;
          select(inside.first);
          return;
        }
        _scrollAdvance = null;
      }
    }
    if (_restoreTrigger && tree != null && !kbVisible) {
      _restoreTrigger = false;
      final focus = FocusManager.instance.primaryFocus;
      if (_pendingRestore == null && focus != null) {
        _pendingRestore = (
          focusId: null,
          focusNode: focus,
          anchor: anchor,
          wasTabPill: false,
        );
      }
    }
    if (_pendingRestore != null && tree != null && !kbVisible) {
      final saved = _pendingRestore!;
      final all = collect(tree);
      if (all.isNotEmpty) {
        _Target? byId;
        if (saved.focusId != null) {
          byId = all
              .where((t) =>
                  t.box is _PadBox &&
                  ((t.box as _PadBox).tile.focusId ??
                          (t.box as _PadBox).tile.key) ==
                      saved.focusId)
              .firstOrNull;
        }
        if (byId != null) {
          _pendingRestore = null;
          select(byId);
          return;
        }
        if (!PadRouteTracker.instance.isTopRouteReversing) {
          _Target? byNode;
          if (saved.focusNode != null) {
            byNode = all
                .where((t) =>
                    t.box is _PadBox &&
                    (t.box as _PadBox).tile.focusNode == saved.focusNode)
                .firstOrNull;
          }
          if (byNode != null) {
            _pendingRestore = null;
            select(byNode);
            return;
          }
          if (saved.anchor != null) {
            final pool = saved.wasTabPill
                ? all
                : all
                    .where((t) =>
                        t.box is! _PadBox ||
                        (t.box as _PadBox).tile.tabIndex == null)
                    .toList();
            final candidates = pool.isNotEmpty ? pool : all;
            candidates.sort((a, b) => (a.rect.center - saved.anchor!)
                .distanceSquared
                .compareTo((b.rect.center - saved.anchor!).distanceSquared));
            _pendingRestore = null;
            select(candidates.first);
            return;
          }
          _pendingRestore = null;
        } else {
          return;
        }
      } else {
        return;
      }
    }
    final item = selected == null ? null : target(selected!);
    if (item != null) {
      _lastScrolledViewport = null;
      select(item);
    } else if (tree != null &&
        (lastEmptyScan == null ||
            (stamp - lastEmptyScan!).inMilliseconds >= 32 ||
            !WidgetsBinding.instance.hasScheduledFrame)) {
      initial(collect(tree));
      lastEmptyScan = selected == null ? stamp : null;
    }
  }

  void initial(List<_Target> items) {
    if (items.isNotEmpty) lastEmptyScan = null;
    if (_parkedOnTopBar || _pendingRestore != null || _scrollAdvance != null) {
      return;
    }
    final scrolledVp = _lastScrolledViewport;
    _lastScrolledViewport = null;
    if (scrolledVp != null && items.isNotEmpty) {
      final inside =
          items.where((i) => _isDescendantOf(i.box, scrolledVp)).toList();
      if (inside.isNotEmpty) {
        final start = anchor ?? Offset.zero;
        inside.sort((a, b) => (a.rect.center - start)
            .distanceSquared
            .compareTo((b.rect.center - start).distanceSquared));
        select(inside.first);
        return;
      }
    }
    if (pad.console.value && (anchor == null || _forcePreferredNext)) {
      _forcePreferredNext = false;
      final preferred = items
          .where((i) => i.box is _PadBox && (i.box as _PadBox).tile.preferred)
          .firstOrNull;
      if (preferred != null) {
        select(preferred);
        return;
      }
    }
    if (items.isEmpty) {
      select(null);
      return;
    }
    final start = anchor ?? Offset.zero;
    final pool = (pad.console.value && anchor == null)
        ? items
            .where((i) =>
                i.box is! _PadBox || (i.box as _PadBox).tile.tabIndex == null)
            .toList()
        : items;
    final effective = pool.isNotEmpty ? pool : items;
    effective.sort((a, b) => (a.rect.center - start)
        .distanceSquared
        .compareTo((b.rect.center - start).distanceSquared));
    select(effective.firstOrNull);
  }

  void _resolvePendingRestoreOrInitial(RenderObject tree) {
    final saved = _pendingRestore;
    final all = collect(tree);
    if (saved != null && all.isNotEmpty) {
      _Target? byId;
      if (saved.focusId != null) {
        byId = all
            .where((t) =>
                t.box is _PadBox &&
                ((t.box as _PadBox).tile.focusId ??
                        (t.box as _PadBox).tile.key) ==
                    saved.focusId)
            .firstOrNull;
      }
      if (byId != null) {
        _pendingRestore = null;
        select(byId);
        return;
      }
      if (saved.focusNode != null) {
        final byNode = all
            .where((t) =>
                t.box is _PadBox &&
                (t.box as _PadBox).tile.focusNode == saved.focusNode)
            .firstOrNull;
        if (byNode != null) {
          _pendingRestore = null;
          select(byNode);
          return;
        }
      }
      if (saved.anchor != null) {
        all.sort((a, b) => (a.rect.center - saved.anchor!)
            .distanceSquared
            .compareTo((b.rect.center - saved.anchor!).distanceSquared));
        _pendingRestore = null;
        select(all.first);
        return;
      }
      _pendingRestore = null;
    }
    initial(all);
  }

  void _nudgeIntoViewport(_Target targetItem, Axis axis, int sign) {
    if (axis != Axis.vertical) return;
    final vp = _nearestViewport(targetItem.box, Axis.vertical);
    if (vp is! RenderViewportBase) return;
    final pos = vp.offset;
    if (pos is! ScrollPosition || !pos.hasContentDimensions) return;
    final vpRect =
        MatrixUtils.transformRect(vp.getTransformTo(null), Offset.zero & vp.size);
    const padMargin = 16.0;
    double delta = 0.0;
    if (sign > 0 && targetItem.rect.bottom > vpRect.bottom - 8.0) {
      delta = (targetItem.rect.bottom - vpRect.bottom) + padMargin;
    } else if (sign < 0 && targetItem.rect.top < vpRect.top + 8.0) {
      delta = (targetItem.rect.top - vpRect.top) - padMargin;
    }
    if (delta.abs() < 1.0) return;
    final targetPixels =
        (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if ((targetPixels - pos.pixels).abs() < 1.0) return;
    if (InteractionTheme.reduced(context)) {
      pos.jumpTo(targetPixels);
    } else {
      pos.animateTo(
        targetPixels,
        duration: const Duration(milliseconds: 140),
        curve: AppMotion.morphIn,
      );
    }
  }

  void navigate(PadCommand command) {
    if (pad.previewLocked.value) return;
    final tree = root;
    if (tree == null || tree != previousRoot) return;
    if (_parkedOnTopBar) {
      if (command == PadCommand.up || command == PadCommand.scrollUp) {
        return;
      }
      if (command == PadCommand.down ||
          command == PadCommand.left ||
          command == PadCommand.right ||
          command == PadCommand.confirm ||
          command == PadCommand.scrollDown) {
        _parkedOnTopBar = false;
        _resolvePendingRestoreOrInitial(tree);
        return;
      }
      return;
    }
    if (command == PadCommand.quickPreview) {
      final box = selected;
      if (box is _PadBox && box.attached) {
        box.tile.onQuickPreview?.call();
      }
      return;
    }
    if (_scrollAdvance != null) {
      // Allow rapid directional presses to continue scrolling smoothly instead
      // of stalling while waiting for the previous scroll animation.
      final adv = _scrollAdvance!;
      final sameAxis = (command == PadCommand.up ||
              command == PadCommand.down ||
              command == PadCommand.scrollUp ||
              command == PadCommand.scrollDown) ==
          (adv.axis == Axis.vertical);
      final reqSign = command == PadCommand.up ||
              command == PadCommand.left ||
              command == PadCommand.scrollUp
          ? -1
          : 1;
      if (sameAxis && reqSign == adv.sign && adv.position != null) {
        final pos = adv.position!;
        if (pos.hasContentDimensions) {
          final isPage = command == PadCommand.scrollUp ||
              command == PadCommand.scrollDown;
          final dist = pos.viewportDimension * (isPage ? .68 : .36);
          final base = _pendingScrollTargets.remove(pos) ??
              adv.targetPixels ??
              pos.pixels;
          final to = (base +
                  reqSign *
                      (axisDirectionIsReversed(pos.axisDirection) ? -dist : dist))
              .clamp(pos.minScrollExtent, pos.maxScrollExtent);
          _scrollAdvance = (
            viewport: adv.viewport,
            axis: adv.axis,
            sign: adv.sign,
            originCenter: adv.originCenter,
            previousBox: adv.previousBox,
            position: pos,
            targetPixels: to,
          );
          if (InteractionTheme.reduced(context)) {
            pos.jumpTo(to);
          } else {
            _pendingScrollTargets[pos] = to;
            pos
                .animateTo(
                  to,
                  duration: const Duration(milliseconds: 165),
                  curve: AppMotion.morphIn,
                )
                .whenComplete(() {
              if (_pendingScrollTargets[pos] == to) {
                _pendingScrollTargets.remove(pos);
              }
              WidgetsBinding.instance.ensureVisualUpdate();
            });
          }
          return;
        }
      }
      _scrollAdvance = null;
    }
    final item = selected == null ? null : target(selected!);
    if (item == null) {
      initial(collect(tree));
      return;
    }
    if (command == PadCommand.confirm || command == PadCommand.secondary) {
      if (command == PadCommand.confirm) {
        if (item.box is _PadBox) {
          (item.box as _PadBox).onConfirmPulse();
        }
        if (mounted && !InteractionTheme.reduced(context)) {
          _confirmCtrl.forward(from: 0.0);
        }
      }
      (command == PadCommand.confirm ? item.tap ?? item.hold : item.hold)
          ?.call();
      return;
    }
    final vertical = command != PadCommand.left && command != PadCommand.right;
    final sign = command == PadCommand.up ||
            command == PadCommand.left ||
            command == PadCommand.scrollUp
        ? -1
        : 1;
    final page =
        command == PadCommand.scrollUp || command == PadCommand.scrollDown;
    final axis = vertical ? Axis.vertical : Axis.horizontal;
    bool scroll(RenderObject node, Offset point) {
      if (node is! RenderAbstractViewport || node is! RenderBox) return false;
      final vpAxis = _viewportAxis(node);
      if (vpAxis != null && vpAxis != axis) return false;
      if (!_canScrollViewport(node, axis, sign)) return false;
      if (node is! RenderViewportBase) {
        // SingleChildScrollView keeps its offset private. Dispatch a wheel
        // event through Flutter's normal nested-scroll signal resolver.
        final delta = sign * (page ? 320.0 : 140.0);
        WidgetsBinding.instance.handlePointerEvent(PointerScrollEvent(
          viewId: View.of(context).viewId,
          position: point,
          scrollDelta: vertical ? Offset(0, delta) : Offset(delta, 0),
        ));
        _lastScrolledViewport = node;
        anchor = item.rect.center;
        _scrollAdvance = (
          viewport: node,
          axis: axis,
          sign: sign,
          originCenter: item.rect.center,
          previousBox: item.box,
          position: null,
          targetPixels: null,
        );
        selected = null;
        return true;
      }
      final position = node.offset;
      if (position is! ScrollPosition ||
          !position.hasContentDimensions ||
          position.axis != axis) {
        return false;
      }
      final distance = position.viewportDimension * (page ? .68 : .36);
      final basePixels = _pendingScrollTargets.remove(position) ?? position.pixels;
      final clampedBase =
          basePixels.clamp(position.minScrollExtent, position.maxScrollExtent);
      final to = (clampedBase +
              sign *
                  (axisDirectionIsReversed(position.axisDirection)
                      ? -distance
                      : distance))
          .clamp(position.minScrollExtent, position.maxScrollExtent);
      if ((to - clampedBase).abs() < 0.5 && (to - position.pixels).abs() < 0.5) {
        return false;
      }
      final reduced = InteractionTheme.reduced(context);
      if (reduced) {
        position.jumpTo(to);
      } else {
        _pendingScrollTargets[position] = to;
        position
            .animateTo(
              to,
              duration: const Duration(milliseconds: 165),
              curve: AppMotion.morphIn,
            )
            .whenComplete(() {
          if (_pendingScrollTargets[position] == to) {
            _pendingScrollTargets.remove(position);
          }
          WidgetsBinding.instance.ensureVisualUpdate();
        });
      }
      _lastScrolledViewport = node;
      anchor = item.rect.center;
      _scrollAdvance = (
        viewport: node,
        axis: axis,
        sign: sign,
        originCenter: item.rect.center,
        previousBox: item.box,
        position: position,
        targetPixels: to,
      );
      selected = null;
      return true;
    }

    if (!page) {
      final allCandidates = collect(tree);
      _Target? pickBest(Iterable<_Target> candidates,
          {required bool horizontalClamp}) {
        if (!vertical) {
          final sameRow = <_Target>[];
          final offRow = <_Target>[];
          for (final candidate in candidates) {
            final delta = candidate.rect.center - item.rect.center;
            final forward = delta.dx * sign;
            final cross = delta.dy.abs();
            if (forward < 5 || candidate.rect.contains(item.rect.center)) {
              continue;
            }
            final overlapY = math.min(item.rect.bottom, candidate.rect.bottom) -
                math.max(item.rect.top, candidate.rect.top);
            final minH = math.min(item.rect.height, candidate.rect.height);
            final isSameRow = overlapY > math.min(8.0, minH * 0.25) ||
                cross <= minH * 0.45;
            if (isSameRow) {
              sameRow.add(candidate);
            } else if (!horizontalClamp ||
                cross <=
                    math.max(item.rect.height, candidate.rect.height) * 1.5) {
              offRow.add(candidate);
            }
          }
          final pool = sameRow.isNotEmpty ? sameRow : offRow;
          _Target? best;
          var score = double.infinity;
          for (final candidate in pool) {
            final delta = candidate.rect.center - item.rect.center;
            final forward = delta.dx * sign;
            final cross = delta.dy.abs();
            final gap = math.max(0.0, cross - candidate.rect.height / 2);
            final cost = sameRow.isNotEmpty
                ? forward + .4 * cross
                : forward + .4 * cross + 3 * gap;
            if (cost < score) {
              best = candidate;
              score = cost;
            }
          }
          return best;
        }
        _Target? best;
        var score = double.infinity;
        for (final candidate in candidates) {
          final delta = candidate.rect.center - item.rect.center;
          final forward = delta.dy * sign;
          final cross = delta.dx.abs();
          if (forward < 5 || candidate.rect.contains(item.rect.center)) continue;
          final gap = math.max(0.0, cross - candidate.rect.width / 2);
          // Keep a grid lane when moving through the console library.
          final lane = pad.console.value &&
              item.box is _PadBox &&
              candidate.box is _PadBox;
          final cost = forward + .4 * cross + (lane ? 7 : 3) * gap;
          if (cost < score) {
            best = candidate;
            score = cost;
          }
        }
        return best;
      }

      final vp = _nearestViewport(item.box, axis);
      if (vp != null) {
        final inside = pickBest(
          allCandidates.where((c) => _isDescendantOf(c.box, vp)),
          horizontalClamp: !vertical,
        );
        if (inside != null) {
          select(inside);
          _nudgeIntoViewport(inside, axis, sign);
          return;
        }
        if (scroll(vp, item.rect.center)) return;
      }

      final outside = pickBest(allCandidates, horizontalClamp: !vertical);
      if (outside != null) {
        select(outside);
        return;
      }
    }
    // Fall back to a visible scrollable when the toolbar has focus.
    for (var node = item.box.parent; node != null; node = node.parent) {
      if (scroll(node, item.rect.center)) return;
    }
    if (page && !pad.keyboardVisible.value) {
      final targets = collect(tree)
        ..sort((a, b) =>
            b.rect.size.longestSide.compareTo(a.rect.size.longestSide));
      for (final t in targets) {
        for (var node = t.box.parent; node != null; node = node.parent) {
          if (scroll(node, t.rect.center)) return;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rect = ring;
    if (rect == null || pad.previewLocked.value) {
      _syncBreathing(false);
      return const SizedBox.expand();
    }
    final scheme = Theme.of(context).colorScheme;
    final color = scheme.primary;
    final isConsole = pad.console.value;
    final reduced = InteractionTheme.reduced(context);
    final inflate = isConsole ? 5.0 : 3.0;
    final fallbackOuter = rect.inflate(inflate);
    final fallbackRadius = _ringRadius >= 900
        ? fallbackOuter.shortestSide / 2
        : _ringRadius + inflate;
    final hiddenByModal =
        pad.modalCommands.value != null && !pad.keyboardVisible.value;
    _syncBreathing(_allowBreathing && !reduced && !hiddenByModal);

    final stack = AnimatedBuilder(
      animation: Listenable.merge([_springCtrl, _breathCtrl, _confirmCtrl]),
      builder: (context, _) {
        final baseOuter = _currentSpringRect() ?? fallbackOuter;
        final confirmT = _confirmCtrl.isAnimating || _confirmCtrl.value > 0
            ? math.sin(_confirmCtrl.value * math.pi)
            : 0.0;
        final outerRect =
            confirmT > 0 ? baseOuter.deflate(1.6 * confirmT) : baseOuter;
        final outerRadius = _toRect != null
            ? (_fromRadius + (_toRadius - _fromRadius) * _springCtrl.value)
                .clamp(0.0, 9999.0)
            : fallbackRadius;
        final innerRadius = math.max(0.0, outerRadius - 2.8);
        final pulse = _allowBreathing && !reduced
            ? Curves.easeInOutSine.transform(_breathCtrl.value)
            : 0.0;
        final brightBoost = (pulse * 0.12 + confirmT * 0.35).clamp(0.0, 0.55);
        final outerBorderColor = Color.lerp(
          color,
          Colors.white,
          isConsole ? brightBoost : confirmT * 0.3,
        )!;
        final glowAlpha = isConsole
            ? (0.28 + 0.18 * pulse + 0.22 * confirmT).clamp(0.0, 0.72)
            : (0.22 + 0.14 * pulse + 0.18 * confirmT).clamp(0.0, 0.65);
        final glowBlur = isConsole
            ? (12.0 + 6.0 * pulse + 5.0 * confirmT)
            : (8.0 + 4.0 * pulse + 3.0 * confirmT);
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final innerGapColor = isConsole
            ? (isDark
                ? Colors.black.withValues(alpha: 0.55)
                : scheme.surface.withValues(alpha: 0.94))
            : scheme.surface.withValues(alpha: 0.9);
        final ringBox = DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(
              color: outerBorderColor,
              width: isConsole ? 2.8 : 3.0,
            ),
            borderRadius: BorderRadius.circular(outerRadius),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: (glowAlpha * 1.05).clamp(0.0, 0.78)),
                blurRadius: 5.0 + 2.0 * pulse + 2.0 * confirmT,
                spreadRadius: 0.2 + 0.4 * confirmT,
                blurStyle: BlurStyle.outer,
              ),
              BoxShadow(
                color: color.withValues(alpha: glowAlpha * 0.78),
                blurRadius: glowBlur,
                spreadRadius: 0.6 + 0.9 * pulse + 1.0 * confirmT,
                blurStyle: BlurStyle.outer,
              ),
            ],
          ),
          child: isConsole
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: innerGapColor,
                      width: 1.5,
                    ),
                    borderRadius: BorderRadius.circular(innerRadius),
                  ),
                )
              : null,
        );
        return Stack(children: [
          AnimatedPositioned.fromRect(
            duration: Duration.zero,
            curve: Curves.linear,
            rect: outerRect,
            child: ringBox,
          ),
        ]);
      },
    );
    Rect? effectiveClip;
    if (_clipRect != null) {
      final overlayBox = context.findRenderObject();
      final screenRect = overlayBox is RenderBox && overlayBox.hasSize
          ? (Offset.zero & overlayBox.size)
          : Offset.zero &
              (View.of(context).physicalSize /
                  View.of(context).devicePixelRatio);
      effectiveClip = _clipRect!.inflate(inflate + 1.0).intersect(screenRect);
    }
    return IgnorePointer(
      child: ValueListenableBuilder(
        valueListenable: pad.modalCommands,
        builder: (context, modal, child) {
          final isHidden = modal != null && !pad.keyboardVisible.value;
          if (isHidden) _syncBreathing(false);
          return Offstage(
            offstage: isHidden,
            child: child,
          );
        },
        child: PadFade(
          child: effectiveClip == null
              ? stack
              : ClipRect(clipper: _ClipBounds(effectiveClip), child: stack),
        ),
      ),
    );
  }
}

class _ClipBounds extends CustomClipper<Rect> {
  const _ClipBounds(this.bounds);
  final Rect bounds;
  @override
  Rect getClip(Size size) => bounds;
  @override
  bool shouldReclip(_ClipBounds old) => old.bounds != bounds;
}

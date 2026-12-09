import 'package:flutter/gestures.dart'
    show
        DragStartDetails,
        GestureDisposition,
        HorizontalDragGestureRecognizer,
        OneSequenceGestureRecognizer,
        PointerCancelEvent,
        PointerDeviceKind,
        PointerDownEvent,
        PointerEvent,
        PointerExitEvent,
        PointerHoverEvent,
        PointerMoveEvent,
        PointerScrollEvent,
        PointerSignalEvent,
        PointerUpEvent,
        VerticalDragGestureRecognizer;
import 'package:flutter/material.dart' hide Element;
import 'package:flutter/scheduler.dart'
    show SchedulerBinding, SchedulerPhase, Ticker;

import '../src/interaction/interaction_id.dart';
import '../src/render/chart_layer.dart';
import '../src/render/element.dart';
import '../src/render/painter.dart';
import '../src/render/scene.dart';

/// One element tap event.
///
/// [element] is the **deepest** element hit (e.g. one bar, not the whole layer group),
/// and [localPosition] is the tap point relative to the chart's top-left corner.
class ChartEvent {
  const ChartEvent({required this.element, required this.localPosition});

  /// The element that was tapped.
  final Element element;

  /// Tap point, in chart-local coordinates (excluding the device pixel ratio).
  final Offset localPosition;
}

/// One pointer event (hover / press / drag / release / wheel).
///
/// [element] is the **deepest** element hit, or null on a miss; [interactionId] is the nearest valid id found up the parent chain
/// (see [resolveInteractionId]). [localPosition] is always in
/// chart-local coordinates, valid even when [element] is null.
class ChartPointerEvent {
  const ChartPointerEvent({
    required this.localPosition,
    this.element,
    this.interactionId,
    this.isExit = false,
    this.kind,
  });

  /// Pointer position, in chart-local coordinates (excluding the device pixel ratio).
  final Offset localPosition;

  /// Pointer device kind (mouse / touch / stylus / ...); synthesized exit events are `null`.
  ///
  /// A desktop mouse down must not clear emphasis; a touch / stylus press first dismisses the highlight.
  final PointerDeviceKind? kind;

  /// Deepest element hit; null over blank space.
  final Element? element;

  /// Hit interaction id (e.g. `series:0:item:3` / `legend:0`); null when there is no id.
  final String? interactionId;

  /// Whether this is the closing event for "pointer left the chart".
  ///
  /// [ChartView] re-emits a hover event on `MouseRegion.onExit`: the position reuses the last
  /// hover point, `element` / `interactionId` are both null, and this field is `true`.
  /// Callers use it to tell "resting on blank plot area" from "already left the chart": every other field of the two events
  /// is identical, so position alone cannot distinguish them.
  final bool isExit;
}

/// Chart widget: owns layout size, per-frame driving, and gestures; painting is delegated to [ChartScene].
///
/// The three layers (background → series → foreground) each live in their own [RepaintBoundary],
/// so an animation only repaints the layer it dirties.
///
/// **The scene belongs to the caller**: `ChartView` never calls [ChartScene.dispose] on the scene passed in;
/// it only stops and disposes its own `Ticker` and stops feeding frames to the scene.
class ChartView extends StatefulWidget {
  const ChartView({
    super.key,
    required this.scene,
    this.onElementTap,
    this.onElementTapAt,
    this.onPointerHover,
    this.onPointerDown,
    this.onPointerMove,
    this.onPointerUp,
    this.onPointerSignal,
    this.onPointerCancel,
    this.claimHorizontalDrag,
    this.claimVerticalDrag,
  });

  /// The scene being rendered, held and disposed by the caller.
  final ChartScene scene;

  /// Callback when the deepest element is hit; not fired over blank space.
  ///
  /// It gives only the element, not the position: distinguishing data items inside a batched element needs the position, so new code
  /// should use [onElementTapAt]. Both may be passed at once; both fire.
  final ValueChanged<Element>? onElementTap;

  /// Position-aware callback when the deepest element is hit; not fired over blank space.
  ///
  /// [localPosition] is the tap point relative to the chart's top-left corner, and can be passed directly to
  /// `resolveInteractionId(element, localPosition)` to get the data-item-level id.
  final void Function(Element element, Offset localPosition)? onElementTapAt;

  /// Mouse hover callback (including blank space, where `element` and `interactionId` are both null).
  ///
  /// It also fires once when the pointer leaves the chart, carrying the last hover position,
  /// `element: null, interactionId: null`, and `isExit: true`.
  final ValueChanged<ChartPointerEvent>? onPointerHover;

  /// Pointer down callback.
  final ValueChanged<ChartPointerEvent>? onPointerDown;

  /// Pointer move callback; press-and-drag also goes through this path.
  final ValueChanged<ChartPointerEvent>? onPointerMove;

  /// Pointer up callback.
  final ValueChanged<ChartPointerEvent>? onPointerUp;

  /// Wheel / trackpad scroll callback; [delta] is the raw `scrollDelta`.
  ///
  /// Other pointer signals (e.g. pinch) do not fire it.
  final void Function(ChartPointerEvent event, Offset delta)? onPointerSignal;

  /// The pointer was cancelled by the system / a parent scroll container (e.g. a ListView stealing the gesture).
  ///
  /// Callers should end any in-progress drag; no up event will arrive.
  final VoidCallback? onPointerCancel;

  /// Whether "in-plot drags" such as inside zoom take part in the gesture arena.
  ///
  /// When it returns `true`, a horizontal drag recognizer is used: horizontal drags win the gesture from the parent `ListView`,
  /// while vertical drags still go to page scrolling. The hit areas of explicit controls such as sliders / visualMaps
  /// are judged by [ChartView] itself; pressing one claims the gesture exclusively without going through this callback.
  final bool Function(ChartPointerEvent event)? claimHorizontalDrag;

  /// Whether inside y-axis zoom takes part in the vertical drag gesture arena.
  ///
  /// When it returns `true`, a vertical drag recognizer is used: during y-axis inside zoom / pan, vertical drags
  /// are owned by the chart and the page does not scroll. For x-only inside, leave this callback unset to keep the
  /// existing "vertical drags go to page scrolling" behavior.
  final bool Function(ChartPointerEvent event)? claimVerticalDrag;

  @override
  State<ChartView> createState() => _ChartViewState();
}

class _ChartViewState extends State<ChartView>
    with SingleTickerProviderStateMixin {
  /// Paint order, bottom to top, matching [ChartScene].
  static const List<ChartLayer> _paintOrder = <ChartLayer>[
    ChartLayer.background,
    ChartLayer.series,
    ChartLayer.foreground,
  ];

  late final Ticker _ticker;

  /// Previous frame's timestamp, used to compute `dt` for [ChartScene.advance].
  Duration _lastTick = Duration.zero;

  /// Last size / device pixel ratio fed to the scene, so every build does not trigger a full-frame repaint.
  Size? _lastSize;
  double? _lastDevicePixelRatio;

  /// Whether an end-of-frame ticker sync has already been scheduled, to avoid double scheduling.
  bool _syncScheduled = false;

  /// Whether a size is currently being fed to the scene (a `resize` notification it triggered itself needs no rebuild).
  bool _applyingSize = false;

  /// Whether end-of-frame scene-change handling has already been scheduled (`setState` cannot run in place during build / layout).
  bool _sceneChangeScheduled = false;

  /// Last hovered local position; when leaving the chart, hover(null) is called once with it.
  Offset _lastHoverPosition = Offset.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    // The scene is a ChangeNotifier: after swapping a layer root / registering an animation outside build, it must repaint and resume frames immediately.
    widget.scene.addListener(_onSceneChanged);
    // The caller may have registered animations before mounting; whether to start is decided at end of frame from the scene state.
    _scheduleTickerSync();
  }

  @override
  void didUpdateWidget(covariant ChartView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.scene, widget.scene)) {
      // Scene swap: fully detach from the old scene (listener + frame feeding), invalidate the size cache, and re-measure on the next frame.
      oldWidget.scene.removeListener(_onSceneChanged);
      widget.scene.addListener(_onSceneChanged);
      _stopTicker();
      _lastSize = null;
      _lastDevicePixelRatio = null;
      _scheduleTickerSync();
    }
  }

  @override
  void dispose() {
    // Only stops and releases its own Ticker and removes its own listener; the scene belongs to the caller and is not disposed here.
    widget.scene.removeListener(_onSceneChanged);
    _ticker
      ..stop()
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final devicePixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    _scheduleTickerSync();
    return LayoutBuilder(
      builder: (context, constraints) {
        _applySize(constraints.biggest, devicePixelRatio);
        return RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            _ImmediateClaimRecognizer:
                GestureRecognizerFactoryWithHandlers<_ImmediateClaimRecognizer>(
              () => _ImmediateClaimRecognizer(_shouldClaimImmediate),
              (_ImmediateClaimRecognizer instance) {
                instance.shouldClaim = _shouldClaimImmediate;
              },
            ),
            _GatedHorizontalDragRecognizer:
                GestureRecognizerFactoryWithHandlers<
                    _GatedHorizontalDragRecognizer>(
              () => _GatedHorizontalDragRecognizer(_shouldClaimHorizontal),
              (_GatedHorizontalDragRecognizer instance) {
                instance.shouldClaim = _shouldClaimHorizontal;
              },
            ),
            _GatedVerticalDragRecognizer: GestureRecognizerFactoryWithHandlers<
                _GatedVerticalDragRecognizer>(
              () => _GatedVerticalDragRecognizer(_shouldClaimVertical),
              (_GatedVerticalDragRecognizer instance) {
                instance.shouldClaim = _shouldClaimVertical;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: _handleTapUp,
            child: MouseRegion(
              onHover: _handleHover,
              onExit: _handleExit,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _handlePointerDown,
                onPointerMove: _handlePointerMove,
                onPointerUp: _handlePointerUp,
                onPointerSignal: _handlePointerSignal,
                onPointerCancel: _handlePointerCancel,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    for (final layer in _paintOrder)
                      RepaintBoundary(
                        child: CustomPaint(
                          painter:
                              ChartPainter(scene: widget.scene, layer: layer),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Explicit controls such as sliders / visualMaps: pressing one claims the gesture, and the page does not scroll along.
  bool _shouldClaimImmediate(PointerDownEvent event) {
    final point = event.localPosition;
    final id = resolveInteractionId(widget.scene.hitTest(point), point);
    if (id == null) return false;
    return id.startsWith('dataZoom') || id.startsWith('visualMap');
  }

  /// Inside zoom: claims only horizontal drags, leaving vertical drags to page scrolling.
  bool _shouldClaimHorizontal(PointerDownEvent event) {
    final claim = widget.claimHorizontalDrag;
    if (claim == null) return false;
    return claim(_pointerEventAt(event.localPosition, kind: event.kind));
  }

  /// Y-axis inside zoom: claims vertical drags, so the page does not scroll while dragging to zoom.
  bool _shouldClaimVertical(PointerDownEvent event) {
    final claim = widget.claimVerticalDrag;
    if (claim == null) return false;
    return claim(_pointerEventAt(event.localPosition, kind: event.kind));
  }

  /// Syncs the layout size to the scene.
  ///
  /// Calls [ChartScene.resize] only when the size or device pixel ratio changed: it marks all three layers for
  /// full-frame repaint, and calling it blindly every frame would keep dirty regions permanently dirty and repaint everything each frame.
  /// Skips feeding when constraints are unbounded (the scene keeps its old size; `paintLayer` skips non-positive sizes outright).
  ///
  /// Swallows scene change notifications while feeding a size: this frame is responsible for the repaint, so no extra frame needs scheduling.
  void _applySize(Size size, double devicePixelRatio) {
    if (!size.width.isFinite || !size.height.isFinite) return;
    if (size == _lastSize && devicePixelRatio == _lastDevicePixelRatio) return;
    _lastSize = size;
    _lastDevicePixelRatio = devicePixelRatio;
    _applyingSize = true;
    try {
      widget.scene.resize(size, devicePixelRatio);
    } finally {
      _applyingSize = false;
    }
  }

  /// The scene changed outside build: repaint, and resume the Ticker when needed.
  ///
  /// When a notification arrives mid-frame (build / layout / paint), calling `setState` in place throws,
  /// so it is handled uniformly at end of frame instead.
  void _onSceneChanged() {
    if (!mounted || _applyingSize) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      if (_sceneChangeScheduled) return;
      _sceneChangeScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _sceneChangeScheduled = false;
        if (!mounted) return;
        setState(() {});
        _syncTicker();
      });
      return;
    }
    setState(() {});
    // The ticker may still be stopped when an animation was just registered inside a tap callback.
    _scheduleTickerSync();
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    widget.onPointerCancel?.call();
  }

  /// Hit-tests and calls back the deepest element hit; no callback on a miss.
  ///
  /// The old [ChartView.onElementTap] and the new [ChartView.onElementTapAt] do not replace each other:
  /// when both are passed, both fire, and the position-aware version additionally carries the tap position.
  void _handleTapUp(TapUpDetails details) {
    final event = _eventAt(details.localPosition);
    if (event == null) return;
    widget.onElementTap?.call(event.element);
    widget.onElementTapAt?.call(event.element, event.localPosition);
  }

  ChartEvent? _eventAt(Offset localPosition) {
    final element = widget.scene.hitTest(localPosition);
    if (element == null) return null;
    return ChartEvent(element: element, localPosition: localPosition);
  }

  /// Hit-tests by local position and assembles one generic pointer event; over blank space, `element` / id are null.
  ChartPointerEvent _pointerEventAt(
    Offset localPosition, {
    PointerDeviceKind? kind,
  }) {
    final element = widget.scene.hitTest(localPosition);
    return ChartPointerEvent(
      localPosition: localPosition,
      element: element,
      interactionId: resolveInteractionId(element, localPosition),
      kind: kind,
    );
  }

  void _handleHover(PointerHoverEvent event) {
    _lastHoverPosition = event.localPosition;
    widget.onPointerHover?.call(
      _pointerEventAt(event.localPosition, kind: event.kind),
    );
  }

  /// Pointer left the chart: re-emits a "no hit" at the last hover position so tooltips and the like can dismiss.
  ///
  /// Clears the position after emitting, so a later exit without a hover does not reuse stale coordinates.
  void _handleExit(PointerExitEvent event) {
    final position = _lastHoverPosition;
    _lastHoverPosition = Offset.zero;
    widget.onPointerHover?.call(ChartPointerEvent(
      localPosition: position,
      isExit: true,
    ));
  }

  void _handlePointerDown(PointerDownEvent event) {
    widget.onPointerDown?.call(
      _pointerEventAt(event.localPosition, kind: event.kind),
    );
  }

  void _handlePointerMove(PointerMoveEvent event) {
    widget.onPointerMove?.call(
      _pointerEventAt(event.localPosition, kind: event.kind),
    );
  }

  void _handlePointerUp(PointerUpEvent event) {
    widget.onPointerUp?.call(
      _pointerEventAt(event.localPosition, kind: event.kind),
    );
  }

  /// Only forwards wheel scrolling to the callback; pinch and other signals are ignored.
  void _handlePointerSignal(PointerSignalEvent event) {
    final callback = widget.onPointerSignal;
    if (callback == null || event is! PointerScrollEvent) return;
    callback(
      _pointerEventAt(event.localPosition, kind: event.kind),
      event.scrollDelta,
    );
  }

  /// Each frame: advances scene animations, converges changes into dirty regions, then rebuilds the painters.
  void _onTick(Duration elapsed) {
    final dtMs = (elapsed - _lastTick).inMicroseconds /
        Duration.microsecondsPerMillisecond;
    _lastTick = elapsed;
    final stillAnimating = widget.scene.advance(dtMs);
    if (!mounted) return;
    // Only rebuilds when a layer was actually dirtied, avoiding no-op setState calls.
    if (_hasDirtyLayer()) setState(() {});
    if (!stillAnimating) _stopTicker();
  }

  bool _hasDirtyLayer() {
    for (final layer in _paintOrder) {
      final dirty = widget.scene.dirtyOf(layer);
      if (dirty.needsFullRepaint || !dirty.isEmpty) return true;
    }
    return false;
  }

  /// Runs the Ticker while the scene has animations and stops it when idle, so frames are not burned for nothing.
  void _syncTicker() {
    if (!mounted) return;
    if (widget.scene.animations.isIdle) {
      if (_ticker.isActive) _stopTicker();
      return;
    }
    if (_ticker.isActive) return;
    _lastTick = Duration.zero;
    _ticker.start();
  }

  void _stopTicker() {
    if (_ticker.isActive) _ticker.stop();
    _lastTick = Duration.zero;
  }

  /// Syncs the Ticker at end of frame: scheduling never starts during build, so no frame is requested mid-layout.
  void _scheduleTickerSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      _syncTicker();
    });
  }
}

/// "Claim on press" recognizer for explicit controls (sliders / visualMaps).
///
/// Only responsible for winning the gesture arena; the actual drag is still driven by [Listener]'s raw pointer events,
/// so a parent `ListView` cannot steal a slider / visualMap gesture during a vertical drag.
class _ImmediateClaimRecognizer extends OneSequenceGestureRecognizer {
  _ImmediateClaimRecognizer(this.shouldClaim);

  bool Function(PointerDownEvent event)? shouldClaim;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (shouldClaim?.call(event) != true) {
      resolve(GestureDisposition.rejected);
      return;
    }
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'chart immediate claim';
}

/// "Claim horizontal only" recognizer for inside zoom: vertical drags are left to parent scrolling.
class _GatedHorizontalDragRecognizer extends HorizontalDragGestureRecognizer {
  _GatedHorizontalDragRecognizer(this.shouldClaim) {
    // DragGestureRecognizer.isPointerAllowed rejects outright when all callbacks are null;
    // this recognizer only competes for the arena and never consumes drag callbacks, so it attaches an empty onStart.
    onStart = (DragStartDetails details) {};
  }

  bool Function(PointerDownEvent event)? shouldClaim;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (shouldClaim?.call(event) != true) {
      resolve(GestureDisposition.rejected);
      return;
    }
    super.addAllowedPointer(event);
  }
}

/// "Claim vertical only" recognizer for y-axis inside zoom: horizontal drags are left to the parent / the x recognizer.
class _GatedVerticalDragRecognizer extends VerticalDragGestureRecognizer {
  _GatedVerticalDragRecognizer(this.shouldClaim) {
    onStart = (DragStartDetails details) {};
  }

  bool Function(PointerDownEvent event)? shouldClaim;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (shouldClaim?.call(event) != true) {
      resolve(GestureDisposition.rejected);
      return;
    }
    super.addAllowedPointer(event);
  }
}

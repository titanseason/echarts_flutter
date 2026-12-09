import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';

import '../src/animation/animator.dart';
import '../src/animation/tween.dart' show DoubleTween;
import '../src/chart/chart_builder.dart';
import '../src/chart/chart_error.dart';
import '../src/chart/chart_model.dart';
import '../src/chart/visual_map.dart'
    show kVisualMapDefaultMax, kVisualMapDefaultMin;
import '../src/interaction/data_zoom_inside.dart';
import '../src/interaction/data_zoom_model.dart'
    show dataZoomValuePercentWindow, dataZoomYValuePercentWindow;
import '../src/interaction/emphasis.dart';
import '../src/interaction/data_zoom_slider.dart';
import '../src/interaction/data_zoom_target.dart';
import '../src/interaction/interaction_id.dart';
import '../src/interaction/interaction_overlay.dart';
import '../src/interaction/interaction_state.dart';
import '../src/interaction/legend_component.dart';
import '../src/interaction/visual_map_component.dart';
import '../src/render/chart_layer.dart';
import '../src/render/element.dart' as render show Element;
import '../src/render/scene.dart';
import '../src/text/text_measurer.dart';
import '../src/theme/theme_model.dart';
import '../src/theme/theme_resolver.dart';
import 'chart_view.dart';

/// A widget that renders a chart from a single option line: `ChartModel` + `ChartBuilder` + `ChartView`.
///
/// ```dart
/// SizedBox(
///   height: 260,
///   child: EChartsChart(option: <String, dynamic>{
///     'xAxis': <String, dynamic>{'type': 'category', 'data': <String>['Mon', 'Tue']},
///     'yAxis': <String, dynamic>{'type': 'value'},
///     'series': <Map<String, dynamic>>[
///       <String, dynamic>{'type': 'line', 'data': <int>[120, 200]},
///     ],
///   }),
/// )
/// ```
///
/// **Responsibility boundary**: this class is only the assembly layer + interaction-state owner — it parses the option, calls
/// [ChartBuilder.buildInto] with the size, hands the [ChartScene] to [ChartView], and routes pointer events into
/// either "transient tooltip" or "persistent-state rebuild". All layout / coordinate / series semantics stay in
/// SP3's `ChartModel` / `ChartBuilder`; the widget layer duplicates no rendering logic.
///
/// **Interaction (SP4 / SP5)**
/// - hover tooltip: only updates the foreground tooltip overlay, without rebuilding background /
///   series;
/// - hover emphasis: rebuilds only the **series layer** when the target changes (background / axes /
///   components / overlay untouched); movement within the same target returns directly;
/// - tapping a legend: full rebuild after toggling [ChartInteractionState.hiddenSeries];
/// - dragging a dataZoom slider / wheeling inside zoom / dragging a visualMap handle: after updating
///   [ChartInteractionState], full rebuild (axis ranges may change); inside supports both x /
///   y directions, while sliders still drive only the x window;
/// - y-only dataZoom in the option: seeds the initial y window and drives the y-axis inside wheel /
///   drag (value / time / log and category); when both x and y are bound, both directions zoom /
///   pan together (matching ECharts' behavior where two inside components share one roam controller);
/// - tap (no drag): shows an item / axis tooltip at the tap position (touch devices have no hover);
/// - option change: persistent interaction state resets to the option's initial values; when only the theme changes, persistent state is kept
///   and elements are rebuilt for the new theme only.
///
/// **Size**: constraints come from an internal [LayoutBuilder]; the chart is built immediately when constraints are bounded, and not built when
/// unbounded (e.g. inside a scrollable column without a `SizedBox`) — the canvas stays blank, so provide a height yourself.
///
/// **Fatal errors: caught and handed to [errorBuilder]; by default they degrade to an empty chart**
/// - invalid option (e.g. series is not an array, `type` missing), unsupported series type
///   ([UnsupportedSeriesException]), or beyond the SP3 single-axis scope
///   (`ChartBuilder`'s `UnsupportedError`) are all caught by this class and **never thrown into the widget
///   tree** — one bad option must not blank the whole page.
/// - Caught exceptions are classified into [EChartsErrorKind]: `UnsupportedSeriesException` /
///   `UnsupportedError` → [EChartsErrorKind.unsupported];
///   `ArgumentError` / `FormatException` → [EChartsErrorKind.invalidOption];
///   anything else → [EChartsErrorKind.buildFailure]. Messages carry the "option parse failed" /
///   "chart build failed" context plus the original exception text.
/// - When [errorBuilder] is set, its return value replaces the canvas (still inside the themed background and the parent's size
///   constraints); when unset, the chart stays empty. Option / theme / locale updates clear the old error
///   and retry the build.
/// - **Property-level** unsupported features still degrade to ignore / fallback: they never reach here and never throw. Only
///   "the whole chart cannot be built" produces an [EChartsChartError].
/// - If upper layers need strict exceptions earlier, call [ChartModel.parse] themselves before passing the option in;
///   it still uses the strict "unknown series throws" policy.
///
/// **Lifecycle**: this class **exclusively owns** the [ChartScene] and releases it in `dispose` ([ChartView] never
/// disposes an external scene; see its docs).
///
/// **Refresh**: options are compared by **recursive content** (Map / List / primitives); a new
/// `Map` instance with identical content does not repaint and does not reset persistent interaction state; only content changes count as a new chart definition.
/// Updating the same `Map` instance in place and expecting a repaint is still unsupported — to update, pass a new
/// `Map` (any content difference is enough).
class EChartsChart extends StatefulWidget {
  /// Creates a chart.
  ///
  /// [option] is the ECharts option subset (see `SUPPORT.md`).
  /// [theme] defaults to light; switching themes rebuilds the whole element tree (colors are baked into elements at build time).
  /// [locale] controls time-axis month / weekday names and tooltip time text; the default is English
  /// (matching ECharts `DEFAULT_LOCALE = EN`). This widget does not read
  /// `BuildContext` on its own; to follow the system / app language, the caller passes it explicitly:
  /// `Localizations.maybeLocaleOf(context) ?? const Locale('en')`.
  /// Once [errorBuilder] is set, fatal build errors render as custom UI; by default the chart stays empty.
  const EChartsChart({
    super.key,
    required this.option,
    this.theme = ThemeModel.light,
    this.locale = const Locale('en'),
    this.errorBuilder,
  });

  /// The ECharts option subset.
  final Map<String, dynamic> option;

  /// Theme; only static switching is supported, with no color transition animation.
  final ThemeModel theme;

  /// Chart language; locales starting with `zh` show Chinese month / weekday names, all others English.
  final Locale locale;

  /// Fallback UI for fatal build errors.
  ///
  /// When `null` (the default), behavior matches the old version: a bad option renders an empty chart without throwing.
  /// When non-`null`, whenever the current build is in an error state (option parse failed or
  /// [ChartBuilder.buildInto] threw), it replaces the canvas; the returned widget sits inside the
  /// chart theme's background [ColoredBox] and reuses the parent's size constraints.
  ///
  /// Only handles fatal "the whole chart cannot be built" errors; property-level unsupported features still degrade to ignore / fallback.
  final EChartsErrorBuilder? errorBuilder;

  @override
  State<EChartsChart> createState() => _EChartsChartState();
}

/// The drag target currently held; [none] means no drag.
enum _DragMode {
  none,
  dataZoomStartHandle,
  dataZoomEndHandle,
  dataZoomWindow,
  visualMinHandle,
  visualMaxHandle,
  insidePan,
}

/// The visualMap component hit: declared index + handle (`null` = the whole color band).
class _VisualMapHit {
  const _VisualMapHit(this.componentIndex, this.handle);

  final int componentIndex;

  /// `'min'` / `'max'` / `null` (the band itself).
  final String? handle;
}

class _EChartsChartState extends State<EChartsChart> {
  late final ChartScene _scene;
  late final TextMeasurer _measurer;

  /// Overlay controller for tooltip / axisPointer; rebuilt on theme switch.
  late InteractionOverlay _overlay;

  /// Builder for the current option; `null` when option parsing fails (renders an empty chart).
  ChartBuilder? _builder;

  /// The latest fatal build error; cleared after a successful build.
  ///
  /// Set only when the "option parse failed" or "[ChartBuilder.buildInto] threw";
  /// [EChartsChart.errorBuilder] decides whether to render the fallback UI.
  EChartsChartError? _error;

  /// Persistent interaction state: legend visibility / dataZoom ranges / visualMap value ranges.
  ///
  /// This State is its only owner; the builder is read-only, and after a state change, a new
  /// [ChartBuilder] is constructed with the new state and rebuilt fully (tech spec §2).
  ChartInteractionState _state = const ChartInteractionState();

  /// Size of the latest successful / attempted build, used to skip duplicate layouts.
  Size? _lastSize;

  /// The model or theme changed but has not been rebuilt yet; the next layout must rebuild, ignoring the size cache.
  bool _needsRebuild = false;

  /// Emphasis target actually used by the current series layer (the old target is kept during exit animation).
  EmphasisTarget? _emphasisTarget;

  /// Logical target: the animation endpoint. `null` during exit animation.
  EmphasisTarget? _emphasisDesired;

  /// Progress actually reached by the current series layer (`0..1`).
  ///
  /// Target switches / exits restart timing from mid-flight, avoiding jumps from 1 or 0.
  double _emphasisProgress = 1;

  /// Consecutive partial-rebuild failure count; at the threshold, the animation is dropped and the state falls back to the plain final state.
  int _emphasisFrameFailures = 0;

  /// Local position of the latest hover; `null` after leaving the chart.
  ///
  /// After a size change, hit-testing reruns from it to avoid a stale emphasis target from the old geometry.
  Offset? _lastHoverPosition;

  /// The emphasis animation currently advancing; at most one at a time.
  Animator? _emphasisAnimator;

  /// Current drag target and the position / state at press time; all `null` / [none] when not dragging.
  ///
  /// Displacement is always computed from the press point (`dx = current - start`), never accumulated frame by frame: per-frame
  /// accumulation drifts when events are lost or rebuilds insert frames, while computing from the start always yields a consistent end state.
  _DragMode _dragMode = _DragMode.none;
  Offset? _dragStartPosition;
  ChartInteractionState? _dragStartState;

  /// Index of the visualMap component being dragged (default 0; the old single-band path is unchanged).
  int _dragVisualMapIndex = 0;

  /// Whether this press has crossed the "tap → drag" decision threshold.
  ///
  /// Inside pan enters drag mode as soon as blank plot area is pressed, so [_dragMode] alone cannot
  /// distinguish "tapped blank space" from "dragged the plot area"; on release, this field decides whether to
  /// handle the tooltip as a tap. Slight finger jitter on tap (≤ [_insidePanSlop]) does not count as a drag.
  bool _dragMoved = false;

  /// Inside pan tap tolerance (px): displacement within it is still treated as a tap.
  ///
  /// Touch taps usually carry 1–3px of jitter; 4px is tighter than Flutter's 18px touch slop,
  /// so slight jitter is never mistaken for a drag, and real pans are never swallowed.
  static const double _insidePanSlop = 4;

  @override
  void initState() {
    super.initState();
    _scene = ChartScene(theme: widget.theme);
    // The measurer is reused across rebuilds; its cache hit rate only matters when options switch frequently.
    _measurer = TextMeasurer();
    _overlay = InteractionOverlay(measurer: _measurer, theme: widget.theme);
    // When the progress animation is discarded because the element count exceeded the limit / was cleared externally, snap straight to the final state.
    _scene.animations.onCleared = _finishEmphasisImmediately;
    // `_parse` first parses the model, then seeds the interaction initial values (a dataZoom value window needs
    // the axis / data extent), so the same option is not parsed twice during initialization.
    _parse();
  }

  @override
  void didUpdateWidget(covariant EChartsChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final optionChanged = !_deepEquals(oldWidget.option, widget.option);
    final themeChanged = oldWidget.theme != widget.theme;
    final localeChanged = oldWidget.locale != widget.locale;
    if (!optionChanged && !themeChanged && !localeChanged) return;

    // Switching option / theme / language means a new chart definition: the hover emphasis target belongs to the previous chart,
    // so it must be discarded.
    _clearEmphasis();
    if (themeChanged) {
      // The scene theme must switch first: ChartBuilder picks colors from widget.theme rather than the scene theme when building,
      // so the two must agree, or the next frame's background and element colors will come from two different themes.
      _scene.setTheme(widget.theme);
      // The overlay holds a theme snapshot and must be rebuilt after a theme switch, or tooltips would keep the old colors.
      _overlay = InteractionOverlay(measurer: _measurer, theme: widget.theme);
    }
    if (optionChanged) {
      // A new option is a new chart definition: zoom / value ranges / visibility return to the option's initial values.
      _resetDrag();
      // `_parse` also re-seeds the interaction initial values (value-type dataZoom needs the new model's ranges).
      _parse();
    } else {
      // Only the theme / language changed: reuse the parsed model and rebuild elements for the new theme / language.
      final builder = _builder;
      if (builder != null) {
        _builder = _createBuilder(builder.model);
      }
    }
    _needsRebuild = true;
    // Rebuilds immediately when the size is known, so old elements do not linger an extra frame under the new option.
    final size = _lastSize;
    if (size != null) _layout(size);
  }

  @override
  void dispose() {
    // Scene ownership lives in this State: ChartView only borrows it and will not dispose it for us.
    // Remove the animation-cleared callback first, so clear() inside dispose does not rebuild elements in reverse.
    _scene.animations.onCleared = null;
    _cancelEmphasisAnimation();
    _scene.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // ECharts' option.backgroundColor takes precedence over the widget theme; the canvas base color must match
    // what resolveTheme produced at build time, or dark examples would show white text / white lines on a white background.
    final Color backgroundColor = resolveTheme(
      theme: widget.theme,
      optionOverrides: widget.option,
    ).backgroundColor;
    return ColoredBox(
      color: backgroundColor,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final Size size = constraints.biggest;
          // Unbounded constraints (Infinity / NaN) are not built: feeding them in only yields an empty rectangle
          // and corrupts the cached size. The parent should provide a definite height.
          if (size.width.isFinite && size.height.isFinite) _layout(size);
          // The error state was just updated by `_layout` within this build, so it can be read directly;
          // the error UI still sits inside the `ColoredBox` and this layout's constraints.
          final error = _error;
          final errorBuilder = widget.errorBuilder;
          if (error != null && errorBuilder != null) {
            return errorBuilder(context, error);
          }
          return ChartView(
            scene: _scene,
            onElementTapAt: _handleElementTap,
            onPointerHover: _handlePointerHover,
            onPointerDown: _handlePointerDown,
            onPointerMove: _handlePointerMove,
            onPointerUp: _handlePointerUp,
            onPointerSignal: _handlePointerSignal,
            onPointerCancel: _handlePointerCancel,
            claimHorizontalDrag: _claimHorizontalDrag,
            claimVerticalDrag: _claimVerticalDrag,
          );
        },
      ),
    );
  }

  /// Parses the option and creates a new builder; on failure, clears the scene and records a fatal error.
  void _parse() {
    ChartModel? model;
    try {
      model = ChartModel.parse(widget.option);
    } catch (error, stackTrace) {
      // Seed the initial values even when parsing fails: the next layout still goes through `_initialState`'s
      // option-only path (value-type dataZoom has no extent, so it falls back to start/end percentages).
      _state = _initialState(widget.option, null);
      _builder = null;
      _error = _classifyError(
        error,
        stackTrace,
        context: 'option parse failed',
      );
      _clearLayers();
      return;
    }
    _state = _initialState(widget.option, model);
    _builder = _createBuilder(model);
    // The new option parsed successfully: the previous fatal error no longer applies.
    _error = null;
  }

  /// Classifies a caught exception into an [EChartsChartError].
  ///
  /// `UnsupportedSeriesException` / `UnsupportedError` mean "beyond the subset scope"
  /// ([EChartsErrorKind.unsupported]); `ArgumentError` / `FormatException`
  /// mean the option structure itself is invalid ([EChartsErrorKind.invalidOption]); all other exceptions are grouped under
  /// [EChartsErrorKind.buildFailure] and can be reported with their stack traces.
  static EChartsChartError _classifyError(
    Object error,
    StackTrace stackTrace, {
    required String context,
  }) {
    final kind = switch (error) {
      UnsupportedSeriesException() => EChartsErrorKind.unsupported,
      UnsupportedError() => EChartsErrorKind.unsupported,
      ArgumentError() => EChartsErrorKind.invalidOption,
      FormatException() => EChartsErrorKind.invalidOption,
      _ => EChartsErrorKind.buildFailure,
    };
    return EChartsChartError(
      kind: kind,
      message: '$context：$error',
      cause: error,
      stackTrace: stackTrace,
    );
  }

  /// Builds a builder from the current option / theme / language / interaction state.
  ChartBuilder _createBuilder(ChartModel model) {
    return ChartBuilder(
      model: model,
      theme: widget.theme,
      measurer: _measurer,
      optionOverrides: widget.option,
      grid: widget.option['grid'],
      interaction: _state,
      locale: widget.locale,
    );
  }

  /// Builds for [size]; returns directly when the size is unchanged and no rebuild is needed.
  ///
  /// On build failure (e.g. multiple grids beyond the SP6-A1 scope), records an [EChartsChartError] and clears the layers:
  /// `ChartBuilder` throws before modifying the scene, so the layers only need clearing once here; when an
  /// [EChartsChart.errorBuilder] exists, build renders the fallback UI.
  void _layout(Size size) {
    final builder = _builder;
    if (builder == null) {
      _lastSize = size;
      _needsRebuild = false;
      return;
    }
    if (!_needsRebuild && size == _lastSize) return;
    final geometryChanged = _lastSize != null && _lastSize != size;
    // A size change alters every element's geometry: drop animations first and clear the builder's cached targets,
    // so old-position targets are not re-applied under the new coordinates.
    if (geometryChanged) {
      _cancelEmphasisAnimation();
      builder.clearEmphasis();
    }
    // A full rebuild swaps the overlay groups; explicitly hide the old tooltip first, so a failed rebuild does not
    // leave it hanging on the previous tree (on a successful build the overlay is an empty group anyway).
    if (builder.overlay != null) _overlay.hide(builder);
    _lastSize = size;
    _needsRebuild = false;
    try {
      builder.buildInto(_scene, size);
      // Size / orientation changes may reduce the page count: layout already clamped the current page into the valid range,
      // so sync the persistent state here, and the next page turn does not start from a stale page.
      final page = builder.legendLayout?.pageIndex;
      if (page != null && page != _state.legendPage) {
        _state = _state.copyWith(legendPage: page);
        // Rebuild once more with the new state, so _builder.legendLayout stays consistent with the persistent state;
        // this only happens when a page was clamped; a normal resize builds just once.
        final rebuilt = _createBuilder(builder.model);
        rebuilt.buildInto(_scene, size);
        _builder = rebuilt;
      }
      if (geometryChanged) {
        _refreshEmphasisAfterGeometryChange(_builder ?? builder);
      }
      // Build succeeded: clears the previous fatal error (e.g. after changing from an invalid option to a valid one).
      _error = null;
    } catch (error, stackTrace) {
      _clearEmphasis();
      _clearLayers();
      _error = _classifyError(
        error,
        stackTrace,
        context: 'chart build failed',
      );
    }
  }

  /// Empties all three layers: a broken option leaves no elements from last time.
  void _clearLayers() {
    for (final layer in ChartLayer.values) {
      _scene.setLayerRoot(layer, null);
    }
  }

  // ---------------------------------------------------------------------------
  // Persistent-state initialization
  // ---------------------------------------------------------------------------

  /// Reads the interaction initial values from the option (tech spec §6.1 / §7.1).
  ///
  /// - For `dataZoom`, the x / y windows **separately** take the first valid entry whose target includes axis 0
  ///   (`slider` / `inside`; a missing `type` defaults to slider; unknown types are skipped). X entries
  ///   bind the x axis by default; y requires an explicit `yAxisIndex` containing 0, or only
  ///   `orient: 'vertical'` (ECharts binds the first y axis by orient). `start` /
  ///   `end` and `startValue` / `endValue` are resolved **per end** (ECharts
  ///   `_updateRangeUse`): when only one is written for an end, it is used; when both are written for an end and there is no
  ///   `rangeMode`, percent wins; `rangeMode` overrides per end. With a [model],
  ///   value ends are converted to percentages per ECharts' `AxisProxy` semantics (value / time axes by
  ///   axis extent, category by index / category name, same for x / y); without a model, or when a window cannot be mapped,
  ///   fall back to the percentage fields. `show: false` still takes part: ECharts filtering still applies even when the
  ///   slider is hidden.
  ///   Defaults are 0 / 100; non-finite values fall back item by item, and both values are clamped into `0..100`; reversed x / y windows
  ///   are first sorted in ascending order (handled uniformly by `_percentWindow` when a model is available); only on the model-less
  ///   parse-failure path, when falling back to the raw percentages, does `start >= end` fall back to the full range. When the span is under 1%,
  ///   it expands around the midpoint to 1% (matching the drag math's minimum window, so the first handle drag does not jump).
  /// - The y window both seeds the initial state and drives inside wheel / drag; on a y category axis with
  ///   `filterMode: 'none'` / `'empty'`, the window is not mapped (not implemented; see
  ///   `zoomedChartModel`), and such entries only fall back to `start` / `end` percentages;
  /// - `visualMap` takes the first continuous entry's `range` (a missing end stays `null`);
  ///   when no `range` is set, it stays `null` so the option's `range` / `auto` takes effect.
  ///   `min` / `max` must not be used as the selected range, or the option `range` would be overwritten with the whole extent.
  ///   A reversed `range` (e.g. `[80, 20]`) is first sorted per ECharts `getSelected`, then clamped into the
  ///   full value range, so a valid range is never seeded as `min >= max` and then rolled back wholesale.
  ///
  /// Runs again on every option change: interaction state belongs to "the current chart definition" and is not inherited across options.
  static ChartInteractionState _initialState(
    Map<String, dynamic> option, [
    ChartModel? model,
  ]) {
    // X and y each take their first valid target entry, with no fallback between them: the two dataZooms in EX-line-function
    // bind xAxisIndex / yAxisIndex respectively, so each must be seeded separately.
    final xZoom = _dataZoomSeedEntry(option['dataZoom']);
    final xWindow = xZoom == null
        ? (start: 0.0, end: 100.0)
        : _seedPercentWindow(
            xZoom,
            model == null ? null : dataZoomValuePercentWindow(model, xZoom),
          );
    final yZoom = _dataZoomYSeedEntry(option['dataZoom']);
    final yWindow = yZoom == null
        ? (start: 0.0, end: 100.0)
        : _seedPercentWindow(
            yZoom,
            model == null ? null : dataZoomYValuePercentWindow(model, yZoom),
            // Y windows may be written reversed (`start: 60, end: 40`); sort before seeding,
            // matching `zoomedChartModel`'s `_normalizeYRange`.
            sort: true,
          );

    // Each continuous visualMap seeds its own `range` independently (by component index); the legacy
    // `visualMin/visualMax` fields only sync index 0, for legacy callers / the single-map path.
    final ranges = <int, VisualMapRange>{};
    final rawVisualMaps = option['visualMap'];
    final visualMapEntries = rawVisualMaps is List
        ? rawVisualMaps
        : rawVisualMaps == null
            ? const <Object?>[]
            : <Object?>[rawVisualMaps];
    for (var index = 0; index < visualMapEntries.length; index++) {
      final entry = visualMapEntries[index];
      if (entry is! Map) continue;
      final type = entry['type'];
      if (type != null && type != 'continuous') continue;
      final seeded = _seedVisualMapRange(entry);
      if (seeded != null) ranges[index] = seeded;
    }
    final firstRange = ranges[0];
    return ChartInteractionState(
      zoomStart: xWindow.start,
      zoomEnd: xWindow.end,
      zoomYStart: yWindow.start,
      zoomYEnd: yWindow.end,
      visualMin: firstRange?.min,
      visualMax: firstRange?.max,
      visualRanges: ranges,
    );
  }

  /// Initial percentage window for a single dataZoom.
  ///
  /// [resolvedWindow] takes precedence when non-empty (`dataZoomValuePercentWindow` /
  /// `dataZoomYValuePercentWindow` already resolve percent / value per end, and x / y reversals
  /// are sorted ascending by `_percentWindow`); otherwise it falls back to the `start/end` percentages (the model-less
  /// parse-failure path), with both values clamped into `0..100` and `start >= end` falling back to the full range.
  /// When [sort] is true (y windows), sort ascending first, allowing `start: 60, end: 40`
  /// and other reversed writes. When the span is under 1%, expand it around the midpoint to 1% (consistent with the drag math's minimum
  /// window).
  static ({double start, double end}) _seedPercentWindow(
    Map<Object?, Object?> zoom,
    ({double start, double end})? resolvedWindow, {
    bool sort = false,
  }) {
    var start = 0.0;
    var end = 100.0;
    if (resolvedWindow != null) {
      start = resolvedWindow.start;
      end = resolvedWindow.end;
    } else {
      start = (_finiteNumber(zoom['start']) ?? 0).clamp(0.0, 100.0).toDouble();
      end = (_finiteNumber(zoom['end']) ?? 100).clamp(0.0, 100.0).toDouble();
    }
    if (sort && start > end) {
      final swap = start;
      start = end;
      end = swap;
    }
    if (!(start < end)) {
      start = 0;
      end = 100;
    } else if (end - start < 1) {
      // Minimum window of 1% (matching the lower bound of dragDataZoomHandle / inside zoom).
      final middle = (start + end) / 2;
      start = middle - 0.5;
      end = middle + 0.5;
      if (start < 0) {
        start = 0;
        end = 1;
      } else if (end > 100) {
        start = 99;
        end = 100;
      }
    }
    return (start: start, end: end);
  }

  /// Full value range of a continuous visualMap (`min` / `max` fall back to the ECharts defaults
  /// `0 / 200` when missing; a reversed range swaps its endpoints).
  static ({double min, double max}) _visualMapExtent(
    Map<Object?, Object?>? map,
  ) {
    var lo = _finiteNumber(map?['min']) ?? kVisualMapDefaultMin;
    var hi = _finiteNumber(map?['max']) ?? kVisualMapDefaultMax;
    if (hi < lo) {
      final swap = lo;
      lo = hi;
      hi = swap;
    }
    return (min: lo, max: hi);
  }

  /// From array form, takes the first dataZoom entry of a valid type; returns `null` when there is none.
  ///
  /// Valid means `slider` / `inside` (a missing `type` defaults to slider) with a target containing x axis 0;
  /// y-only entries / entries for a non-zero x axis cannot represent the x window, so they are skipped.
  /// `show: false` is not skipped: hiding a slider only affects painting, not ECharts' filtering behavior.
  static Map<Object?, Object?>? _dataZoomSeedEntry(Object? raw) {
    for (final entry in dataZoomOptionEntries(raw)) {
      if (dataZoomTargetsX0(entry)) return entry;
    }
    return null;
  }

  /// From array form, takes the first dataZoom entry bound to y axis 0; returns `null` when there is none.
  ///
  /// Symmetric to [_dataZoomSeedEntry]: an explicit `yAxisIndex` containing 0, or no axis target written at all
  /// with `orient: 'vertical'` (ECharts binds the first y axis by orient).
  /// Default horizontal entries never auto-bind to y. `show: false` takes part too.
  static Map<Object?, Object?>? _dataZoomYSeedEntry(Object? raw) {
    for (final entry in dataZoomOptionEntries(raw)) {
      if (dataZoomTargetsY0(entry)) return entry;
    }
    return null;
  }

  /// Initial range for a single continuous visualMap: sorted + clamped against the full value range.
  ///
  /// Returning `null` means there is no `range` / no finite end (the option's `auto` applies).
  /// A missing end stays `null`; when the override is parsed, the other end takes the range endpoint.
  static VisualMapRange? _seedVisualMapRange(Map<Object?, Object?> map) {
    final range = map['range'];
    final rangeList = range is List && range.length >= 2 ? range : null;
    if (rangeList == null) return null;
    final extent = _visualMapExtent(map);
    final rawMin = _finiteNumber(rangeList[0]);
    final rawMax = _finiteNumber(rangeList[1]);
    if (rawMin == null && rawMax == null) return null;
    if (rawMin != null && rawMax != null) {
      final lo = rawMin <= rawMax ? rawMin : rawMax;
      final hi = rawMin <= rawMax ? rawMax : rawMin;
      return (
        min: lo.clamp(extent.min, extent.max).toDouble(),
        max: hi.clamp(extent.min, extent.max).toDouble(),
      );
    }
    return (
      min: rawMin?.clamp(extent.min, extent.max).toDouble(),
      max: rawMax?.clamp(extent.min, extent.max).toDouble(),
    );
  }

  /// Finite-number parsing: numeric strings are treated as numbers; `NaN` / `Infinity` count as unset.
  static double? _finiteNumber(Object? value) {
    num? parsed;
    if (value is num) {
      parsed = value;
    } else if (value is String) {
      parsed = num.tryParse(value.trim());
    }
    final number = parsed?.toDouble();
    return number == null || !number.isFinite ? null : number;
  }

  // ---------------------------------------------------------------------------
  // Pointer event routing
  // ---------------------------------------------------------------------------

  /// Hover: first updates emphasis by hit id (rebuilding only the series layer), then updates the tooltip.
  ///
  /// - the tooltip path only swaps one subgroup of the foreground overlay, without rebuilding the background;
  /// - On an emphasis target change, only the series root is swapped; the background / component / overlay roots stay put;
  /// - The two are independent: emphasis still works with no `tooltip` key; with `trigger: 'axis'`
  ///   emphasis is off, and tooltip behavior is unchanged.
  ///
  /// Axis components (splitLine / axisLine / labels) swallow hover only when the trigger is **not axis**:
  /// an axis trigger ignores hit ids anyway, so a pointer on a splitLine inside the plot area should still snap to the category.
  void _handlePointerHover(ChartPointerEvent event) {
    _lastHoverPosition = event.isExit ? null : event.localPosition;
    final builder = _builder;
    if (builder == null) return;
    // Handle emphasis first (only the series layer moves), then tooltip; neither encroaches on the other's layer.
    _updateEmphasis(builder, event);
    if (event.isExit || _isInteractiveComponentId(event.interactionId)) {
      _overlay.hide(builder);
      return;
    }
    final option = builder.option;
    final hasTooltip = option != null &&
        option.containsKey('tooltip') &&
        option['tooltip'] is Map;
    if (!hasTooltip) {
      _overlay.hide(builder);
      return;
    }
    if (_isAxisComponentId(event.interactionId) && !_isAxisTrigger(builder)) {
      _overlay.hide(builder);
      return;
    }
    _overlay.update(
      builder: builder,
      position: event.localPosition,
      interactionId: event.interactionId,
    );
  }

  /// Updates emphasis from the hover position; rebuilds only the series layer when the target changes.
  ///
  /// Decoupled from tooltip: this method still updates emphasis even when the option has no `tooltip` key;
  /// emphasis; showing / hiding the tooltip is still decided independently by [InteractionOverlay].
  void _updateEmphasis(ChartBuilder builder, ChartPointerEvent event) {
    final desired =
        builder.resolveEmphasisTarget(_emphasisTargetAt(builder, event));
    if (desired == _emphasisDesired) return;
    _startEmphasisTransition(builder, desired);
  }

  /// Pointer position → emphasis target; leaving the chart / blank plot area / component hits all return null.
  ///
  /// No emphasis when `tooltip.trigger: 'axis'`: ECharts' axis trigger is a
  /// bulk highlight of several targets on one category; this implementation does single-target only, so turning it off is safer than drawing it wrong
  /// (see the deviation table in `SUPPORT.md`).
  EmphasisTarget? _emphasisTargetAt(
    ChartBuilder builder,
    ChartPointerEvent event,
  ) {
    if (event.isExit) return null;
    if (!builder.chartRect.contains(event.localPosition)) return null;
    if (_isAxisTrigger(builder)) return null;
    final id = event.interactionId;
    if (id == null) return null;
    // Components and axis elements do not take part in emphasis; hover on an axis label / splitLine still goes to tooltip by the original rule
    // (axis trigger).
    if (_isInteractiveComponentId(id) || _isAxisComponentId(id)) return null;
    return _targetFromId(builder, id);
  }

  /// Interaction id → emphasis target; only `series:{i}:item:{j}` / `series:{i}` are accepted.
  ///
  /// A line path / area's `series:{i}` maps to [EmphasisScope.graphic]: only the
  /// path / area is emphasized, without scaling its symbols up as well.
  EmphasisTarget? _targetFromId(ChartBuilder builder, String? id) {
    final item = parseSeriesItem(id);
    if (item != null) {
      return EmphasisTarget.item(
        seriesIndex: item.seriesIndex,
        dataIndex: item.dataIndex,
      );
    }
    final seriesIndex = parseSeries(id);
    if (seriesIndex != null) {
      if (seriesIndex >= 0 && seriesIndex < builder.model.series.length) {
        if (builder.model.series[seriesIndex].type == 'line') {
          return EmphasisTarget.graphic(seriesIndex: seriesIndex);
        }
      }
      return EmphasisTarget.series(seriesIndex: seriesIndex);
    }
    return null;
  }

  /// Starts one emphasis transition; [desired] is the animation end point (`null` for exit).
  ///
  /// A target switch uses a two-phase transition: "old target fades out → new target fades in"; re-entering the same target resumes from the
  /// **current actual progress** instead of jumping between 0 / 1.
  void _startEmphasisTransition(
    ChartBuilder builder,
    EmphasisTarget? desired,
  ) {
    _cancelEmphasisAnimation();
    final currentTarget = _emphasisTarget;
    final currentProgress =
        currentTarget == null ? 0.0 : _emphasisProgress.clamp(0.0, 1.0);
    final config = builder.emphasisConfigFor(desired ?? currentTarget);
    final driverCap = _scene.animations.maxAnimatedElements;
    final effectiveThreshold = config == null
        ? 0
        : config.animationThreshold < driverCap
            ? config.animationThreshold
            : driverCap;
    final canAnimate = config != null &&
        config.animation &&
        config.stateAnimationDurationMs > 0 &&
        _scene.elementCount <= effectiveThreshold;
    _emphasisDesired = desired;
    _emphasisFrameFailures = 0;

    if (!canAnimate) {
      _applyTerminalFrame(builder, desired);
      return;
    }
    if (desired == null) {
      if (currentTarget == null) return;
      _animateExit(builder, currentTarget, currentProgress, config);
      return;
    }
    if (currentTarget == null) {
      _animateEnter(builder, desired, 0, config);
      return;
    }
    if (desired == currentTarget) {
      if (currentProgress >= 1 - 1e-9) {
        _applyTerminalFrame(builder, desired);
        return;
      }
      _animateEnter(builder, desired, currentProgress, config);
      return;
    }
    // Switching targets: fade out the old target from the current progress, then fade in the new target from 0.
    _animateExit(
      builder,
      currentTarget,
      currentProgress,
      config,
      afterExit: () => _animateEnter(builder, desired, 0, config),
    );
  }

  void _animateEnter(
    ChartBuilder builder,
    EmphasisTarget target,
    double from,
    EmphasisConfig config,
  ) {
    if (from >= 1 - 1e-9) {
      _applyTerminalFrame(builder, target);
      return;
    }
    // A target change lands a frame immediately (progress = from), so the series layer has already switched to the new target before the first animation frame;
    // re-entering the same target usually makes this frame a no-op.
    _applyEmphasisFrame(builder, target, from);
    _runEmphasisAnimation(
      from: from,
      to: 1,
      config: config,
      onFrame: (progress) {
        _applyEmphasisFrame(builder, target, progress);
      },
    );
  }

  void _animateExit(
    ChartBuilder builder,
    EmphasisTarget target,
    double from,
    EmphasisConfig config, {
    void Function()? afterExit,
  }) {
    if (from <= 1e-9) {
      _applyTerminalFrame(builder, null);
      afterExit?.call();
      return;
    }
    _runEmphasisAnimation(
      from: from,
      to: 0,
      config: config,
      // Exit starts from the current progress, with the duration scaled by the remaining distance, so 0.9 → 0 and 0.1 → 0 do not take the same time
      // (and so switching targets has no obvious gap).
      durationMs: config.stateAnimationDurationMs * from.clamp(0.0, 1.0),
      onFrame: (progress) {
        if (progress <= 1e-9) {
          _applyTerminalFrame(builder, null);
          afterExit?.call();
        } else {
          _applyEmphasisFrame(builder, target, progress);
        }
      },
    );
  }

  /// Drives progress with the SP1 [Animator]; advanced frame by frame by `ChartScene`'s driver.
  void _runEmphasisAnimation({
    required double from,
    required double to,
    required EmphasisConfig config,
    double? durationMs,
    required void Function(double progress) onFrame,
  }) {
    late final Animator animator;
    animator = Animator(
      durationMs: durationMs ?? config.stateAnimationDurationMs,
      curve: config.stateAnimationCurve,
      tweens: <DoubleTween>[DoubleTween(from, to)],
      onApply: () {
        final value =
            animator.values.isEmpty ? to : animator.values.first! as double;
        onFrame(value);
        // The callback may already have started the next animation segment (the fade-out → fade-in of a target switch);
        // only clear the current pointer when this is still the current animation.
        if ((value - to).abs() < 1e-9 &&
            identical(_emphasisAnimator, animator)) {
          _emphasisAnimator = null;
        }
      },
    );
    _emphasisAnimator = animator;
    _scene.addAnimation(animator);
  }

  /// Rebuilds the series layer directly to a given progress; the builder keeps the other layers.
  ///
  /// Only update the widget's target / progress once the builder has actually applied the new frame; on repeated failures, drop the animation and land on the plain end state,
  /// so it never stops mid-frame.
  ({bool changed, bool failed}) _applyEmphasisFrame(
    ChartBuilder builder,
    EmphasisTarget? target,
    double progress,
  ) {
    final result = builder.rebuildSeries(target, progress: progress);
    // The builder is the only source of truth for the current frame: on success it holds the target / progress, on failure it has rolled back.
    _syncEmphasisFromBuilder(builder);
    if (result.failed) {
      _emphasisFrameFailures++;
      if (_emphasisFrameFailures >= 3) {
        _handlePersistentEmphasisFailure(builder);
      }
      return (changed: false, failed: true);
    }
    _emphasisFrameFailures = 0;
    return (changed: result.changed, failed: false);
  }

  void _syncEmphasisFromBuilder(ChartBuilder builder) {
    _emphasisTarget = builder.emphasisTarget;
    _emphasisProgress = builder.emphasisProgress;
  }

  void _applyTerminalFrame(ChartBuilder builder, EmphasisTarget? target) {
    _applyEmphasisFrame(builder, target, 1);
  }

  void _handlePersistentEmphasisFailure(ChartBuilder builder) {
    _cancelEmphasisAnimation();
    _emphasisFrameFailures = 0;
    // The plain state can fail too (the renderer keeps throwing); in that case sync back to the builder's actual
    // target / progress, and never pretend it has already landed at progress=1.
    final result = builder.rebuildSeries(null, progress: 1);
    _syncEmphasisFromBuilder(builder);
    _emphasisDesired = result.changed ? null : builder.emphasisTarget;
  }

  /// Drops the hover emphasis and cancels the animation (called before a full rebuild / option change).
  ///
  /// No partial rebuild: the caller will fully repaint or swap the builder right after.
  void _clearEmphasis() {
    _cancelEmphasisAnimation();
    _emphasisTarget = null;
    _emphasisDesired = null;
    _emphasisProgress = 1;
    _emphasisFrameFailures = 0;
    // After an option / theme / persistent-state change, the old hover coordinates no longer describe the current chart.
    _lastHoverPosition = null;
  }

  /// Clears the emphasis and restores the current series layer to its plain state immediately (called on press / cancel).
  void _resetEmphasis(ChartBuilder builder) {
    if (_emphasisTarget == null && _emphasisDesired == null) return;
    _cancelEmphasisAnimation();
    final result = builder.rebuildSeries(null, progress: 1);
    _syncEmphasisFromBuilder(builder);
    _emphasisDesired = result.changed ? null : builder.emphasisTarget;
    _emphasisFrameFailures = 0;
  }

  void _cancelEmphasisAnimation() {
    final animator = _emphasisAnimator;
    _emphasisAnimator = null;
    if (animator != null) _scene.animations.remove(animator);
  }

  /// When the driver clears animations (too many elements / scene shrank), land on the end state directly.
  void _finishEmphasisImmediately() {
    _emphasisAnimator = null;
    final builder = _builder;
    if (builder == null) return;
    final target = _emphasisDesired;
    _applyTerminalFrame(builder, target);
    _emphasisDesired = builder.emphasisTarget;
  }

  /// After a size change, re-hit-test the last hover point and land on the end state directly (no interpolation).
  void _refreshEmphasisAfterGeometryChange(ChartBuilder builder) {
    _cancelEmphasisAnimation();
    _emphasisTarget = null;
    _emphasisDesired = null;
    _emphasisProgress = 1;
    _emphasisFrameFailures = 0;
    final position = _lastHoverPosition;
    if (position == null) return;
    final id = resolveInteractionId(_scene.hitTest(position), position);
    final target = builder.resolveEmphasisTarget(_targetFromId(builder, id));
    _emphasisDesired = target;
    _applyTerminalFrame(builder, target);
    _emphasisDesired = builder.emphasisTarget;
  }

  /// Tapping a legend item toggles series visibility; other elements are not handled here (tooltip is decided on pointer-up by
  /// tap position).
  ///
  /// [position] is chart-local coordinates: batched elements need it to back-compute the hit data item's id.
  void _handleElementTap(render.Element element, Offset position) {
    final builder = _builder;
    if (builder == null) return;
    // A component tap (including legend / future page arrows) is not a data-item hover; clear the emphasis first.
    _resetEmphasis(builder);
    final id = resolveInteractionId(element, position);
    if (id == null || !id.startsWith('legend:')) return;
    if (id == 'legend:pagePrev') {
      _turnLegendPage(-1);
      return;
    }
    if (id == 'legend:pageNext') {
      _turnLegendPage(1);
      return;
    }
    // Hiding via a data-item-level legend tap (id `legend:<series>:<dataIndex>`) is not implemented yet;
    // this returns early explicitly; the legend still draws normally (a remaining gap, without silently changing semantics).
    final seriesText = id.substring('legend:'.length);
    if (seriesText.contains(':')) return;
    final seriesIndex = int.tryParse(seriesText);
    if (seriesIndex == null) return;
    if (seriesIndex < 0 || seriesIndex >= builder.model.series.length) return;

    final selection = legendSingleSeriesSelection(
      builder.model,
      builder.option,
    );
    if (selection.single && selection.coveredSeries.contains(seriesIndex)) {
      // `selectedMode: 'single'`: tapping any item makes it the only selected item; tapping the currently
      // selected item keeps it as-is (ECharts `unSelect` is a no-op in single-select mode).
      final hidden = <int>{
        for (final index in selection.coveredSeries)
          if (index != seriesIndex) index,
      };
      _applyState(_state.copyWith(hiddenSeries: hidden));
      return;
    }

    final hidden = Set<int>.of(_state.hiddenSeries);
    if (!hidden.remove(seriesIndex)) hidden.add(seriesIndex);
    _applyState(_state.copyWith(hiddenSeries: hidden));
  }

  /// Paging: prev on the first page / next on the last page are no-ops; the page number is clamped by layout.
  void _turnLegendPage(int delta) {
    final builder = _builder;
    final layout = builder?.legendLayout;
    if (builder == null || layout == null || !layout.showPageController) return;
    // After a size change the state may sit on a stale page; use the page clamped by this layout as the base,
    // so one prev / next always takes effect.
    final base = layout.pageIndex;
    final next = (base + delta).clamp(0, layout.pageCount - 1).toInt();
    if (next == _state.legendPage) return;
    _applyState(_state.copyWith(legendPage: next));
  }

  /// On press: identify the handle / window / track / inside pan, and record the start point and starting state.
  void _handlePointerDown(ChartPointerEvent event) {
    final builder = _builder;
    if (builder == null) return;
    // A desktop mouse down does not clear the highlight (ECharts has no mousedown handling); touch / stylus
    // has no hover, so press first dismisses it. A real drag clears it again in move.
    _lastHoverPosition = null;
    if (event.kind == null || event.kind != PointerDeviceKind.mouse) {
      _resetEmphasis(builder);
    }
    _dragMode = _DragMode.none;
    _dragStartPosition = event.localPosition;
    _dragStartState = _state;
    _dragMoved = false;

    final id = event.interactionId;
    final visualHit = id == null ? null : _parseVisualMapHit(id);
    // Touch devices have no hover: pressing on a component first dismisses the previous tooltip, otherwise an unmoved
    // tap returns early and the old tooltip stays stuck in the overlay.
    if (_isInteractiveComponentId(id)) _overlay.hide(builder);
    if (id == 'dataZoom:handle:start') {
      _dragMode = _DragMode.dataZoomStartHandle;
    } else if (id == 'dataZoom:handle:end') {
      _dragMode = _DragMode.dataZoomEndHandle;
    } else if (id == 'dataZoom:0') {
      _dragMode = _DragMode.dataZoomWindow;
    } else if (id == 'dataZoom:0:track') {
      // Clicking the track: the window center moves to the click, width unchanged; does not enter drag mode.
      final layout = builder.dataZoomLayout;
      if (layout != null) {
        final moved = moveDataZoomWindowTo(
          layout: layout,
          x: event.localPosition.dx,
          start: _state.zoomStart,
          end: _state.zoomEnd,
        );
        _applyState(_state.copyWith(
          zoomStart: moved.start,
          zoomEnd: moved.end,
        ));
      }
    } else if (visualHit != null) {
      final controller =
          builder.visualMapControllerFor(visualHit.componentIndex);
      // ECharts `_dragHandle` returns directly when `!calculable`: the color-bar hit layer is
      // kept for the hover indicator, but never enters drag / range editing.
      if (controller != null && controller.option['calculable'] == true) {
        _dragVisualMapIndex = visualHit.componentIndex;
        final layout = controller.layout;
        if (visualHit.handle == 'min') {
          _dragMode = _DragMode.visualMinHandle;
        } else if (visualHit.handle == 'max') {
          _dragMode = _DragMode.visualMaxHandle;
        } else {
          // The whole color bar is draggable: which bound (min or max) is dragged depends on which handle the pointer is closer to.
          final position = event.localPosition;
          final toMin = layout.horizontal
              ? (position.dx - layout.minHandleRect.center.dx).abs()
              : (position.dy - layout.minHandleRect.center.dy).abs();
          final toMax = layout.horizontal
              ? (position.dx - layout.maxHandleRect.center.dx).abs()
              : (position.dy - layout.maxHandleRect.center.dy).abs();
          _dragMode = toMin <= toMax
              ? _DragMode.visualMinHandle
              : _DragMode.visualMaxHandle;
        }
      }
    } else if (!_isInteractiveComponentId(id) &&
        (builder.hasInsideZoomX || builder.hasInsideZoomY) &&
        builder.plotRect.contains(event.localPosition)) {
      _dragMode = _DragMode.insidePan;
    }
  }

  /// Inside x-axis zoom drag claims the gesture only horizontally; vertical drags still let the page scroll.
  bool _claimHorizontalDrag(ChartPointerEvent event) {
    final builder = _builder;
    return builder != null &&
        builder.hasInsideZoomX &&
        builder.plotRect.contains(event.localPosition);
  }

  /// Inside y-axis zoom drag claims the gesture vertically; so the page does not scroll while zooming.
  bool _claimVerticalDrag(ChartPointerEvent event) {
    final builder = _builder;
    return builder != null &&
        builder.hasInsideZoomY &&
        builder.plotRect.contains(event.localPosition);
  }

  /// Ends the drag when a parent scroll container steals the gesture, so the next move does not keep using the old baseline.
  void _handlePointerCancel() {
    _lastHoverPosition = null;
    final builder = _builder;
    if (builder != null) _resetEmphasis(builder);
    _dragMode = _DragMode.none;
    _dragMoved = false;
  }

  /// Dragging: displacement is computed from the press point and converted into a new state; no rebuild when the state is unchanged.
  void _handlePointerMove(ChartPointerEvent event) {
    final builder = _builder;
    final startPosition = _dragStartPosition;
    final startState = _dragStartState;
    if (builder == null ||
        startPosition == null ||
        startState == null ||
        _dragMode == _DragMode.none) {
      return;
    }
    final dx = event.localPosition.dx - startPosition.dx;
    final dy = event.localPosition.dy - startPosition.dy;
    // Inside-pan tap tolerance: jitter of 4px or less neither pans nor ends the "tap".
    if (_dragMode == _DragMode.insidePan &&
        dx * dx + dy * dy <= _insidePanSlop * _insidePanSlop) {
      return;
    }
    if (!_dragMoved) {
      _dragMoved = true;
      // Only a real drag (mouse included) clears the hover highlight.
      _resetEmphasis(builder);
    }
    final next = switch (_dragMode) {
      _DragMode.dataZoomStartHandle => _dragDataZoom(
          builder,
          startState,
          dx,
          isStart: true,
        ),
      _DragMode.dataZoomEndHandle => _dragDataZoom(
          builder,
          startState,
          dx,
          isStart: false,
        ),
      _DragMode.dataZoomWindow => _dragDataZoomWindow(builder, startState, dx),
      _DragMode.visualMinHandle => _dragVisualMap(
          builder,
          startState,
          event.localPosition,
          isMin: true,
          componentIndex: _dragVisualMapIndex,
        ),
      _DragMode.visualMaxHandle => _dragVisualMap(
          builder,
          startState,
          event.localPosition,
          isMin: false,
          componentIndex: _dragVisualMapIndex,
        ),
      _DragMode.insidePan => _panInside(builder, startState, dx, dy),
      _DragMode.none => null,
    };
    if (next == null || next == _state) return;
    _applyState(next);
  }

  /// Pointer-up: ends the drag; with no actual drag, shows the tooltip as a tap (touch devices have no hover).
  ///
  /// Rules:
  /// - An inside pan enters drag mode on press, but only counts as a drag if it actually moved; tapping blank plot area
  ///   is still handled as a tap, left to `InteractionOverlay` to decide axis / item;
  /// - A slider handle / window / visualMap handle enters its dedicated mode on press; even if it never moves, it
  ///   does not count as a tap;
  /// - Taps on legend / dataZoom / visualMap components are handled by their own logic and do not stack a tooltip;
  /// - `tooltip.show == false` / no tooltip component / a tap outside the plot area is hidden by the overlay
  ///   itself (an axis trigger requires the pointer inside `plotRect`).
  void _handlePointerUp(ChartPointerEvent event) {
    // After pointer-up there is no more hover semantics; a resize must not reuse the tap position.
    _lastHoverPosition = null;
    final builder = _builder;
    final mode = _dragMode;
    final moved = _dragMoved;
    _resetDrag();
    if (builder == null) return;
    if (moved) {
      // A drag rebuilds fully, and the overlay was already cleared before the rebuild; no tooltip is added here.
      return;
    }
    // Pressed on a component without dragging: a component tap does not stack a tooltip, and the pre-press tooltip is cleared too.
    if (_isInteractiveComponentId(event.interactionId)) {
      _overlay.hide(builder);
      return;
    }
    if (mode != _DragMode.none && mode != _DragMode.insidePan) {
      _overlay.hide(builder);
      return;
    }
    final option = builder.option;
    if (option == null || option['tooltip'] is! Map) return;
    _overlay.update(
      builder: builder,
      position: event.localPosition,
      interactionId: event.interactionId,
    );
  }

  /// Wheel: when an `inside` exists and the pointer is in the plot area, zoom anchored at the pointer.
  ///
  /// Each of the x / y directions decides separately whether to take part, based on its bound inside entries; when both are bound they zoom together
  /// (ECharts' two inside entries share one roam controller). The anchor takes
  /// the `dx` / `dy` ratio inside the plot area.
  void _handlePointerSignal(ChartPointerEvent event, Offset delta) {
    final builder = _builder;
    if (builder == null) return;
    final zoomX = builder.hasInsideZoomX;
    final zoomY = builder.hasInsideZoomY;
    if (!zoomX && !zoomY) return;
    if (!builder.plotRect.contains(event.localPosition)) return;
    if (!delta.dy.isFinite || delta.dy == 0) return;

    var next = _state;
    if (zoomX) {
      final zoomed = DataZoomInside.zoomAt(
        pointerX: event.localPosition.dx,
        plotRect: builder.plotRect,
        start: next.zoomStart,
        end: next.zoomEnd,
        deltaY: delta.dy,
      );
      next = next.copyWith(zoomStart: zoomed.start, zoomEnd: zoomed.end);
    }
    if (zoomY) {
      // The y-axis direction is decided by the coordinate layer: a non-inverse 0% sits at the bottom (ECharts default),
      // and when inverse it runs the same way as x. With multiple y axes, the first cartesian axis's config applies (matching the existing rule that
      // dataZoom binds axis 0).
      final zoomed = DataZoomInside.zoomAtY(
        pointerY: event.localPosition.dy,
        plotRect: builder.plotRect,
        start: next.zoomYStart,
        end: next.zoomYEnd,
        deltaY: delta.dy,
        inverse: builder.cartesian?.yAxis.inverse ?? false,
      );
      next = next.copyWith(zoomYStart: zoomed.start, zoomYEnd: zoomed.end);
    }
    _applyState(next);
  }

  void _resetDrag() {
    _dragMode = _DragMode.none;
    _dragStartPosition = null;
    _dragStartState = null;
    _dragMoved = false;
  }

  // ---------------------------------------------------------------------------
  // Drag math
  // ---------------------------------------------------------------------------

  ChartInteractionState? _dragDataZoom(
    ChartBuilder builder,
    ChartInteractionState startState,
    double dx, {
    required bool isStart,
  }) {
    final layout = builder.dataZoomLayout;
    if (layout == null) return null;
    final range = dragDataZoomHandle(
      layout: layout,
      isStart: isStart,
      dx: dx,
      start: startState.zoomStart,
      end: startState.zoomEnd,
    );
    return startState.copyWith(zoomStart: range.start, zoomEnd: range.end);
  }

  ChartInteractionState? _dragDataZoomWindow(
    ChartBuilder builder,
    ChartInteractionState startState,
    double dx,
  ) {
    final layout = builder.dataZoomLayout;
    if (layout == null) return null;
    final range = dragDataZoomWindow(
      layout: layout,
      dx: dx,
      start: startState.zoomStart,
      end: startState.zoomEnd,
    );
    return startState.copyWith(zoomStart: range.start, zoomEnd: range.end);
  }

  /// visualMap handle: pixel position → value on the full range; only the dragged end changes.
  ///
  /// A vertical color bar uses y, a horizontal one uses x (`orient: 'horizontal'`).
  /// The other end takes the current selected range ([VisualMapLayout.selected]) and keeps the span at least
  /// 1% of the full range (tech spec §7.3); a zero-span range does nothing.
  ChartInteractionState? _dragVisualMap(
    ChartBuilder builder,
    ChartInteractionState startState,
    Offset position, {
    required bool isMin,
    int componentIndex = 0,
  }) {
    final layout = builder.visualMapControllerFor(componentIndex)?.layout ??
        builder.visualMapLayout;
    if (layout == null) return null;
    final extentMin = layout.extent.min;
    final extentMax = layout.extent.max;
    final span = extentMax - extentMin;
    if (!span.isFinite || span <= 0) return null;

    final value = (layout.horizontal
            ? valueAtVisualMapX(position.dx, layout)
            : valueAtVisualMapY(position.dy, layout))
        .toDouble();
    if (!value.isFinite) return null;
    final minSpan = span * 0.01;

    final double nextMin;
    final double nextMax;
    if (isMin) {
      nextMax = layout.selected.max;
      final upper = nextMax - minSpan;
      if (!(upper >= extentMin)) return null;
      nextMin = value.clamp(extentMin, upper).toDouble();
    } else {
      nextMin = layout.selected.min;
      final lower = nextMin + minSpan;
      if (!(lower <= extentMax)) return null;
      nextMax = value.clamp(lower, extentMax).toDouble();
    }
    return startState.withVisualRange(
      componentIndex,
      (min: nextMin, max: nextMax),
    );
  }

  /// Inside drag pan: the x / y directions pan independently by their bound inside entries.
  ///
  /// Displacement is always computed from the press point ([dx] / [dy]); with only x bound, vertical displacement is ignored, and with only y bound
  /// horizontal displacement is ignored; with both bound they pan together (consistent with ECharts' shared roam).
  ChartInteractionState? _panInside(
    ChartBuilder builder,
    ChartInteractionState startState,
    double dx,
    double dy,
  ) {
    var next = startState;
    if (builder.hasInsideZoomX) {
      final range = DataZoomInside.panBy(
        dx: dx,
        plotRect: builder.plotRect,
        start: next.zoomStart,
        end: next.zoomEnd,
      );
      next = next.copyWith(zoomStart: range.start, zoomEnd: range.end);
    }
    if (builder.hasInsideZoomY) {
      final range = DataZoomInside.panByY(
        dy: dy,
        plotRect: builder.plotRect,
        start: next.zoomYStart,
        end: next.zoomYEnd,
        inverse: builder.cartesian?.yAxis.inverse ?? false,
      );
      next = next.copyWith(zoomYStart: range.start, zoomYEnd: range.end);
    }
    return next;
  }

  /// Writes back the persistent state and rebuilds fully with the new state; returns directly when the state is unchanged (the high-frequency drag path).
  void _applyState(ChartInteractionState next) {
    if (next == _state) return;
    final builder = _builder;
    // A full rebuild replaces the series layer; the old hover target's elements no longer exist, so they must be cleared.
    _clearEmphasis();
    setState(() {
      _state = next;
    });
    if (builder == null) return;
    _builder = _createBuilder(builder.model);
    _needsRebuild = true;
    final size = _lastSize;
    if (size != null) _layout(size);
  }

  /// Parses a visualMap hit id:
  /// - `visualMap:0` / `visualMap:handle:min|max` (index 0, legacy id);
  /// - `visualMap:{i}` / `visualMap:{i}:handle:min|max` (index > 0).
  ///
  /// A non-visualMap id / root group id (`visualMap` / `visualMap:{i}` as a group shares its name with the color-bar
  /// hit layer, and hit testing only returns leaves) returns `null`.
  static _VisualMapHit? _parseVisualMapHit(String id) {
    if (!id.startsWith('visualMap')) return null;
    final rest = id.substring('visualMap'.length);
    if (rest.isEmpty) return null;
    if (rest == ':0') return const _VisualMapHit(0, null);
    if (rest == ':handle:min') return const _VisualMapHit(0, 'min');
    if (rest == ':handle:max') return const _VisualMapHit(0, 'max');
    if (!rest.startsWith(':')) return null;
    final parts = rest.substring(1).split(':');
    if (parts.isEmpty) return null;
    final index = int.tryParse(parts[0]);
    if (index == null || index < 0) return null;
    if (parts.length == 1) return _VisualMapHit(index, null);
    if (parts.length == 3 &&
        parts[1] == 'handle' &&
        (parts[2] == 'min' || parts[2] == 'max')) {
      return _VisualMapHit(index, parts[2]);
    }
    return null;
  }

  /// Interaction-component id prefixes (legend / dataZoom / visualMap): hover and taps never produce a
  /// tooltip; the component handles it itself (legend toggle, slider drag, color-bar handle).
  static bool _isInteractiveComponentId(String? id) {
    if (id == null) return false;
    return id.startsWith('legend:') ||
        id.startsWith('dataZoom') ||
        id.startsWith('visualMap');
  }

  /// Recursive content comparison for options: Map / List are expanded layer by layer, other values use `==`.
  ///
  /// Only used to decide "whether the chart definition changed": a new `Map` instance with identical content keeps zoom /
  /// visibility / visualMap state and does not trigger a rebuild. Map keys match by plain `==`, List items compare in order;
  /// other containers such as Set fall back to `==` (the option subset does not use them).
  static bool _deepEquals(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final key in a.keys) {
        if (!b.containsKey(key)) return false;
        if (!_deepEquals(a[key], b[key])) return false;
      }
      return true;
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_deepEquals(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }

  /// Axis-component ids: splitLine / splitArea / axisLine / axisTick / axisLabel /
  /// axisName. These areas can still show a tooltip on an axis trigger (pointer inside the plot area).
  static bool _isAxisComponentId(String? id) {
    if (id == null) return false;
    return id.startsWith('axis') || id == 'splitLine' || id == 'splitArea';
  }

  /// Whether `tooltip.trigger` is `axis` (defaults to item).
  static bool _isAxisTrigger(ChartBuilder builder) {
    final raw = builder.option?['tooltip'];
    return raw is Map && raw['trigger'] == 'axis';
  }
}

import 'dart:math' as math;
import 'dart:ui' show Locale, Offset, Rect, Size;

import 'package:flutter/painting.dart' show FontStyle, FontWeight, TextStyle;

import '../coord/axis_geometry.dart';
import '../coord/axis_label_layout.dart';
import '../coord/axis_model.dart' show AxisModel, AxisType;
import '../coord/calendar_coord.dart';
import '../coord/cartesian_coord.dart';
import '../coord/category_scale.dart' show CategoryScale;
import '../coord/matrix_coord.dart';
import '../coord/matrix_geometry.dart';
import '../coord/parallel_axis_geometry.dart';
import '../coord/parallel_coord.dart';
import '../coord/polar_axis_geometry.dart';
import '../coord/polar_coord.dart';
import '../coord/single_axis.dart';
import '../coord/single_axis_geometry.dart';
import '../coord/tick.dart';
import '../interaction/data_zoom_model.dart';
import '../interaction/data_zoom_slider.dart';
import '../interaction/data_zoom_target.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_model.dart';
import '../interaction/interaction_state.dart';
import '../interaction/legend_component.dart';
import '../interaction/visual_map_component.dart';
import '../render/chart_layer.dart';
import '../render/element.dart' show Element;
import '../render/group_element.dart';
import '../render/scene.dart';
import '../series/bar_series.dart';
import '../series/boxplot_series.dart';
import '../series/candlestick_series.dart';
import '../series/chord_series.dart';
import '../series/funnel_series.dart';
import '../series/gauge_series.dart';
import '../series/heatmap_series.dart';
import '../series/line_series.dart';
import '../series/pictorial_bar_series.dart';
import '../series/pie_series.dart';
import '../series/parallel_series.dart';
import '../series/pie_color.dart';
import '../series/radar_color.dart';
import '../series/radar_series.dart';
import '../series/scatter_series.dart';
import '../series/theme_river_series.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart';
import '../util/debug_warn.dart';
import '../theme/theme_resolver.dart';
import 'calendar_component.dart';
import 'chart_model.dart';
import 'data_color_palette.dart';
import 'series_context.dart';
import 'title.dart';
import 'series_registry.dart';
import 'visual_map.dart';

/// Assembler for layout + axes: `ChartModel` + `ThemeModel` + size → `ChartScene`.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/coord/cartesian/Grid.ts` (`grid` four-side insets, `getRect`)
/// - `src/core/echarts.ts` (`setOption` → `prepareView` → component / series rendering)
///
/// **Responsibility boundaries**
/// - This class only does layout and coordinate systems; axis geometry hangs
///   on [ChartLayer.background], series primitives on [ChartLayer.series]
///   (dispatched by [SeriesRegistry]).
/// - It only consumes [ChartModel]: series / axis fields are no longer read
///   from the option; layout fields like `grid` come in via constructor
///   parameters (`option['grid']`), and the whole option is passed via
///   `optionOverrides` for theme merging, `splitLine.show` / `splitArea.show`
///   overrides, and injecting [SeriesContext.option] (top-level component
///   configs such as `visualMap`, see heatmap).
/// - It does not depend on Widget / BuildContext and can be tested
///   independently of the widget layer.
///
/// **Invariants**
/// - Supports **single grid, multiple x / multiple y axes** (SP6-A1): each
///   `(xAxisIndex, yAxisIndex)` combination gets a [CartesainCoord] sharing
///   one `plotRect`, series are injected with coordinates by their own axis
///   bindings; an out-of-range axis index of a cartesian series throws
///   [ArgumentError].
/// - **Multiple grids are still unsupported**: a `grid` array of length > 1 or
///   any `gridIndex != 0` throws [UnsupportedError]; a `grid` array of
///   length 0 / 1 is normalized to a single grid.
/// - dataZoom supports the 0th x / 0th y axis: y-only / `orient:'vertical'` /
///   empty array / explicit `xAxisIndex: 0` are allowed; multiple x axes +
///   an explicit non-0 or implicit all-x target throws [UnsupportedError].
/// - Default grid four-side insets: left 15% / right 10% / top 65px / bottom 80px.
/// - Numeric `grid` values are read as px, strings like `'10%'` as
///   percentages of container width / height; unparseable values fall back
///   to the default insets instead of letting an illegal config squeeze the
///   plot area negative.
/// - splitLine follows the ECharts default by axis type: value / log draw
///   grid lines, category / time do not; splitArea defaults to off.
/// - Axis ranges come from `model.xExtents` / `model.yExtents`; explicit
///   `AxisModel.min/max` is consumed first by `AxisModel.createScale`.
/// - Series with no registered renderer are skipped directly, leaving the
///   series layer empty (no exception thrown).
/// - Stacking accumulates with the ECharts default `stackStrategy: 'samesign'`
///   (see [_buildSeries]), sharing [StackAccumulator] with
///   [ChartModel.yExtents].
/// - Series roots are not uniformly clipped: line / bar / scatter data
///   geometry is clipped inside to `plotRect`, labels and marks are not
///   clipped; other series get a clip group from [_clipSeriesResult].
/// - **Layer ownership**: background (axes) and series are fully owned by
///   this class and replaced wholesale on every [buildInto]; foreground is
///   built by this class as a fixed root `interaction-foreground`
///   (component groups + the [overlay] group, which does not participate in
///   hit testing), with components and tooltip added / removed per frame in
///   their own subgroups without clearing each other.
/// - **Interaction model**: each [buildInto] creates a new collector and
///   aggregates it into [interaction] after series rendering; primitive ids
///   and data point colors are written by each renderer, this class only
///   aggregates.
/// - **SP5 emphasis**: hover target / animation progress changes go through
///   [rebuildSeries], replacing only the series layer and refreshing
///   [interaction]; the background / component / foreground overlay roots
///   stay unchanged. The widget layer is the sole owner of targets /
///   animation; targets / progress inside the builder are only "current
///   frame caches", cleared by the widget calling [clearEmphasis] before resize.
class ChartBuilder {
  /// Creates the assembler.
  ///
  /// [measurer] is optional: sharing one instance with [SeriesRenderer]
  /// reuses its measurement cache.
  /// [grid] is `option['grid']` (the `Map` form); `null` / non-`Map` uses the
  /// default insets.
  /// [optionOverrides] is the whole option, for [resolveTheme] to read color /
  /// text overrides; also used for the `xAxis` / `yAxis` `splitLine.show` /
  /// `splitArea.show` overrides, and injected as [SeriesContext.option] (for
  /// heatmap to read the top-level `visualMap`).
  /// [seriesRegistry] is optional: the default registers only `line`
  /// ([defaultSeriesRegistry]).
  /// [interaction] is the persistent interaction state: series in
  /// [ChartInteractionState.hiddenSeries] are not rendered, do not join stack
  /// accumulation, and do not participate in axis range computation (design
  /// §5.2); `zoomStart/zoomEnd` filters the model **before** coordinates are
  /// built (design §6.2).
  /// [emphasisTarget] is the initial hover target (for tests / direct
  /// construction); the widget layer uses [rebuildSeries] on hover to replace
  /// only the series layer.
  /// [locale] is passed to axes (time month names), calendar labels, and
  /// tooltip time formatting; defaults to English, leaving direct callers' 
  /// behavior unchanged.
  ChartBuilder({
    required ChartModel model,
    required ThemeModel theme,
    TextMeasurer? measurer,
    Object? grid,
    Map<String, dynamic>? optionOverrides,
    SeriesRegistry? seriesRegistry,
    ChartInteractionState interaction = const ChartInteractionState(),
    EmphasisTarget? emphasisTarget,
    this.locale = const Locale('en'),
  })  : _model = model,
        _theme = theme,
        measurer = measurer ?? TextMeasurer(),
        _grid = grid,
        _optionOverrides = optionOverrides,
        _registry = seriesRegistry ?? defaultSeriesRegistry(),
        _state = interaction,
        _emphasisTarget = emphasisTarget;

  /// The language of axis labels, calendar labels, and tooltip time text; defaults to English (aligned with the ECharts default locale).
  final Locale locale;

  /// The default renderer table: SP3 registers all 9 series types — `line` /
  /// `bar` / `pie` / `scatter` / `heatmap` / `candlestick` / `radar` / `gauge` /
  /// `funnel`; the coverage stage adds `boxplot`, `pictorialBar`,
  /// `themeRiver`, `parallel`, and `chord`.
  ///
  /// Each call returns a **new table**, so renderers registered by callers do
  /// not pollute other builders.
  static SeriesRegistry defaultSeriesRegistry() => SeriesRegistry()
    ..register('line', const LineSeriesRenderer())
    ..register('bar', const BarSeriesRenderer())
    ..register('pictorialBar', const PictorialBarSeriesRenderer())
    ..register('pie', const PieSeriesRenderer())
    ..register('scatter', const ScatterSeriesRenderer())
    ..register('heatmap', const HeatmapSeriesRenderer())
    ..register('candlestick', const CandlestickSeriesRenderer())
    ..register('radar', const RadarSeriesRenderer())
    ..register('gauge', const GaugeSeriesRenderer())
    ..register('funnel', const FunnelSeriesRenderer())
    ..register('boxplot', const BoxplotSeriesRenderer())
    ..register('themeRiver', const ThemeRiverSeriesRenderer())
    ..register('parallel', const ParallelSeriesRenderer())
    ..register('chord', const ChordSeriesRenderer());

  /// The default left inset as a fraction of canvas width (ECharts 6.1 `grid.left: '15%'`).
  static const double defaultGridLeftFraction = 0.15;

  /// The default right inset as a fraction of canvas width (ECharts 6.1 `grid.right: '10%'`).
  static const double defaultGridRightFraction = 0.10;

  /// The default top inset (px, ECharts 6.1 `grid.top: 65`).
  static const double defaultGridTop = 65;

  /// The default bottom inset (px, ECharts 6.1 `grid.bottom: 80`).
  static const double defaultGridBottom = 80;

  /// The series default `z` (a subset of each ECharts series' `defaultOption.z`):
  /// `line` is 3, all other series are 2.
  ///
  /// The ECharts `echarts.ts#allocateZ` + zrender `Storage` draw order is
  /// `zlevel → z → z2 → declaration order`. `z` only decides the series root
  /// group level; within the same `z`, element-level `z2` decides the order
  /// (e.g. pie sector `z2: 10` sits above bar `z2: 1`).
  /// This implementation models each type's representative `z2` at the series
  /// root level as [defaultSeriesZ2]; the sub-layer order inside renderers is
  /// still decided by each renderer.
  static double defaultSeriesZ(String type) {
    return type == 'line' ? 3 : 2;
  }

  /// The representative `z2` of series elements (draw order within the same `z`,
  /// larger drawn later).
  ///
  /// Values come from each ECharts View's element `z2`:
  /// - `bar` / `pictorialBar` / `heatmap`: 1;
  /// - `pie` / `funnel` / `parallel` / `line`: 10;
  /// - `boxplot` / `scatter` / `radar` / `candlestick`: 100
  ///   (ECharts `BoxplotView.ts` has `el.z2 = 100`);
  /// - `gauge`: 2 (the pointer's default `z2`);
  /// - `chord`: 2 (the node sector `z2 = 2` in ECharts `ChordPiece.ts`);
  /// - `themeRiver`: 0 (element primitives dominate).
  ///
  /// One series may have several sub-element `z2` values; here the
  /// "representative primitive" value is taken: the goal is only to keep the
  /// order across series consistent with ECharts, not to replicate every
  /// layer inside a group.
  static double defaultSeriesZ2(String type) {
    switch (type) {
      case 'bar':
      case 'pictorialBar':
      case 'heatmap':
        return 1;
      case 'pie':
      case 'funnel':
      case 'parallel':
      case 'line':
        return 10;
      case 'boxplot':
      case 'scatter':
      case 'radar':
      case 'candlestick':
        return 100;
      case 'gauge':
      case 'chord':
        return 2;
    }
    return 0;
  }

  final ChartModel _model;
  final ThemeModel _theme;
  final Object? _grid;
  final Map<String, dynamic>? _optionOverrides;
  final SeriesRegistry _registry;
  final ChartInteractionState _state;

  /// The normalized visualMap option: `seriesId` expanded to a `seriesIndex`
  /// array, `seriesIndex: 'all'` removed. Recomputed on every [buildInto], so
  /// all series renderers (including unmodified line / bar / pie) share the
  /// same target semantics.
  Map<String, dynamic>? _seriesOption;

  /// The current hover target; `null` means the normal state.
  EmphasisTarget? _emphasisTarget;

  /// The dataZoom-filtered model (saved at [buildInto], reused when only rebuilding the series layer).
  ChartModel? _zoomedModel;

  /// The scene from the most recent [buildInto]; [rebuildSeries] only changes its series layer.
  ChartScene? _lastScene;

  /// The shared palette resolver for this build; legend and series use the same instance.
  ///
  /// Hover only rebuilds the series layer ([rebuildSeries]), so this is cached
  /// until the next [buildInto] to avoid re-scanning all series on every hover.
  DataColorPalette? _dataColors;

  /// The base theme parsed for this build (without series overrides), shared by palette / radar.
  ResolvedTheme? _baseResolved;

  /// This build's radar palette resolver; reused when hover rebuilds the series layer.
  RadarColorResolver? _radarColors;

  /// The current emphasis transition progress (`0..1`); a full build is always 1.
  double _emphasisProgress = 1;

  /// The persistent interaction state: legend show/hide / dataZoom range / visualMap value range.
  ///
  /// The builder only reads this object; pointer interaction changes state in
  /// the widget layer and then fully rebuilds. The constructor parameter is
  /// named `interaction`; the getter is `interactionState` to avoid clashing
  /// with [ChartBuilder.interaction] (this build's [InteractionModel]).
  ChartInteractionState get interactionState => _state;

  /// The hidden series actually in effect for this build (persistent state + the
  /// initial single-select result of `legend.selectedMode: 'single'`); `null`
  /// before any build.
  Set<int>? _effectiveHidden;

  /// The hidden series indexes (a read-only alias of [interactionState] + the single-select initial state).
  ///
  /// Hidden series skip rendering and stack accumulation, and axis ranges are
  /// computed with [ChartModel.xExtentsExcluding] /
  /// [ChartModel.yExtentsExcluding]. With `legend.selectedMode: 'single'` and
  /// no explicit interaction yet, this adds the implicit hiding of "keep only
  /// the first series-level legend item" (AQI shows only Beijing).
  Set<int> get hiddenSeries => _effectiveHidden ?? _state.hiddenSeries;

  /// The only entry point for text measurement; axis labels and later series labels share it.
  final TextMeasurer measurer;

  CartesainCoord? _cartesian;
  CalendarCoord? _calendar;
  MatrixCoord? _matrix;
  Map<({int x, int y}), CartesainCoord> _coords =
      <({int x, int y}), CartesainCoord>{};
  PolarCoord? _polar;
  SingleAxisCoord? _singleAxis;
  ParallelCoord? _parallel;
  Rect _plotRect = Rect.zero;
  Rect _chartRect = Rect.zero;
  InteractionModel? _interaction;
  GroupElement? _overlay;
  VisualMapLayout? _visualMapLayout;
  List<VisualMapControllerLayout> _visualMapControllers =
      const <VisualMapControllerLayout>[];
  PiecewiseVisualMapLayout? _piecewiseVisualMapLayout;
  LegendLayout? _legendLayout;

  /// The data model (the only source of series / axis).
  ChartModel get model => _model;

  /// The current theme.
  ThemeModel get theme => _theme;

  /// The **grid-0 / (0,0) compatible coordinate** from the most recent [buildInto].
  ///
  /// Identical to SP3 for single-axis charts; with multiple axes it equals [cartesianForAxes]`(0, 0)`.
  CartesainCoord? get cartesian => _cartesian;

  /// This build's calendar coordinate; `null` when the option declares no `calendar`.
  ///
  /// Exposed alongside [cartesian] so tests / debugging can directly verify
  /// date → pixel mapping with it, without back-computing from background
  /// primitives.
  CalendarCoord? get calendar => _calendar;

  /// All `(xAxisIndex, yAxisIndex)` coordinates of this build, ordered with x outer and y inner by declaration order; a single axis has one element.
  List<CartesainCoord> get cartesians =>
      List<CartesainCoord>.unmodifiable(_coords.values);

  /// The polar coordinate built by the most recent [buildInto]; `null` when there is no `polar` component.
  PolarCoord? get polar => _polar;

  /// The horizontal single axis built by the most recent [buildInto]; `null` without `themeRiver`.
  SingleAxisCoord? get singleAxis => _singleAxis;

  /// This build's matrix coordinate; `null` with no `matrix` component / no matrix series.
  ///
  /// Exposed alongside [cartesian]: tests / debugging can directly verify the
  /// "label → cell rectangle" mapping with it, without back-computing from
  /// background primitives.
  MatrixCoord? get matrix => _matrix;

  /// The parallel coordinate built by the most recent [buildInto]; `null` without a `parallel` series.
  ///
  /// Exposed alongside [cartesian] so tests / debugging can directly verify the
  /// "dimension value → pixel" mapping with it, without back-computing from
  /// background primitives.
  ParallelCoord? get parallel => _parallel;

  /// The polar coordinate bound to [seriesIndex]; `null` for non-polar series / out-of-range indexes.
  PolarCoord? polarFor(int seriesIndex) {
    final model = _zoomedModel ?? _model;
    if (seriesIndex < 0 || seriesIndex >= model.series.length) return null;
    if (!model.series[seriesIndex].isPolar) return null;
    return _polar;
  }

  /// The coordinate bound to [seriesIndex].
  ///
  /// `null` for non-cartesian series / out-of-range series indexes; a series' 
  /// axis indexes are validated before building, so an out-of-range config
  /// never reaches here (it throws `ArgumentError` first).
  CartesainCoord? cartesianFor(int seriesIndex) {
    final model = _zoomedModel ?? _model;
    if (seriesIndex < 0 || seriesIndex >= model.series.length) return null;
    final series = model.series[seriesIndex];
    if (!series.isCartesian) return null;
    return _coordForSeries(series, _coords);
  }

  /// The coordinate for a given axis index pair (**lookup helper**).
  ///
  /// For debugging / testing convenience, out-of-range indexes are clamped to
  /// the valid range here; out-of-range configs in option / series are
  /// explicitly rejected by `_assertSupportedScope` before building and are
  /// never silently clamped.
  CartesainCoord? cartesianForAxes(int xAxisIndex, int yAxisIndex) {
    if (_coords.isEmpty) return null;
    final xCount = (_zoomedModel ?? _model).xAxes.length;
    final yCount = (_zoomedModel ?? _model).yAxes.length;
    final x = _clampAxisIndex(xAxisIndex, xCount);
    final y = _clampAxisIndex(yAxisIndex, yCount);
    return _coords[(x: x, y: y)];
  }

  /// The plot area of [seriesIndex]; all series share [plotRect] under a single grid.
  Rect plotRectFor(int seriesIndex) => _plotRect;

  /// The plot area computed by the most recent [buildInto]; [Rect.zero] before any build.
  Rect get plotRect => _plotRect;

  /// The full canvas rectangle passed to the most recent [buildInto]; [Rect.zero] before any build.
  ///
  /// Non-cartesian series (pie) use it for center / radius / label bounds.
  Rect get chartRect => _chartRect;

  /// The interaction model aggregated by the most recent [buildInto]; `null` before any build.
  ///
  /// A new collector and model are created on every [buildInto] (old models
  /// are not reused across frames): after series primitives are replaced
  /// wholesale, old points' pixels and colors are stale. If `buildInto`
  /// throws, it stays `null`.
  InteractionModel? get interaction => _interaction;

  /// The currently effective hover target; `null` when there is no emphasis.
  ///
  /// Automatically normalized to `null` when the target series has
  /// `emphasis.disabled: true` or the index / data item is out of range
  /// (disabling the whole hover emphasis).
  EmphasisTarget? get emphasisTarget => _emphasisTarget;

  /// The current emphasis progress cache (`0..1`); used by the widget to sync state after a partial local rebuild fails.
  double get emphasisProgress => _emphasisProgress;

  /// The tooltip / axisPointer overlay group in the foreground layer (id `interaction-overlay`).
  ///
  /// This group **does not participate in hit testing**: when the pointer lands
  /// on a tooltip, the underlying series can still be hit.
  /// A new empty group is created on every [buildInto], and `InteractionOverlay`
  /// later hangs primitives in it.
  GroupElement? get overlay => _overlay;

  /// The visualMap layout computed by the most recent [buildInto]; `null` when unconfigured / not continuous.
  ///
  /// Exposing the layout instead of making callers recompute it: the color band
  /// geometry, full value range, and current selected interval must come from
  /// the same build as the picture, so Task 9 handle dragging does not get
  /// "drawn here, computed there" when updating state via
  /// [VisualMapLayout.selected].
  VisualMapLayout? get visualMapLayout => _visualMapLayout;

  /// All continuous visualMap controllers drawn by the most recent [buildInto] (in declaration order).
  ///
  /// Each map in the same option has its own color band; each item's
  /// [VisualMapControllerLayout.componentIndex] is both the interaction id
  /// (`visualMap:{i}`) and the index into per-map ranges. [visualMapLayout]
  /// stays as a compatibility alias for the first item's layout.
  List<VisualMapControllerLayout> get visualMapControllers =>
      _visualMapControllers;

  /// Takes the layout of the [componentIndex]-th continuous controller; returns `null` when there is no such component.
  VisualMapControllerLayout? visualMapControllerFor(int componentIndex) {
    for (final controller in _visualMapControllers) {
      if (controller.componentIndex == componentIndex) return controller;
    }
    return null;
  }

  /// The piecewise visualMap legend layout computed by the most recent [buildInto]; `null` when unconfigured / continuous / `show:false`.
  ///
  /// Alongside [visualMapLayout]: the piecewise legend's 20×14 color block /
  /// text geometry comes from the same build, so static screenshots and click
  /// hit testing do not each compute their own.
  PiecewiseVisualMapLayout? get piecewiseVisualMapLayout =>
      _piecewiseVisualMapLayout;

  /// The legend layout computed by the most recent [buildInto]; `null` when unconfigured / `show:false`.
  ///
  /// The scroll legend's [LegendLayout.pageCount] / arrow hit rectangles come
  /// from the same build as the picture; paging and clamping after resize /
  /// theme changes read this same geometry (hidden series still occupy legend
  /// items and usually do not change the page count).
  LegendLayout? get legendLayout => _legendLayout;

  /// The layout of the currently visible slider; `null` when there is no visible slider.
  ///
  /// Read each time, computed fresh from the most recent [buildInto]'s
  /// `plotRect` / `chartRect` and [interactionState]'s zoom range: state
  /// changes on every drag rebuild the whole thing, so the window rectangle
  /// always matches the picture. Before any construction the rectangle is
  /// [Rect.zero], and callers can still safely use it for drag math (invalid
  /// geometry returns the input range unchanged).
  DataZoomLayout? get dataZoomLayout {
    final slider = parseDataZoomSlider(_optionOverrides);
    if (slider == null) return null;
    return layoutDataZoomSlider(
      plotRect: _plotRect,
      chartRect: _chartRect,
      height: slider.height,
      bottom: slider.bottom,
      start: _state.zoomStart,
      end: _state.zoomEnd,
    );
  }

  /// Whether `option['dataZoom']` contains an `inside` item that **targets the 0th x axis**
  /// (wheel zoom / drag pan).
  ///
  /// Only explicit `type: 'inside'` counts: a missing `type` means `slider`
  /// (design §6.1), and non-`Map` items are ignored. y-only / explicit non-0 x
  /// targets do not count as inside zoom (the latter fails explicitly via
  /// `_assertDataZoomScope`). `show` is not checked: that field only affects
  /// slider visibility.
  bool get hasInsideZoom {
    final raw = _optionOverrides?['dataZoom'];
    if (raw == null) return false;
    for (final entry in dataZoomOptionEntries(raw)) {
      if (entry['type'] == 'inside' && dataZoomTargetsX0(entry)) return true;
    }
    return false;
  }

  /// Whether `option['dataZoom']` contains an `inside` interaction item targeting the 0th x axis.
  ///
  /// Synonymous with [hasInsideZoom]; the old name is kept for existing callers,
  /// new code should use this getter and [hasInsideZoomY] to distinguish
  /// directions explicitly.
  bool get hasInsideZoomX => hasInsideZoom;

  /// Whether `option['dataZoom']` contains an `inside` interaction item targeting the 0th y axis.
  ///
  /// A y category axis's `filterMode: 'none'` / `'empty'` is unimplemented (see
  /// [zoomedChartModel]); such configs do not drive y interaction, so wheel /
  /// drag cannot change state with no visible picture change; value / time /
  /// log y axes are unaffected by filterMode.
  bool get hasInsideZoomY {
    final raw = _optionOverrides?['dataZoom'];
    if (raw == null || _model.yAxes.isEmpty) return false;
    final yAxis = _model.yAxes.first;
    if (yAxis.type == AxisType.category) {
      // The window state comes from the first item bound to the 0th y axis; if it is none / empty,
      // zoomedChartModel does not apply the category window, and the interaction should not pretend to be effective.
      final mode = _yCategoryFilterMode;
      if (mode == 'none' || mode == 'empty') return false;
    }
    for (final entry in dataZoomOptionEntries(raw)) {
      if (entry['type'] == 'inside' && dataZoomTargetsY0(entry)) return true;
    }
    return false;
  }

  /// The `filterMode` used by the y category axis window (from the first dataZoom bound to the 0th y axis).
  ///
  /// Returns the default `'filter'` with no y target; non-category y axes do not use this value.
  String get _yCategoryFilterMode {
    final raw = _optionOverrides?['dataZoom'];
    if (raw == null) return 'filter';
    for (final entry in dataZoomOptionEntries(raw)) {
      if (dataZoomTargetsY0(entry)) return dataZoomFilterModeOf(entry);
    }
    return 'filter';
  }

  /// The full option passed at build time; `null` when not provided.
  ///
  /// The only entry point for interaction components (tooltip / axisPointer) to read their own configs.
  Map<String, dynamic>? get option => _optionOverrides;

  /// The registry (later tasks hang renderers with `builder.seriesRegistry.register(...)`).
  SeriesRegistry get seriesRegistry => _registry;

  /// Computes `plotRect`, builds coordinates, and hangs axis geometry on the background layer.
  ///
  /// Repeated calls are safe: background / series layer roots are replaced
  /// wholesale and old roots are detached automatically, and foreground is
  /// rebuilt as a fixed component root + empty overlay group. When either side
  /// of `size` is `<= 0` or non-finite, coordinates and layer mounting still
  /// complete, only `plotRect` degrades to an empty rectangle (downstream
  /// `ChartScene.paintLayer` never draws a zero-size scene anyway).
  ///
  /// Each call creates a new [InteractionCollector] and aggregates it into a
  /// new [interaction] at the end; on failure (throwing), [interaction] stays
  /// `null` and never returns stale points from the previous frame.
  ///
  /// Single grid with multiple axes works; multiple grids / multiple x + dataZoom throw [UnsupportedError].
  void buildInto(ChartScene scene, Size size) {
    _interaction = null;
    _visualMapLayout = null;
    _visualMapControllers = const <VisualMapControllerLayout>[];
    _piecewiseVisualMapLayout = null;
    _legendLayout = null;
    _lastScene = scene;
    _emphasisProgress = 1;
    _assertSupportedScope();

    final insets = _resolveInsets(size);
    final chartRect = _chartRectFor(size);
    _seriesOption = VisualMap.normalizeTargets(_optionOverrides);
    final option = _seriesOption ?? const <String, dynamic>{};
    // dataZoom must be applied before coordinates are built: axis ranges, stacking, and series primitives all come from the same filtered model (design §6.2). x / y are both driven by interaction state; the y category window only filters data under `filterMode: 'filter'` / `'weakFilter'`.
    final model = zoomedChartModel(
      _model,
      start: _state.zoomStart,
      end: _state.zoomEnd,
      yStart: _state.zoomYStart,
      yEnd: _state.zoomYEnd,
      yCategoryFilterMode: _yCategoryFilterMode,
    );
    // The legend single-select initial state: ECharts `LegendModel.optionUpdated` only selects the first item when `selectedMode: 'single'` and there is no explicit selected; series-level legends should hide the other series because of it (AQI draws only Beijing).
    _effectiveHidden = _effectiveHiddenSeries(model, option);
    // Only one shared palette is built per build: series slots, per-item scopes, and legend icons all take colors from here, avoiding "legend one color, drawing another".
    final baseResolved = resolveTheme(
      theme: _theme,
      optionOverrides: _optionOverrides,
    );
    _baseResolved = baseResolved;
    _dataColors = DataColorPalette(
      series: model.series,
      palette: baseResolved.colorPalette,
      option: option,
      visualMapFallbackColors: baseResolved.gradientColor,
    );
    _radarColors = model.series.any((series) => series.type == 'radar')
        ? RadarColorResolver(
            option: option,
            series: model.series,
            palette: baseResolved.colorPalette,
            visualMapFallbackColors: baseResolved.gradientColor,
            dataColors: _dataColors,
          )
        : null;
    // The calendar is a standalone component: its layout is relative to the whole canvas, it does not consume grid insets, and it is unaffected by dataZoom (dataZoom only applies to cartesian category / numeric axes).
    final calendar = model.calendar == null
        ? null
        : CalendarCoord.layout(
            model: model.calendar!,
            chartRect: chartRect,
            locale: locale,
          );
    // The ECharts 6.1 grid default already includes bottom space for legend / dataZoom; components no longer stretch the grid in reverse (otherwise a 400x260 canvas would be squeezed to only 100px high).
    final slider = parseDataZoomSlider(_optionOverrides);
    final legendLayout = layoutLegend(
      model: model,
      option: option,
      theme: _theme,
      measurer: measurer,
      chartRect: chartRect,
      hiddenSeries: hiddenSeries,
      page: _state.legendPage,
      dataColors: _dataColors,
    );
    _legendLayout = legendLayout;
    final hasLegend = legendLayout != null && legendLayout.items.isNotEmpty;
    var plotRect = _plotRectFor(
      size,
      _GridInsets(
        left: insets.left,
        right: insets.right,
        top: insets.top,
        bottom: insets.bottom,
      ),
    );
    // 6.1 `containLabel: true`: the grid four-side insets include the axis label bounding boxes.
    // Build coordinates once with the base insets, measure label widths/heights, then narrow the plot area; the two coordinate builds only do scale computation and produce no primitives, so the cost is negligible.
    if (_containLabel()) {
      Rect shrink(
        ({double left, double right, double top, double bottom}) extents,
      ) =>
          _plotRectFor(
            size,
            _GridInsets(
              left: insets.left + extents.left,
              right: insets.right + extents.right,
              top: insets.top + extents.top,
              bottom: insets.bottom + extents.bottom,
            ),
          );
      final probe = _createCoords(model, plotRect);
      var extents = _labelExtents(model, probe);
      var shrunk = shrink(extents);
      // After shrinking, the axis gets shorter → the `AxisLabelLayout` auto interval step grows, and the labels actually drawn are **another index subset**: wide labels missed during sampling may only appear in the post-shrink subset (C2: a 2000-category y axis once drew labels at x = -108). Measure once more with the labels that will actually be drawn after shrinking and iterate (at most 3 rounds) until the reservation stops growing. Each round only measures dozens of thinned labels and never degrades into 10k measurements.
      for (var pass = 0; pass < 3; pass++) {
        final refined = _labelExtents(model, _createCoords(model, shrunk));
        final grown = (
          left: math.max(extents.left, refined.left),
          right: math.max(extents.right, refined.right),
          top: math.max(extents.top, refined.top),
          bottom: math.max(extents.bottom, refined.bottom),
        );
        if (grown == extents) break;
        extents = grown;
        shrunk = shrink(extents);
      }
      plotRect = shrunk;
    }
    // The visualMap color band only depends on the plot area and data value range and does not change the grid (design §7.2).
    // Each map's value range only counts the visible heatmaps it targets, or a targeted visualMap would be stretched by other heatmaps' extremes (with seriesIndex: 1 it would still map by all heatmaps' 0..1000). Controllers and heatmaps must use the same visualMap item: apply the per-item consumer gate (heatmap > parallel > other visible series), then lay out by component index.
    final visualPlans = _visualMapPlans(option, model);
    final drawController = !_chordOnlyVisualTarget(option, model);
    final resolvedForVisual = resolveTheme(
      theme: _theme,
      optionOverrides: _optionOverrides,
    );
    final continuousIndexes = <int>{};
    final planTargets = <int, int?>{};
    final overrides = <int, VisualMapRange>{};
    final piecewisePlans = <({int componentIndex, int target})>[];
    var calendarContinuousSkipped = false;
    for (final plan in visualPlans) {
      planTargets[plan.componentIndex] = plan.target;
      final rawMap = visualMapOptionAt(
        option['visualMap'],
        plan.componentIndex,
      );
      if (rawMap == null) continue;
      if (isPiecewiseVisualMapOption(rawMap)) {
        piecewisePlans.add((
          componentIndex: plan.componentIndex,
          target: plan.target,
        ));
        continue;
      }
      // The generic continuous color band only has the "vertical + left/bottom" layout; calendar charts' continuous official configs are usually `orient: horizontal / top`, and drawing by the generic layout would land at the wrong position and cover the calendar cells. Color mapping does not depend on the controller, so here only skip the continuous controller and log once. The piecewise type (the official calendar-heatmap) is a horizontal legend and must be drawn normally.
      final target = plan.target;
      if (target >= 0 &&
          target < model.series.length &&
          model.series[target].isCalendar) {
        calendarContinuousSkipped = true;
        continue;
      }
      continuousIndexes.add(plan.componentIndex);
      final range = _state.visualRangeFor(plan.componentIndex);
      if (range != null) overrides[plan.componentIndex] = range;
    }
    if (calendarContinuousSkipped) {
      debugWarn(
        'continuous visualMap controller is not drawn for calendar heatmaps '
        '(the generic controller only supports a vertical left/bottom bar); '
        'color mapping is unaffected.',
        key: 'calendar.visualMapController',
      );
    }
    // Continuous: each visible map is laid out independently; `layoutVisualMaps` internally resolves seriesTargets by componentIndex and reuses the same option.
    final controllers = drawController
        ? layoutVisualMaps(
            option: option,
            chartRect: chartRect,
            dataMin: 0,
            dataMax: 1,
            overrides: overrides,
            componentIndexes: continuousIndexes,
            targetSeriesIndex: (index) => planTargets[index],
          )
        : const <VisualMapControllerLayout>[];
    // Piecewise still draws only the first item (the single-legend shape of the official calendar-heatmap / heatmap-large-piecewise); multiple piecewise controllers are out of this round's scope.
    final piecewisePlan = drawController && piecewisePlans.isNotEmpty
        ? piecewisePlans.first
        : null;
    PiecewiseVisualMapLayout? piecewiseLayout;
    if (piecewisePlan != null) {
      final resolved = drawnVisualMapOption(
        option,
        componentIndex: piecewisePlan.componentIndex,
        seriesIndex: piecewisePlan.target,
      );
      final targets = resolved == null
          ? null
          : VisualMap.targetSeriesIndexes(
              resolved,
              series: option['series'],
            );
      final extent = _heatmapValueExtent(
        model,
        targets: targets,
        visualMap: resolved,
      );
      piecewiseLayout = layoutPiecewiseVisualMap(
        option: option,
        componentIndex: piecewisePlan.componentIndex,
        chartRect: chartRect,
        dataMin: extent.min,
        dataMax: extent.max,
        measurer: measurer,
        theme: _theme,
        fallbackColors: resolvedForVisual.gradientColor,
        seriesIndex: piecewisePlan.target,
      );
    }
    _piecewiseVisualMapLayout = piecewiseLayout;
    _visualMapControllers = controllers;
    _visualMapLayout = controllers.isEmpty ? null : controllers.first.layout;
    final coords = _createCoords(model, plotRect);
    final polar = _createPolar(model, chartRect);
    final singleAxis = _createSingleAxis(model, chartRect);
    final parallel = _createParallel(model, chartRect);
    final matrix = _createMatrix(model, chartRect);

    _coords = coords;
    _cartesian = _coordForAxes(model, coords, 0, 0);
    _polar = polar;
    _singleAxis = singleAxis;
    _parallel = parallel;
    _matrix = matrix;
    _calendar = calendar;
    _plotRect = plotRect;
    _chartRect = chartRect;
    _zoomedModel = model;
    _emphasisTarget = _effectiveTarget(_emphasisTarget, model);

    // Matching ECharts: axes are standalone components drawn only when xAxis / yAxis is explicitly configured; they must also be drawn when there are cartesian series (default axes are filled in by ChartModel).
    // Pure pie / radar / gauge / funnel without configured axes must not draw a meaningless 0/1 axis.
    final hasExplicitAxes = (_optionOverrides?.containsKey('xAxis') ?? false) ||
        (_optionOverrides?.containsKey('yAxis') ?? false);
    final hasCartesianSeries = model.series.any((series) => series.isCartesian);
    final hasThemeRiver =
        model.series.any((series) => series.type == 'themeRiver');
    final hasParallel = model.series.any((series) => series.isParallel);
    final hasMatrix = model.series.any((series) => series.isMatrix);
    final shouldBuildAxes =
        hasExplicitAxes || hasCartesianSeries || polar != null;
    // themeRiver only consumes the horizontal single axis and parallel only consumes parallel coordinates: neither builds / draws cartesian axes (options usually have no xAxis / yAxis). Geometry hangs under the background root alongside cartesian axes.
    final singleAxisGeometry = hasThemeRiver && singleAxis != null
        ? SingleAxisGeometryBuilder(
            coord: singleAxis,
            theme: _theme,
            measurer: measurer,
          ).build()
        : null;
    final parallelGeometry = hasParallel && parallel != null
        ? ParallelAxisGeometryBuilder(
            coord: parallel,
            theme: _theme,
            measurer: measurer,
          ).build()
        : null;
    final matrixGeometry = hasMatrix && matrix != null
        ? MatrixGeometryBuilder(
            coord: matrix,
            theme: _theme,
            measurer: measurer,
          ).build()
        : null;

    if (calendar != null) {
      // Calendar background and cartesian axes can coexist (e.g. a mixed option of calendar + explicit axes), with axis geometry appended as children of the calendar group; a pure calendar chart has only the calendar background.
      final calendarRoot = CalendarComponentBuilder(
        coord: calendar,
        theme: _theme,
        measurer: measurer,
      ).build();
      if (shouldBuildAxes) {
        calendarRoot.add(_buildAxes(model, coords, plotRect, chartRect, polar));
      }
      if (singleAxisGeometry != null) calendarRoot.add(singleAxisGeometry);
      if (parallelGeometry != null) calendarRoot.add(parallelGeometry);
      if (matrixGeometry != null) calendarRoot.add(matrixGeometry);
      calendarRoot.update();
      scene.setLayerRoot(ChartLayer.background, calendarRoot);
    } else if (shouldBuildAxes) {
      final axes = _buildAxes(model, coords, plotRect, chartRect, polar);
      if (singleAxisGeometry != null) axes.add(singleAxisGeometry);
      if (parallelGeometry != null) axes.add(parallelGeometry);
      if (matrixGeometry != null) axes.add(matrixGeometry);
      axes.update();
      scene.setLayerRoot(ChartLayer.background, axes);
    } else if (matrixGeometry != null) {
      // Pure matrix: the background root is the matrix component itself (headers / grid lines), with no extra wrapper layer.
      matrixGeometry.update();
      scene.setLayerRoot(ChartLayer.background, matrixGeometry);
    } else if (singleAxisGeometry != null && parallelGeometry != null) {
      // Mixed (themeRiver + parallel): the two layers of geometry share one background root in a fixed order.
      final extra = GroupElement()
        ..add(singleAxisGeometry)
        ..add(parallelGeometry)
        ..update();
      scene.setLayerRoot(ChartLayer.background, extra);
    } else if (singleAxisGeometry != null) {
      // Pure themeRiver: the background root is the single-axis group itself, with no extra wrapper layer (keeping axis primitive levels stable).
      singleAxisGeometry.update();
      scene.setLayerRoot(ChartLayer.background, singleAxisGeometry);
    } else if (parallelGeometry != null) {
      // Pure parallel: the background root is the parallel axis group itself, likewise with no extra wrapper layer.
      parallelGeometry.update();
      scene.setLayerRoot(ChartLayer.background, parallelGeometry);
    } else {
      scene.setLayerRoot(ChartLayer.background, null);
    }
    final collector = InteractionCollector();
    final seriesRoot = _buildSeries(
      model,
      coords,
      plotRect,
      chartRect,
      collector,
      polar,
      singleAxis,
      parallel,
      matrix,
    );
    scene.setLayerRoot(ChartLayer.series, seriesRoot);
    // The foreground layer's fixed structure: component group + overlay group. The overlay group does not participate in hit testing, so tooltips never block the series below; empty groups are still mounted as usual, so callers can stably get the overlay without null checks.
    final foreground = GroupElement(id: 'interaction-foreground');
    final components = GroupElement(id: 'interaction-components');
    final overlay = GroupElement(id: 'interaction-overlay')
      ..hitTestEnabled = false;
    // Draw dataZoom before legend: legend is the upper layer (6.1 z=4), and the drag bar must not cover legend text or steal legend clicks.
    if (slider != null) {
      components.add(buildDataZoomSlider(
        theme: _theme,
        layout: layoutDataZoomSlider(
          plotRect: plotRect,
          chartRect: chartRect,
          height: slider.height,
          bottom: slider.bottom,
          start: _state.zoomStart,
          end: _state.zoomEnd,
        ),
      ));
    }
    if (hasLegend) {
      components.add(buildLegend(
        layout: legendLayout,
        theme: _theme,
        measurer: measurer,
        hiddenSeries: hiddenSeries,
      ));
    }
    // Shares the already-parsed palette with heatmap cells: without inRange.color, the color band and the cells' fallback color stay consistent.
    final visualPalette = resolvedForVisual.colorPalette;
    for (final controller in controllers) {
      components.add(buildVisualMap(
        layout: controller.layout,
        option: option,
        componentIndex: controller.componentIndex,
        mapOption: controller.option,
        theme: _theme,
        measurer: measurer,
        palette: visualPalette,
      ));
    }
    if (piecewiseLayout != null) {
      components.add(buildPiecewiseVisualMap(
        layout: piecewiseLayout,
        theme: _theme,
        measurer: measurer,
      ));
    }
    final title = buildTitle(
      option: option,
      chartSize: chartRect.size,
      theme: _theme,
      measurer: measurer,
    );
    if (title.children.isNotEmpty) components.add(title);
    foreground
      ..add(components)
      ..add(overlay)
      ..update();
    _overlay = overlay;
    scene.setLayerRoot(ChartLayer.foreground, foreground);

    // Aggregated once after series rendering completes: the model and scene primitives come from the same build, so pixels / colors never mismatch the picture. Empty charts also build a model (with empty points), so callers need no null checks.
    _interaction = _interactionModel(
      model: model,
      collector: collector,
      coords: coords,
      plotRect: plotRect,
      chartRect: chartRect,
      polar: polar,
    );
  }

  /// Rebuilds only the series layer: used when the hover target / animation progress changes.
  ///
  /// **Invariants**
  /// - background (axes), foreground (components + overlay) root nodes stay unchanged;
  /// - on success, the new series root is hung back onto the most recent [buildInto] scene;
  /// - on a throw during building, the previous frame's series root and [interaction] are kept, and nothing is thrown to callers;
  /// - returning `changed == false` means neither target nor progress changed, so callers need no repaint.
  ///
  /// [progress] is the emphasis transition progress `0..1`: `0` is the normal state, `1` is the end state.
  /// Calling this method per frame yields the continuous base → emphasis style without rebuilding other layers.
  ({bool changed, bool failed, Element? root}) rebuildSeries(
    EmphasisTarget? target, {
    double progress = 1,
  }) {
    final model = _zoomedModel;
    final scene = _lastScene;
    if (model == null ||
        _cartesian == null ||
        _coords.isEmpty ||
        _interaction == null ||
        scene == null) {
      return (changed: false, failed: false, root: null);
    }
    final effective = _effectiveTarget(target, model);
    final nextProgress = progress.isFinite ? progress.clamp(0.0, 1.0) : 1.0;
    if (effective == _emphasisTarget &&
        (nextProgress - _emphasisProgress).abs() < 1e-9) {
      return (changed: false, failed: false, root: null);
    }
    final previousTarget = _emphasisTarget;
    final previousProgress = _emphasisProgress;
    _emphasisTarget = effective;
    _emphasisProgress = nextProgress;
    final collector = InteractionCollector();
    final Element? root;
    try {
      root = _buildSeries(
        model,
        _coords,
        _plotRect,
        _chartRect,
        collector,
        _polar,
        _singleAxis,
        _parallel,
        _matrix,
      );
    } on Object {
      // Hover is a high-frequency path: a single frame's build failure must not erase the previous frame, nor let the exception bubble up to the widget tree. Target / progress are rolled back together, and the next hover can retry.
      _emphasisTarget = previousTarget;
      _emphasisProgress = previousProgress;
      return (changed: false, failed: true, root: null);
    }
    scene.setLayerRoot(ChartLayer.series, root);
    _interaction = _interactionModel(
      model: model,
      collector: collector,
      coords: _coords,
      plotRect: _plotRect,
      chartRect: _chartRect,
      polar: _polar,
    );
    return (changed: true, failed: false, root: root);
  }

  /// Discards the cached hover target / progress without rebuilding primitives.
  ///
  /// The widget layer is the sole owner of emphasis state; call this method before full rebuilds such as resize, so stale targets under old geometry are not applied again by `buildInto`.
  void clearEmphasis() {
    _emphasisTarget = null;
    _emphasisProgress = 1;
  }

  /// Normalizes the hover target: out-of-range / hidden series / `emphasis.disabled` → `null`.
  ///
  /// Exposed so the widget layer can judge before starting an animation "whether this target will really change the picture".
  EmphasisTarget? resolveEmphasisTarget(EmphasisTarget? target) {
    final model = _zoomedModel;
    if (model == null) return null;
    return _effectiveTarget(target, model);
  }

  /// The emphasis config of the given target (for the widget layer to read animation duration / switches).
  EmphasisConfig? emphasisConfigFor(EmphasisTarget? target) {
    final model = _zoomedModel;
    final effective = target == null ? null : resolveEmphasisTarget(target);
    if (model == null || effective == null) return null;
    return EmphasisConfig.fromSeries(
      model.series[effective.seriesIndex].raw,
      option: _optionOverrides,
    );
  }

  /// Validates the hover target and normalizes it: out-of-range / hidden series / `emphasis.disabled` → null.
  EmphasisTarget? _effectiveTarget(EmphasisTarget? target, ChartModel model) {
    if (target == null) return null;
    final index = target.seriesIndex;
    if (index < 0 || index >= model.series.length) return null;
    if (hiddenSeries.contains(index)) return null;
    final series = model.series[index];
    if (target.scope == EmphasisScope.item) {
      final dataIndex = target.dataIndex;
      if (dataIndex == null ||
          dataIndex < 0 ||
          dataIndex >= series.data.length) {
        return null;
      }
    }
    final config = EmphasisConfig.fromSeries(
      series.raw,
      option: _optionOverrides,
    );
    return config.disabled ? null : target;
  }

  /// Validates the SP6-A1 supported scope: single grid with multiple axes is fine, multiple grids fail explicitly.
  ///
  /// Silently clamping multiple grids / axes with gridIndex to grid 0 would draw a picture that "looks normal but has misaligned data", which is harder to debug than throwing. Multiple x + dataZoom is likewise an unsupported combination: dataZoom only applies to the 0th x axis and must not mislead users into thinking all x axes zoom together.
  void _assertSupportedScope() {
    final rawGrids = <Object?>[_grid, _optionOverrides?['grid']];
    if (rawGrids.any((raw) => raw is List && raw.length > 1)) {
      throw UnsupportedError(
        'ChartBuilder supports SP6-A1 single-grid multi-axis scope only: '
        '`grid` arrays with more than one entry (multi-grid) are not '
        'supported. Use one grid object and multiple xAxis / yAxis entries.',
      );
    }
    for (var i = 0; i < _model.xAxes.length; i++) {
      if (_model.xAxes[i].gridIndex != 0) {
        throw UnsupportedError(
          'ChartBuilder supports SP6-A1 single-grid scope only: xAxis[$i] '
          'declares gridIndex ${_model.xAxes[i].gridIndex}; multi-grid is '
          'not implemented.',
        );
      }
    }
    for (var i = 0; i < _model.yAxes.length; i++) {
      if (_model.yAxes[i].gridIndex != 0) {
        throw UnsupportedError(
          'ChartBuilder supports SP6-A1 single-grid scope only: yAxis[$i] '
          'declares gridIndex ${_model.yAxes[i].gridIndex}; multi-grid is '
          'not implemented.',
        );
      }
    }
    // Calendar mixed with cartesian series is outside the SP6-B4 subset: they need different clip rectangles (calendar hugs the whole canvas, cartesian hugs plotRect), and sharing one clip would inevitably silently clip one side.
    final hasCalendar = _model.series.any((item) => item.isCalendar);
    final hasCartesian = _model.series.any((item) => item.isCartesian);
    if (hasCalendar && hasCartesian) {
      throw UnsupportedError(
        'ChartBuilder SP6-B4 supports calendar series as a standalone '
        'coordinate system: mixing coordinateSystem "calendar" with '
        'cartesian series would need per-series clip rects and is not '
        'implemented.',
      );
    }
    final hasMatrix = _model.series.any((item) => item.isMatrix);
    if (hasMatrix &&
        (hasCartesian || hasCalendar || _model.polars.isNotEmpty)) {
      throw UnsupportedError(
        'ChartBuilder supports coordinateSystem "matrix" as a standalone '
        'coordinate system: mixing matrix series with cartesian / calendar / '
        'polar series would need per-series coordinate backgrounds and clip '
        'rects and is not implemented.',
      );
    }
    for (var i = 0; i < _model.series.length; i++) {
      final series = _model.series[i];
      if (series.gridIndex != 0) {
        throw UnsupportedError(
          'ChartBuilder supports SP6-A1 single-grid scope only: series[$i] '
          '(${series.type}) declares gridIndex ${series.gridIndex}; '
          'multi-grid is not implemented.',
        );
      }
      if (series.isPolar) {
        if (series.polarIndex != 0) {
          throw UnsupportedError(
            'ChartBuilder supports SP6-B3 single-polar scope only: series[$i] '
            '(${series.type}) declares polarIndex ${series.polarIndex}; '
            'multiple polar coordinates are not implemented.',
          );
        }
        if (series.angleAxisIndex != 0) {
          throw UnsupportedError(
            'ChartBuilder supports SP6-B3 single-polar scope only: series[$i] '
            '(${series.type}) declares angleAxisIndex '
            '${series.angleAxisIndex}; multiple angle axes are not implemented.',
          );
        }
        if (series.radiusAxisIndex != 0) {
          throw UnsupportedError(
            'ChartBuilder supports SP6-B3 single-polar scope only: series[$i] '
            '(${series.type}) declares radiusAxisIndex '
            '${series.radiusAxisIndex}; multiple radius axes are not '
            'implemented.',
          );
        }
      }
      if (!series.isCartesian) continue;
      if (series.xAxisIndex < 0 || series.xAxisIndex >= _model.xAxes.length) {
        throw ArgumentError.value(
          series.xAxisIndex,
          'series[$i].xAxisIndex',
          'x axis index is out of range (0..${_model.xAxes.length - 1})',
        );
      }
      if (series.yAxisIndex < 0 || series.yAxisIndex >= _model.yAxes.length) {
        throw ArgumentError.value(
          series.yAxisIndex,
          'series[$i].yAxisIndex',
          'y axis index is out of range (0..${_model.yAxes.length - 1})',
        );
      }
    }
    _assertPolarScope();
    _assertParallelScope();
    _assertDataZoomScope();
  }

  /// Validates the parallel-coordinates subset: a single `parallel` component, non-0 `parallelIndex`, and vertical layout all fail explicitly.
  ///
  /// `axisExpandable` only affects the look (fold / expand on axes), so it degrades to "spread evenly" with one debug log instead of silently changing the axis count.
  void _assertParallelScope() {
    final hasParallelSeries = _model.series.any((series) => series.isParallel);
    if (!hasParallelSeries) return;
    final parallel = _model.parallel;
    if (parallel == null) return;
    if (parallel.raw['layout'] == 'vertical') {
      throw UnsupportedError(
        'parallel.layout "vertical" is not implemented: the parallel subset '
        'lays axes out horizontally (default layout).',
      );
    }
    if (parallel.raw['axisExpandable'] == true) {
      debugWarn(
        'parallel.axisExpandable is not implemented; all axes are laid out '
        'evenly across the parallel rect.',
        key: 'parallel.axisExpand',
      );
    }
    for (var i = 0; i < _model.series.length; i++) {
      final series = _model.series[i];
      if (!series.isParallel) continue;
      if (series.parallelIndex != 0) {
        throw UnsupportedError(
          'ChartBuilder supports a single parallel coordinate system only: '
          'series[$i] (${series.type}) declares parallelIndex '
          '${series.parallelIndex}; multiple `parallel` components are not '
          'implemented.',
        );
      }
    }
  }

  /// Validates the SP6-B3 single polar scope.
  ///
  /// Multiple polars / multiple angle axes / multiple radius axes / non-0 axis indexes all fail explicitly: silently taking item 0 would draw series onto the wrong coordinate system, which is harder to debug than throwing.
  void _assertPolarScope() {
    final hasPolarSeries = _model.series.any((item) => item.isPolar);
    if (_model.polars.length > 1) {
      throw UnsupportedError(
        'ChartBuilder supports SP6-B3 single-polar scope only: the option '
        'declares ${_model.polars.length} polar components. Use one '
        '`polar` object.',
      );
    }
    if (hasPolarSeries && _model.polars.isEmpty) {
      throw UnsupportedError(
        'series declares coordinateSystem: "polar" but no polar component '
        'was parsed. SP6-B3 does not fall back to cartesian2d.',
      );
    }
    if (_model.angleAxes.length > 1) {
      throw UnsupportedError(
        'ChartBuilder supports SP6-B3 single-polar scope only: '
        '${_model.angleAxes.length} angleAxis entries are not supported.',
      );
    }
    if (_model.radiusAxes.length > 1) {
      throw UnsupportedError(
        'ChartBuilder supports SP6-B3 single-polar scope only: '
        '${_model.radiusAxes.length} radiusAxis entries are not supported.',
      );
    }
    for (var i = 0; i < _model.angleAxes.length; i++) {
      if (_model.angleAxes[i].polarIndex != 0) {
        throw UnsupportedError(
          'ChartBuilder supports SP6-B3 single-polar scope only: '
          'angleAxis[$i] declares polarIndex '
          '${_model.angleAxes[i].polarIndex}.',
        );
      }
    }
    for (var i = 0; i < _model.radiusAxes.length; i++) {
      if (_model.radiusAxes[i].polarIndex != 0) {
        throw UnsupportedError(
          'ChartBuilder supports SP6-B3 single-polar scope only: '
          'radiusAxis[$i] declares polarIndex '
          '${_model.radiusAxes[i].polarIndex}.',
        );
      }
    }
    if (_model.polars.isNotEmpty &&
        _model.angleAxes.isNotEmpty &&
        _model.radiusAxes.isNotEmpty) {
      final bothValue = _model.angleAxes.first.type != AxisType.category &&
          _model.radiusAxes.first.type != AxisType.category;
      if (bothValue) {
        for (var i = 0; i < _model.series.length; i++) {
          final series = _model.series[i];
          if (!series.isPolar) continue;
          if (series.type == 'bar') {
            throw UnsupportedError(
              'BarSeriesRenderer on polar needs exactly one category axis '
              '(angleAxis or radiusAxis); series[$i] is on two value axes.',
            );
          }
          if (series.stack != null) {
            throw UnsupportedError(
              'Polar stacking with two value axes is not supported: series[$i] '
              '(${series.type}) declares stack "${series.stack}". Use one '
              'category axis for stacking, or remove stack.',
            );
          }
        }
      }
    }
    // dataZoom is a cartesian-only component: polar does no "fake zoom" or silent ignoring.
    final dataZoom = _optionOverrides?['dataZoom'];
    if (_model.polars.isNotEmpty && dataZoom != null) {
      final entries = dataZoom is List ? dataZoom : <Object?>[dataZoom];
      if (entries.isNotEmpty) {
        throw UnsupportedError(
          'ChartBuilder dataZoom is cartesian-only: the option combines '
          '`polar` with dataZoom. Remove dataZoom or use a cartesian chart '
          '(SP6-B3 does not implement polar dataZoom).',
        );
      }
    }
  }

  /// dataZoom x targets only support the 0th x axis, but y-only / vertical / empty arrays must not be killed along with it.
  ///
  /// Exact rules:
  /// - `dataZoom: []` / no valid items / only `yAxisIndex` / only
  ///   `orient:'vertical'` → ignored;
  /// - Explicit `xAxisIndex: 0` (or a list containing 0) → allowed;
  /// - Explicit non-0 x target → throws [UnsupportedError];
  /// - Neither written and orient is not vertical (default: all x axes) and the chart has multiple x axes → throws [UnsupportedError].
  void _assertDataZoomScope() {
    final raw = _optionOverrides?['dataZoom'];
    if (raw == null) return;
    final xCount = _model.xAxes.length;
    for (final entry in dataZoomOptionEntries(raw)) {
      final target = dataZoomXTargetOf(entry);
      if (!target.targetsX) continue;
      if (target.implicitAllX) {
        if (xCount > 1) {
          throw UnsupportedError(
            'ChartBuilder dataZoom supports xAxisIndex 0 only: the option '
            'declares $xCount x axes and this dataZoom entry targets all '
            'of them implicitly. Add xAxisIndex: 0 or remove dataZoom.',
          );
        }
        continue;
      }
      for (final index in target.axisIndices) {
        if (index < 0 || index >= xCount) {
          throw ArgumentError.value(
            index,
            'dataZoom.xAxisIndex',
            'x axis index is out of range (0..${xCount - 1})',
          );
        }
        if (index != 0) {
          throw UnsupportedError(
            'ChartBuilder dataZoom supports xAxisIndex 0 only: the option '
            'targets xAxisIndex $index. Multi-x dataZoom is not supported '
            'by SP6-A1.',
          );
        }
      }
    }
  }

  /// ECharts default: value / log axes draw splitLine, category / time do not.
  static bool _defaultSplitLine(AxisType type) =>
      type == AxisType.value || type == AxisType.log;

  /// Reads `option['xAxis'|'yAxis'][axisIndex]['splitLine'|'splitArea']['show']`.
  ///
  /// Single-axis / array forms both take the item by [axisIndex]; unconfigured / non-boolean values return `null` and are left to the per-axis default fallback. With multiple axes each axis is independent — do not look only at the first item.
  bool? _resolveAxisShow(
    String axisKey,
    String component, {
    int axisIndex = 0,
  }) {
    final raw = _optionOverrides?[axisKey];
    final axis = raw is List
        ? (axisIndex >= 0 && axisIndex < raw.length ? raw[axisIndex] : null)
        : (axisIndex == 0 ? raw : null);
    if (axis is! Map) return null;
    final nested = axis[component];
    if (nested is! Map) return null;
    final show = nested['show'];
    return show is bool ? show : null;
  }

  /// Builds polar coordinates (single polar, SP6-B3).
  ///
  /// The center / radius are relative to the **whole canvas** (matching ECharts `getCircleLayout`), not the `grid` `plotRect`. Axis ranges shrink by legend-hidden series (same rule as cartesian coordinates).
  /// Builds the horizontal single-axis coordinate; returns `null` without `themeRiver`.
  ///
  /// The single axis only consumes the x component of themeRiver's `[x, value, category]` triples; the axis rectangle comes from `singleAxis.left/top/right/bottom` insets relative to the **whole canvas** (same rule as ECharts `Single#getRect()`, does not consume grid).
  SingleAxisCoord? _createSingleAxis(ChartModel model, Rect chartRect) {
    final single = model.singleAxis;
    if (single == null) return null;
    if (!model.series.any((series) => series.type == 'themeRiver')) return null;
    // dataZoom only applies to cartesian coordinates; single-axis zoom for themeRiver is unimplemented, so explicitly note that "the picture is still the full data" instead of letting callers think zoom took effect.
    final dataZoom = _optionOverrides?['dataZoom'];
    if (dataZoom != null && dataZoomOptionEntries(dataZoom).isNotEmpty) {
      debugWarn(
        'themeRiver singleAxis zoom is not implemented; dataZoom is ignored '
        'and the full data is shown.',
        key: 'themeRiver.dataZoom',
      );
    }
    if (chartRect.width <= 0 || chartRect.height <= 0) return null;

    final extent = _singleAxisExtent(model, single);
    return SingleAxisCoord.layout(
      model: single,
      chartRect: chartRect,
      dataMin: extent.min,
      dataMax: extent.max,
      locale: locale,
    );
  }

  /// The data range of themeRiver's x component (milliseconds for time axes); empty data falls back to `0..1`.
  static ({num min, num max}) _singleAxisExtent(
    ChartModel model,
    SingleAxisModel single,
  ) {
    if (single.isCategory) {
      final count = single.data?.length ?? 0;
      return (min: 0, max: count <= 1 ? 1 : count - 1);
    }
    num? lo;
    num? hi;
    for (final series in model.series) {
      if (series.type != 'themeRiver') continue;
      for (final item in series.data) {
        final values = item is List
            ? item
            : item is Map && item['value'] is List
                ? item['value'] as List
                : null;
        if (values == null || values.isEmpty) continue;
        final x = parseSingleAxisValue(values[0]);
        if (x == null || !x.isFinite) continue;
        if (lo == null || x < lo) lo = x;
        if (hi == null || x > hi) hi = x;
      }
    }
    if (lo == null || hi == null) return (min: 0, max: 1);
    if (lo == hi) return (min: lo, max: lo + 1);
    return (min: lo, max: hi);
  }

  /// Builds parallel coordinates; returns `null` with no `parallel` component / axes or no `parallel` series.
  ///
  /// The axis rectangle comes from `parallel.left/top/right/bottom` insets relative to the **whole canvas** (same rule as ECharts `Parallel.resize`'s `getLayoutRect`, does not consume grid).
  /// Value ranges shrink by legend-hidden series (same rule as cartesian axes).
  ParallelCoord? _createParallel(ChartModel model, Rect chartRect) {
    final parallel = model.parallel;
    if (parallel == null || parallel.axes.isEmpty) return null;
    if (!model.series.any((series) => series.isParallel)) return null;
    if (chartRect.width <= 0 || chartRect.height <= 0) return null;
    // dataZoom is a cartesian-only component: parallel coordinates do no "fake zoom".
    final dataZoom = _optionOverrides?['dataZoom'];
    if (dataZoom != null && dataZoomOptionEntries(dataZoom).isNotEmpty) {
      debugWarn(
        'parallel axes do not support dataZoom; the full data is shown.',
        key: 'parallel.dataZoom',
      );
    }
    final extents = hiddenSeries.isEmpty
        ? model.parallelExtents
        : model.parallelExtentsExcluding(hiddenSeries);
    return ParallelCoord.layout(
      model: parallel,
      chartRect: chartRect,
      extents: extents,
    );
  }

  /// Builds matrix coordinates; returns `null` with no `matrix` component / no matrix series / empty dimensions.
  ///
  /// The matrix rectangle is inset relative to the **whole canvas** (same ECharts `getLayoutRect` rule, does not consume `grid`); with empty dimension data, `MatrixCoord.layout` logs one debug line and returns `null`, and background and series are both skipped, so no wrong chart of "headers without data" is drawn.
  MatrixCoord? _createMatrix(ChartModel model, Rect chartRect) {
    final matrix = model.matrix;
    if (matrix == null) return null;
    if (!model.series.any((series) => series.isMatrix)) return null;
    return MatrixCoord.layout(model: matrix, chartRect: chartRect);
  }

  PolarCoord? _createPolar(ChartModel model, Rect chartRect) {
    if (model.polars.isEmpty ||
        model.angleAxes.isEmpty ||
        model.radiusAxes.isEmpty) {
      return null;
    }
    if (chartRect.width <= 0 || chartRect.height <= 0) {
      // Returns null on illegal sizes; the series layer skips polar drawing but still keeps the "this is a polar chart" semantics (never degrading to cartesian coordinates).
      return null;
    }
    final polarModel = model.polars.first;
    final angleAxis = model.angleAxes.first;
    final radiusAxis = model.radiusAxes.first;
    final hidden = hiddenSeries;
    final angleExtents = hidden.isEmpty
        ? model.angleExtents
        : model.angleExtentsExcluding(hidden);
    final radiusExtents = hidden.isEmpty
        ? model.radiusExtents
        : model.radiusExtentsExcluding(hidden);
    final angleExtent = angleExtents.first;
    final radiusExtent = radiusExtents.first;

    final center = Offset(
      chartRect.left + polarModel.centerXDx(chartRect.width),
      chartRect.top + polarModel.centerYDy(chartRect.height),
    );
    final radius = polarModel.radiusPixels(chartRect.width, chartRect.height);
    final inner =
        polarModel.innerRadiusPixels(chartRect.width, chartRect.height);
    // ECharts `setAxis`: angleAxis.inverse = inverse !== clockwise.
    final angleInverse = angleAxis.inverse != angleAxis.clockwise;
    final startAngle = angleAxis.startAngle;
    final endAngle =
        angleAxis.endAngle ?? startAngle + (angleInverse ? -360 : 360);

    return PolarCoord(
      center: center,
      radius: radius,
      innerRadius: inner.clamp(0.0, radius).toDouble(),
      angleScale: angleAxis.createScale(
        angleExtent.min,
        angleExtent.max,
        locale: locale,
      ),
      radiusScale: radiusAxis.createScale(
        radiusExtent.min,
        radiusExtent.max,
        locale: locale,
      ),
      startAngle: startAngle,
      endAngle: endAngle,
      radiusInverse: radiusAxis.inverse,
      angleBoundaryGap: angleAxis.boundaryGap,
      radiusBoundaryGap: radiusAxis.boundaryGap,
      angleAxisIndex: 0,
      radiusAxisIndex: 0,
    );
  }

  /// Reads `option[axisKey][component]['show']`, defaulting to [defaultValue] when unconfigured.
  bool _resolveComponentShow(
    String axisKey,
    String component, {
    int axisIndex = 0,
    bool defaultValue = true,
  }) =>
      _resolveAxisShow(axisKey, component, axisIndex: axisIndex) ??
      defaultValue;

  /// Builds one cartesian coordinate sharing [plotRect] for each `(xAxisIndex, yAxisIndex)` combination, using [plotRect] and [model]'s `xExtents/yExtents`.
  ///
  /// [model] is the dataZoom-filtered effective model; each axis's range is recomputed by the zoom range first, then legend-hidden series are excluded (design §5.2 + §6.2 order). ECharts `Grid.ts` likewise builds a `Cartesian2D` per x/y combination; multiple axes on a single grid only share the same `plotRect`, with independent axis scales.
  Map<({int x, int y}), CartesainCoord> _createCoords(
    ChartModel model,
    Rect plotRect,
  ) {
    final hidden = hiddenSeries;
    final xExtents =
        hidden.isEmpty ? model.xExtents : model.xExtentsExcluding(hidden);
    final yExtents =
        hidden.isEmpty ? model.yExtents : model.yExtentsExcluding(hidden);
    final coords = <({int x, int y}), CartesainCoord>{};
    for (var x = 0; x < model.xAxes.length; x++) {
      for (var y = 0; y < model.yAxes.length; y++) {
        final xExtent = xExtents[x];
        final yExtent = yExtents[y];
        coords[(x: x, y: y)] = CartesainCoord(
          plotRect: plotRect,
          xAxis: model.xAxes[x],
          yAxis: model.yAxes[y],
          xMin: xExtent.min,
          xMax: xExtent.max,
          yMin: yExtent.min,
          yMax: yExtent.max,
          xAxisIndex: x,
          yAxisIndex: y,
          locale: locale,
        );
      }
    }
    return coords;
  }

  /// An out-of-range axis index → clamped to `[0, length - 1]` (same extent rule as [ChartModel]).
  static int _clampAxisIndex(int index, int length) {
    if (length <= 1) return 0;
    if (index < 0) return 0;
    if (index >= length) return length - 1;
    return index;
  }

  CartesainCoord? _coordForAxes(
    ChartModel model,
    Map<({int x, int y}), CartesainCoord> coords,
    int xAxisIndex,
    int yAxisIndex,
  ) {
    final x = _clampAxisIndex(xAxisIndex, model.xAxes.length);
    final y = _clampAxisIndex(yAxisIndex, model.yAxes.length);
    return coords[(x: x, y: y)];
  }

  CartesainCoord? _coordForSeries(
    SeriesModel series,
    Map<({int x, int y}), CartesainCoord> coords,
  ) {
    final model = _zoomedModel ?? _model;
    return _coordForAxes(
      model,
      coords,
      series.xAxisIndex,
      series.yAxisIndex,
    );
  }

  /// The persistent-state hiding + single-select legend initial hiding.
  ///
  /// Only derived when the user has no explicit hiding yet (`hiddenSeries` is empty): otherwise, after clicking "the second legend item", `hiddenSeries` is already non-empty and must not be overwritten by the initial state again.
  /// Data-item-level legends (`legend.data` holds data item names) are not mapped to series yet and stay an empty set.
  Set<int> _effectiveHiddenSeries(
    ChartModel model,
    Map<String, dynamic> option,
  ) {
    final base = Set<int>.of(_state.hiddenSeries);
    if (base.isNotEmpty) return base;
    final selection = legendSingleSeriesSelection(model, option);
    if (!selection.single || selection.selectedSeries == null) return base;
    return <int>{
      for (final index in selection.coveredSeries)
        if (index != selection.selectedSeries) index,
    };
  }

  /// The per-visualMap consumer gate + target series selection.
  ///
  /// Only joins the result when "that map hits at least one visible target series, and that series actually consumes its type / channel" (see [VisualMapCapabilities]). The selection order keeps the old rule: heatmap first, then parallel, then the first supported visible series.
  /// `show: false` entries are skipped (the controller is not drawn, but the visual channel is still consumed by series).
  List<({int componentIndex, int target})> _visualMapPlans(
    Map<String, dynamic> option,
    ChartModel model,
  ) {
    final raw = option['visualMap'];
    if (raw == null) return const <({int componentIndex, int target})>[];
    final entries = raw is List ? raw : <Object?>[raw];
    final plans = <({int componentIndex, int target})>[];
    for (var index = 0; index < entries.length; index++) {
      final entry = entries[index];
      if (entry is! Map) continue;
      final map = entry is Map<String, dynamic>
          ? entry
          : Map<String, dynamic>.from(entry);
      if (map['show'] == false) continue;
      final target = _visualMapTargetFor(map, model, option['series']);
      if (target == null) continue;
      plans.add((componentIndex: index, target: target));
    }
    if (plans.isEmpty) {
      // No warning when there are no visible entries (`show:false` is an explicit hide, not a consumer capability gap); only disclose once when there are entries but none of them has a consumer.
      final hasVisibleEntry = entries.any(
        (entry) => entry is Map && entry['show'] != false,
      );
      if (hasVisibleEntry) {
        debugWarn(
          'visualMap targets only series types that do not consume its '
          'visuals; the controller is not drawn.',
          key: 'visualMap.noConsumer',
        );
      }
    }
    return plans;
  }

  /// A single map's target series: heatmap → parallel → the first supported visible series.
  int? _visualMapTargetFor(
    Map<String, dynamic> map,
    ChartModel model,
    Object? seriesOption,
  ) {
    bool supports(int index) {
      if (hiddenSeries.contains(index)) return false;
      final targets = VisualMap.targetSeriesIndexes(
        map,
        series: seriesOption,
      );
      if (targets != null && !targets.contains(index)) return false;
      return _visualEntrySupported(model.series[index], map);
    }

    for (var i = 0; i < model.series.length; i++) {
      if (model.series[i].type == 'heatmap' && supports(i)) return i;
    }
    for (var i = 0; i < model.series.length; i++) {
      if (model.series[i].isParallel && supports(i)) return i;
    }
    for (var i = 0; i < model.series.length; i++) {
      if (supports(i)) return i;
    }
    return null;
  }

  /// The component count of `option['visualMap']` (a single object counts as 1, unconfigured as 0).
  static int _visualMapComponentCount(Object? option) {
    if (option is! Map) return 0;
    final raw = option['visualMap'];
    if (raw == null) return 0;
    return raw is List ? raw.length : 1;
  }

  /// With only chord series, visualMap has no consumer: do not draw the color band and log one debug line.
  ///
  /// chord node colors come from the palette / itemStyle and have no `visualMap.dimension` semantics; continuing to draw the color band would mislead readers into thinking node colors correspond to numbers.
  bool _chordOnlyVisualTarget(
    Map<String, dynamic> option,
    ChartModel model,
  ) {
    final raw = option['visualMap'];
    if (raw == null) return false;
    final hasChord = model.series.any((series) => series.type == 'chord');
    if (!hasChord) return false;
    final hasConsumer = _hasSupportedVisualTarget(model, raw);
    // When mixed with parallel, keep the controller: parallel itself consumes visualMap colors, and the color band is actually meaningful for it, so it must not be hidden by the "only chord" rule.
    if (!hasConsumer && !_visualMapHidden(raw)) {
      debugWarn(
        'visualMap coloring for chord series is not implemented; nodes use '
        'the series palette and the visualMap controller is not drawn.',
        key: 'chord.visualMap',
      );
    }
    return !hasConsumer;
  }

  /// Whether at least one visible series actually consumes some channel of this visualMap config.
  ///
  /// [visualMapSupportedBySeries] is the only capability source; the same series can be hit by multiple visualMaps, so check item by item (only looking at the first would misjudge "only the second one supports it" as no consumer). `parallel` is also covered by the capability table (continuousColor).
  bool _hasSupportedVisualTarget(
    ChartModel model,
    Object? visualMap,
  ) {
    for (var i = 0; i < model.series.length; i++) {
      if (hiddenSeries.contains(i)) continue;
      final entries = allVisualMapOptionsForSeries(
        visualMap,
        seriesIndex: i,
        series: _seriesOption?['series'] ?? _optionOverrides?['series'],
      );
      for (final entry in entries) {
        if (visualMapSupportedBySeries(model.series[i].type, entry)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Whether all entries of `option['visualMap']` are explicitly `show: false`.
  ///
  /// Both single-object / array forms are accepted; non-Map entries are ignored. With no Map entries at all, returns `false` (treated as unconfigured / visible), keeping the print warning.
  static bool _visualMapHidden(Object raw) {
    final entries = raw is List ? raw : <Object?>[raw];
    var sawEntry = false;
    for (final entry in entries) {
      if (entry is! Map) continue;
      sawEntry = true;
      if (entry['show'] != false) return false;
    }
    return sawEntry;
  }

  /// Whether a single visualMap is actually consumed by [series] (processor capability + coordinate system exceptions).
  ///
  /// - polar scatter consumes visualMap neither piecewise nor continuously;
  /// - calendar scatter only implements piecewise colors, so the continuous controller is skipped separately;
  /// - polar line's continuous / piecewise mapping is both explicitly skipped by the renderer.
  static bool _visualEntrySupported(
    SeriesModel series,
    Map<String, dynamic> entry,
  ) {
    if (series.type == 'scatter') {
      final piecewise = isPiecewiseVisualMapOption(entry);
      if (series.isPolar) return false;
      if (series.isCalendar && !piecewise) return false;
    }
    if (series.type == 'line' && series.isPolar) return false;
    return visualMapSupportedBySeries(series.type, entry);
  }

  /// The value extremes of visible heatmaps / parallel coordinates; falls back to `0..1` with no valid values.
  ///
  /// When [targets] is non-empty, only those series indexes are counted (the drawn visualMap's `seriesIndex` targets); `null` means all visible heatmap / parallel series. Hidden series do not participate (same rule as axis ranges / rendering); non-finite values are skipped.
  ///
  /// [visualMap] is the visualMap item for the current controller: parallel coordinates use it to resolve `dimension` (defaulting to the last numeric dimension). Heatmaps ignore this field (the value component is fixed).
  ///
  /// **radar-only**: ECharts `VisualMapModel.defaultOption` is `min: 0` /
  /// `max: 200` (not auto-expanded by data extremes). Without heatmap / parallel but with radar, fall back to this default pair, or the color band would show the data extremes `0..1` (the old EX-radar2 deviation).
  ({num min, num max}) _heatmapValueExtent(
    ChartModel model, {
    Set<int>? targets,
    Map<String, dynamic>? visualMap,
  }) {
    num? lo;
    num? hi;
    var hasHeatmap = false;
    var hasRadar = false;
    final rawDimension = visualMap?['dimension'];
    final num? dimension = rawDimension is num
        ? rawDimension
        : rawDimension is String
            ? num.tryParse(rawDimension.trim())
            : null;
    final invalidDimension = rawDimension != null && dimension == null;
    for (var i = 0; i < model.series.length; i++) {
      if (hiddenSeries.contains(i)) continue;
      if (targets != null && !targets.contains(i)) continue;
      final series = model.series[i];
      if (series.type == 'radar') hasRadar = true;
      if (series.type == 'parallel') {
        if (invalidDimension) continue;
        final dim = VisualMap.resolveDataDimension(series.data, dimension);
        if (dim == null) continue;
        for (final row in series.data) {
          final value = _asFiniteNum(VisualMap.dimensionValue(row, dim));
          if (value == null) continue;
          if (lo == null || value < lo) lo = value;
          if (hi == null || value > hi) hi = value;
        }
        continue;
      }
      if (series.type != 'heatmap') continue;
      hasHeatmap = true;
      // Cartesian heatmap values are in component 2; calendar heatmap `[date, value]` values are in component 1 ([SeriesModel.valueIndex] already dispatches by coordinate system).
      for (final value in series.componentValues(series.valueIndex)) {
        final number = _asFiniteNum(value);
        if (number == null) continue;
        if (lo == null || number < lo) lo = number;
        if (hi == null || number > hi) hi = number;
      }
    }
    if (lo != null && hi != null) return (min: lo, max: hi);
    if (!hasHeatmap && hasRadar) return (min: 0, max: 200);
    return (min: 0, max: 1);
  }

  static num? _asFiniteNum(Object? value) {
    final number = value is num
        ? value
        : value is String
            ? num.tryParse(value.trim())
            : null;
    if (number == null || !number.isFinite) return null;
    return number;
  }

  /// Aggregates one build's interaction model; each cartesian series carries its own coord mapping.
  InteractionModel _interactionModel({
    required ChartModel model,
    required InteractionCollector collector,
    required Map<({int x, int y}), CartesainCoord> coords,
    required Rect plotRect,
    required Rect chartRect,
    PolarCoord? polar,
  }) {
    final coordBySeries = <int, CartesainCoord>{};
    for (var i = 0; i < model.series.length; i++) {
      final series = model.series[i];
      if (!series.isCartesian) continue;
      final coord = _coordForSeries(series, coords);
      if (coord != null) coordBySeries[i] = coord;
    }
    return InteractionModel.fromCollector(
      collector: collector,
      cartesian: _cartesian,
      polar: polar,
      plotRect: plotRect,
      chartRect: chartRect,
      series: model.series,
      coords: coords.values.toList(growable: false),
      coordBySeries: coordBySeries,
      xAxisPositions: _xAxisPositions(model),
      yAxisPositions: _yAxisPositions(model),
    );
  }

  /// Dispatches series renderers in order; returns `null` when there are no primitives, meaning clear the layer.
  ///
  /// Themes merge as `series.raw > optionOverrides > theme`; [SeriesModel.raw] is the raw series option, so each series can override the global palette.
  ///
  /// Stacking rules (ECharts `src/processor/dataStack.ts`, default `samesign`): maintain each `stackKey`'s [StackAccumulator] in series order, injecting the **same-sign earlier accumulated value** as [SeriesContext.stackBase] before rendering series i, and merging this series' values in after rendering. The accumulator shares one implementation with [ChartModel.yExtents], so ranges and vertices never misalign.
  ///
  /// **Clipping**: series roots **no longer** uniformly hang `clipRect`. `line` / `bar` / `scatter` / `candlestick` put their own data geometry into clip groups, with labels and marks as unclipped sibling nodes (ECharts labels / markPoint / markLine are not clipped with lines / bars); other cartesian series (heatmap) get a `plotRect` clip group wrapped here, and non-cartesian series (pie / radar / gauge / funnel) get a `chartRect` clip group wrapped here.
  Element? _buildSeries(
    ChartModel model,
    Map<({int x, int y}), CartesainCoord> coords,
    Rect plotRect,
    Rect chartRect,
    InteractionCollector collector,
    PolarCoord? polar,
    SingleAxisCoord? singleAxis,
    ParallelCoord? parallel,
    MatrixCoord? matrix,
  ) {
    if (_registry.isEmpty) return null;

    final group = GroupElement();
    // The ECharts `zlevel → z → z2 → declaration order` series-root approximation: still render in declaration order (palette / `SeriesPoint` / stack accumulation all depend on declaration order), then sort by (zlevel, z, z2, declaration index) after rendering before adding.
    final renderedSeries = <_RenderedSeries>[];
    final baseResolved = _baseResolved ??
        resolveTheme(theme: _theme, optionOverrides: _optionOverrides);
    final dataColors = _dataColors ??
        DataColorPalette(
          series: model.series,
          palette: baseResolved.colorPalette,
          option: _seriesOption ?? _optionOverrides,
          visualMapFallbackColors: baseResolved.gradientColor,
        );
    final stacks = <String, StackAccumulator>{};
    // Sibling layout only looks at visible series: bar side-by-side grouping splits columns by `allSeries`, and if hidden series were passed in, hiding one of two side-by-side bars would leave the visible bar still only half-width / off to one side.
    // seriesIndex still uses the original indexes, so colors / interaction ids do not change because of filtering.
    final visibleSeries = <SeriesModel>[
      for (var i = 0; i < model.series.length; i++)
        if (!hiddenSeries.contains(i)) model.series[i],
    ];
    final firstController =
        _visualMapControllers.isEmpty ? null : _visualMapControllers.first;
    // Each map only injects its own range: indexes come from `option['visualMap']` declaration order, and the old field is only a compatibility fallback for index 0.
    final visualRanges = <int, VisualMapRange>{};
    final componentCount = _visualMapComponentCount(
      _seriesOption ?? _optionOverrides,
    );
    for (var index = 0; index < componentCount; index++) {
      final range = _state.visualRangeFor(index);
      if (range == null) continue;
      // Interaction state may go out of range when the option changes: before injecting series, use the `selected` already clamped into the full value range / with illegal ranges rejected in the same build, not the raw out-of-range value.
      final controller = visualMapControllerFor(index);
      visualRanges[index] = controller == null
          ? range
          : (
              min: controller.layout.selected.min,
              max: controller.layout.selected.max,
            );
    }
    final target = _effectiveTarget(_emphasisTarget, model);
    final targetConfig = target == null
        ? null
        : EmphasisConfig.fromSeries(
            model.series[target.seriesIndex].raw,
            option: _optionOverrides,
          );
    final focus = targetConfig?.focus ?? EmphasisConfig.focusNone;
    final targetKey = target == null
        ? null
        : _coordinateKey(
            model,
            model.series[target.seriesIndex],
            target.seriesIndex,
          );
    // Pie charts share the palette: ECharts `dataColorPaletteTask` makes all series of the same type + same colorBy share one palette scope. It must be built once outside the render loop, or every pie would restart from palette[0].
    final pieColors = model.series.any((series) => series.type == 'pie')
        ? PieColorResolver(
            option: _optionOverrides,
            series: model.series,
            palette: baseResolved.colorPalette,
          )
        : null;
    // radar aligns with the shared palette on colorBy:'series' slots; the resolver is created by buildInto and reused across hover rebuilds (see `_radarColors`).
    final radarColors = _radarColors;
    for (var i = 0; i < model.series.length; i++) {
      // Hidden series are neither rendered nor enter the stack accumulator: otherwise a visible series' baseline would be raised by an invisible data set (matching ECharts).
      if (hiddenSeries.contains(i)) continue;
      final series = model.series[i];
      final renderer = _registry.resolve(series.type);
      if (renderer == null) continue;
      final coord = series.isCartesian ? _coordForSeries(series, coords) : null;
      if (series.isCartesian && coord == null) {
        // The axis combination is necessarily covered by _createCoords; reaching here means the build state is corrupted, and failing explicitly is safer than drawing the series onto the wrong coordinates.
        throw StateError('missing cartesian coord for series[$i]');
      }
      if (series.isPolar && polar == null) {
        // When the canvas size is illegal, `_createPolar` returns null; drawing is skipped here, but the "this is a polar chart" semantics is still kept (never degrading to cartesian coordinates).
        if (chartRect.width <= 0 || chartRect.height <= 0) continue;
        throw StateError('missing polar coord for series[$i]');
      }
      if (series.isCalendar && _calendar == null) {
        throw StateError('missing calendar coord for series[$i]');
      }
      final key = series.stackKey;
      final accumulator = key == null
          ? null
          : stacks.putIfAbsent(key, () => StackAccumulator(key));
      // The polar main dimension is the radius (component 0 of `[radius, angle]`); cartesian series keep the default `valueIndex == 1`. Stack baselines and axis ranges must use the same rule.
      final values = series.isPolar && polar != null
          ? series.polarValues(
              angleCategory: polar.angleScale is CategoryScale,
              radiusCategory: polar.radiusScale is CategoryScale,
            )
          : series.numericValues;
      final resolved = resolveTheme(
        theme: _theme,
        optionOverrides: _optionOverrides,
        seriesOverrides: series.raw,
      );
      // Interaction state is only injected as the visualMap **range** (inRange/outOfRange selection), never overriding option min/max: colors are always mapped by the full value range. Each map reads its own range via `rangeAt(componentIndex)`; `visualMin/visualMax` are only kept for index-0 legacy callers, so dragging the first map does not change all maps.
      final legacyTargeted = firstController == null ||
          firstController.targets == null ||
          firstController.targets!.contains(i);
      final legacyRange = legacyTargeted && firstController != null
          ? visualRanges[firstController.componentIndex]
          : null;
      final visualMin = legacyRange?.min;
      final visualMax = legacyRange?.max;
      final emphasis = target == null
          ? null
          : EmphasisContext(
              target: target,
              config: EmphasisConfig.fromSeries(
                series.raw,
                option: _optionOverrides,
              ),
              focus: focus,
              selfBlursOtherSeries: focus == EmphasisConfig.focusSelf &&
                  targetKey != null &&
                  _coordinateKey(model, series, i) == targetKey &&
                  i != target.seriesIndex,
              sameCoordinateSystemAsTarget: targetKey != null &&
                  _coordinateKey(model, series, i) == targetKey,
              progress: _emphasisProgress,
            );
      final rendered = renderer.build(SeriesContext(
        model: series,
        theme: _theme,
        resolved: resolved,
        measurer: measurer,
        plotRect: plotRect,
        chartRect: chartRect,
        cartesian: coord,
        polar: series.isPolar ? polar : null,
        calendar: series.isCalendar ? _calendar : null,
        singleAxis: series.type == 'themeRiver' ? singleAxis : null,
        parallel: series.isParallel ? parallel : null,
        matrix: series.isMatrix ? matrix : null,
        stackBase: accumulator?.baseFor(values) ?? const <num?>[],
        allSeries: visibleSeries,
        seriesIndex: i,
        paletteIndex: dataColors.paletteSlotForSeries(i),
        option: _seriesOption ?? _optionOverrides,
        collector: collector,
        dataColors: dataColors,
        radarColors: radarColors,
        pieColors: series.type == 'pie' ? pieColors : null,
        visualMin: visualMin,
        visualMax: visualMax,
        visualRanges: visualRanges,
        emphasis: emphasis,
      ));
      final clipped = _clipSeriesResult(
        rendered,
        series: series,
        plotRect: plotRect,
        chartRect: chartRect,
      );
      // Stable ids for tests / debugging to locate series root groups by option index. Deliberately not `series:{i}`: that is the interaction id of line area / line path in `interaction_id.dart` (`seriesId(i)`), and reusing it would make a `series:{i}` lookup hit the root group too.
      clipped.id = 'series-root:$i';
      renderedSeries
          .add(_RenderedSeries(index: i, series: series, element: clipped));
      accumulator?.push(values);
    }
    if (renderedSeries.isEmpty) return null;
    renderedSeries.sort(_compareSeriesZ);
    for (final item in renderedSeries) {
      group.add(item.element);
    }
    group.update();
    return group;
  }

  /// Series root group draw order: `zlevel` → `z` → `z2` → declaration order (ascending).
  ///
  /// `zlevel` / `z` / `z2` only accept finite numbers; a missing `z` falls back to [defaultSeriesZ] (`line` 3 / others 2), a missing `z2` falls back to [defaultSeriesZ2] (bar 1 / pie 10 / scatter 100 / ...). An explicit `series.z2` wins, overriding the type default.
  /// Declaration order as the fallback keeps same-level series drawing in option order (later on top), and palette / data indexes are unaffected by reordering.
  static int _compareSeriesZ(_RenderedSeries a, _RenderedSeries b) {
    final aOrder = _seriesZOrder(a.series);
    final bOrder = _seriesZOrder(b.series);
    var result = aOrder.zlevel.compareTo(bOrder.zlevel);
    if (result != 0) return result;
    result = aOrder.z.compareTo(bOrder.z);
    if (result != 0) return result;
    result = aOrder.z2.compareTo(bOrder.z2);
    if (result != 0) return result;
    return a.index.compareTo(b.index);
  }

  static ({double zlevel, double z, double z2}) _seriesZOrder(
    SeriesModel series,
  ) {
    final raw = series.raw;
    return (
      zlevel: _finiteNumber(raw['zlevel']) ?? 0,
      z: _finiteNumber(raw['z']) ?? defaultSeriesZ(series.type),
      z2: _finiteNumber(raw['z2']) ?? defaultSeriesZ2(series.type),
    );
  }

  static double? _finiteNumber(Object? value) {
    if (value is! num) return null;
    final number = value.toDouble();
    return number.isFinite ? number : null;
  }

  /// Cartesian series whose renderers already handle data clipping themselves.
  static const Set<String> _selfClippingSeries = <String>{
    'line',
    'bar',
    'pictorialBar',
    'scatter',
    // ECharts `CandlestickSeries.clip: true`: shadows / bodies hang their own `clipRect` in the renderer, while markPoint stays unclipped.
    'candlestick',
  };

  /// Adds clip groups to render results by series type.
  ///
  /// `line` / `bar` / `pictorialBar` / `scatter` / `candlestick` internally separate data geometry from labels / marks and return directly; other series are wrapped in a layer here, keeping the existing "data does not leave the plot area / canvas" constraint.
  static Element _clipSeriesResult(
    Element rendered, {
    required SeriesModel series,
    required Rect plotRect,
    required Rect chartRect,
  }) {
    // themeRiver clips itself by singleAxis.rect.inflate(10) (the river may overflow the axis rectangle); matrix series clip by matrix.bodyRect (cells must not cover headers); neither may be overwritten with the whole canvas here.
    if (series.type == 'themeRiver' || series.isMatrix) return rendered;
    if (series.isCartesian && _selfClippingSeries.contains(series.type)) {
      return rendered;
    }
    // Other series keep the existing "one root group per series" tree shape: clipping hangs on the renderer root group, with no extra wrapper layer (otherwise heatmap / pie tests and callers would gain an extra layer of structure).
    rendered.clipRect = series.isCartesian ? plotRect : chartRect;
    return rendered;
  }

  /// The coordinate system key of a series: multiple axes are distinguished by `(xAxisIndex, yAxisIndex)`.
  ///
  /// - cartesian series: `cartesian:<x>-<y>` (only the same axis pair counts as the same coordinate system; with SP3 single axis this is still equivalent to the old "all shared");
  /// - calendar series share `calendar:0` (single calendar);
  /// - radar series are distinguished by `radarIndex` as `radar:<index>` (with multiple radars, emphasis / focus cannot leak to another component);
  /// - other coordinate-less series (pie / gauge / funnel) each get their own `none:{i}`, matching the ECharts `sameCoordSys = sameSeries` fallback.
  static String _coordinateKey(
    ChartModel model,
    SeriesModel series,
    int index,
  ) {
    if (series.isCartesian) {
      final x = _clampAxisIndex(series.xAxisIndex, model.xAxes.length);
      final y = _clampAxisIndex(series.yAxisIndex, model.yAxes.length);
      return 'cartesian:$x-$y';
    }
    if (series.isPolar) return 'polar:0';
    if (series.isCalendar) return 'calendar:${series.calendarIndex}';
    if (series.type == 'radar') {
      final radarIndex = RadarSeriesRenderer.radarIndexFor(series);
      return 'radar:$radarIndex';
    }
    if (series.isParallel) return 'parallel:0';
    if (series.isMatrix) return 'matrix:0';
    return 'none:$index';
  }

  /// Builds all axis geometry: polar axes + (optional) cartesian axes.
  ///
  /// Pure polar charts do not draw `xAxis` / `yAxis` (even though `ChartModel` fills in default axes for them), so no meaningless 0/1 cartesian axis appears under a polar chart.
  GroupElement _buildAxes(
    ChartModel model,
    Map<({int x, int y}), CartesainCoord> coords,
    Rect plotRect,
    Rect chartRect,
    PolarCoord? polar,
  ) {
    final hasExplicitAxes = (_optionOverrides?.containsKey('xAxis') ?? false) ||
        (_optionOverrides?.containsKey('yAxis') ?? false);
    final hasCartesianAxes =
        hasExplicitAxes || model.series.any((series) => series.isCartesian);
    if (polar == null) {
      return _buildCartesianAxes(model, coords, plotRect, chartRect);
    }
    final root = GroupElement();
    final polarGroup = _buildPolarAxes(model, polar, chartRect);
    for (final child in polarGroup.children.toList()) {
      root.add(child);
    }
    if (!hasCartesianAxes) return root;
    final cartesian = _buildCartesianAxes(model, coords, plotRect, chartRect);
    for (final child in cartesian.children.toList()) {
      root.add(child);
    }
    return root;
  }

  /// Builds polar axes (SP6-B3 single polar).
  GroupElement _buildPolarAxes(
    ChartModel model,
    PolarCoord polar,
    Rect chartRect,
  ) {
    final angleAxis = model.angleAxes.first;
    final radiusAxis = model.radiusAxes.first;
    final angleSplitLine = _resolveAxisShow('angleAxis', 'splitLine') ??
        _defaultSplitLine(angleAxis.type);
    final radiusSplitLine = _resolveAxisShow('radiusAxis', 'splitLine') ??
        _defaultSplitLine(radiusAxis.type);
    _warnPolarAxisStyles('angleAxis');
    _warnPolarAxisStyles('radiusAxis');
    return PolarAxisGeometryBuilder(
      coord: polar,
      angleAxis: angleAxis,
      radiusAxis: radiusAxis,
      theme: _theme,
      measurer: measurer,
      chartRect: chartRect,
      showAngleAxis: _polarAxisShown('angleAxis'),
      showRadiusAxis: _polarAxisShown('radiusAxis'),
      angleLabelFormatter: _axisLabelFormatter('angleAxis'),
      radiusLabelFormatter: _axisLabelFormatter('radiusAxis'),
      showAngleAxisLine: _resolveComponentShow('angleAxis', 'axisLine'),
      showAngleAxisTick: _resolveComponentShow('angleAxis', 'axisTick'),
      showAngleLabel: _resolveComponentShow('angleAxis', 'axisLabel'),
      showAngleSplitLine: angleSplitLine,
      showAngleSplitArea: _resolveAxisShow('angleAxis', 'splitArea') ?? false,
      showRadiusAxisLine: _resolveComponentShow('radiusAxis', 'axisLine'),
      showRadiusAxisTick: _resolveComponentShow('radiusAxis', 'axisTick'),
      showRadiusLabel: _resolveComponentShow('radiusAxis', 'axisLabel'),
      showRadiusSplitLine: radiusSplitLine,
      showRadiusSplitArea: _resolveAxisShow('radiusAxis', 'splitArea') ?? false,
    ).build();
  }

  /// The top-level `show` of polar axes: defaults to `true` (ECharts axis components are visible by default).
  bool _polarAxisShown(String axisKey) {
    final raw = _optionOverrides?[axisKey];
    final axis = raw is List ? (raw.isEmpty ? null : raw.first) : raw;
    if (axis is! Map) return true;
    final show = axis['show'];
    return show is bool ? show : true;
  }

  /// Polar axis style items are unimplemented: when a non-`show` config is detected, log one debug line.
  ///
  /// Only component-level `show`, `axisLabel.formatter`, `radiusAxis.name`, and other already-wired fields are supported; colors / line widths always follow the theme, avoiding the silent "configured but not effective" mislead.
  void _warnPolarAxisStyles(String axisKey) {
    final raw = _optionOverrides?[axisKey];
    final axis = raw is List ? (raw.isEmpty ? null : raw.first) : raw;
    if (axis is! Map) return;
    const components = <String>{
      'axisLine',
      'axisTick',
      'axisLabel',
      'splitLine',
      'splitArea',
      'nameTextStyle',
    };
    final found = <String>[];
    for (final entry in axis.entries) {
      final name = entry.key;
      if (!components.contains(name) || entry.value is! Map) continue;
      final hasStyle = (entry.value as Map).keys.any(
            (key) =>
                key != 'show' && !(name == 'axisLabel' && key == 'formatter'),
          );
      if (hasStyle) found.add('$axisKey.$name');
    }
    if (found.isEmpty) return;
    debugWarn(
      'polar axis style options are not implemented (${found.join(', ')}); '
      'axis colors / widths / label styles keep the theme defaults.',
      key: 'polar.axisStyle',
    );
  }

  /// Builds all cartesian axes: each axis only draws its own dimension, avoiding duplicate x axes / x grids.
  ///
  /// Single axis takes the original `AxisGeometryBuilder.build` full path (output pixel-identical to SP2 / SP3); multiple axes tile each axis's sub-primitives into the same background root, with axisLine / splitLine / label ids and order still stable.
  GroupElement _buildCartesianAxes(
    ChartModel model,
    Map<({int x, int y}), CartesainCoord> coords,
    Rect plotRect,
    Rect chartRect,
  ) {
    final xPositions = _xAxisPositions(model);
    final yPositions = _yAxisPositions(model);
    final xCount = model.xAxes.length;
    final yCount = model.yAxes.length;

    // Single-axis fast path: keep the SP2 / SP3 root structure and child order completely unchanged.
    if (xCount == 1 && yCount == 1) {
      final coord = coords[(x: 0, y: 0)]!;
      final xSplitLine = _resolveAxisShow('xAxis', 'splitLine') ??
          _defaultSplitLine(model.xAxes.first.type);
      final ySplitLine = _resolveAxisShow('yAxis', 'splitLine') ??
          _defaultSplitLine(model.yAxes.first.type);
      final xSplitArea = _resolveAxisShow('xAxis', 'splitArea') ?? false;
      final ySplitArea = _resolveAxisShow('yAxis', 'splitArea') ?? false;
      return AxisGeometryBuilder(
        coord: coord,
        theme: _theme,
        measurer: measurer,
        yAxisOnRight: yPositions.first == 'right',
        xAxisOnTop: xPositions.first == 'top',
        xOffset: model.xAxes.first.offset,
        yOffset: model.yAxes.first.offset,
        xLabelFormatter: _axisLabelFormatter('xAxis'),
        yLabelFormatter: _axisLabelFormatter('yAxis'),
        xLabelInside: _axisSectionFlag('xAxis', 'axisLabel', 'inside'),
        yLabelInside: _axisSectionFlag('yAxis', 'axisLabel', 'inside'),
        xTickInside: _axisSectionFlag('xAxis', 'axisTick', 'inside'),
        yTickInside: _axisSectionFlag('yAxis', 'axisTick', 'inside'),
        xLabelStyle: _axisLabelStyle('xAxis'),
        yLabelStyle: _axisLabelStyle('yAxis'),
        xLabelMargin: _axisLabelMargin('xAxis'),
        yLabelMargin: _axisLabelMargin('yAxis'),
        chartRect: chartRect,
      ).build(
        showXSplitLine: xSplitLine,
        showYSplitLine: ySplitLine,
        showXSplitArea: xSplitArea,
        showYSplitArea: ySplitArea,
        showXAxisLine: _resolveComponentShow('xAxis', 'axisLine'),
        showYAxisLine: _resolveComponentShow('yAxis', 'axisLine'),
        showXAxisTick: _resolveComponentShow('xAxis', 'axisTick'),
        showYAxisTick: _resolveComponentShow('yAxis', 'axisTick'),
        showXAxis: _axisShown('xAxis'),
        showYAxis: _axisShown('yAxis'),
        showXLabels: _axisLabelShown('xAxis'),
        showYLabels: _axisLabelShown('yAxis'),
        xLabelLayout: _xLabelLayout(model.xAxes.first, plotRect, 0),
        yLabelLayout: _yLabelLayout(model.yAxes.first, plotRect, 0),
      );
    }

    final root = GroupElement();
    for (var x = 0; x < xCount; x++) {
      final axis = model.xAxes[x];
      final coord = coords[(x: x, y: 0)];
      if (coord == null) continue;
      final splitLine = _resolveAxisShow(
            'xAxis',
            'splitLine',
            axisIndex: x,
          ) ??
          _defaultSplitLine(axis.type);
      final splitArea = _resolveAxisShow(
            'xAxis',
            'splitArea',
            axisIndex: x,
          ) ??
          false;
      final group = AxisGeometryBuilder(
        coord: coord,
        theme: _theme,
        measurer: measurer,
        xAxisOnTop: xPositions[x] == 'top',
        xOffset: axis.offset,
        xLabelFormatter: _axisLabelFormatter('xAxis', x),
        xLabelInside: _axisSectionFlag('xAxis', 'axisLabel', 'inside', x),
        xTickInside: _axisSectionFlag('xAxis', 'axisTick', 'inside', x),
        xLabelStyle: _axisLabelStyle('xAxis', x),
        xLabelMargin: _axisLabelMargin('xAxis', x),
        chartRect: chartRect,
      ).build(
        showXSplitLine: splitLine,
        showXSplitArea: splitArea,
        showYSplitLine: false,
        showYSplitArea: false,
        showXAxisLine: _resolveComponentShow(
          'xAxis',
          'axisLine',
          axisIndex: x,
        ),
        showXAxisTick: _resolveComponentShow(
          'xAxis',
          'axisTick',
          axisIndex: x,
        ),
        showXLabels: _axisLabelShown('xAxis', x),
        showYAxis: false,
        showXAxis: _axisShown('xAxis', x),
        xLabelLayout: _xLabelLayout(axis, plotRect, x),
      );
      for (final child in group.children.toList()) {
        root.add(child);
      }
    }
    for (var y = 0; y < yCount; y++) {
      final axis = model.yAxes[y];
      final coord = coords[(x: 0, y: y)];
      if (coord == null) continue;
      final splitLine = _resolveAxisShow(
            'yAxis',
            'splitLine',
            axisIndex: y,
          ) ??
          _defaultSplitLine(axis.type);
      final splitArea = _resolveAxisShow(
            'yAxis',
            'splitArea',
            axisIndex: y,
          ) ??
          false;
      final group = AxisGeometryBuilder(
        coord: coord,
        theme: _theme,
        measurer: measurer,
        yAxisOnRight: yPositions[y] == 'right',
        yOffset: axis.offset,
        yLabelFormatter: _axisLabelFormatter('yAxis', y),
        yLabelInside: _axisSectionFlag('yAxis', 'axisLabel', 'inside', y),
        yTickInside: _axisSectionFlag('yAxis', 'axisTick', 'inside', y),
        yLabelStyle: _axisLabelStyle('yAxis', y),
        yLabelMargin: _axisLabelMargin('yAxis', y),
        chartRect: chartRect,
      ).build(
        showXSplitLine: false,
        showXSplitArea: false,
        showYSplitLine: splitLine,
        showYSplitArea: splitArea,
        showYAxisLine: _resolveComponentShow(
          'yAxis',
          'axisLine',
          axisIndex: y,
        ),
        showYAxisTick: _resolveComponentShow(
          'yAxis',
          'axisTick',
          axisIndex: y,
        ),
        showXAxis: false,
        showYAxis: _axisShown('yAxis', y),
        showYLabels: _axisLabelShown('yAxis', y),
        yLabelLayout: _yLabelLayout(axis, plotRect, y),
      );
      for (final child in group.children.toList()) {
        root.add(child);
      }
    }
    return root;
  }

  /// Category x axes take the `AxisLabelLayout` auto thinning; value / time / log default to full, enabling the layouter only when `hideOverlap` / `showMinLabel` / `showMaxLabel` / `rotate` is configured (keeping unconfigured axes' original draw path unchanged).
  AxisLabelLayout? _xLabelLayout(
    AxisModel axis,
    Rect plotRect, [
    int axisIndex = 0,
  ]) {
    if (plotRect.width <= 0) return null;
    final category = axis.type == AxisType.category;
    final hideOverlap =
        _axisSectionFlag('xAxis', 'axisLabel', 'hideOverlap', axisIndex);
    final rotate = _axisLabelRotate('xAxis', axisIndex);
    final showMin = _axisLabelShowMinMax('xAxis', 'showMinLabel', axisIndex);
    final showMax = _axisLabelShowMinMax('xAxis', 'showMaxLabel', axisIndex);
    if (!category &&
        !hideOverlap &&
        rotate == 0 &&
        showMin == null &&
        showMax == null) {
      return null;
    }
    return AxisLabelLayout(
      axisType: axis.type,
      measurer: measurer,
      style: _axisLabelStyle('xAxis', axisIndex),
      rotate: rotate,
      // ECharts `axisLabel.interval` only takes effect on category axes; continuous axes stay full, with hideOverlap / first-last switches as fallback.
      interval: category ? _axisLabelInterval('xAxis', axisIndex) : 'auto',
      hideOverlap: hideOverlap,
      showMinLabel: showMin,
      showMaxLabel: showMax,
    );
  }

  /// Category y axes take the `AxisLabelLayout` auto thinning; other axes follow the same rule as [xLabelLayout].
  AxisLabelLayout? _yLabelLayout(
    AxisModel axis,
    Rect plotRect, [
    int axisIndex = 0,
  ]) {
    if (plotRect.height <= 0) return null;
    final category = axis.type == AxisType.category;
    final hideOverlap =
        _axisSectionFlag('yAxis', 'axisLabel', 'hideOverlap', axisIndex);
    final rotate = _axisLabelRotate('yAxis', axisIndex);
    final showMin = _axisLabelShowMinMax('yAxis', 'showMinLabel', axisIndex);
    final showMax = _axisLabelShowMinMax('yAxis', 'showMaxLabel', axisIndex);
    if (!category &&
        !hideOverlap &&
        rotate == 0 &&
        showMin == null &&
        showMax == null) {
      return null;
    }
    return AxisLabelLayout(
      axisType: axis.type,
      measurer: measurer,
      style: _axisLabelStyle('yAxis', axisIndex),
      rotate: rotate,
      interval: category ? _axisLabelInterval('yAxis', axisIndex) : 'auto',
      hideOverlap: hideOverlap,
      showMinLabel: showMin,
      showMaxLabel: showMax,
    );
  }

  /// `axisLabel.interval`: a non-negative integer (show one every `n + 1`), `-1` / `'auto'` for auto. Illegal values fall back to auto with one debug log, so a config error does not drag down the whole axis.
  Object? _axisLabelInterval(String axisKey, int axisIndex) {
    final label = _axisSection(axisKey, 'axisLabel', axisIndex);
    final raw = label?['interval'];
    if (raw == null) return null;
    if (raw is String) {
      if (raw == 'auto') return raw;
      debugWarn(
        '$axisKey.axisLabel.interval "$raw" is not supported; '
        "only 'auto' / integers are accepted. Auto interval is used.",
        key: 'axis.labelInterval.$axisKey',
      );
      return null;
    }
    if (raw is num && raw.isFinite && raw == raw.truncateToDouble()) {
      final value = raw.toInt();
      if (value >= -1) return value == -1 ? 'auto' : value;
    }
    debugWarn(
      '$axisKey.axisLabel.interval must be an integer >= -1 or \'auto\'; '
      'the configured value was ignored.',
      key: 'axis.labelInterval.$axisKey',
    );
    return null;
  }

  /// `axisLabel.showMinLabel` / `showMaxLabel` three-state: missing `null` means auto.
  bool? _axisLabelShowMinMax(
    String axisKey,
    String key,
    int axisIndex,
  ) {
    final value = _axisSection(axisKey, 'axisLabel', axisIndex)?[key];
    return value is bool ? value : null;
  }

  /// `axisLabel.rotate` (degrees); unconfigured / non-numeric returns 0.
  double _axisLabelRotate(String axisKey, int axisIndex) {
    final value = _asFiniteDouble(
        _axisSection(axisKey, 'axisLabel', axisIndex)?['rotate']);
    if (value == null || !value.isFinite) return 0;
    return value;
  }

  /// Resolves each x axis's effective position (explicit `top` / `bottom`, otherwise per ECharts `Grid.ts`: the 0th defaults to bottom, and top when bottom is already taken).
  static List<String> _xAxisPositions(ChartModel model) {
    var bottomUsed = false;
    var topUsed = false;
    final positions = <String>[];
    for (final axis in model.xAxes) {
      var position = axis.position;
      if (position != 'top' && position != 'bottom') {
        position = bottomUsed ? 'top' : 'bottom';
      }
      positions.add(position!);
      bottomUsed = bottomUsed || position == 'bottom';
      topUsed = topUsed || position == 'top';
    }
    return positions;
  }

  /// Resolves each y axis's effective position (explicit `left` / `right`, otherwise the 0th defaults to left, and right when left is already taken).
  static List<String> _yAxisPositions(ChartModel model) {
    var leftUsed = false;
    var rightUsed = false;
    final positions = <String>[];
    for (final axis in model.yAxes) {
      var position = axis.position;
      if (position != 'left' && position != 'right') {
        position = leftUsed ? 'right' : 'left';
      }
      positions.add(position!);
      leftUsed = leftUsed || position == 'left';
      rightUsed = rightUsed || position == 'right';
    }
    return positions;
  }

  /// Resolves the `option['grid']` four-side insets; illegal values fall back to the default per side.
  ///
  /// The array form is only normalized to a single grid when its length is 0 / 1 (length 1 takes the first Map); length > 1 is already explicitly rejected in [_assertSupportedScope].
  ///
  /// **Keywords**: matching ECharts `util/layout.ts#getLayoutRect`'s `positionInfo.left || positionInfo.right` / `top || bottom` switch: `left` / `center` / `right` (vertical `top` / `middle` / `center` / `bottom`) only take effect when the **corresponding size is determinable** (explicit `width` / `height`, or both left/right (top/bottom) sides are numbers / percentages); when the size cannot be determined, fall back to the old default as an illegal value.
  _GridInsets _resolveInsets(Size size) {
    final grid = _gridMap() ?? const <Object?, Object?>{};
    // ECharts `getLayoutRect`: explicit width / height wins, and the corresponding side's right / bottom is ignored and back-computed from the container side length. Example: `grid.height: 160` must take effect, or the plot area would fill the whole canvas.
    final width = _parseInset(grid['width'], size.width);
    final height = _parseInset(grid['height'], size.height);
    final leftNumeric = _parseInset(grid['left'], size.width);
    final rightNumeric = _parseInset(grid['right'], size.width);
    final topNumeric = _parseInset(grid['top'], size.height);
    final bottomNumeric = _parseInset(grid['bottom'], size.height);
    // Box size: an explicit value, or back-computed from the container when "left / right (top / bottom) are both numbers". Only when the size is known do keywords like `center` / `right` / `bottom` have a definite solution.
    final knownWidth = width ??
        (leftNumeric != null && rightNumeric != null
            ? math.max(0.0, size.width - leftNumeric - rightNumeric)
            : null);
    final knownHeight = height ??
        (topNumeric != null && bottomNumeric != null
            ? math.max(0.0, size.height - topNumeric - bottomNumeric)
            : null);

    var left = _insetSide(
      grid['left'],
      extent: size.width,
      fallback: size.width * defaultGridLeftFraction,
      knownSize: knownWidth,
      startSide: true,
      horizontal: true,
    );
    var top = _insetSide(
      grid['top'],
      extent: size.height,
      fallback: defaultGridTop,
      knownSize: knownHeight,
      startSide: true,
      horizontal: false,
    );

    final double right;
    if (width == null) {
      right = _insetSide(
        grid['right'],
        extent: size.width,
        fallback: size.width * defaultGridRightFraction,
        knownSize: knownWidth,
        startSide: false,
        horizontal: true,
      );
    } else {
      // `grid.right` only serves as positioning when left is not explicitly configured; otherwise keep ECharts' "width wins, right is back-computed from the container".
      final keywordRight = grid['left'] == null
          ? _keywordInset(
              grid['right'],
              extent: size.width,
              size: width,
              startSide: false,
              horizontal: true,
            )
          : null;
      if (keywordRight != null) {
        right = math.max(0.0, keywordRight);
        left = math.max(0.0, size.width - width - right);
      } else {
        right = math.max(0.0, size.width - left - width);
      }
    }

    final double bottom;
    if (height == null) {
      bottom = _insetSide(
        grid['bottom'],
        extent: size.height,
        fallback: defaultGridBottom,
        knownSize: knownHeight,
        startSide: false,
        horizontal: false,
      );
    } else {
      final keywordBottom = grid['top'] == null
          ? _keywordInset(
              grid['bottom'],
              extent: size.height,
              size: height,
              startSide: false,
              horizontal: false,
            )
          : null;
      if (keywordBottom != null) {
        bottom = math.max(0.0, keywordBottom);
        top = math.max(0.0, size.height - height - bottom);
      } else {
        bottom = math.max(0.0, size.height - top - height);
      }
    }

    return _GridInsets(
      left: left,
      right: right,
      top: top,
      bottom: bottom,
    );
  }

  /// Takes the single grid config: a `Map` as-is; arrays of length 0 / 1 are normalized to a Map / empty table.
  ///
  /// Checks both the constructor parameter `grid` and `optionOverrides['grid']`; when they disagree, the constructor parameter wins (the widget layer always keeps them identical).
  Map<Object?, Object?>? _gridMap() {
    for (final raw in <Object?>[_grid, _optionOverrides?['grid']]) {
      if (raw is Map) return raw;
      if (raw is List && raw.length == 1 && raw.first is Map) {
        return raw.first as Map;
      }
    }
    return null;
  }

  /// Whether `grid.containLabel` is on (no valid grid config counts as off).
  bool _containLabel() => _gridMap()?['containLabel'] == true;

  /// The label count cap for containLabel per-measurement.
  ///
  /// When category labels exceed it, only measure the labels "actually drawn under the current plot area" (the `AxisLabelLayout` thinning result): measuring 10k categories one by one with `TextPainter` is the largest single item in a whole page's build budget, while containLabel only cares about labels' **main-direction** size (x axes take height, y axes take width). Continuous axes' tick counts are decided by `splitNumber`, the counts are small, so keep measuring each one precisely.
  static const int _containLabelFullMeasureLimit = 64;

  /// Measures the extra space (px) axis labels need relative to the plot area's four sides.
  ///
  /// Same rule as ECharts `containLabel`: the label bounding box + the `tickLength + axisLabel.margin` spacing actually used by this project (13px; ECharts' nominal margin is 8px, see the known deviation in `SUPPORT.md`). With multiple axes take the max per side; `offset` pushes the whole axis outward (negative pulls inward), counted into the corresponding side as a signed value and clamped to non-negative.
  ///
  /// When a category axis has many labels, only measure the labels that will be drawn (see [_containLabelFullMeasureLimit]), matching containLabel's single-probe rule: the shrunk plot area only gets shorter, the thinning step only grows, and labels only get fewer.
  ({double left, double right, double top, double bottom}) _labelExtents(
    ChartModel model,
    Map<({int x, int y}), CartesainCoord> coords,
  ) {
    final xPositions = _xAxisPositions(model);
    final yPositions = _yAxisPositions(model);

    var left = 0.0;
    var right = 0.0;
    var top = 0.0;
    var bottom = 0.0;

    // ECharts `legacyContainLabel`: shrink the grid by the axis labels' **union bounding box + axisLabel.margin**, without tick length and without compensating for the half character height / half character width that first/last labels stick out by.
    // inside labels are drawn inside the plot area and do not participate in shrinking.
    for (var y = 0; y < model.yAxes.length; y++) {
      final coord = coords[(x: 0, y: y)];
      if (coord == null) continue;
      if (!_axisShown('yAxis', y)) continue;
      if (!_axisLabelShown('yAxis', y)) continue;
      if (_axisSectionFlag('yAxis', 'axisLabel', 'inside', y)) continue;
      final formatter = _axisLabelFormatter('yAxis', y);
      final style = _axisLabelStyle('yAxis', y);
      final widest = _containLabelYExtent(
        model,
        coord,
        y,
        formatter: formatter,
        style: style,
      );
      if (widest == 0) continue;
      // A positive offset pushes the whole axis outward, and containLabel must reserve that distance too.
      final extra = widest +
          _axisLabelMargin('yAxis', y) +
          math.max(0.0, model.yAxes[y].offset);
      if (yPositions[y] == 'right') {
        right = math.max(right, extra);
      } else {
        left = math.max(left, extra);
      }
    }

    for (var x = 0; x < model.xAxes.length; x++) {
      final coord = coords[(x: x, y: 0)];
      if (coord == null) continue;
      if (!_axisShown('xAxis', x)) continue;
      if (!_axisLabelShown('xAxis', x)) continue;
      if (_axisSectionFlag('xAxis', 'axisLabel', 'inside', x)) continue;
      final formatter = _axisLabelFormatter('xAxis', x);
      final style = _axisLabelStyle('xAxis', x);
      final tallest = _containLabelXExtent(
        model,
        coord,
        x,
        formatter: formatter,
        style: style,
      );
      if (tallest == 0) continue;
      final extra = tallest +
          _axisLabelMargin('xAxis', x) +
          math.max(0.0, model.xAxes[x].offset);
      if (xPositions[x] == 'top') {
        top = math.max(top, extra);
      } else {
        bottom = math.max(bottom, extra);
      }
    }

    return (left: left, right: right, top: top, bottom: bottom);
  }

  /// The maximum x axis label extent in the **main direction (height)**.
  ///
  /// When a category axis has many labels, only measure the ones [AxisLabelLayout] will draw, avoiding 10k `TextPainter` calls; the thinning result shares the same source as the draw stage (the same style / interval / rotate / hideOverlap config), not a width-sample estimate.
  double _containLabelXExtent(
    ChartModel model,
    CartesainCoord coord,
    int axisIndex, {
    required String? formatter,
    required TextStyle style,
  }) {
    final ticks = coord.xScale.ticks();
    final axis = model.xAxes[axisIndex];
    final canSample = axis.type == AxisType.category &&
        ticks.length > _containLabelFullMeasureLimit &&
        coord.plotRect.width > 0;
    if (canSample) {
      final layout = _xLabelLayout(axis, coord.plotRect, axisIndex);
      if (layout != null) {
        final formatted = <Tick>[
          for (final tick in ticks)
            Tick(tick.value, _formatAxisLabel(tick.label, formatter)),
        ];
        final positions = <double>[
          for (final tick in formatted) coord.xToPixel(tick.value),
        ];
        final placements = layout.layout(
          ticks: formatted,
          axisLength: coord.plotRect.width,
          unitSpan: _labelPositionSpan(positions, coord.plotRect.width),
          direction: AxisDirection.right,
          positions: positions,
        );
        var tallest = 0.0;
        for (final placement in placements) {
          if (placement.text.isEmpty) continue;
          // When rotate == 0, the placement height is the text height; reuse the layout stage's measurement directly instead of another measure-key + LRU lookup.
          final height = placement.rotation == 0
              ? placement.height
              : measurer
                  .measure(TextSpec(text: placement.text, style: style))
                  .height;
          tallest = math.max(tallest, height);
        }
        return tallest;
      }
    }
    var tallest = 0.0;
    for (final tick in ticks) {
      final label = _formatAxisLabel(tick.label, formatter);
      if (label.isEmpty) continue;
      final size = measurer.measure(TextSpec(text: label, style: style));
      tallest = math.max(tallest, size.height);
    }
    return tallest;
  }

  /// The maximum y axis label extent in the **main direction (width)**; same sampling rule as [_containLabelXExtent].
  double _containLabelYExtent(
    ChartModel model,
    CartesainCoord coord,
    int axisIndex, {
    required String? formatter,
    required TextStyle style,
  }) {
    final ticks = coord.yScale.ticks();
    final axis = model.yAxes[axisIndex];
    final canSample = axis.type == AxisType.category &&
        ticks.length > _containLabelFullMeasureLimit &&
        coord.plotRect.height > 0;
    if (canSample) {
      final layout = _yLabelLayout(axis, coord.plotRect, axisIndex);
      if (layout != null) {
        final formatted = <Tick>[
          for (final tick in ticks)
            Tick(tick.value, _formatAxisLabel(tick.label, formatter)),
        ];
        final positions = <double>[
          for (final tick in formatted) coord.yToPixel(tick.value),
        ];
        final placements = layout.layout(
          ticks: formatted,
          axisLength: coord.plotRect.height,
          unitSpan: _labelPositionSpan(positions, coord.plotRect.height),
          direction: AxisDirection.up,
          positions: positions,
        );
        var widest = 0.0;
        for (final placement in placements) {
          if (placement.text.isEmpty) continue;
          final width = placement.rotation == 0
              ? placement.width
              : measurer
                  .measure(TextSpec(text: placement.text, style: style))
                  .width;
          widest = math.max(widest, width);
        }
        return widest;
      }
    }
    var widest = 0.0;
    for (final tick in ticks) {
      final label = _formatAxisLabel(tick.label, formatter);
      if (label.isEmpty) continue;
      final size = measurer.measure(TextSpec(text: label, style: style));
      widest = math.max(widest, size.width);
    }
    return widest;
  }

  /// The first tick spacing (for the layouter's `unitSpan`); falls back to the axis length with fewer than two ticks.
  static double _labelPositionSpan(List<double> positions, double fallback) =>
      positions.length >= 2 ? (positions[1] - positions[0]).abs() : fallback;

  /// Whether a single axis is drawn (`xAxis.show` / `yAxis.show`, default `true`).
  ///
  /// ECharts `CartesianAxisView` skips the whole axis (axis line / ticks / labels / axis name) directly for `show: false`, and `axisHelper` also only counts visible axes' labels into containLabel.
  /// `show` only accepts booleans; missing / illegal values count as visible.
  bool _axisShown(String axisKey, [int axisIndex = 0]) {
    final raw = _optionOverrides?[axisKey];
    final axis = raw is List
        ? (axisIndex >= 0 && axisIndex < raw.length ? raw[axisIndex] : null)
        : (axisIndex == 0 ? raw : null);
    if (axis is! Map) return true;
    final show = axis['show'];
    return show is bool ? show : true;
  }

  /// Whether a single axis draws `axisLabel`.
  ///
  /// `axisLabel.show` defaults to `true` (ECharts axis labels are visible by default); with an explicit `false`, built-in labels / layout labels are skipped together, but axis lines / ticks / axis names stay.
  bool _axisLabelShown(String axisKey, [int axisIndex = 0]) {
    final label = _axisSection(axisKey, 'axisLabel', axisIndex);
    if (label == null) return true;
    final show = label['show'];
    return show is bool ? show : true;
  }

  /// Reads the boolean switch of `option[xAxis|yAxis].<section>.<key>` (e.g. `axisLabel.inside` / `axisTick.inside`); anything other than `true` counts as false.
  bool _axisSectionFlag(
    String axisKey,
    String section,
    String key, [
    int axisIndex = 0,
  ]) {
    final sectionMap = _axisSection(axisKey, section, axisIndex);
    return sectionMap != null && sectionMap[key] == true;
  }

  /// A single axis's `axisLabel` text style: theme default + color / fontSize / fontWeight / fontFamily / fontStyle overrides.
  TextStyle _axisLabelStyle(String axisKey, [int axisIndex = 0]) {
    var style = _theme.textStyle.copyWith(color: _theme.axisLabelColor);
    final label = _axisSection(axisKey, 'axisLabel', axisIndex);
    if (label == null) return style;
    final color = parseColor(label['color']);
    if (color != null) style = style.copyWith(color: color);
    final fontSize = _asFiniteDouble(label['fontSize']);
    if (fontSize != null && fontSize > 0) {
      style = style.copyWith(fontSize: fontSize);
    }
    final fontFamily = label['fontFamily'];
    if (fontFamily is String && fontFamily.isNotEmpty) {
      style = style.copyWith(fontFamily: fontFamily);
    }
    final fontWeight = _parseFontWeight(label['fontWeight']);
    if (fontWeight != null) style = style.copyWith(fontWeight: fontWeight);
    final fontStyle = _parseFontStyle(label['fontStyle']);
    if (fontStyle != null) style = style.copyWith(fontStyle: fontStyle);
    return style;
  }

  /// `axisLabel.margin` (px), default 8.
  double _axisLabelMargin(String axisKey, [int axisIndex = 0]) {
    final label = _axisSection(axisKey, 'axisLabel', axisIndex);
    final value = _asFiniteDouble(label?['margin']);
    return value != null && value >= 0
        ? value
        : AxisGeometryBuilder.labelMargin;
  }

  Map<Object?, Object?>? _axisSection(
    String axisKey,
    String section, [
    int axisIndex = 0,
  ]) {
    final raw = _optionOverrides?[axisKey];
    final axis =
        raw is List ? (axisIndex < raw.length ? raw[axisIndex] : null) : raw;
    if (axis is! Map) return null;
    final value = axis[section];
    return value is Map ? value : null;
  }

  static double? _asFiniteDouble(Object? value) {
    final number = value is num
        ? value.toDouble()
        : value is String
            ? double.tryParse(value.trim())
            : null;
    return number != null && number.isFinite ? number : null;
  }

  static FontWeight? _parseFontWeight(Object? value) {
    if (value is num) {
      final index = ((value.toDouble() / 100).round() - 1).clamp(0, 8);
      return FontWeight.values[index];
    }
    if (value is! String) return null;
    switch (value) {
      case 'normal':
        return FontWeight.normal;
      case 'bold':
        return FontWeight.bold;
      case 'bolder':
        return FontWeight.w700;
      case 'lighter':
        return FontWeight.w300;
    }
    return null;
  }

  static FontStyle? _parseFontStyle(Object? value) {
    switch (value) {
      case 'normal':
        return FontStyle.normal;
      case 'italic':
        return FontStyle.italic;
      case 'oblique':
        return FontStyle.italic;
    }
    return null;
  }

  /// Reads `option[xAxis|yAxis].axisLabel.formatter` (arrays take the first item).
  ///
  /// Only string templates are accepted; function / callback forms return `null` (keeping the original tick text) instead of silently executing unknown code.
  String? _axisLabelFormatter(String axisKey, [int axisIndex = 0]) {
    final raw = _optionOverrides?[axisKey];
    final axis =
        raw is List ? (axisIndex < raw.length ? raw[axisIndex] : null) : raw;
    if (axis is! Map) return null;
    final label = axis['axisLabel'];
    if (label is! Map) return null;
    final formatter = label['formatter'];
    if (formatter is! String || formatter.isEmpty) {
      if (formatter != null) {
        debugWarn(
          '$axisKey.axisLabel.formatter only supports a string template; '
          'the callback was ignored and raw tick labels are used.',
          key: 'axis.formatter.$axisKey',
        );
      }
      return null;
    }
    return formatter;
  }

  static String _formatAxisLabel(String label, String? formatter) {
    if (formatter == null || formatter.isEmpty) return label;
    return formatter.replaceAll('{value}', label);
  }

  /// A single inset value: numbers are px, `'10%'` is a percentage of [extent], other forms use [fallback].
  ///
  /// Negative values clamp to 0: a negative inset would push the plot area outside the container, equivalent to a layout error.
  static double _inset(Object? value, double extent, double fallback) {
    final parsed = _parseInset(value, extent);
    if (parsed == null) return fallback;
    return parsed < 0 ? 0 : parsed;
  }

  /// The keyword version of [_inset]: numbers / percentages as before; keywords resolve to that side's inset when [knownSize] is determinable, otherwise fall back to [fallback].
  static double _insetSide(
    Object? value, {
    required double extent,
    required double fallback,
    required double? knownSize,
    required bool startSide,
    required bool horizontal,
  }) {
    final keyword = _keywordInset(
      value,
      extent: extent,
      size: knownSize,
      startSide: startSide,
      horizontal: horizontal,
    );
    if (keyword == null) return _inset(value, extent, fallback);
    return keyword < 0 ? 0 : keyword;
  }

  /// `grid.left / right / top / bottom` keywords → that side's inset (px).
  ///
  /// ECharts `util/layout.ts#getLayoutRect` uses `positionInfo.left || positionInfo.right` and `top || bottom` for alignment: `left` / `top` hug the start side (inset 0), `center` / `middle` center, `right` / `bottom` hug the end side. The four sides are symmetric: `right: 'right'` also hugs the end side (inset 0). When [size] is unknown (box width / height cannot be determined), returns `null` and the caller falls back to the old behavior.
  static double? _keywordInset(
    Object? value, {
    required double extent,
    required double? size,
    required bool startSide,
    required bool horizontal,
  }) {
    if (value is! String) return null;
    final keyword = value.trim();
    final bool isCenter =
        keyword == 'center' || (!horizontal && keyword == 'middle');
    final bool alignsToStart =
        horizontal ? keyword == 'left' : keyword == 'top';
    final bool alignsToEnd =
        horizontal ? keyword == 'right' : keyword == 'bottom';
    if (!isCenter && !alignsToStart && !alignsToEnd) return null;
    if (isCenter) {
      if (size == null) return null;
      return (extent - size) / 2;
    }
    final bool boxAtStart = startSide ? alignsToStart : alignsToEnd;
    if (boxAtStart) return 0;
    if (size == null) return null;
    return extent - size;
  }

  static double? _parseInset(Object? value, double extent) {
    if (value is num) {
      final number = value.toDouble();
      return number.isFinite ? number : null;
    }
    if (value is! String) return null;
    final text = value.trim();
    if (text.isEmpty) return null;
    if (text.endsWith('%')) {
      final percent =
          double.tryParse(text.substring(0, text.length - 1).trim());
      if (percent == null || !percent.isFinite) return null;
      return percent / 100 * extent;
    }
    final px = double.tryParse(text);
    return px == null || !px.isFinite ? null : px;
  }

  /// Insets → plot area; left / top clamp into the container, width and height never negative.
  ///
  /// When `size` is non-finite (`NaN` / `Infinity`) or non-positive, treat as an empty chart: such sizes can only come from layout computation errors, and continuing to clamp would produce a `NaN` rectangle and pollute the whole scene tree.
  static Rect _plotRectFor(Size size, _GridInsets insets) {
    if (!size.width.isFinite || !size.height.isFinite) return Rect.zero;
    if (size.width <= 0 || size.height <= 0) return Rect.zero;
    final left = insets.left.clamp(0.0, size.width);
    final top = insets.top.clamp(0.0, size.height);
    final right = (size.width - insets.right).clamp(left, size.width);
    final bottom = (size.height - insets.bottom).clamp(top, size.height);
    return Rect.fromLTRB(left, top, right, bottom);
  }

  /// The whole canvas rectangle (`Offset.zero & size`); degrades to [Rect.zero] on illegal sizes.
  ///
  /// Like [_plotRectFor], likewise rejects non-finite / non-positive sizes, so pie charts never get a `NaN` center.
  static Rect _chartRectFor(Size size) {
    if (!size.width.isFinite || !size.height.isFinite) return Rect.zero;
    if (size.width <= 0 || size.height <= 0) return Rect.zero;
    return Offset.zero & size;
  }
}

/// A single rendered series root group + the original index / config needed for sorting.
class _RenderedSeries {
  const _RenderedSeries({
    required this.index,
    required this.series,
    required this.element,
  });

  /// The declaration index in the option (unaffected by hidden-series filtering).
  final int index;

  final SeriesModel series;

  /// The series root group after clip wrapping.
  final Element element;
}

/// Four-side insets (px), only used inside this file.
class _GridInsets {
  const _GridInsets({
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
  });

  final double left;
  final double right;
  final double top;
  final double bottom;
}

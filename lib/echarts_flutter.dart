/// Native Dart rendering core for an ECharts option subset (SP1).
///
/// **This is the package's only public entry point**: every public type must be exported through this file,
/// and no other file under `lib/src/` or `lib/widgets/` belongs to the public contract.
/// See `README.md` for the interface contract and invariants.
///
/// The export surface was frozen at the end of SP1; add new capabilities to the SP2+ entry files,
/// and do not change the semantics of existing classes in place.
library;

// Only so the type aliases below ([ChartElement] / [ChartTween]) can reference the exported symbols.
import 'src/animation/tween.dart' show Tween;
import 'src/render/element.dart' show Element;

// Element tree
export 'src/render/element.dart' show Element, PaintInvalidator;
export 'src/render/group_element.dart' show GroupElement;
export 'src/render/image_element.dart' show ImageElement;
export 'src/render/path_element.dart' show PathElement;
export 'src/render/rich_text_element.dart' show RichTextElement;
export 'src/render/text_element.dart' show TextElement;

// Scene / layers / dirty regions
export 'src/render/chart_layer.dart' show ChartLayer;
export 'src/render/dirty_region.dart' show DirtyRegion;
export 'src/render/scene.dart' show ChartScene;

// Widget layer
export 'widgets/chart_view.dart' show ChartEvent, ChartPointerEvent, ChartView;
export 'widgets/echarts_chart.dart' show EChartsChart;

// Interaction (SP4): pointer-event id conventions + data-point model + persistent state + component layout.
export 'src/interaction/interaction_id.dart'
    show
        nearestInteractionId,
        parseSeries,
        parseSeriesItem,
        resolveInteractionId,
        seriesId,
        seriesItemId;
export 'src/interaction/interaction_model.dart'
    show InteractionCollector, InteractionModel, SeriesPoint;
export 'src/interaction/interaction_state.dart' show ChartInteractionState;
export 'src/interaction/legend_component.dart'
    show LegendConfig, LegendItem, LegendLayout;

// Emphasis (SP5): hover targets / config / context + zrender-style color lightening.
export 'src/interaction/emphasis.dart'
    show
        EmphasisConfig,
        EmphasisContext,
        EmphasisScope,
        EmphasisState,
        EmphasisTarget,
        liftColor;

// dataZoom: slider layout / drag math + inside zoom and pan.
export 'src/interaction/data_zoom_slider.dart'
    show
        DataZoomLayout,
        dragDataZoomHandle,
        dragDataZoomWindow,
        layoutDataZoomSlider,
        moveDataZoomWindowTo;
export 'src/interaction/data_zoom_inside.dart' show DataZoomInside;

// visualMap: continuous color bands / piecewise legend layout and pixel-to-value mapping.
export 'src/interaction/visual_map_component.dart'
    show
        PiecewiseVisualMapItemLayout,
        PiecewiseVisualMapLayout,
        VisualMapLayout,
        layoutPiecewiseVisualMap,
        layoutVisualMap,
        valueAtVisualMapX,
        valueAtVisualMapY;

// Chart assembly (SP3): option → model → element tree.
export 'src/chart/chart_model.dart'
    show
        ChartModel,
        SeriesModel,
        StackAccumulator,
        UnsupportedSeriesException,
        kSupportedSeriesTypes,
        kNonCartesianSeriesTypes,
        kPolarSeriesTypes,
        kCoordinateSystemSeriesTypes;
export 'src/chart/chart_builder.dart' show ChartBuilder;
export 'src/chart/chart_error.dart'
    show EChartsChartError, EChartsErrorBuilder, EChartsErrorKind;
export 'src/chart/option_parser.dart' show EChartsOptionParser;
export 'src/chart/series_registry.dart' show SeriesRegistry;
export 'src/chart/series_renderer.dart' show SeriesRenderer;
export 'src/chart/series_context.dart' show SeriesContext;

// SP3 series renderers (W1: line / bar / pie / scatter; W2: heatmap / candlestick /
// radar / gauge / funnel). Phase 2 coverage adds boxplot / pictorialBar / themeRiver.
export 'src/series/line_series.dart' show LineSeriesRenderer;
export 'src/series/bar_series.dart' show BarSeriesRenderer;
export 'src/series/pie_series.dart' show PieSeriesRenderer;
export 'src/series/scatter_series.dart' show ScatterSeriesRenderer;
export 'src/series/heatmap_series.dart' show HeatmapSeriesRenderer;
export 'src/series/candlestick_series.dart' show CandlestickSeriesRenderer;
export 'src/series/radar_series.dart' show RadarSeriesRenderer;
export 'src/series/gauge_series.dart' show GaugeSeriesRenderer;
export 'src/series/funnel_series.dart' show FunnelSeriesRenderer;
export 'src/series/boxplot_series.dart' show BoxplotSeriesRenderer;
export 'src/series/pictorial_bar_series.dart' show PictorialBarSeriesRenderer;
export 'src/series/parallel_series.dart' show ParallelSeriesRenderer;
export 'src/series/chord_series.dart'
    show ChordLayout, ChordLinkLayout, ChordNodeLayout, ChordSeriesRenderer;

// Shared series helpers: symbol geometry and continuous visualMap color mapping.
export 'src/series/symbol.dart' show SymbolPath, kBuiltInSymbols;
export 'src/chart/visual_map.dart'
    show
        VisualColorResult,
        VisualMap,
        VisualMapCapabilities,
        VisualMapChannel,
        VisualMapState,
        visualMapChannels,
        visualMapSupportedBySeries;

// Geometry
export 'src/geometry/path_builder.dart' show PathBuilder;

// Text
export 'src/text/text_measurer.dart' show TextMeasurer;
export 'src/text/text_spec.dart' show TextSpec;
export 'src/text/rich_text_measurer.dart'
    show
        RichTextLayout,
        RichTextLineLayout,
        RichTextMeasurer,
        RichTextTokenLayout;
export 'src/text/rich_text_spec.dart' show RichTextSpec, RichTextSpan;

// Theme
export 'src/theme/theme_model.dart' show ThemeModel, parseColor;
export 'src/theme/theme_resolver.dart' show ResolvedTheme, resolveTheme;

// Animation
export 'src/animation/animation_driver.dart' show AnimationDriver;
export 'src/animation/animator.dart' show Animator;
export 'src/animation/tween.dart'
    show Tween, DoubleTween, ColorTween, PathTween;
export 'src/animation/animation_defaults.dart';

// Coordinate systems (SP2): scales, axis config, cartesian / polar / radar mapping, axis elements and label layout.
//
// Internal helpers (the rounding functions in `rounding.dart`, the time formatting in `time_formatter.dart`,
// and the private classes and functions in each file) are **not exported**; they are only used inside `src/coord/`.
export 'src/coord/scale.dart' show Scale;
export 'src/coord/tick.dart' show Tick;
export 'src/coord/linear_scale.dart' show LinearScale;
export 'src/coord/category_scale.dart' show CategoryScale;
export 'src/coord/time_scale.dart' show TimeScale;
export 'src/coord/log_scale.dart' show LogScale;
export 'src/coord/axis_model.dart' show AxisModel, AxisType;
export 'src/coord/cartesian_coord.dart' show CartesainCoord, CartesianCoord;
export 'src/coord/axis_geometry.dart' show AxisGeometryBuilder;
export 'src/coord/polar_axis_geometry.dart' show PolarAxisGeometryBuilder;
export 'src/coord/polar_model.dart' show PolarModel, PolarLength;
export 'src/coord/axis_label_layout.dart'
    show AxisLabelLayout, AxisLabelPlacement, AxisDirection;
export 'src/coord/polar_coord.dart' show PolarCoord;
export 'src/coord/radar_coord.dart' show RadarCoord;
export 'src/coord/parallel_coord.dart'
    show ParallelAxisInstance, ParallelAxisModel, ParallelCoord, ParallelModel;

// Matrix coordinate system (C3b): `matrix` component parsing, tree expansion, and label-to-cell mapping.
export 'src/coord/matrix_coord.dart'
    show MatrixCoord, MatrixDimCell, MatrixDimensionModel, MatrixModel;
export 'src/coord/matrix_geometry.dart' show MatrixGeometryBuilder;
export 'src/coord/parallel_axis_geometry.dart' show ParallelAxisGeometryBuilder;

// Calendar coordinate system (SP6-B4): single-calendar option parsing, date values, and date-to-cell mapping.
export 'src/coord/calendar_date.dart'
    show CalendarDateInfo, tryParseCalendarDate;
export 'src/coord/calendar_model.dart'
    show
        CalendarInset,
        CalendarLabel,
        CalendarLayout,
        CalendarLength,
        CalendarModel,
        CalendarOrient;
export 'src/coord/calendar_coord.dart' show CalendarCoord, CalendarMonthSpan;

/// Alias for [Element], for use when it conflicts with the same-named type in `package:flutter/material.dart`.
///
/// The recommended approach is still `import 'package:flutter/material.dart' hide Element, Tween,
/// ColorTween;` (see `README.md` §10.1); this alias is a **purely additive**
/// fallback that does not change any semantics of [Element].
typedef ChartElement = Element;

/// Generic alias for [Tween]; same conflict scenarios as [ChartElement].
typedef ChartTween<T> = Tween<T>;

/// Subset boundary version, corresponding to SUPPORT.md.
const String kEchartsSubsetVersion = '1.0';

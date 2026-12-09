import 'dart:ui' show Rect;

import '../coord/calendar_coord.dart';
import '../coord/cartesian_coord.dart';
import '../coord/matrix_coord.dart';
import '../coord/parallel_coord.dart';
import '../coord/polar_coord.dart';
import '../coord/radar_coord.dart';
import '../coord/single_axis.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_model.dart' show InteractionCollector;
import '../interaction/interaction_state.dart' show VisualMapRange;
import '../series/pie_color.dart';
import '../series/radar_color.dart';
import '../text/text_measurer.dart';
import '../theme/theme_model.dart';
import '../theme/theme_resolver.dart';
import 'chart_model.dart';
import 'data_color_palette.dart';

export 'series_renderer.dart';

/// Everything a single series can use while rendering.
///
/// Usually at most one coordinate system is non-null: cartesian series get
/// [cartesian], polar series get [polar], radar series get [radar], series
/// with `coordinateSystem: 'calendar'` get [calendar], series with
/// `coordinateSystem: 'matrix'` get [matrix], `themeRiver` gets [singleAxis],
/// and `parallel` series get [parallel]. The cartesian coordinate system
/// coexists with [singleAxis] / [parallel] / [matrix] only in mixed-layout
/// options (they do not consume cartesian axes themselves).
/// Renderers never read the raw option; data and axis information always
/// come through [model] and the coordinate objects.
///
/// **Invariant**: this class only holds frozen SP1 / SP2 objects and never
/// modifies them in return; it also must not depend on Widget /
/// BuildContext (the boundary constraint of `lib/src/chart/**`).
class SeriesContext {
  /// Creates a context; assembled by `ChartBuilder` before dispatching to renderers.
  const SeriesContext({
    required this.model,
    required this.theme,
    required this.resolved,
    required this.measurer,
    required this.plotRect,
    Rect? chartRect,
    this.cartesian,
    this.polar,
    this.radar,
    this.calendar,
    this.matrix,
    this.singleAxis,
    this.parallel,
    this.stackBase = const <num?>[],
    this.allSeries = const <SeriesModel>[],
    this.seriesIndex = 0,
    this.paletteIndex,
    this.option,
    this.collector,
    this.dataColors,
    this.radarColors,
    this.pieColors,
    this.visualMin,
    this.visualMax,
    this.visualRanges = const <int, VisualMapRange>{},
    this.emphasis,
  }) : _chartRect = chartRect;

  /// The current series' data model.
  final SeriesModel model;

  /// Cartesian coordinates; `null` for non-cartesian series.
  final CartesainCoord? cartesian;

  /// Polar coordinates; `null` for non-polar series.
  final PolarCoord? polar;

  /// Radar coordinates; `null` for non-radar series.
  final RadarCoord? radar;

  /// Calendar coordinates; only non-null for series with `coordinateSystem: 'calendar'`.
  final CalendarCoord? calendar;

  /// Matrix coordinates; only non-null for series with `coordinateSystem: 'matrix'`.
  final MatrixCoord? matrix;

  /// Horizontal single-axis coordinates; only non-null for `themeRiver`.
  final SingleAxisCoord? singleAxis;

  /// Parallel coordinates; only non-null for `parallel` series.
  final ParallelCoord? parallel;

  /// Static theme configuration.
  final ThemeModel theme;

  /// The theme already resolved against option / series overrides.
  final ResolvedTheme resolved;

  /// The single entry point for text measurement (multiple renderers share one instance to reuse the cache).
  final TextMeasurer measurer;

  /// The plot area (with the `grid` insets on all four sides removed); cartesian series use this.
  final Rect plotRect;

  /// The whole chart rectangle (`Offset.zero & size`); non-cartesian series
  /// use this.
  ///
  /// Pie / polar series do not consume `grid`: ECharts `getCircleLayout`
  /// uses `api.getWidth() / getHeight()` as the `viewRect`, so the center /
  /// radius / label bounds are all relative to the whole canvas rather than
  /// to the cartesian plot area.
  ///
  /// Falls back to [plotRect] when not explicitly provided (keeps existing
  /// call-site behavior unchanged).
  final Rect? _chartRect;

  /// The whole chart rectangle; falls back to [plotRect] when not injected.
  Rect get chartRect => _chartRect ?? plotRect;

  /// Values accumulated by dataIndex from **earlier series** in the same
  /// `stack` group.
  ///
  /// `null` means earlier series have no valid value at that dataIndex (a
  /// gap); an empty list means this series does not stack
  /// ([SeriesModel.stackKey] is `null`). The length may be shorter than the
  /// data length, so consumers must guard against out-of-range access by
  /// dataIndex.
  ///
  /// Injected by `ChartBuilder` after accumulating in series order; renderers
  /// only read, never modify.
  final List<num?> stackBase;

  /// The **visible** series within the same option, in declaration order
  /// (legend-hidden items excluded).
  ///
  /// Only for renderers that need cross-series layout (bar side-by-side
  /// grouping splits one category's bandwidth across multiple columns).
  /// Hidden series do not participate in column splitting: otherwise, after
  /// hiding one of two bars, the visible bar would still only take half the
  /// width. The elements themselves keep the original series ([seriesIndex]
  /// is still the option index). Empty by default, meaning the caller
  /// provided no sibling information and renderers should degrade to
  /// single-series behavior.
  final List<SeriesModel> allSeries;

  /// This series' index in the option, used to take colors from the theme palette.
  final int seriesIndex;

  /// Palette slot: explicitly colored series take no palette slot (ECharts
  /// `visual/style.ts` only calls `getColorFromPalette` when there is no
  /// `itemStyle.color`).
  final int? paletteIndex;

  /// The index used when taking from the palette; falls back to [seriesIndex] when [paletteIndex] is not explicitly provided.
  int get paletteSlot => paletteIndex ?? seriesIndex;

  /// The complete option (the raw configuration `ChartBuilder` received);
  /// `null` by default.
  ///
  /// Only for renderers that need cross-component configuration (currently
  /// only heatmap reads the top-level `visualMap`). A series' own styles
  /// still come from [SeriesContext.model] `.raw`; do not treat this field
  /// as a second entry point bypassing model parsing.
  final Map<String, dynamic>? option;

  /// Interaction data point collector; `null` by default means the caller
  /// does not collect (unit tests / direct rendering detached from the
  /// builder).
  ///
  /// When a renderer draws each interactive primitive, it **also** sets a
  /// stable id and registers a `SeriesPoint` here; `ChartBuilder` aggregates
  /// them into an `InteractionModel`. Without a collector the render result
  /// must be completely unchanged (the interaction layer is purely additive).
  final InteractionCollector? collector;

  /// Palette resolver shared within one build (series slots + per-item scopes).
  ///
  /// Legend and all renderers take colors from here, guaranteeing "legend
  /// color = actually drawn color"; explicit colors take no slot, and
  /// same-name series / data items are reused. When `null` by default,
  /// renderers fall back to `resolved.colorAt(...)` (keeping the unit-test /
  /// direct-renderer-call paths working).
  final DataColorPalette? dataColors;

  /// Radar palette resolver shared within one build.
  ///
  /// `RadarColorResolver` fully scans all radar data items in the option at
  /// construction time; `ChartBuilder` builds it once per build and injects
  /// it, so N radar series do not each rescan (also reused when hover
  /// rebuilds the series layer). When `null` by default, renderers build
  /// their own (keeping the unit-test / direct-renderer-call paths working).
  final RadarColorResolver? radarColors;

  /// Pie palette resolver shared within one build.
  ///
  /// ECharts `dataColorPaletteTask` makes all `colorBy: 'data'` pies share
  /// one palette scope: palette slots are consumed in option order, and
  /// same-name data items reuse colors across series. [ChartBuilder] builds
  /// it once per build and injects it, so each pie series does not restart
  /// from `palette[0]`. When `null` by default, renderers fall back to
  /// single-series `dataIndex` coloring (keeping the unit-test /
  /// direct-renderer-call paths working).
  final PieColorResolver? pieColors;

  /// Runtime lower bound of a visualMap **range** (the inRange selection,
  /// not the color value domain).
  ///
  /// Injected by [ChartBuilder] as the **selected interval already clamped
  /// into the current option value domain**
  /// (`VisualMapLayout.selected.min`); stays `null` when no interaction
  /// overrides it, letting the option `range` take effect. Colors are always
  /// mapped against the option `min/max` full value domain.
  final num? visualMin;

  /// Runtime upper bound of a visualMap range; same semantics as [visualMin].
  final num? visualMax;

  /// Runtime range overrides saved per visualMap component index.
  ///
  /// When multiple maps coexist, each only consumes its own selection;
  /// missing indexes fall back to the option `range`.
  final Map<int, VisualMapRange> visualRanges;

  /// Returns the range override of the [componentIndex]-th visualMap.
  ///
  /// Index 0 falls back to [visualMin] / [visualMax] when there is no
  /// explicit [visualRanges] entry, for compatibility with unit tests / old
  /// callers that construct [SeriesContext] directly.
  VisualMapRange? visualRangeAt(int componentIndex) {
    final range = visualRanges[componentIndex];
    if (range != null) return range;
    if (componentIndex == 0 && (visualMin != null || visualMax != null)) {
      return (min: visualMin, max: visualMax);
    }
    return null;
  }

  /// Hover emphasis context; `null` means there is currently no emphasis target.
  ///
  /// Assembled by [ChartBuilder] from "the target series' focus + this
  /// series' emphasis configuration"; renderers only read, never modify.
  /// Stays `null` when there is no target, and the render result must be
  /// exactly the same as SP3 / SP4 (purely additive).
  final EmphasisContext? emphasis;

  /// The emphasis state of one data item of this series; [EmphasisState.normal]
  /// when there is no context.
  EmphasisState emphasisStateFor(int? dataIndex) =>
      emphasis?.stateFor(seriesIndex, dataIndex) ?? EmphasisState.normal;

  /// Whether decoration primitives (bar backgrounds / coordinate grids /
  /// ticks / titles / marks etc.) follow the series blur.
  ///
  /// ECharts blurs the whole series group and then restores the target item
  /// separately; therefore, under `focus: 'self'`, the target series' 
  /// decoration layer should also blur — the dataIndex state alone is not
  /// enough to decide.
  bool get emphasisBlursDecorations {
    final ctx = emphasis;
    if (ctx == null) return false;
    if (ctx.stateFor(seriesIndex, null) == EmphasisState.blur) return true;
    return ctx.focus == EmphasisConfig.focusSelf &&
        ctx.target?.seriesIndex == seriesIndex;
  }
}

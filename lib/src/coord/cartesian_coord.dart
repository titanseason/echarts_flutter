import 'dart:ui' show Locale, Offset, Rect;

import 'axis_model.dart';
import 'category_scale.dart';
import 'scale.dart';
import 'tick.dart';

/// Cartesian coordinate system: data values → `Scale` normalization `[0, 1]` → `plotRect` pixels.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/cartesian/Cartesian2D.ts#dataToPoint` (x / y mapped separately, then assembled into a point)
/// - `src/coord/Axis.ts#dataToCoord` / `#makeExtentWithBands` (category-axis half-step offset)
///
/// **Invariants**
/// - The y pixel direction is opposite to the math direction: `py = plotRect.bottom - t * plotRect.height`.
/// - `inverse` turns the axis's `t` into `1 - t`, affecting only direction, not the data domain.
/// - `boundaryGap` only applies to category axes: `t = (i + 0.5) / count`;
///   when `boundaryGap == false`, the first and last categories land exactly on the two plot ends (`t = i / (count - 1)`).
/// - Normalized values are not clipped: out-of-range data maps outside the plot (consistent with the `Scale.normalize` contract).
/// - [`xToPixel`] / [`yToPixel`] are **scalar** mappings: `toPixel` is just their combination,
///   so use the scalar versions when a single axis pixel is needed; do not work around with dummy values like `toPixel(v, 0).dx`.
/// - [`xBandWidth`] / [`yBandWidth`] are non-null only for “category + boundaryGap”,
///   always equal to `plotExtent / count` (ECharts' `Axis#getBandWidth`).
///
/// **Layering**: only depends on `dart:ui`’s `Rect` / `Offset`, not on Widget / BuildContext.
class CartesainCoord {
  /// Creates the coordinate system, building one `Scale` per [xAxis] / [yAxis] (not shared).
  ///
  /// [xMin]..[yMax] are the data ranges, used only when the axis config does not give `min` / `max`.
  /// [locale] is only passed to time-axis month-name formatting; defaults to English.
  CartesainCoord({
    required this.plotRect,
    required this.xAxis,
    required this.yAxis,
    required num xMin,
    required num xMax,
    required num yMin,
    required num yMax,
    this.xAxisIndex = 0,
    this.yAxisIndex = 0,
    this.locale = const Locale('en'),
  })  : xScale = xAxis.createScale(xMin, xMax, locale: locale),
        yScale = yAxis.createScale(yMin, yMax, locale: locale);

  /// The plot area's pixel rectangle.
  final Rect plotRect;

  /// Language of axis labels (currently only used for time-axis month names).
  final Locale locale;

  /// x-axis config.
  final AxisModel xAxis;

  /// y-axis config.
  final AxisModel yAxis;

  /// The x-axis index this coordinate is bound to (for interaction attribution / 0-index compatibility with multiple axes on one grid).
  final int xAxisIndex;

  /// The y-axis index this coordinate is bound to.
  final int yAxisIndex;

  /// The x-axis scale (private to this coordinate).
  final Scale xScale;

  /// The y-axis scale (private to this coordinate).
  final Scale yScale;

  /// Data point → pixel point.
  Offset toPixel(num x, num y) => Offset(xToPixel(x), yToPixel(y));

  /// Category index → pixel point ([y] is still a data value).
  ///
  /// A category axis's data value is its index, so this is equivalent to `toPixel(index, y)`;
  /// it is exposed separately so the series layer does not have to distinguish the “index” and “data value” sources.
  Offset toPixelByIndex(int index, num y) =>
      Offset(xToPixel(index), yToPixel(y));

  /// A single x data value → pixel x coordinate (scalar version, saving an `Offset` allocation).
  ///
  /// This is the official source of `positions` for `AxisLabelLayout.layout`:
  /// `[for (final t in xScale.ticks()) coord.xToPixel(t.value)]`.
  double xToPixel(num value) =>
      plotRect.left + _normalize(xAxis, xScale, value) * plotRect.width;

  /// A single y data value → pixel y coordinate (scalar version).
  ///
  /// The y direction is flipped: `y = min` lands on `plotRect.bottom`. Also used for
  /// `AxisLabelLayout.layout`'s `positions` (where the sequence is usually decreasing).
  double yToPixel(num value) =>
      plotRect.bottom - _normalize(yAxis, yScale, value) * plotRect.height;

  /// x-axis category bandwidth (px); non-null **only** for `category` + `boundaryGap: true`.
  ///
  /// Matches ECharts' `Axis#getBandWidth().w`: `plotRect.width / count`.
  /// SP3's bar series uses it to decide bar width (including `barGap` / `barCategoryGap` shrinking).
  double? get xBandWidth => _bandWidth(xAxis, xScale, plotRect.width);

  /// y-axis category bandwidth (px); same semantics as [xBandWidth], with `plotRect.height` for the component.
  double? get yBandWidth => _bandWidth(yAxis, yScale, plotRect.height);

  /// x-axis tick coordinates (ascending; descending for reversed axes).
  ///
  /// - Band axes (non-null [xBandWidth]): return `count + 1` **band boundaries**,
  ///   i.e. `left + i * bandWidth` (right-to-left when [AxisModel.inverse]);
  /// - Other axes: the pixel position of each `xScale.ticks()` value.
  ///
  /// Aligned with ECharts' `Axis#getTicksCoords` → `fixOnBandTicksCoords`: splitLine /
  /// splitArea / axisTick are drawn on the **boundaries**; only labels stay at band centers.
  ///
  /// [ticks] are caller-computed ticks (optional): ticks are not cheap to generate within one axis-geometry build
  /// (a numeric axis must compute the nice interval and format every label), so passing them in avoids
  /// regenerating them; when omitted, they are computed from [xScale].
  List<double> xTickCoords({List<Tick>? ticks}) {
    final bandWidth = xBandWidth;
    if (bandWidth == null) {
      return <double>[
        for (final tick in ticks ?? xScale.ticks()) xToPixel(tick.value),
      ];
    }
    final count = (xScale as CategoryScale).count;
    final anchor = xAxis.inverse ? plotRect.right : plotRect.left;
    final step = xAxis.inverse ? -bandWidth : bandWidth;
    return <double>[for (var i = 0; i <= count; i++) anchor + i * step];
  }

  /// y-axis tick coordinates (in increasing data-value direction, i.e. pixels usually **decreasing**).
  ///
  /// Band axes return `count + 1` boundaries: upward from `plotRect.bottom`,
  /// `bottom - i * bandWidth` (top-down when [AxisModel.inverse]); other axes return
  /// the pixel position of each `yScale.ticks()` value. `ticks` has the same semantics as [xTickCoords].
  List<double> yTickCoords({List<Tick>? ticks}) {
    final bandWidth = yBandWidth;
    if (bandWidth == null) {
      return <double>[
        for (final tick in ticks ?? yScale.ticks()) yToPixel(tick.value),
      ];
    }
    final count = (yScale as CategoryScale).count;
    final anchor = yAxis.inverse ? plotRect.top : plotRect.bottom;
    final step = yAxis.inverse ? bandWidth : -bandWidth;
    return <double>[for (var i = 0; i <= count; i++) anchor + i * step];
  }

  static double? _bandWidth(AxisModel axis, Scale scale, double extent) {
    if (!axis.boundaryGap || scale is! CategoryScale) return null;
    final count = scale.count;
    if (count <= 0) return null;
    return extent / count;
  }

  /// Normalization + category half-step offset + inverse flipping.
  static double _normalize(AxisModel axis, Scale scale, num value) {
    var t = scale.normalize(value);
    if (axis.boundaryGap && scale is CategoryScale) {
      final count = scale.count;
      if (count > 0) {
        // Equivalent to `makeExtentWithBands`: after leaving half a bandwidth at each plot end, map linearly.
        // Degrades to 0.5 when `count == 1` (the single category is centered).
        t = (t * (count - 1) + 0.5) / count;
      }
    }
    if (axis.inverse) {
      t = 1 - t;
    }
    return t;
  }
}

/// Correctly spelled alias for [CartesainCoord] (**purely additive**, fully equivalent to it).
///
/// The historical public name `CartesainCoord` is misspelled (`Cartesain` → `Cartesian`), but it was frozen
/// with the SP2 contract and cannot be renamed. This alias lets new code spell it correctly without carrying the typo forward;
/// the two are interchangeable (construction, `is` checks, type annotations).
typedef CartesianCoord = CartesainCoord;

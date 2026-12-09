import 'dart:math' as math;
import 'dart:ui' show Color, Paint, PaintingStyle, Path, Rect;

import '../chart/series_context.dart';
import '../coord/axis_model.dart' show AxisType;
import '../coord/cartesian_coord.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../theme/theme_model.dart' show parseColor;
import 'mark.dart';
import 'visual_map_color.dart';

/// The `candlestick` series renderer: shadows + bodies, with up/down colors.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/candlestick/candlestickLayout.ts` (`ends`: body corners + shadow endpoints, category center ± `candleWidth / 2`)
/// - `src/chart/candlestick/CandlestickView.ts#NormalBoxPath` (body rectangle + upper/lower shadows)
/// - `src/chart/candlestick/candlestickVisual.ts` (`color` up / `color0` down)
///
/// **Invariants**
/// - Data item shape `[open, close, low, high]`; a non-four-tuple, or any missing / non-finite component, skips the whole item — no "fake candlestick" is drawn.
/// - Shadows run from `low` to `high` at the category center (vertical `xToPixel(index)`, horizontal `yToPixel(index)`); bodies run from `open` to `close` at the same center as the shadow.
/// - Body width = `category bandwidth / 2` (ECharts default `bandWidth / 2`); an explicit `barWidth` (number px or percentage) wins. Bandwidth takes `xBandWidth` / `yBandWidth`, degrading to adjacent category point spacing when empty.
/// - Up/down: `close >= open` uses the up color (`itemStyle.color`), otherwise the down color (`itemStyle.color0`). When neither is set, use the ECharts defaults `#eb5454` / `#47b262`; **do not read the palette** (the option / series / theme `color` list), or up and down would share a color.
/// - Bodies and shadows are both stroked: border colors `itemStyle.borderColor` / `borderColor0`, defaulting to their own up/down colors; `borderWidth` defaults to 1, and an explicit 0 fills without stroking. Hollow style = `itemStyle.color: 'transparent'` + a non-transparent white `borderColor`.
/// - Draw shadows first, then bodies: bodies cover the shadow's middle segment, visually matching ECharts.
///
/// **Known deviations**
/// - Border color default rule: ECharts' `defaultOption.itemStyle` fixes `borderColor` / `borderColor0` to `#eb5454` / `#47b262`, so changing only `itemStyle.color` leaves ECharts' borders red / green; this implementation defaults borders to follow the up/down colors (`borderColor` only takes effect when explicitly configured). Explicitly configuring `borderColor` / `borderColor0` matches both ends.
/// - A doji (`open == close`) is treated as up; ECharts looks back at the previous close to decide up/down, and `borderColorDoji` is unsupported.
/// - `large` incremental mode, animation, data-item-level styles (`data: [{value, itemStyle}]`), `barMinWidth` / `barMaxWidth` are unsupported.
class CandlestickSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const CandlestickSeriesRenderer();

  /// The ECharts candlestick default up color (`CandlestickSeries.defaultOption.itemStyle.color`).
  static const Color defaultUpColor = Color(0xFFEB5454);

  /// The ECharts candlestick default down color (`CandlestickSeries.defaultOption.itemStyle.color0`).
  static const Color defaultDownColor = Color(0xFF47B262);

  /// The body width as a fraction of category bandwidth (ECharts default `bandWidth / 2`).
  static const double candleWidthRatio = 0.5;

  @override
  GroupElement build(SeriesContext context) {
    final group = GroupElement();
    final coord = context.cartesian;
    if (coord == null) return group;
    // ECharts `CandlestickSeries.clip: true` + `CandlestickView#updateClipPath`:
    // when shadows / bodies cross the axis range, only data primitives are clipped; markPoint / markLine are separate component groups and are not clipped with the candlestick (a pin's round head may stick out of the plot area).
    final dataGroup = GroupElement()..clipRect = coord.plotRect;

    final horizontal = coord.yAxis.type == AxisType.category &&
        coord.xAxis.type != AxisType.category;
    // Candlesticks need one category base axis; two numeric axes have no category center to place the shadow.
    assert(
      horizontal || coord.xAxis.type == AxisType.category,
      'CandlestickSeriesRenderer needs a category base axis '
      '(x=${coord.xAxis.type}, y=${coord.yAxis.type}).',
    );
    if (!horizontal && coord.xAxis.type != AxisType.category) return group;

    final bandWidth = _bandWidth(context, coord, horizontal);
    if (bandWidth == null || bandWidth <= 0) return group;
    final width = _candleWidth(context, bandWidth);
    if (width <= 0) return group;

    final itemStyle = _asMap(context.model.raw['itemStyle']);
    final upColor = _upColor(itemStyle);
    final downColor = _downColor(itemStyle);
    final borderWidth = _borderWidth(itemStyle);
    final borderUp = parseColor(itemStyle?['borderColor']) ?? upColor;
    final borderDown = parseColor(itemStyle?['borderColor0']) ?? downColor;
    final config = context.emphasis?.config;
    final progress = context.emphasis?.t ?? 0;
    final visual = SeriesVisualMap.parse(context);

    for (var i = 0; i < context.model.data.length; i++) {
      final candle = _candleOf(context.model.data[i]);
      if (candle == null) continue;

      final rising = candle.close >= candle.open;
      final state = context.emphasisStateFor(i);
      final emph = state == EmphasisState.emphasis ? config : null;
      final visualColor = visual?.colorAtDataIndex(context, i);
      // ECharts `candlestickVisual`: visualMap's color overrides fill, while up/down colors (itemStyle.color / color0 and the default red/green) are decided only by sign. Borders are still itemStyle.borderColor / borderColor0; the whole item is invisible when `outOfRange`.
      final baseColor =
          visualColor?.color ?? (rising ? upColor : downColor);
      final explicitFill = rising ? emph?.color : emph?.color0;
      final fillTarget = explicitFill ?? liftColor(baseColor);
      final color = emph == null
          ? baseColor
          : Color.lerp(baseColor, fillTarget, progress)!;
      final drawBorderWidth = emph == null
          ? borderWidth
          : emph.borderWidthAt(
              borderWidth,
              progress,
              emphasisDefault: EmphasisConfig.defaultCandlestickBorderWidth,
            );
      final baseBorder = rising ? borderUp : borderDown;
      final explicitBorder = rising ? emph?.borderColor : emph?.borderColor0;
      // ECharts emphasis borders: explicit borderColor(0) > explicit fill color(0) > normal-state border; when only brightening the fill, do not also change the border color.
      final strokeTarget = explicitBorder ?? explicitFill ?? baseBorder;
      final strokeColor = emph == null
          ? baseBorder
          : Color.lerp(baseBorder, strokeTarget, progress)!;
      final stroke = drawBorderWidth > 0
          ? (Paint()
            ..color = strokeColor
            ..style = PaintingStyle.stroke)
          : null;
      final opacity = (state == EmphasisState.blur
              ? (config?.blurOpacityAt(1, progress) ?? 1.0)
              : (emph?.opacityAt(1, progress) ?? 1.0)) *
          (visualColor?.opacity ?? 1.0);

      // One candlestick is one whole interaction target: shadow + body go into a group with the same id,
      // and hitting any part of it resolves to `series:{si}:item:{di}`.
      final candleGroup = GroupElement(
        id: seriesItemId(context.seriesIndex, i),
      );
      final wick = PathElement(
        path: _wickPath(coord, horizontal, i, candle),
        stroke: stroke,
        strokeWidth: drawBorderWidth,
      )..opacity = opacity;
      final bodyElement = PathElement(
        path: _bodyPath(coord, horizontal, i, candle, width),
        fill: Paint()
          ..color = color
          ..style = PaintingStyle.fill,
        stroke: stroke,
        strokeWidth: drawBorderWidth,
      )..opacity = opacity;
      candleGroup
        ..add(wick)
        ..add(bodyElement);
      dataGroup.add(candleGroup);

      final body = _bodyRect(coord, horizontal, i, candle, width);
      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: i,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: context.model.dataNameAt(i),
        value: <num>[candle.open, candle.close, candle.low, candle.high],
        pixel: body.center,
        color: baseColor,
      ));
    }
    if (dataGroup.children.isNotEmpty) group.add(dataGroup);
    final marks = MarkBuilder.buildSeriesMarks(
      context: context,
      coord: coord,
      color: upColor,
    );
    if (marks != null) {
      marks.hitTestEnabled = false;
      group.add(marks);
    }
    return group;
  }

  /// Shadow: a straight line from `low → high` (on the category center x for vertical, category center y for horizontal).
  static Path _wickPath(
    CartesainCoord coord,
    bool horizontal,
    int dataIndex,
    _Candle candle,
  ) {
    if (horizontal) {
      final centerY = coord.yToPixel(dataIndex);
      return Path()
        ..moveTo(coord.xToPixel(candle.low), centerY)
        ..lineTo(coord.xToPixel(candle.high), centerY);
    }
    final centerX = coord.xToPixel(dataIndex);
    return Path()
      ..moveTo(centerX, coord.yToPixel(candle.high))
      ..lineTo(centerX, coord.yToPixel(candle.low));
  }

  /// Body: a rectangle from `open ↔ close`, with width [width] centered on the category center.
  static Path _bodyPath(
    CartesainCoord coord,
    bool horizontal,
    int dataIndex,
    _Candle candle,
    double width,
  ) {
    return Path()
      ..addRect(_bodyRect(coord, horizontal, dataIndex, candle, width));
  }

  /// The body rectangle (the interaction anchor takes its center).
  static Rect _bodyRect(
    CartesainCoord coord,
    bool horizontal,
    int dataIndex,
    _Candle candle,
    double width,
  ) {
    if (horizontal) {
      final centerY = coord.yToPixel(dataIndex);
      final openX = coord.xToPixel(candle.open);
      final closeX = coord.xToPixel(candle.close);
      return Rect.fromLTRB(
        math.min(openX, closeX),
        centerY - width / 2,
        math.max(openX, closeX),
        centerY + width / 2,
      );
    }
    final centerX = coord.xToPixel(dataIndex);
    final openY = coord.yToPixel(candle.open);
    final closeY = coord.yToPixel(candle.close);
    return Rect.fromLTRB(
      centerX - width / 2,
      math.min(openY, closeY),
      centerX + width / 2,
      math.max(openY, closeY),
    );
  }

  /// Category bandwidth: prefer the coordinate object, degrade to adjacent category point spacing (same rule as bar).
  static double? _bandWidth(
    SeriesContext context,
    CartesainCoord coord,
    bool horizontal,
  ) {
    final band = horizontal ? coord.yBandWidth : coord.xBandWidth;
    if (band != null) return band > 0 ? band : null;

    final axis = horizontal ? coord.yAxis : coord.xAxis;
    var count = axis.data?.length ?? 0;
    if (context.model.data.length > count) count = context.model.data.length;
    if (count <= 0) return null;

    final extent =
        horizontal ? context.plotRect.height : context.plotRect.width;
    if (count == 1) return extent > 0 ? extent : null;
    final step = horizontal
        ? (coord.yToPixel(1) - coord.yToPixel(0)).abs()
        : (coord.xToPixel(1) - coord.xToPixel(0)).abs();
    return step > 0 ? step : null;
  }

  /// Body width: an explicit `barWidth` (number px / percentage of bandwidth) wins, otherwise bandwidth / 2.
  static double _candleWidth(SeriesContext context, double bandWidth) {
    final explicit = _parsePercent(
      context.model.raw['barWidth'],
      bandWidth,
    );
    if (explicit != null) {
      return explicit.isFinite && explicit > 0 ? explicit : 0;
    }
    return bandWidth * candleWidthRatio;
  }

  /// Up color: `itemStyle.color`, otherwise the ECharts default `#eb5454`.
  ///
  /// Deliberately does not read the palette: the option / series / theme `color` list has only one value to share between up and down, which would make up and down the same color (see the class comment).
  static Color _upColor(Map<String, dynamic>? itemStyle) {
    return _candleColor(itemStyle?['color']) ?? defaultUpColor;
  }

  /// Down color: `itemStyle.color0`, otherwise the ECharts default `#47b262`.
  static Color _downColor(Map<String, dynamic>? itemStyle) {
    return _candleColor(itemStyle?['color0']) ?? defaultDownColor;
  }

  /// `transparent` is a legal hollow fill color in ECharts, which [parseColor] does not recognize.
  static Color? _candleColor(Object? value) {
    if (value is String && value.trim().toLowerCase() == 'transparent') {
      return const Color(0x00000000);
    }
    return parseColor(value);
  }

  /// Stroke width: default 1 (ECharts); an explicit 0 turns stroking off, illegal values fall back to the default.
  static double _borderWidth(Map<String, dynamic>? itemStyle) {
    final width = _asDouble(itemStyle?['borderWidth']);
    if (width == null || !width.isFinite || width < 0) return 1;
    return width;
  }

  /// `[open, close, low, high]` (or `{value: [...]}`); illegal values return `null`.
  static _Candle? _candleOf(Object? item) {
    final list = item is List
        ? item
        : item is Map && item['value'] is List
            ? item['value'] as List
            : null;
    if (list == null || list.length < 4) return null;
    final open = _asDouble(list[0]);
    final close = _asDouble(list[1]);
    final low = _asDouble(list[2]);
    final high = _asDouble(list[3]);
    if (open == null || close == null || low == null || high == null) {
      return null;
    }
    if (!open.isFinite || !close.isFinite || !low.isFinite || !high.isFinite) {
      return null;
    }
    return _Candle(open: open, close: close, low: low, high: high);
  }

  /// `'30%'` converts by [total]; numbers are px.
  static double? _parsePercent(Object? value, double total) {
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
      return percent / 100 * total;
    }
    final px = double.tryParse(text);
    return px == null || !px.isFinite ? null : px;
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }
}

/// A normalized candlestick.
class _Candle {
  const _Candle({
    required this.open,
    required this.close,
    required this.low,
    required this.high,
  });

  final double open;
  final double close;
  final double low;
  final double high;
}

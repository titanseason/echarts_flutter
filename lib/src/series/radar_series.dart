import 'dart:math' as math;
import 'dart:ui'
    show Color, Offset, Paint, PaintingStyle, Path, PathFillType, Rect, Size;

import 'package:flutter/painting.dart' show TextStyle;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../coord/radar_coord.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/element.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../theme/theme_model.dart' show ThemeModel, parseColor;
import 'radar_color.dart';
import 'series_label.dart';
import 'symbol.dart';

/// The `radar` series renderer: draws each data item as a closed polygon (with optional area fill,
/// stroke and vertex symbols), and draws the base map once per radar component.
///
/// Reference implementation (local `tools/node_modules/echarts` 6.1.0):
/// - `src/coord/radar/Radar.ts` (`center` / `radius` / `startAngle` /
///   `clockwise` parsing and `coordToPoint`)
/// - `src/coord/radar/RadarModel.ts#defaultOption` (`radius: '50%'`,
///   `startAngle: 90`, `clockwise: false`, `splitNumber: 5`,
///   `splitArea.show: true`)
/// - `src/component/radar/RadarView.ts` (splitArea → splitLine rings / circles;
///   axes and indicator names drawn by `_buildAxes`)
/// - `src/chart/radar/RadarView.ts` (one polygon + polyline +
///   symbol group per dataIndex)
///
/// **Invariants**
/// - `option['radar']` supports a single item / array; series bind by `radarIndex`
///   (default 0), with `center` / `radius` percentages relative to the **whole canvas**.
/// - `radius` supports `[inner, outer]`: grid rings / bands / axes draw from the inner radius;
///   data polygons map by `[inner, outer]` (ECharts `IndicatorAxis.setExtent`),
///   with `value = min` landing on the inner circle and the maximum on the full radius.
/// - Without an explicit indicator `max`, align by ECharts `scaleCalcAlign` to `splitNumber`
///   (e.g. 37 → 50, 97 → 100, 1234 → 1500).
/// - `radar.splitNumber` defaults to 5, ring ratios `i / N` (i = 1..N), `splitArea`
///   shows by default, alternating fill per ring by `(i - 1) % colors.length`.
/// - Spokes and rings are decoupled: `axisLine.show` only controls axes, `splitLine.show`
///   only controls rings; `axisLine.lineStyle.color` / `splitLine.lineStyle.color`
///   arrays each take effect.
/// - The palette is **option-level shared**: all radar data items advance in declaration order, keyed
///   by data item name (same names reuse); it does not reset by visible series or each series' 
///   dataIndex. Only data items whose final color comes from the palette take a slot (explicit
///   `itemStyle.color` / visualMap-hit items take no slot).
/// - Fill / symbol color: data item `itemStyle.color` ?? visualMap ?? series
///   `itemStyle.color` ?? shared palette; stroke color: data item / series
///   `lineStyle.color` ?? fill color. `lineStyle` does not affect fill and symbols.
/// - The same `radarIndex`'s base map is drawn only once by the **first visible series**, avoiding N layers
///   of grid overlap with multiple series.
/// - Each data item is one closed polygon: first draw the `areaStyle` fill (not drawn by default), then the
///   `lineStyle` stroke, then vertex symbols. When a data item's value is missing / non-finite, skip the whole item,
///   never producing a NaN vertex.
///
/// **Known deviations**
/// - Data-item-level legend click hiding is not yet implemented (legend items draw, but clicking a data item name
///   does not toggle that polygon); `legend.selectedMode: 'single'`'s initial state hides other series for
///   series-level legends (when `legend.data` hits series.name, or for named series with no `legend.data`).
/// - `axisLabel` / `axisTick` (tick numbers) are still not drawn; `symbolRotate` / data item
///   `label` are unsupported.
class RadarSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const RadarSeriesRenderer();

  /// ECharts radar default start angle (degrees): 90° = straight up.
  static const double defaultStartAngle = 90;

  /// ECharts radar default radius percentage (of `min(width, height) / 2`).
  static const double defaultRadiusPercent = 50;

  /// ECharts radar default symbol size (px).
  static const double defaultSymbolSize = 8;

  /// ECharts radar default line width (px, `RadarSeries.defaultOption.lineStyle.width`).
  static const double defaultLineWidth = 2;

  /// Default area fill opacity (`RadarView`'s `areaStyle.opacity` fallback 0.7).
  static const double defaultAreaOpacity = 0.7;

  /// ECharts `RADAR_DEFAULT_SPLIT_NUMBER`.
  static const int defaultSplitNumber = 5;

  /// Grid line default line width (px).
  static const double defaultGridLineWidth = 1;

  /// Distance from indicator names to full-value vertices (px, ECharts `axisNameGap: 15`).
  static const double defaultNameGap = 15;

  /// The `splitNumber` rings' radius ratios (`i / N`).
  static List<double> ringRatios(int splitNumber) {
    final count = splitNumber < 1 ? 1 : splitNumber;
    return <double>[for (var i = 1; i <= count; i++) i / count];
  }

  @override
  GroupElement build(SeriesContext context) {
    final group = GroupElement();
    final chart = context.chartRect;
    if (!chart.width.isFinite ||
        !chart.height.isFinite ||
        chart.width <= 0 ||
        chart.height <= 0) {
      return group;
    }

    final radarIndex = radarIndexFor(context.model);
    final radarOption = radarOptionAt(context.option, radarIndex);
    if (radarOption == null) return group;
    final indicators = _indicators(radarOption['indicator']);
    if (indicators.isEmpty) return group;

    final coord = _coord(context, radarOption, indicators.length);
    if (coord == null) return group;

    final config = context.emphasis?.config;
    final progress = context.emphasis?.t ?? 0;

    // The base map joins first: draw order is layer order, so data polygons added later naturally cover the grid.
    // The same radarIndex is drawn only once by the first visible series, so 28 series sharing 1
    // radar do not stack 28 layers of grid.
    if (isFirstVisibleForRadar(context, radarIndex)) {
      final grid = _grid(
        context: context,
        radarOption: radarOption,
        coord: coord,
        indicators: indicators,
      );
      // Grid / indicator names are a decoration layer: they do not participate in hit testing; emphasis only looks at polygons / symbols.
      grid.hitTestEnabled = false;
      if (context.emphasisBlursDecorations) {
        _applyBlurOpacity(
          grid,
          config?.blurOpacityAt(1, progress) ?? 1.0,
        );
      }
      group.add(grid);
    }

    final rows = _rows(context.model, indicators.length);
    if (rows.isEmpty) return group;

    final splitNumber = _splitNumber(radarOption['splitNumber']);
    final maxes = _maxes(indicators, rows, splitNumber);
    final lineStyle = _asMap(context.model.raw['lineStyle']);
    final symbolType = _symbolType(context.model.raw['symbol']);
    final symbolSize = _symbolSize(context.model.raw['symbolSize']);
    // All radar series in one build share one resolver; without injection (unit tests /
    // rendering directly without the builder), fall back to a local build.
    final colors = context.radarColors ??
        RadarColorResolver(
          option: context.option,
          series: <SeriesModel>[context.model],
          palette: context.resolved.colorPalette,
          visualMapFallbackColors: context.resolved.gradientColor,
          dataColors: context.dataColors,
        );
    // visualMap parses once per series; per row only value → color mapping runs.
    final visualMap = RadarVisualMapResolver(
      option: context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      rangeAt: context.visualRangeAt,
      fallbackColors: context.resolved.gradientColor,
      series: context.option?['series'],
    );

    // Radar polygons / strokes share the `series:{i}:item:{j}` id per data row, so they can be
    // hovered row by row; vertex symbols disable hit testing, letting the pointer land on polygons / strokes.
    for (final row in rows) {
      final points = vertices(
        coord: coord,
        values: row.values,
        maxes: maxes,
        mins: <num>[for (final indicator in indicators) indicator.min],
      );
      if (points.isEmpty) continue;

      final item = row.item;
      final itemLineStyle = item is Map ? _asMap(item['lineStyle']) : null;
      final showLine = (itemLineStyle?['show'] ?? lineStyle?['show']) != false;
      final lineWidth = _positiveOr(
        _asDouble(itemLineStyle?['width']) ?? _asDouble(lineStyle?['width']),
        defaultLineWidth,
      );
      final lineOpacity = (_asDouble(itemLineStyle?['opacity']) ??
              _asDouble(lineStyle?['opacity']) ??
              1.0)
          .clamp(0.0, 1.0)
          .toDouble();

      final visualColor = visualMap.colorOf(row.values);
      final fillColor = radarFillColor(
        palette: colors,
        seriesIndex: context.seriesIndex,
        seriesRaw: context.model.raw,
        dataIndex: row.dataIndex,
        dataItem: item,
        visualMapColor: visualColor,
      );
      final lineColor = radarLineColor(
        seriesRaw: context.model.raw,
        dataItem: item,
        fill: fillColor,
      );

      final state = context.emphasisStateFor(row.dataIndex);
      final emph = state == EmphasisState.emphasis ? config : null;
      final drawColor =
          emph == null ? fillColor : emph.fillAt(fillColor, progress);
      final polygon = _polygonPath(points);
      _registerPoint(context, row: row, points: points, color: fillColor);
      final opacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(1, progress) ?? 1.0)
          : (emph?.opacityAt(1, progress) ?? 1.0);

      final areaStyle = (item is Map ? _asMap(item['areaStyle']) : null) ??
          _asMap(context.model.raw['areaStyle']);
      if (areaStyle != null) {
        group.add(
          PathElement(
            id: seriesItemId(context.seriesIndex, row.dataIndex),
            path: polygon,
            fill: Paint()
              ..color = emph == null
                  ? _areaColor(areaStyle, fillColor)
                  : emph.fillAt(_areaColor(areaStyle, fillColor), progress)
              ..style = PaintingStyle.fill,
          )..opacity = opacity,
        );
      }

      final emphasisLineWidth =
          emph == null ? lineWidth : emph.borderWidthAt(lineWidth, progress);
      if (showLine && emphasisLineWidth > 0) {
        final baseLineColor = emph?.borderColor == null
            ? (emph == null ? lineColor : emph.fillAt(lineColor, progress))
            : Color.lerp(lineColor, emph!.borderColor!, progress)!;
        group.add(
          PathElement(
            id: seriesItemId(context.seriesIndex, row.dataIndex),
            path: _polygonPath(points),
            strokeWidth: emphasisLineWidth,
            stroke: Paint()
              ..color = baseLineColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = emphasisLineWidth,
          )..opacity = opacity * lineOpacity,
        );
      }

      final scale = emph == null
          ? 1.0
          : emph.symbolScaleAt(
              radius: symbolRadius(symbolSize.width, symbolSize.height),
              seriesDefault: true,
              t: progress,
            );
      final symbols = _symbolGroup(
        points: points,
        type: symbolType,
        size: Size(symbolSize.width * scale, symbolSize.height * scale),
        color: drawColor,
        opacity: opacity,
      );
      if (symbols != null) {
        // Vertex symbols have no item id: let hit testing land on the polygon below (series-level id).
        symbols.hitTestEnabled = false;
        group.add(symbols);
      }
    }
    return group;
  }

  /// The radar index the series binds to; default 0 (ECharts `radarIndex: 0`).
  static int radarIndexFor(SeriesModel model) {
    final raw = model.raw['radarIndex'];
    if (raw is num) {
      final index = raw.toInt();
      return raw.toDouble() == index ? index : 0;
    }
    if (raw is String) {
      final index = int.tryParse(raw.trim());
      if (index != null) return index;
    }
    return 0;
  }

  /// Takes the [radarIndex]-th radar config; array out of range / illegal shape returns `null`.
  static Map<String, dynamic>? radarOptionAt(
    Map<String, dynamic>? option,
    int radarIndex,
  ) {
    if (option == null || radarIndex < 0) return null;
    final raw = option['radar'];
    if (raw is Map) {
      return radarIndex == 0 ? Map<String, dynamic>.from(raw) : null;
    }
    if (raw is List && radarIndex < raw.length && raw[radarIndex] is Map) {
      return Map<String, dynamic>.from(raw[radarIndex] as Map);
    }
    return null;
  }

  /// Whether the current series is that radar's first visible series.
  ///
  /// [SeriesContext.allSeries] already excludes legend-hidden items; without an injected sibling list
  /// (rendering directly without ChartBuilder), treat it as "I am the first".
  static bool isFirstVisibleForRadar(
    SeriesContext context,
    int radarIndex,
  ) {
    if (context.allSeries.isEmpty) return true;
    for (final series in context.allSeries) {
      if (series.type != 'radar') continue;
      if (radarIndexFor(series) != radarIndex) continue;
      return identical(series, context.model);
    }
    return true;
  }

  /// The radar base map: indicator axes (spokes) + splitArea bands + grid rings (rings) +
  /// indicator names.
  ///
  /// Reference `src/component/radar/RadarView.ts`: `_buildAxes` draws axes / names,
  /// `_buildSplitLineAndArea` draws rings; ECharts adds splitArea before splitLine,
  /// and this implementation keeps the same covering relationship (names drawn last, so translucent bands do not cover them).
  ///
  /// **Invariants**
  /// - `radar.axisLine.show == false` only turns off spokes; `radar.splitLine.show ==
  ///   false` only turns off rings; `radar.splitArea.show` defaults to `true`.
  /// - `splitLine.lineStyle.color` / `splitArea.areaStyle.color` support arrays:
  ///   ring `i` takes `colors[i % len]`, band `i` takes `colors[(i - 1) % len]`.
  /// - Default ring color = theme `splitLineColor` (light `#DBDEE4`); default axis color =
  ///   [ThemeModel.radarAxisLineColor] (light `#CFD2D7` / dark `#3A3E44`).
  /// - With `shape: 'circle'`, rings and bands are concentric circles; otherwise polygons.
  static GroupElement _grid({
    required SeriesContext context,
    required Map<String, dynamic> radarOption,
    required RadarCoord coord,
    required List<_RadarIndicator> indicators,
  }) {
    final group = GroupElement();
    final splitNumber = _splitNumber(radarOption['splitNumber']);
    final circle = radarOption['shape'] == 'circle';

    // 1) spokes: controlled only by axisLine.
    final axisLine = _asMap(radarOption['axisLine']);
    final showAxisLine = axisLine?['show'] != false;
    final axisLineStyle = _asMap(axisLine?['lineStyle']);
    final spokeColor =
        parseColor(axisLineStyle?['color']) ?? context.theme.radarAxisLineColor;
    final spokeWidth =
        _positiveOr(_asDouble(axisLineStyle?['width']), defaultGridLineWidth);
    if (showAxisLine && spokeWidth > 0) {
      final inner = coord.gridRadiusAt(0);
      for (var i = 0; i < coord.indicatorCount; i++) {
        final start = coord.toPixelAtRadius(i, inner);
        final end = coord.toPixelAtRadius(i, coord.gridRadiusAt(1));
        group.add(
          _gridStroke(
            Path()
              ..moveTo(start.dx, start.dy)
              ..lineTo(end.dx, end.dy),
            spokeColor,
            spokeWidth,
          ),
        );
      }
    }

    // 2) splitArea: shows by default, alternating per ring; an explicit color array wins.
    final splitArea = _asMap(radarOption['splitArea']);
    final showSplitArea = splitArea?['show'] != false;
    if (showSplitArea) {
      final areaStyle = _asMap(splitArea?['areaStyle']);
      final colors = _splitAreaColors(areaStyle, context.theme);
      final opacity = _asDouble(areaStyle?['opacity']);
      if (colors.isNotEmpty) {
        for (var i = 1; i <= splitNumber; i++) {
          var color = colors[(i - 1) % colors.length];
          if (opacity != null) {
            color = color.withOpacity(
              (color.opacity * opacity).clamp(0.0, 1.0).toDouble(),
            );
          }
          group.add(
            PathElement(
              path: _bandPath(coord, i, splitNumber, circle: circle),
              fill: Paint()
                ..color = color
                ..style = PaintingStyle.fill,
            ),
          );
        }
      }
    }

    // 3) splitLine: controlled only by splitLine, colors cycling by ring number.
    final splitLine = _asMap(radarOption['splitLine']);
    final showSplitLine = splitLine?['show'] != false;
    final lineStyle = _asMap(splitLine?['lineStyle']);
    final ringColors = _colorList(
      lineStyle?['color'],
      fallback: <Color>[context.resolved.splitLineColor],
    );
    final ringWidth =
        _positiveOr(_asDouble(lineStyle?['width']), defaultGridLineWidth);
    if (showSplitLine && ringWidth > 0 && ringColors.isNotEmpty) {
      for (var i = 1; i <= splitNumber; i++) {
        group.add(
          PathElement(
            path: _ringPath(coord, i, splitNumber, circle: circle),
            strokeWidth: ringWidth,
            stroke: Paint()
              ..color = ringColors[i % ringColors.length]
              ..style = PaintingStyle.stroke
              ..strokeWidth = ringWidth,
          ),
        );
      }
    }

    // 4) indicator names (axisName.show only turns off names).
    final axisName = _asMap(radarOption['axisName']);
    if (axisName?['show'] != false) {
      final style = _nameStyle(axisName, context);
      final nameGap = _asDouble(radarOption['axisNameGap']) ?? defaultNameGap;
      for (var i = 0; i < indicators.length && i < coord.indicatorCount; i++) {
        final name = indicators[i].name;
        if (name == null || name.isEmpty) continue;
        final anchor = coord.toPixel(i, 1.0);
        final direction = anchor - coord.center;
        final length = direction.distance;
        final outward =
            length == 0 ? Offset.zero : direction / length * nameGap;
        group.add(
          SeriesLabel.build(
            text: name,
            anchor: anchor + outward,
            position: 'center',
            style: style,
            measurer: context.measurer,
          ),
        );
      }
    }
    return group;
  }

  /// One ring's (polygon / circle) path.
  ///
  /// Radius ratios map by `[innerRadius, radius]` (ECharts `radar.radius: [r0, r]`
  /// splitLine rings); data polygons are unaffected by the inner radius.
  static Path _ringPath(
    RadarCoord coord,
    int index,
    int splitNumber, {
    required bool circle,
  }) {
    final ratio = index / splitNumber;
    final pixelRadius = coord.gridRadiusAt(ratio);
    if (circle) {
      return Path()
        ..addOval(Rect.fromCircle(
          center: coord.center,
          radius: pixelRadius,
        ));
    }
    return _polygonPath(<Offset>[
      for (var i = 0; i < coord.indicatorCount; i++)
        coord.toPixelAtRadius(i, pixelRadius),
    ]);
  }

  /// One splitArea band: outer ring + reversed inner ring (even-odd circles cut the hole directly).
  static Path _bandPath(
    RadarCoord coord,
    int index,
    int splitNumber, {
    required bool circle,
  }) {
    final outerRadius = coord.gridRadiusAt(index / splitNumber);
    final innerRadius = coord.gridRadiusAt((index - 1) / splitNumber);
    if (circle) {
      final path = Path()..fillType = PathFillType.evenOdd;
      path.addOval(Rect.fromCircle(
        center: coord.center,
        radius: outerRadius,
      ));
      if (innerRadius > 0) {
        path.addOval(Rect.fromCircle(
          center: coord.center,
          radius: innerRadius,
        ));
      }
      return path;
    }
    // Each ring closes itself before stitching the reversed inner ring: the outer ring must add `o_last → o_0`, the inner ring must add
    // `i_0 → i_last`. Missing those two edges leaves the polygon closed as a "gapped chain" — the sector between the last
    // indicator and `startAngle` (RADAR-01's 30°–90°) is forever empty.
    final outer = <Offset>[
      for (var i = 0; i < coord.indicatorCount; i++)
        coord.toPixelAtRadius(i, outerRadius),
    ];
    final inner = <Offset>[
      for (var i = 0; i < coord.indicatorCount; i++)
        coord.toPixelAtRadius(i, innerRadius),
    ];
    return _polygonPath(<Offset>[
      ...outer,
      outer.first,
      inner.first,
      ...inner.reversed,
    ]);
  }

  /// A stroke-only grid primitive (no color block, does not participate in fill hit testing).
  static PathElement _gridStroke(Path path, Color color, double width) {
    return PathElement(
      path: path,
      strokeWidth: width,
      stroke: Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width,
    );
  }

  /// splitArea colors: `areaStyle.color` (array / single color) wins, otherwise the theme default pair.
  static List<Color> _splitAreaColors(
    Map<String, dynamic>? areaStyle,
    ThemeModel theme,
  ) {
    final explicit = _colorList(
      areaStyle?['color'],
      fallback: theme.radarSplitAreaColors,
    );
    return explicit.isEmpty ? theme.radarSplitAreaColors : explicit;
  }

  /// Indicator name style: theme text style as the base, `axisName.color` / `fontSize` overriding.
  static TextStyle _nameStyle(
    Map<String, dynamic>? axisName,
    SeriesContext context,
  ) {
    final base = context.resolved.textStyle;
    return base.copyWith(
      // 6.1 radar indicator names reuse the axis label's neutral color, not the global text color.
      color: parseColor(axisName?['color']) ?? context.resolved.axisLabelColor,
      fontSize: _asDouble(axisName?['fontSize']) ?? base.fontSize,
    );
  }

  /// Each data item → each indicator's raw value (`null` means missing).
  ///
  /// Supports `[v0, v1, ...]` and `{value: [...]}` shapes other than `[[x, ...], ...]`;
  /// when the value count is below the indicator count, or any component is non-finite, drop the whole item.
  /// Returned items carry the **original** `dataIndex` / `item`, for color / tooltip logic that addresses by data item
  /// (indexes shift after filtering).
  static List<_RadarRow> _rows(SeriesModel model, int indicatorCount) {
    final rows = <_RadarRow>[];
    for (var dataIndex = 0; dataIndex < model.data.length; dataIndex++) {
      final item = model.data[dataIndex];
      final rawValue = item is Map ? item['value'] : item;
      final components = <Object?>[];
      if (rawValue is num || rawValue is String) {
        components.add(rawValue);
      } else if (rawValue is List) {
        components.addAll(rawValue);
      }
      if (components.isEmpty) continue;

      final values = <num>[];
      var valid = true;
      for (final component in components) {
        if (component is num) {
          values.add(component);
        } else if (component is String) {
          final value = num.tryParse(component.trim());
          if (value == null) {
            valid = false;
            break;
          }
          values.add(value);
        } else {
          valid = false;
          break;
        }
      }
      if (!valid) continue;
      // Too few values for the indicator count: drop the whole item (do not fill 0; filling 0 would draw a fake shrunken polygon).
      if (values.length < indicatorCount) continue;
      if (values.length > indicatorCount) {
        values.removeRange(indicatorCount, values.length);
      }
      for (final value in values) {
        if (!value.toDouble().isFinite) {
          valid = false;
          break;
        }
      }
      if (!valid) continue;
      rows.add(
        _RadarRow(dataIndex: dataIndex, values: values, item: item),
      );
    }
    return rows;
  }

  /// An indicator's `max`: an explicit config wins, otherwise take the maximum of all data items on that dimension, aligned outward to a nice upper bound
  /// per ECharts `scaleCalcAlign`'s `splitNumber` rule.
  ///
  /// When `max <= min`, return `min + 1` to avoid normalizing by dividing by 0.
  static List<num> _maxes(
    List<_RadarIndicator> indicators,
    List<_RadarRow> rows,
    int splitNumber,
  ) {
    final maxes = <num>[];
    for (var i = 0; i < indicators.length; i++) {
      final indicator = indicators[i];
      if (indicator.max != null) {
        maxes.add(indicator.max!);
        continue;
      }
      num? dataMax;
      for (final row in rows) {
        final value = i < row.values.length ? row.values[i] : null;
        if (value == null) continue;
        if (dataMax == null || value > dataMax) dataMax = value;
      }
      final fallback = dataMax == null
          ? indicator.min + 1
          : _niceMax(
              dataMax,
              min: indicator.min,
              splitNumber: splitNumber,
            );
      maxes.add(
        fallback > indicator.min ? fallback : indicator.min + 1,
      );
    }
    return maxes;
  }

  /// Raw maximum → nice upper bound: aligns with ECharts `Radar.update`'s
  /// `scaleCalcAlign(indicatorAxis, dummyScale)` result.
  ///
  /// `dummyScale` is a `[0, splitNumber]` scale with step 1, so the indicator axis aligns to
  /// `splitNumber` segments; with an explicit `min` fixed, count from `min` (0 start is the most common
  /// special case):
  /// 1. Start from `nice((rawMax - min) / splitNumber, NICE_MODE_MIN)` (a power of 10);
  /// 2. Increase by `1 → 2 → 3 → 5 → 10` until `min + interval * splitNumber >= rawMax`.
  ///
  /// Example (`min = 0`, `splitNumber = 5`): `37 → 50`, `97 → 100`,
  /// `1234 → 1500`. Non-positive / non-finite input returns as-is, with the caller falling back to `min + 1`.
  static double _niceMax(
    num rawMax, {
    num min = 0,
    int splitNumber = defaultSplitNumber,
  }) {
    final value = rawMax.toDouble();
    if (!value.isFinite || value <= 0) return value;
    final minValue = min.toDouble();
    if (!minValue.isFinite) return value;
    final segments = splitNumber < 1 ? 1 : splitNumber;
    final span = value - minValue;
    if (span <= 0) return value;
    var interval = _niceMinInterval(span / segments);
    if (!interval.isFinite || interval <= 0) return value;
    var nice = value;
    // ECharts' fail-safe cap is 50 iterations; leave the same margin here.
    for (var guard = 0; guard < 50; guard++) {
      nice = minValue + interval * segments;
      if (nice >= value) break;
      interval = _increaseInterval(interval);
    }
    if (!nice.isFinite || nice <= minValue) return value;
    final magnitude = value.abs();
    return magnitude >= 1e-9 && magnitude < 1e15
        ? double.parse(nice.toStringAsFixed(9))
        : nice;
  }

  /// `nice(val, NICE_MODE_MIN)`: only rounds up to the nearest `10^n` (`1 <= f < 10`).
  static double _niceMinInterval(double value) {
    if (!value.isFinite || value <= 0) return 1;
    var exponent = (math.log(value) / math.ln10).floor();
    // `Math.log` precision error can make 1000 come out as 2; correct by reverse-checking with 10^exp.
    if (value / math.pow(10, exponent) >= 10) exponent++;
    final interval = math.pow(10, exponent).toDouble();
    return interval.isFinite && interval > 0 ? interval : 1;
  }

  /// ECharts `increaseInterval`: `1 → 2 → 3 → 5 → 10 → 20 ...`.
  static double _increaseInterval(double interval) {
    if (!interval.isFinite || interval <= 0) return 1;
    var exponent = (math.log(interval) / math.ln10).floor();
    if (interval / math.pow(10, exponent) >= 10) exponent++;
    final exp10 = math.pow(10, exponent).toDouble();
    var factor = (interval / exp10).round();
    if (factor == 0) {
      factor = 1;
    } else if (factor == 2) {
      factor = 3;
    } else if (factor == 3) {
      factor = 5;
    } else {
      // factor is 1 or 5: 1 → 2, 5 → 10 (entering the next order of magnitude).
      factor *= 2;
    }
    final next = factor * exp10;
    return double.parse(next.toStringAsFixed(math.max(0, -exponent)));
  }

  /// Indicator ordinal + value → pixel vertex (public for tests and reusers).
  ///
  /// `min` and `maxes` align by indicator index; when `max <= min`, the ratio is recorded as 0.
  static List<Offset> vertices({
    required RadarCoord coord,
    required List<num> values,
    required List<num> maxes,
    List<num> mins = const <num>[],
  }) {
    final points = <Offset>[];
    for (var i = 0; i < values.length && i < coord.indicatorCount; i++) {
      final max = i < maxes.length ? maxes[i].toDouble() : 1.0;
      final min = i < mins.length ? mins[i].toDouble() : 0.0;
      final span = max - min;
      final ratio = span == 0 ? 0.0 : (values[i].toDouble() - min) / span;
      points.add(coord.toPixel(i, ratio));
    }
    return points;
  }

  /// The indicator list; `max` defaults to `null` (inferred from data).
  static List<_RadarIndicator> _indicators(Object? raw) {
    if (raw is! List) return const <_RadarIndicator>[];
    final indicators = <_RadarIndicator>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final min = _asDouble(item['min']) ?? 0;
      indicators.add(
        _RadarIndicator(
          name: item['name'] is String
              ? item['name'] as String
              : (item['text'] is String ? item['text'] as String : null),
          min: min,
          max: _asDouble(item['max']),
        ),
      );
    }
    return indicators;
  }

  /// Builds [RadarCoord]: `center` / `radius` / `startAngle` (degrees) / `clockwise`.
  ///
  /// An illegal radius (<= 0 / non-finite) returns `null`, letting the whole series degrade to an empty group.
  static RadarCoord? _coord(
    SeriesContext context,
    Map<String, dynamic> radarOption,
    int indicatorCount,
  ) {
    final chart = context.chartRect;
    final base = math.min(chart.width, chart.height) / 2;

    final centerRaw = radarOption['center'];
    var center = chart.center;
    if (centerRaw is List && centerRaw.length >= 2) {
      final x = _parsePercent(centerRaw[0], chart.width);
      final y = _parsePercent(centerRaw[1], chart.height);
      if (x != null && y != null) {
        center = Offset(chart.left + x, chart.top + y);
      }
    }

    final radiusRaw = radarOption['radius'];
    double? radius;
    var innerRadius = 0.0;
    if (radiusRaw is List) {
      if (radiusRaw.isEmpty) return null;
      // ECharts `radar.radius` array form is `[inner, outer]` (`Radar.resize`).
      if (radiusRaw.length >= 2) {
        final inner = _parsePercent(radiusRaw.first, base);
        if (inner != null && inner.isFinite && inner >= 0) {
          innerRadius = inner;
        }
      }
      radius = _parsePercent(radiusRaw.last, base);
    } else if (radiusRaw != null) {
      radius = _parsePercent(radiusRaw, base);
    } else {
      radius = base * defaultRadiusPercent / 100;
    }
    if (radius == null || !radius.isFinite || radius <= 0) return null;
    if (!innerRadius.isFinite || innerRadius >= radius) innerRadius = 0;

    final startDegrees =
        _asDouble(radarOption['startAngle']) ?? defaultStartAngle;
    return RadarCoord(
      center: center,
      radius: radius,
      innerRadius: innerRadius,
      indicatorCount: indicatorCount,
      startAngle: startDegrees * math.pi / 180,
      clockwise: radarOption['clockwise'] == true,
    );
  }

  /// Sets blur opacity leaf by leaf (without group opacity, avoiding changed overlap composition).
  static void _applyBlurOpacity(Element root, double opacity) {
    if (root.children.isEmpty) {
      root.opacity = opacity;
      return;
    }
    for (final child in root.children) {
      _applyBlurOpacity(child, opacity);
    }
  }

  /// A closed polygon path.
  static Path _polygonPath(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }
    path.close();
    return path;
  }

  /// Registers one data item's (one polygon's) interaction point: the anchor takes the vertices' arithmetic mean (a centroid approximation).
  ///
  /// Dimension values go in [SeriesPoint.dimensions]; [SeriesPoint.value] stays `null`
  /// (radar has no single main value; tooltips show dimensions row by row).
  static void _registerPoint(
    SeriesContext context, {
    required _RadarRow row,
    required List<Offset> points,
    required Color color,
  }) {
    final collector = context.collector;
    if (collector == null || points.isEmpty) return;
    var x = 0.0;
    var y = 0.0;
    for (final point in points) {
      if (!point.dx.isFinite || !point.dy.isFinite) return;
      x += point.dx;
      y += point.dy;
    }
    final centroid = Offset(x / points.length, y / points.length);
    if (!centroid.dx.isFinite || !centroid.dy.isFinite) return;
    collector.add(SeriesPoint(
      seriesIndex: context.seriesIndex,
      dataIndex: row.dataIndex,
      seriesType: context.model.type,
      seriesName: context.model.name ?? '',
      dataName: context.model.dataNameAt(row.dataIndex),
      value: null,
      pixel: centroid,
      color: color,
      dimensions: List<num>.unmodifiable(row.values),
    ));
  }

  /// The vertex symbol group; `none` / non-positive size returns `null`.
  static GroupElement? _symbolGroup({
    required List<Offset> points,
    required String type,
    required Size size,
    required Color color,
    double opacity = 1,
  }) {
    if (type == 'none' || size.width <= 0 || size.height <= 0) return null;
    final group = GroupElement();
    for (final point in points) {
      final path = SymbolPath.build(type, center: point, size: size);
      if (path.getBounds().isEmpty) continue;
      group.add(
        PathElement(
          path: path,
          fill: Paint()
            ..color = color
            ..style = PaintingStyle.fill,
        )..opacity = opacity,
      );
    }
    return group.children.isEmpty ? null : group;
  }

  /// Area fill color: `areaStyle.color` wins, otherwise polygon color + `areaStyle.opacity`.
  static Color _areaColor(Map<String, dynamic> areaStyle, Color color) {
    final opacity = _asDouble(areaStyle['opacity']) ?? defaultAreaOpacity;
    final explicit = parseColor(areaStyle['color']);
    if (explicit != null) return explicit.withOpacity(opacity);
    return color.withOpacity(opacity);
  }

  /// `symbol`: non-strings / empty strings fall back to `circle` (ECharts radar default).
  static String _symbolType(Object? value) {
    if (value is! String) return 'circle';
    final text = value.trim();
    return text.isEmpty ? 'circle' : text;
  }

  /// `symbolSize`: a number → square, `[w, h]` → width and height separately, default 8.
  static Size _symbolSize(Object? value) {
    if (value is List && value.isNotEmpty) {
      final width = _asDouble(value.first);
      final height = value.length > 1 ? _asDouble(value[1]) : width;
      if (width == null) return const Size.square(defaultSymbolSize);
      return Size(width, height ?? width);
    }
    final size = _asDouble(value);
    if (size == null || !size.isFinite || size <= 0) {
      return const Size.square(defaultSymbolSize);
    }
    return Size.square(size);
  }

  /// `splitNumber`: positive finite numbers round to integers; illegal values fall back to 5.
  static int _splitNumber(Object? value) {
    final raw = _asDouble(value);
    if (raw == null || !raw.isFinite || raw < 1) return defaultSplitNumber;
    return raw.toInt().clamp(1, 100);
  }

  /// `'50%'` converts by [total]; numbers are px; illegal values return `null`.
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

  /// Color array parsing: a single color is also accepted; illegal items are dropped, and an all-empty result falls back to [fallback].
  static List<Color> _colorList(
    Object? value, {
    required List<Color> fallback,
  }) {
    final colors = <Color>[];
    if (value is List) {
      for (final item in value) {
        final color = parseColor(item);
        if (color != null) colors.add(color);
      }
    } else {
      final color = parseColor(value);
      if (color != null) colors.add(color);
    }
    return colors.isEmpty ? fallback : colors;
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

  static double _positiveOr(double? value, double fallback) =>
      value != null && value.isFinite && value >= 0 ? value : fallback;
}

/// One radar indicator's config.
class _RadarIndicator {
  const _RadarIndicator({
    required this.name,
    required this.min,
    required this.max,
  });

  /// The indicator name (drawn outside the full-value vertex; not drawn when `radar.axisName.show` is off).
  final String? name;

  /// The lower bound, default 0.
  final num min;

  /// The upper bound; `null` means inferred from data.
  final num? max;
}

/// One valid data item: original `dataIndex` + indicator-aligned values + original data item.
class _RadarRow {
  const _RadarRow({
    required this.dataIndex,
    required this.values,
    required this.item,
  });

  /// The original index in `model.data` (still pointing at the same data after filtering illegal items).
  final int dataIndex;

  /// One value per indicator, length aligned to `indicator.length` and all finite.
  final List<num> values;

  /// The original data item (a `Map` can read itemStyle / lineStyle / areaStyle).
  final Object? item;
}

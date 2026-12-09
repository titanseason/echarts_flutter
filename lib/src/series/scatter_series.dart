import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Paint, PaintingStyle, Size;

import 'package:flutter/painting.dart' show HSLColor;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../chart/visual_map.dart';
import '../coord/axis_model.dart' show AxisType;
import '../coord/calendar_coord.dart';
import '../coord/calendar_date.dart';
import '../coord/cartesian_coord.dart';
import '../coord/matrix_coord.dart';
import '../coord/polar_coord.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/element.dart' show Element;
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';
import 'mark.dart';
import 'matrix_value_color.dart';
import 'polar_data.dart';
import 'series_label.dart';
import 'symbol.dart';

/// The `scatter` series renderer: symbol scatter points on a cartesian coordinate system.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/scatter/ScatterView.ts` (`SymbolDraw.updateData`: one symbol per data point,
///   `null` points build no primitive)
/// - `src/chart/helper/Symbol.ts` (the symbol box centers on the data point, scaling by `symbolSize`)
/// - `src/util/symbol.ts` (built-in shapes, see [SymbolPath])
///
/// **Invariants**
/// - Vertex pixels come only from [CartesainCoord], same rule as `line`: when x is a category axis, locate by
///   **category index** (when a data item explicitly gives `[categoryIndex, value]`, use that index;
///   numbers count as indexes, strings look up the category name in `xAxis.data`; without an explicit component, degrade to
///   dataIndex, where `num` data is the category y value), otherwise go through `toPixel(xValues[i], y)`
///   (the x component of `[x, y]`); this class does no rounding / offset, or scatter points would misalign with axis ticks.
/// - `null` / `'-'` / missing y component / non-finite values skip the whole item: scatter has no "breakpoint" concept,
///   and when the x component is missing it degrades to the data index (same as line, a known deviation);
///   drawing at the 0 baseline would be inventing data out of nothing.
/// - The symbol box center = the data point pixel; `symbolSize` numbers → square, `[w, h]` →
///   width and height separately ([SymbolPath] further shrinks by shape semantics internally, e.g. circles take the short side).
/// - With `symbol: 'none'` or size <= 0, no primitive is produced, and no exception is thrown.
/// - Default `symbol` is `'circle'`, `symbolSize` is `10`
///   (`ScatterSeries.defaultOption.symbolSize = 10`).
///
/// **Known deviations** (differences from ECharts, all pending items)
/// - Data-item-level styles (`data: [{value: [x, y], symbol: ..., itemStyle: ...}]`) are not
///   supported: symbol type and color parse only at series level.
/// - `symbolRotate` / `symbolOffset` / `symbolKeepAspect` / `large` incremental mode
///   are unsupported; emphasis is wired in by SP5 (symbol enlargement + fill brightening + border overlay).
/// - `symbolSize: [10]` is handled as a square (ECharts would get height 0, i.e. invisible).
class ScatterSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const ScatterSeriesRenderer();

  /// ECharts scatter default symbol size (px, `ScatterSeries.defaultOption`).
  static const double defaultSymbolSize = 10;

  /// ECharts scatter default symbol type.
  static const String defaultSymbolType = 'circle';

  @override
  GroupElement build(SeriesContext context) {
    final calendar = context.calendar;
    if (calendar != null) return _buildCalendar(context, calendar);
    final matrix = context.matrix;
    if (matrix != null) return _buildMatrix(context, matrix);
    final group = GroupElement();
    final polar = context.polar;
    if (polar != null) return _buildPolar(context, polar);

    final coord = context.cartesian;
    if (coord == null) return group;
    // Data geometry clips to the plot area; labels / marks are sibling unclipped nodes.
    final dataGroup = GroupElement()..clipRect = coord.plotRect;

    final raw = context.model.raw;
    final color = _color(context);
    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;

    final areas = MarkBuilder.buildSeriesAreas(
      context: context,
      coord: coord,
      color: color,
    );
    if (areas != null) {
      if (context.emphasisBlursDecorations) {
        MarkBuilder.applyBlur(
          areas,
          config?.blurOpacityAt(1, progress) ?? 1,
        );
      }
      group.add(areas);
    }
    group.add(dataGroup);

    final type = _symbolType(raw['symbol']);
    if (type == 'none') return group;

    final size = _symbolSize(raw['symbolSize']);
    if (size == null) return group;

    final values = context.model.numericValues;
    final xValues = coord.xAxis.type == AxisType.time
        ? context.model.timeValues(useUTC: coord.xAxis.useUTC)
        : context.model.xValues;
    final categoryX = coord.xAxis.type == AxisType.category;
    // Horizontal scatter: x value axis + y category axis; category values are always dataIndex, scalars land on x.
    final horizontal = !categoryX && coord.yAxis.type == AxisType.category;
    final xComponents = horizontal ? context.model.componentValues(0) : null;
    final yLabels = coord.yAxis.data ?? const <Object?>[];
    final piecewise = PiecewiseVisualMap.fromOption(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      series: context.option?['series'],
    );
    // Continuous visualMap: color + opacity + symbolSize (ECharts visual channels).
    // One series can be hit by multiple maps: overlay in declaration order, later declarations overriding the same channel.
    final visualMaps = VisualMapChannelResolver.forSeries(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      rangeAt: context.visualRangeAt,
      series: context.option?['series'],
    );
    final valuesByMap = <VisualMap, List<num?>>{
      for (final map in visualMaps?.maps ?? const <VisualMap>[])
        map: _continuousValues(context, map),
    };
    VisualMapChannelResult? channelsAt(int index) => visualMaps?.resolve(
          (map) {
            final values = valuesByMap[map];
            if (values == null || index < 0 || index >= values.length) {
              return null;
            }
            return values[index];
          },
          fallbackColors: context.resolved.gradientColor,
        );
    // colorLightness channel (ECharts allows multiple maps to overlay, applied item by item).
    final lightnessMaps = <(VisualMap, List<num?>)>[];
    for (final map in visualMaps?.maps ?? const <VisualMap>[]) {
      if (map.inRangeColorLightness == null) continue;
      lightnessMaps.add((map, valuesByMap[map]!));
    }
    final bool colorByData = raw['colorBy'] == 'data';
    Color colorAt(int index, int paletteIndex) {
      final piece = _pieceColor(context, coord, piecewise, index);
      if (piece != null) return piece;
      final mapped = channelsAt(index)?.color;
      var resolved = mapped ??
          (colorByData
              ? (context.dataColors?.colorForData(context.seriesIndex, index) ??
                  context.resolved.colorAt(paletteIndex))
              : color);
      for (final entry in lightnessMaps) {
        resolved = _applyColorLightness(
          resolved,
          entry.$1,
          entry.$2,
          index,
        );
      }
      return resolved;
    }

    Size sizeAt(int index) {
      final mapped = channelsAt(index)?.symbolSize;
      return mapped == null ? size : Size(mapped, mapped);
    }

    final radius = symbolRadius(size.width, size.height);

    for (var i = 0; i < values.length; i++) {
      final y = values[i];
      final xValue = horizontal ? xComponents![i] : null;
      final xAxisValue = categoryX || horizontal ? null : xValues[i];
      if (horizontal
          ? xValue == null
          : (y == null || !y.isFinite || (!categoryX && xAxisValue == null))) {
        continue;
      }
      final int categoryIndex = categoryX
          ? _categoryIndexAt(context, coord, i)
          : horizontal
              ? (SeriesModel.categoryIndexIn(
                    context.model.data[i],
                    component: 1,
                    labels: yLabels,
                  ) ??
                  i)
              : i;
      var point = categoryX
          ? coord.toPixelByIndex(categoryIndex, y!)
          : horizontal
              ? coord.toPixel(xValue!, categoryIndex)
              : coord.toPixel(xAxisValue!, y!);
      if (categoryX) {
        final jitter = coord.xAxis.jitter;
        if (jitter > 0 && point.dx.isFinite) {
          final labels = coord.xAxis.data?.length ?? context.model.data.length;
          final band = coord.xBandWidth ??
              (labels <= 0 ? 0.0 : coord.plotRect.width / labels);
          final maxJitter = math.max(0.0, band - radius * 2);
          final actual = math.min(jitter, maxJitter);
          if (actual > 0) {
            // ECharts uses Math.random() for jitter; here a stable dataIndex hash is used,
            // so the same option always produces identical screenshot / hit positions.
            final noise = (math.sin((i + 1) * 12.9898) * 43758.5453).abs();
            final fraction = noise - noise.floorToDouble();
            point = point.translate((fraction - 0.5) * actual, 0);
          }
        }
      }
      if (!point.dx.isFinite || !point.dy.isFinite) continue;
      final state = context.emphasisStateFor(i);
      final emph = state == EmphasisState.emphasis ? config : null;
      final scale = emph == null
          ? 1.0
          : emph.symbolScaleAt(
              radius: radius,
              seriesDefault: true,
              t: progress,
            );
      final itemSize = sizeAt(i);
      final drawSize = Size(itemSize.width * scale, itemSize.height * scale);
      final itemColor = colorAt(i, categoryIndex);
      final drawColor =
          emph == null ? itemColor : emph.fillAt(itemColor, progress);
      final visualOpacity = channelsAt(i)?.opacity;
      final strokeWidth = emph == null ? 0.0 : emph.borderWidthAt(0, progress);
      final stroke = emph?.borderColor != null && strokeWidth > 0
          ? (Paint()
            ..color = emph!.borderColor!.withOpacity(progress)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth)
          : null;
      final element = PathElement(
        id: seriesItemId(context.seriesIndex, i),
        path: SymbolPath.build(type, center: point, size: drawSize),
        fill: Paint()
          ..color = drawColor
          ..style = PaintingStyle.fill,
        stroke: stroke,
        strokeWidth: strokeWidth,
      );
      // ECharts `ScatterSeries.itemStyle.opacity` defaults to 0.8:
      // blur defaults 0.1 → 0.08, not 0.1. Data item / series explicit opacity wins.
      final baseOpacity =
          _asDouble(_asMap(raw['itemStyle'])?['opacity']) ?? 0.8;
      element.opacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(baseOpacity, progress) ?? baseOpacity)
          : (emph?.opacityAt(baseOpacity, progress) ?? baseOpacity);
      element.opacity = element.opacity * (visualOpacity ?? 1.0);
      dataGroup.add(element);
      // tooltip marker always takes the normal color; emphasis only changes the paint.
      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: i,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: context.model.dataNameAt(i),
        value: horizontal ? xValue : y,
        pixel: point,
        color: itemColor,
      ));
      final label = SeriesLabel.buildForDataPoint(
        context: context,
        dataIndex: i,
        anchor: point,
        fallbackPosition: 'inside',
        hostColor: itemColor,
      );
      if (label == null) continue;
      if (state == EmphasisState.blur) {
        label.opacity = config?.blurOpacityAt(1, progress) ?? 1.0;
      }
      // Data labels belong to data items: hover labels also stay emphasized and produce a tooltip.
      label.id = seriesItemId(context.seriesIndex, i);
      group.add(label);
    }

    final marks = MarkBuilder.buildSeriesMarks(
      context: context,
      coord: coord,
      color: color,
    );
    if (marks != null) {
      // markLine / markPoint have no item id; hit testing goes to the underlying primitive; blur follows the series.
      marks.hitTestEnabled = false;
      if (context.emphasisBlursDecorations) {
        MarkBuilder.applyBlur(
          marks,
          config?.blurOpacityAt(1, progress) ?? 1,
        );
      }
      group.add(marks);
    }
    return group;
  }

  /// Matrix coordinate system: `[xLabel, yLabel, value]`, symbols centered on matrix cells.
  ///
  /// Shares the symbol / emphasis / label rules with the cartesian branch; geometry comes from `MatrixCoord`:
  /// leaf labels land on cell centers, non-leaf labels on the merged rectangle center covering all descendant leaves
  /// (matching ECharts `dataToPoint`'s span semantics). Unknown labels / missing components /
  /// non-finite values are skipped as a whole.
  GroupElement _buildMatrix(SeriesContext context, MatrixCoord coord) {
    // Scatter points / labels must not cross the data area and cover the header.
    final group = GroupElement()..clipRect = coord.bodyRect;
    final raw = context.model.raw;
    if (raw.containsKey('markPoint') ||
        raw.containsKey('markLine') ||
        raw.containsKey('markArea')) {
      debugWarn(
        'markPoint / markLine / markArea are not implemented on matrix '
        'scatter series; the marks were skipped.',
        key: 'matrix.scatter.marks',
      );
    }
    var warnedItemOption = false;
    for (final item in context.model.data) {
      if (item is Map &&
          (item['symbol'] != null ||
              item['symbolSize'] != null ||
              item['itemStyle'] != null)) {
        warnedItemOption = true;
        break;
      }
    }
    if (warnedItemOption) {
      debugWarn(
        'matrix scatter per-item symbol / symbolSize / itemStyle are not '
        'implemented; the series-level style is used for every point.',
        key: 'matrix.scatter.itemOption',
      );
    }
    final type = _symbolType(raw['symbol']);
    if (type == 'none') return group;
    if (raw['symbolSize'] is Function) {
      debugWarn(
        'matrix scatter symbolSize callbacks are not supported; the default '
        '${defaultSymbolSize.toInt()}px symbol is used.',
        key: 'matrix.scatter.symbolSize',
      );
    }
    final size = raw['symbolSize'] is Function
        ? const Size.square(defaultSymbolSize)
        : _symbolSize(raw['symbolSize']);
    if (size == null) return group;

    final points = <_MatrixScatterPoint>[];
    for (var i = 0; i < context.model.data.length; i++) {
      final point = _matrixPointOf(coord, context.model.data[i], i);
      if (point != null) points.add(point);
    }
    if (points.isEmpty) return group;

    final color = _color(context);
    final visual = MatrixValueColor.parse(
      context,
      values: <num>[for (final point in points) point.value],
      seriesLabel: 'scatter',
    );

    for (final point in points) {
      final itemColor = visual?.colorAt(point.value) ?? color;
      final mappedSize = visual?.symbolSizeAt(point.value);
      group.add(_symbolElement(
        context,
        dataIndex: point.dataIndex,
        type: type,
        center: point.center,
        size: mappedSize == null
            ? size
            : Size(mappedSize.width, mappedSize.height),
        color: itemColor,
        visualOpacity: visual?.opacityAt(point.value),
      ));
      final rawName = point.dataIndex < context.model.data.length
          ? context.model.dataNameAt(point.dataIndex)
          : '';
      final dataName =
          rawName.isEmpty ? '${point.xLabel}, ${point.yLabel}' : rawName;
      // tooltip marker always takes the normal color; emphasis only changes the paint.
      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: point.dataIndex,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: dataName,
        value: point.value,
        pixel: point.center,
        color: itemColor,
      ));
      if (!SeriesLabel.isShown(context, dataIndex: point.dataIndex)) continue;
      final label = _matrixLabel(context, point, itemColor);
      if (label == null) continue;
      if (context.emphasisStateFor(point.dataIndex) == EmphasisState.blur) {
        final emphasis = context.emphasis;
        if (emphasis != null) {
          label.opacity = emphasis.config.blurOpacityAt(1, emphasis.t);
        }
      }
      label.id = seriesItemId(context.seriesIndex, point.dataIndex);
      group.add(label);
    }
    return group;
  }

  /// A continuous visualMap's mapping dimension value: default takes the main value, dimension-specified takes that component.
  static List<num?> _continuousValues(
    SeriesContext context,
    VisualMap map,
  ) {
    final dimension = map.dimension;
    if (dimension == null) return context.model.numericValues;
    final index = dimension.toInt();
    if (index < 0) return context.model.numericValues;
    return context.model.componentValues(index);
  }

  /// Adjusts the base color's HSL lightness by `inRange.colorLightness`.
  static Color _applyColorLightness(
    Color base,
    VisualMap map,
    List<num?>? values,
    int index,
  ) {
    final range = map.inRangeColorLightness;
    if (range == null || range.length < 2) return base;
    if (values == null || index < 0 || index >= values.length) return base;
    final value = values[index];
    if (value == null || !value.isFinite) return base;
    final extent = map.resolveExtent(values.whereType<num>());
    final span = extent.max - extent.min;
    final t = span <= 0
        ? 0.0
        : ((value - extent.min) / span).clamp(0.0, 1.0).toDouble();
    final lightness = range[0] + (range[1] - range[0]) * t;
    return HSLColor.fromColor(base)
        .withLightness(lightness.clamp(0.0, 1.0))
        .toColor();
  }

  /// Matrix scatter labels: show the value by default, `label.formatter` supports string templates.
  ///
  /// Data-item-level `label` wins over series level (`SeriesLabel.labelOptionOf` merges,
  /// the latter overriding the former); `{c}` is the point's value (not the whole `[x, y, value]` row), `{b}` is
  /// the data name (default "x label, y label"); position defaults to the cell center (`inside`).
  /// ECharts scatter labels do not show by default; only an explicit `label.show: true` draws them.
  static Element? _matrixLabel(
    SeriesContext context,
    _MatrixScatterPoint point,
    Color background,
  ) {
    final dataIndex = point.dataIndex;
    final label = SeriesLabel.labelOptionOf(context, dataIndex);
    final formatter = label?['formatter'];
    if (formatter != null && formatter is! String) {
      debugWarn(
        'matrix scatter label.formatter only supports a string template; the '
        'callback was ignored and raw values are used.',
        key: 'matrix.scatter.labelFormatter',
      );
    }
    final rawName = dataIndex < context.model.data.length
        ? context.model.dataNameAt(dataIndex)
        : '';
    // ECharts scatter labels default to the data name (`{b}`); with no name, draw nothing;
    // only an explicit formatter renders text. `{b}` in templates falls back on matrices to
    // "x label, y label", which is more diagnostic than an empty string.
    final displayName =
        rawName.isEmpty ? '${point.xLabel}, ${point.yLabel}' : rawName;
    final text = formatter is String && formatter.isNotEmpty
        ? SeriesLabel.format(
            formatter,
            seriesName: context.model.name,
            name: displayName,
            value: point.value,
          )
        : rawName;
    if (text.isEmpty) return null;
    return SeriesLabel.buildWithRich(
      label: label,
      text: text,
      anchor: point.center,
      position: SeriesLabel.positionOf(context,
          fallback: 'inside', dataIndex: dataIndex),
      style: SeriesLabel.styleOf(context, dataIndex: dataIndex),
      measurer: context.measurer,
      hostColor: background,
      isDark: context.theme.isDark,
    );
  }

  /// Parses a matrix data item `[xLabel, yLabel, value]` and locates the cell center.
  static _MatrixScatterPoint? _matrixPointOf(
    MatrixCoord coord,
    Object? item,
    int dataIndex,
  ) {
    final list = item is List
        ? item
        : item is Map && item['value'] is List
            ? item['value'] as List
            : null;
    if (list == null || list.length < 3) return null;
    final value = _asDouble(list[2]);
    if (value == null || !value.isFinite) return null;
    final xLabel = list[0];
    final yLabel = list[1];
    if (xLabel == null || yLabel == null) return null;
    final rect = coord.cellRect(xLabel, yLabel);
    if (rect == null) {
      debugWarn(
        'matrix scatter data item ${list[0]}, ${list[1]} does not resolve to a '
        'matrix cell (unknown label or out-of-range ordinal); the item was '
        'skipped.',
        key: 'matrix.scatter.unknownLabel',
      );
      return null;
    }
    return _MatrixScatterPoint(
      dataIndex: dataIndex,
      xLabel: coord.x.cellFor(xLabel)?.value ?? '',
      yLabel: coord.y.cellFor(yLabel)?.value ?? '',
      value: value,
      center: rect.center,
    );
  }

  /// Polar scatter: one symbol per data point, vertices from `PolarCoord`.
  ///
  /// Value-taking rules are in [PolarDataReader.at]; points outside the ring are skipped directly (equivalent to ECharts' 
  /// sector clip), without drawing symbols outside the axes.
  GroupElement _buildPolar(SeriesContext context, PolarCoord polar) {
    final group = GroupElement();
    final raw = context.model.raw;
    final type = _symbolType(raw['symbol']);
    if (type == 'none') return group;
    if (raw['symbolSize'] is Function) {
      debugWarn(
        'scatter symbolSize callback is not supported; using the default '
        'symbol size.',
        key: 'scatter.symbolSize',
      );
    }
    final size = raw['symbolSize'] is Function
        ? const Size.square(defaultSymbolSize)
        : _symbolSize(raw['symbolSize']);
    if (size == null) return group;
    if (PiecewiseVisualMap.fromOption(
          context.option?['visualMap'],
          seriesIndex: context.seriesIndex,
          series: context.option?['series'],
        ) !=
        null) {
      debugWarn(
        'scatter piecewise visualMap is not implemented on polar; symbols '
        'keep the series / itemStyle color.',
        key: 'scatter.polarPiecewise',
      );
    }
    if (raw.containsKey('markPoint') ||
        raw.containsKey('markLine') ||
        raw.containsKey('markArea')) {
      debugWarn(
        'markPoint / markLine / markArea are not implemented on polar '
        'scatter series; the marks were skipped.',
        key: 'scatter.polarMarks',
      );
    }

    final color = _color(context);
    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;
    final reader = PolarDataReader(
      context,
      polarAxisRoleOf(polar),
      coord: polar,
    );
    final radius = symbolRadius(size.width, size.height);

    for (var i = 0; i < reader.length; i++) {
      final data = reader.at(i);
      if (data == null) continue;
      final point = polar.toPixel(data.angle, data.radius);
      if (!point.dx.isFinite || !point.dy.isFinite) continue;
      if (!polar.containsPoint(point)) continue;

      final state = context.emphasisStateFor(i);
      final emph = state == EmphasisState.emphasis ? config : null;
      final scale = emph == null
          ? 1.0
          : emph.symbolScaleAt(
              radius: radius,
              seriesDefault: true,
              t: progress,
            );
      final drawSize = Size(size.width * scale, size.height * scale);
      final itemColor = color;
      final drawColor =
          emph == null ? itemColor : emph.fillAt(itemColor, progress);
      final strokeWidth = emph == null ? 0.0 : emph.borderWidthAt(0, progress);
      final stroke = emph?.borderColor != null && strokeWidth > 0
          ? (Paint()
            ..color = emph!.borderColor!.withOpacity(progress)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth)
          : null;
      final element = PathElement(
        id: seriesItemId(context.seriesIndex, i),
        path: SymbolPath.build(type, center: point, size: drawSize),
        fill: Paint()
          ..color = drawColor
          ..style = PaintingStyle.fill,
        stroke: stroke,
        strokeWidth: strokeWidth,
      );
      const baseOpacity = 0.8;
      element.opacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(baseOpacity, progress) ?? baseOpacity)
          : (emph?.opacityAt(baseOpacity, progress) ?? baseOpacity);
      group.add(element);
      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: i,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: context.model.dataNameAt(i),
        value: data.value,
        pixel: point,
        color: itemColor,
      ));
      final label = SeriesLabel.buildForDataPoint(
        context: context,
        dataIndex: i,
        anchor: point,
        value: data.value,
        hostColor: itemColor,
      );
      if (label == null) continue;
      if (state == EmphasisState.blur) {
        label.opacity = config?.blurOpacityAt(1, progress) ?? 1.0;
      }
      label.id = seriesItemId(context.seriesIndex, i);
      group.add(label);
    }
    return group;
  }

  /// Calendar coordinate system: `[date, value]` (extra components allowed).
  ///
  /// Date → cell center; `symbolSize` function form degrades to the default 10 (custom sizes depending on
  /// data values belong to the unsupported formatter subset), with one debug log.
  GroupElement _buildCalendar(SeriesContext context, CalendarCoord coord) {
    final group = GroupElement();
    final raw = context.model.raw;
    final type = _symbolType(raw['symbol']);
    if (type == 'none') return group;

    var size = _symbolSize(raw['symbolSize']);
    if (raw['symbolSize'] is Function) {
      debugWarn(
        'scatter calendar symbolSize callbacks are not supported; the '
        'default ${defaultSymbolSize.toInt()}px symbol is used.',
        key: 'scatter.calendarSymbolSize',
      );
      size ??= const Size(defaultSymbolSize, defaultSymbolSize);
    }
    final drawSymbol = size != null;

    final color = _color(context);
    final piecewise = PiecewiseVisualMap.fromOption(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      series: context.option?['series'],
    );

    for (var i = 0; i < context.model.data.length; i++) {
      final cell = _calendarCellOf(coord, context.model.data[i], i);
      if (cell == null) continue;
      final itemColor =
          _calendarPieceColor(context, piecewise, cell.value) ?? color;
      if (drawSymbol) {
        group.add(_symbolElement(
          context,
          dataIndex: cell.dataIndex,
          type: type,
          center: cell.point,
          size: size,
          color: itemColor,
        ));
      }
      final dataName = context.model.dataNameAt(cell.dataIndex);
      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: cell.dataIndex,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: dataName.isEmpty ? cell.date.formatted : dataName,
        value: cell.value,
        pixel: cell.point,
        color: itemColor,
      ));
      _addLabel(context, group,
          dataIndex: cell.dataIndex, anchor: cell.point, background: itemColor);
    }
    return group;
  }

  /// Data item labels: blur follows the series opacity, with the same id as the data item.
  static void _addLabel(
    SeriesContext context,
    GroupElement group, {
    required int dataIndex,
    required Offset anchor,
    Color? background,
  }) {
    final label = SeriesLabel.buildForDataPoint(
      context: context,
      dataIndex: dataIndex,
      anchor: anchor,
      hostColor: background,
    );
    if (label == null) return;
    if (context.emphasisStateFor(dataIndex) == EmphasisState.blur) {
      final emphasis = context.emphasis;
      if (emphasis != null) {
        label.opacity = emphasis.config.blurOpacityAt(1, emphasis.t);
      }
    }
    // Data labels belong to data items: hover labels also stay emphasized and produce a tooltip.
    label.id = seriesItemId(context.seriesIndex, dataIndex);
    group.add(label);
  }

  /// One symbol primitive (with emphasis enlargement / brightening / border transition).
  static PathElement _symbolElement(
    SeriesContext context, {
    required int dataIndex,
    required String type,
    required Offset center,
    required Size size,
    required Color color,
    double? visualOpacity,
  }) {
    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;
    final state = context.emphasisStateFor(dataIndex);
    final emph = state == EmphasisState.emphasis ? config : null;
    final radius = symbolRadius(size.width, size.height);
    final scale = emph == null
        ? 1.0
        : emph.symbolScaleAt(
            radius: radius,
            seriesDefault: true,
            t: progress,
          );
    final drawSize = Size(size.width * scale, size.height * scale);
    final drawColor = emph == null ? color : emph.fillAt(color, progress);
    final strokeWidth = emph == null ? 0.0 : emph.borderWidthAt(0, progress);
    final stroke = emph?.borderColor != null && strokeWidth > 0
        ? (Paint()
          ..color = emph!.borderColor!.withOpacity(progress)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth)
        : null;
    final element = PathElement(
      id: seriesItemId(context.seriesIndex, dataIndex),
      path: SymbolPath.build(type, center: center, size: drawSize),
      fill: Paint()
        ..color = drawColor
        ..style = PaintingStyle.fill,
      stroke: stroke,
      strokeWidth: strokeWidth,
    );
    // ECharts `ScatterSeries.itemStyle.opacity` defaults to 0.8:
    // blur defaults 0.1 → 0.08, not 0.1.
    const baseOpacity = 0.8;
    element.opacity = state == EmphasisState.blur
        ? (config?.blurOpacityAt(baseOpacity, progress) ?? baseOpacity)
        : (emph?.opacityAt(baseOpacity, progress) ?? baseOpacity);
    element.opacity = element.opacity * (visualOpacity ?? 1.0);
    return element;
  }

  /// A calendar data item's color on the piecewise visualMap (default / 1 = value).
  ///
  /// Calendar dimension 0 is a date string and cannot join numeric piecewise mapping; explicitly skip it and log it.
  static Color? _calendarPieceColor(
    SeriesContext context,
    PiecewiseVisualMap? map,
    num value,
  ) {
    if (map == null) return null;
    final dimension = map.dimension;
    if (dimension != null && dimension != 1) {
      debugWarn(
        'scatter calendar visualMap.dimension $dimension is not supported '
        '(calendar dimensions are 0 = date / 1 = value); piecewise color '
        'skipped.',
        key: 'scatter.calendarVisualDimension',
      );
      return null;
    }
    if (map.pieceAt(value) == null) return null;
    final mapped = map.colorAt(value) ?? map.inRangeColorAt(value);
    if (mapped != null) return mapped;
    debugWarn(
      'scatter calendar piecewise piece has no color and inRange.color is '
      'empty; symbol falls back to the series color.',
      key: 'scatter.calendarPieceNoColor',
    );
    return null;
  }

  /// Parses a calendar data item `[date, value]` (the third component onward ignored).
  static _CalendarScatterCell? _calendarCellOf(
    CalendarCoord coord,
    Object? item,
    int dataIndex,
  ) {
    final list = item is List
        ? item
        : item is Map && item['value'] is List
            ? item['value'] as List
            : null;
    if (list == null || list.length < 2) return null;
    final value = _asDouble(list[1]);
    if (value == null || !value.isFinite) return null;
    final date = tryParseCalendarDate(list[0]);
    if (date == null) return null;
    final point = coord.toPixel(date);
    if (point == null) return null;
    return _CalendarScatterCell(
      dataIndex: dataIndex,
      date: date,
      point: point,
      value: value,
    );
  }

  /// A data item's color on the piecewise visualMap mapping dimension.
  ///
  /// `dimension: 0` is x (a category axis takes the index), anything else (default / 1) is the main value y;
  /// other dimensions are explicitly skipped with a log.
  static Color? _pieceColor(
    SeriesContext context,
    CartesainCoord coord,
    PiecewiseVisualMap? map,
    int index,
  ) {
    if (map == null) return null;
    final dimension = map.dimension;
    if (dimension != null && dimension != 0 && dimension != 1) {
      debugWarn(
        'scatter visualMap.dimension $dimension is not supported '
        '(only 0 = x / 1 = y); piecewise color skipped.',
        key: 'scatter.visualDimension',
      );
      return null;
    }
    double? value;
    if (dimension == 0) {
      value = coord.xAxis.type == AxisType.category
          ? index.toDouble()
          : (index < context.model.xValues.length
              ? context.model.xValues[index].toDouble()
              : null);
    } else {
      final values = context.model.numericValues;
      if (index < 0 || index >= values.length) return null;
      value = values[index]?.toDouble();
    }
    if (value == null || map.pieceAt(value) == null) return null;
    final mapped = map.colorAt(value) ?? map.inRangeColorAt(value);
    if (mapped != null) return mapped;
    debugWarn(
      'scatter piecewise piece has no color and inRange.color is empty; '
      'symbol falls back to the series color.',
      key: 'scatter.pieceNoColor',
    );
    return null;
  }

  /// Series color: `itemStyle.color > series.color > theme palette`.
  static Color _color(SeriesContext context) {
    final raw = context.model.raw;
    return parseColor(_asMap(raw['itemStyle'])?['color']) ??
        parseColor(raw['color']) ??
        context.resolved.colorAt(context.paletteSlot);
  }

  /// The category index on a category axis: only accepts **trustworthy** explicit category components.
  ///
  /// ECharts' category-axis scatter locates categories with the first component (numbers as indexes, strings looked up by
  /// `axis.data` category name); the official `boxplot-light-velocity` outlier overlay layer
  /// is exactly the `[categoryIndex, value]` shape.
  ///
  /// But a first component being a "number" does not mean it is an index: a category axis can carry numeric labels like `[2015, 2016,
  /// 2017]`, where the 2015 in `[2015, 43.3]` is an x value. So accept only when
  /// `0 <= index < category count` ([SeriesModel.categoryIndexIn]); everything else
  /// falls back to dataIndex — never dropping points, and never drawing a numeric label as an index off-screen.
  static int _categoryIndexAt(
    SeriesContext context,
    CartesainCoord coord,
    int dataIndex,
  ) {
    final data = context.model.data;
    if (dataIndex < 0 || dataIndex >= data.length) return dataIndex;
    final labels = coord.xAxis.data ?? const <Object?>[];
    final index = SeriesModel.categoryIndexIn(
      data[dataIndex],
      component: 0,
      labels: labels,
    );
    return index ?? dataIndex;
  }

  /// Symbol type: non-strings / empty strings fall back to the default; unknown names are handed to [SymbolPath] as a fallback.
  static String _symbolType(Object? value) {
    if (value is! String) return defaultSymbolType;
    final text = value.trim();
    return text.isEmpty ? defaultSymbolType : text;
  }

  /// `symbolSize` normalization: a number → square, `[w, h]` → width and height separately, default 10.
  ///
  /// Returns `null` to mean the size is undrawable (<= 0 / non-finite); the caller simply does not draw.
  static Size? _symbolSize(Object? value) {
    if (value is num) return _box(value.toDouble(), value.toDouble());
    if (value is String) {
      final number = double.tryParse(value.trim());
      return number == null ? null : _box(number, number);
    }
    if (value is List && value.isNotEmpty) {
      final width = _asDouble(value.first);
      if (width == null) return null;
      final height = value.length > 1 ? _asDouble(value[1]) : width;
      return height == null ? null : _box(width, height);
    }
    if (value == null) return _box(defaultSymbolSize, defaultSymbolSize);
    return null;
  }

  /// Only legal sizes count as drawable: both sides must be finite and > 0.
  static Size? _box(double width, double height) {
    if (!width.isFinite || !height.isFinite) return null;
    if (width <= 0 || height <= 0) return null;
    return Size(width, height);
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

/// One matrix scatter point (label + already-located cell center).
class _MatrixScatterPoint {
  const _MatrixScatterPoint({
    required this.dataIndex,
    required this.xLabel,
    required this.yLabel,
    required this.value,
    required this.center,
  });

  final int dataIndex;
  final String xLabel;
  final String yLabel;
  final double value;
  final Offset center;
}

/// One calendar scatter point (date + already-computed cell center).
class _CalendarScatterCell {
  const _CalendarScatterCell({
    required this.dataIndex,
    required this.date,
    required this.point,
    required this.value,
  });

  final int dataIndex;
  final CalendarDateInfo date;
  final Offset point;
  final double value;
}

import 'dart:typed_data' show Float32List, Float64List, Int32List;
import 'dart:ui' as ui show VertexMode, Vertices;
import 'dart:ui' show Color, Offset, Paint, PaintingStyle, Path, Rect;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../chart/large_data_policy.dart';
import '../chart/series_context.dart';
import '../chart/visual_map.dart';
import '../coord/calendar_coord.dart';
import '../coord/calendar_date.dart';
import '../coord/cartesian_coord.dart';
import '../coord/category_scale.dart';
import '../coord/matrix_coord.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/element.dart' show Element;
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/batch_element.dart';
import '../render/rect_batch_element.dart';
import '../render/vertices_batch_element.dart';
import '../theme/theme_model.dart' show parseColor;
import 'mark.dart';
import 'matrix_value_color.dart';
import 'series_label.dart';
import '../util/debug_warn.dart';

/// The `heatmap` series renderer: hard-edged grid rectangles on a cartesian coordinate system + visualMap color mapping.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/heatmap/HeatmapView.ts#_renderOnGridLike` (one `Rect` per item, center = `coordSys.dataToPoint([x, y])`, size = category bandwidth)
/// - `src/component/visualMap/ContinuousModel.ts` (continuous color mapping)
///
/// **Invariants**
/// - Data item shape `[x, y, value]`: on a category axis `x` / `y` is a category index, on a value axis a data value; any of the three missing / non-finite skips the whole item (same as ECharts' `isNaN` check).
/// - With `coordinateSystem: 'calendar'`, data shape becomes `[date, value]`: cells come directly from [CalendarCoord.cellRect], then inset by half the calendar `itemStyle.borderWidth` so grid lines / month separators stay visible; dates outside range return `null` and are skipped.
/// - A calendar heatmap's continuous visualMap default gradient follows the theme `gradientColor` (`#D4DCF7 → #5070DD`); an explicit `inRange` (even without color) keeps the series color.
/// - Cells center on the mapped point, width = `xBandWidth + 0.5`, height = `yBandWidth + 0.5` (ECharts `HeatmapView`'s gap compensation); with empty bandwidth (`boundaryGap: false` / value axis) it degrades to `plot area side length / cell count` + 0.5.
/// - Color priority: `visualMap` continuous mapping > `itemStyle.color` / `series.color` > theme palette. When `inRange` is missing as a whole, use the theme `gradientColor` as stops; out-of-range values clamp to the endpoint color.
/// - `visualMap`'s `opacity` channel shares the color's source: every cell of cartesian / matrix / calendar goes through `opacityAt(value)` (`inRange` constant or interval, `outOfRange` defaults to alpha 0 / explicit override), multiplied by the emphasis opacity.
/// - `piecewise + splitNumber` generates equal-width pieces from the data extremes / option min/max; values outside all pieces are drawn transparent per ECharts `outOfRange` (explicit `outOfRange.color` wins), no longer falling back to the series color.
/// - Data items whose center falls outside the plot area are skipped (ECharts likewise filters by axis extent), so out-of-range data never draws a half cell at the edge.
///
/// **Known deviations**
/// - Cartesian cells use ECharts `HeatmapView`'s `bandWidth + 0.5px` gap compensation, so adjacent cells overlap by 0.5px (same as upstream), expanding 0.25px on each side. Beyond 2048 cells with no stroke, the fast path uses a single `drawVertices` with **exact bandwidth** (no overlap, no AA gaps, translucent cells never double-blend at overlaps): pixel-identical to the old path inside cells, differing only within ~1px of cell edges.
/// - The batch path draws all cells first, then all labels; the old path alternates per cell (cell → label → next cell). Labels overflowing into a neighbor cell therefore differ in z order (batch path labels always on top).
/// - `itemStyle.borderRadius` / `label` / geo heatmap / `blurSize` are unsupported; only straight `itemStyle.borderColor` + `borderWidth` borders are supported. emphasis is wired in by SP5 (cell fill brightening + border overlay).
class HeatmapSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const HeatmapSeriesRenderer();

  @override
  GroupElement build(SeriesContext context) {
    final calendar = context.calendar;
    if (calendar != null) return _buildCalendar(context, calendar);
    final matrix = context.matrix;
    if (matrix != null) return _buildMatrix(context, matrix);
    return _buildCartesian(context);
  }

  /// Matrix coordinate system: `[xLabel, yLabel, value]` + `MatrixCoord.cellRect`.
  ///
  /// Shares the visualMap / emphasis / border rules with the cartesian branch, but geometry comes from a matrix label lookup: a leaf label gets one cell, a non-leaf label (e.g. the matrix example's `A3`) gets a merged rectangle covering all descendant leaves (ECharts `dataToLayout` span semantics).
  /// Unknown labels / missing components / non-finite values are skipped as a whole, never drawn into a wrong cell.
  GroupElement _buildMatrix(SeriesContext context, MatrixCoord coord) {
    // Cells must not cover the header: clip the whole group to the data area (ChartBuilder no longer overrides clipping for matrix series).
    final group = GroupElement()..clipRect = coord.bodyRect;
    final raw = context.model.raw;
    if (raw.containsKey('markPoint') ||
        raw.containsKey('markLine') ||
        raw.containsKey('markArea')) {
      debugWarn(
        'markPoint / markLine / markArea are not implemented on matrix '
        'heatmap series; the marks were skipped.',
        key: 'matrix.heatmap.marks',
      );
    }
    var warnedItemLabel = false;
    for (final item in context.model.data) {
      if (item is Map && item['label'] != null) {
        warnedItemLabel = true;
        break;
      }
    }
    if (warnedItemLabel) {
      debugWarn(
        'matrix heatmap per-item label is not implemented; the series-level '
        'label style is used for every cell.',
        key: 'matrix.heatmap.itemLabel',
      );
    }
    final cells = <_MatrixHeatmapCell>[];
    for (var i = 0; i < context.model.data.length; i++) {
      final cell = _matrixCellOf(coord, context.model.data[i], i);
      if (cell != null) cells.add(cell);
    }
    if (cells.isEmpty) return group;

    final seriesColor = _seriesColor(context);
    final visual = MatrixValueColor.parse(
      context,
      values: <num>[for (final cell in cells) cell.value],
      seriesLabel: 'heatmap',
    );
    final border = _itemBorder(context);
    final showLabel = SeriesLabel.isShown(context);

    for (final cell in cells) {
      // itemStyle.color / decal.backgroundColor win over the visualMap palette: the MBTI
      // example distinguishes the NF / NT / SJ / SP quadrants by each item's decal background color.
      final itemStyle = _matrixItemStyle(context, cell.dataIndex);
      final itemColor = parseColor(itemStyle?['color']) ??
          _decalBackground(itemStyle?['decal']);
      final mapped = visual?.colorAt(cell.value);
      final color = itemColor ?? mapped ?? seriesColor;
      final itemBorderColor = parseColor(itemStyle?['borderColor']);
      final itemBorderWidth = _asDouble(itemStyle?['borderWidth']);
      group.add(_cellElement(
        context,
        dataIndex: cell.dataIndex,
        rect: cell.rect,
        color: color,
        borderColor: itemBorderColor ?? border.color,
        borderWidth: itemBorderWidth ?? border.width,
        baseOpacity: visual?.opacityAt(cell.value) ?? 1.0,
      ));
      final rawName = context.model.dataNameAt(cell.dataIndex);
      final dataName =
          rawName.isEmpty ? '${cell.xLabel}, ${cell.yLabel}' : rawName;
      // tooltip marker always takes the normal color; emphasis only changes the paint.
      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: cell.dataIndex,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: dataName,
        value: cell.value,
        pixel: cell.rect.center,
        color: color,
      ));
      if (!showLabel) continue;
      final label = _matrixLabel(context, cell, color);
      if (label == null) continue;
      if (context.emphasisStateFor(cell.dataIndex) == EmphasisState.blur) {
        final emphasis = context.emphasis;
        if (emphasis != null) {
          label.opacity = emphasis.config.blurOpacityAt(1, emphasis.t);
        }
      }
      label.id = seriesItemId(context.seriesIndex, cell.dataIndex);
      group.add(label);
    }
    return group;
  }

  /// Cartesian heatmap cell labels: default position `inside`, showing the value; `{b}` takes the category name.
  ///
  /// ECharts `HeatmapSeries` has `label.show` off by default; only an explicit enable draws them.
  static Element? _cartesianLabel(
    SeriesContext context,
    _HeatmapCell cell,
    Offset anchor,
    Color background,
  ) {
    if (!SeriesLabel.isShown(context, dataIndex: cell.dataIndex)) return null;
    final label = SeriesLabel.labelOptionOf(context, cell.dataIndex);
    final formatter = label?['formatter'];
    if (formatter != null && formatter is! String) {
      debugWarn(
        'heatmap label.formatter only supports a string template; the '
        'callback was ignored and raw values are used.',
        key: 'cartesian.heatmap.labelFormatter',
      );
    }
    final text = formatter is String && formatter.isNotEmpty
        ? SeriesLabel.format(
            formatter,
            seriesName: context.model.name,
            name: SeriesLabel.nameAt(context, cell.dataIndex),
            value: cell.value,
          )
        : SeriesLabel.formatNumber(cell.value);
    if (text.isEmpty) return null;
    return SeriesLabel.buildWithRich(
      label: label,
      text: text,
      anchor: anchor,
      position: SeriesLabel.positionOf(
        context,
        fallback: 'inside',
        dataIndex: cell.dataIndex,
      ),
      style: SeriesLabel.styleOf(context, dataIndex: cell.dataIndex),
      measurer: context.measurer,
      hostColor: background,
      isDark: context.theme.isDark,
      inheritPolicy: LabelInheritPolicy.position,
    );
  }

  /// Matrix cell labels: show the value by default, `label.formatter` supports string templates.
  ///
  /// `{c}` is the cell value (not the whole `[x, y, value]` row), `{b}` is the data name (default `"x label, y label"`); position is fixed at the cell center (ECharts heatmap label rule).
  static Element? _matrixLabel(
    SeriesContext context,
    _MatrixHeatmapCell cell,
    Color background,
  ) {
    final label = _asMap(context.model.raw['label']);
    final formatter = label?['formatter'];
    if (formatter != null && formatter is! String) {
      debugWarn(
        'matrix heatmap label.formatter only supports a string template; the '
        'callback was ignored and raw values are used.',
        key: 'matrix.heatmap.labelFormatter',
      );
    }
    final rawName = context.model.dataNameAt(cell.dataIndex);
    final name = rawName.isEmpty ? '${cell.xLabel}, ${cell.yLabel}' : rawName;
    final text = formatter is String && formatter.isNotEmpty
        ? SeriesLabel.format(
            formatter,
            seriesName: context.model.name,
            name: name,
            value: cell.value,
          )
        : SeriesLabel.formatNumber(cell.value);
    if (text.isEmpty) return null;
    return SeriesLabel.buildWithRich(
      label: label,
      text: text,
      anchor: cell.rect.center,
      position: SeriesLabel.positionOf(context, fallback: 'inside'),
      style: SeriesLabel.styleOf(context),
      measurer: context.measurer,
      hostColor: background,
      isDark: context.theme.isDark,
      inheritPolicy: LabelInheritPolicy.position,
    );
  }

  /// Parses a matrix data item `[xLabel, yLabel, value]` and locates its rectangle.
  ///
  /// x / y accept string labels and integer ordinals (ECharts `OrdinalNumber`); unknown labels, out-of-range ordinals, and missing / non-finite values return `null`, skipped by the caller.
  static _MatrixHeatmapCell? _matrixCellOf(
    MatrixCoord coord,
    Object? item,
    int dataIndex,
  ) {
    final list = _listValue(item);
    if (list == null || list.length < 3) return null;
    final value = _asDouble(list[2]);
    if (value == null || !value.isFinite) return null;
    final xLabel = list[0];
    final yLabel = list[1];
    if (xLabel == null || yLabel == null) return null;
    final rect = coord.cellRect(xLabel, yLabel);
    if (rect == null) {
      debugWarn(
        'matrix heatmap data item ${list[0]}, ${list[1]} does not resolve to a '
        'matrix cell (unknown label or out-of-range ordinal); the item was '
        'skipped.',
        key: 'matrix.heatmap.unknownLabel',
      );
      return null;
    }
    return _MatrixHeatmapCell(
      dataIndex: dataIndex,
      xLabel: _cellText(coord.x.cellFor(xLabel)),
      yLabel: _cellText(coord.y.cellFor(yLabel)),
      value: value,
      rect: rect,
    );
  }

  static String _cellText(MatrixDimCell? cell) => cell?.value ?? '';

  /// Cartesian coordinate system: `[x, y, value]` + category bandwidth / plot-area equal split.
  GroupElement _buildCartesian(SeriesContext context) {
    final group = GroupElement();
    final coord = context.cartesian;
    if (coord == null) return group;

    final seriesColor = _seriesColor(context);
    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;
    final areas = MarkBuilder.buildSeriesAreas(
      context: context,
      coord: coord,
      color: seriesColor,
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

    // Large grids first take the flat-array fast path: no `_HeatmapCell` / intermediate records, write the vertex arrays directly in data order. Any unmet condition returns `false`, handing back to the generic path below, with identical behavior and hit-testing rules.
    //
    // The threshold is judged by `data.length`, not by the valid cell count: counting valid cells is itself the 20k scan the fast path exists to avoid. Dirty data / out-of-range items are skipped one by one inside the fast path; `out == 0` or a grid validation failure returns false, and the generic path re-judges the batch threshold with `cells.length`.
    if (!debugDisableHeatmapBatch &&
        context.model.data.length >= LargeDataPolicy.batchPrimitiveThreshold &&
        _buildBatchFast(
          context,
          coord,
          group: group,
          seriesColor: seriesColor,
        )) {
      return group;
    }

    final cells = <_HeatmapCell>[];
    for (var i = 0; i < context.model.data.length; i++) {
      final cell = _cellOf(context.model.data[i], i);
      if (cell != null) cells.add(cell);
    }
    if (cells.isEmpty) return group;

    final cellWidth = _cellSize(context, coord, cells, horizontal: true);
    final cellHeight = _cellSize(context, coord, cells, horizontal: false);
    if (cellWidth == null || cellHeight == null) return group;

    final maps = _visualMaps(context, allowSplitNumber: true);
    final piecewise = maps.piecewise ??
        _splitNumberVisualMap(
          context,
          <num>[for (final cell in cells) cell.value],
        );
    final visualMap = maps.continuous;
    final border = _itemBorder(context);

    // Large grids compose the batch primitive in one shot; small maps / non-uniform grids return null and continue with the per-cell PathElement path below.
    final batch = debugDisableHeatmapBatch
        ? null
        : _buildBatch(
            context,
            coord,
            group: group,
            cells: cells,
            cellWidth: cellWidth,
            cellHeight: cellHeight,
            visualMap: visualMap,
            piecewise: piecewise,
            continuousMaps: maps.continuousMaps,
            seriesColor: seriesColor,
            border: border,
          );
    if (batch != null) {
      // _buildBatch already attached the batch primitive and labels to the group (batch below labels).
      return group;
    }

    for (final cell in cells) {
      final point = coord.toPixel(cell.x, cell.y);
      if (!_isDrawablePoint(context.plotRect, point)) continue;

      final fill = _styleOf(
        context,
        visualMap,
        piecewise,
        continuousMaps: maps.continuousMaps,
        value: cell.value,
        pieceValue: piecewise == null ? null : _pieceValue(piecewise, cell),
        seriesColor: seriesColor,
        // ECharts injects gradientColor only when `inRange` is missing as a whole; an explicit inRange without color keeps the series color. Cartesian heatmaps no longer use the category palette as a fallback.
        fallbackColors: context.resolved.gradientColor,
      );
      group.add(_cellElement(
        context,
        dataIndex: cell.dataIndex,
        rect: Rect.fromCenter(
          center: point,
          // ECharts `HeatmapView` fixes +0.5px for cartesian heatmaps, so dense cells with fractional bandwidth never show hairline gaps between adjacent cells.
          width: cellWidth + 0.5,
          height: cellHeight + 0.5,
        ),
        color: fill.color,
        borderColor: border.color,
        borderWidth: border.width,
        baseOpacity: fill.opacity,
      ));
      // tooltip marker always takes the normal color; emphasis only changes the paint.
      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: cell.dataIndex,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: context.model.dataNameAt(cell.dataIndex),
        value: cell.value,
        pixel: point,
        color: fill.color,
      ));
      final label = _cartesianLabel(context, cell, point, fill.color);
      if (label != null) {
        if (context.emphasisStateFor(cell.dataIndex) == EmphasisState.blur) {
          final emphasis = context.emphasis;
          if (emphasis != null) {
            label.opacity = emphasis.config.blurOpacityAt(1, emphasis.t);
          }
        }
        label.id = seriesItemId(context.seriesIndex, cell.dataIndex);
        group.add(label);
      }
    }
    return group;
  }

  /// Calendar coordinate system: `[date, value]` + calendar cells.
  ///
  /// Shares the visualMap / emphasis rules with the cartesian branch; only "data item parsing + cell geometry" differ; no markArea / markPoint (calendar coordinates have no cartesian axis `coord` semantics).
  GroupElement _buildCalendar(SeriesContext context, CalendarCoord coord) {
    final group = GroupElement();
    final cells = <_CalendarHeatmapCell>[];
    for (var i = 0; i < context.model.data.length; i++) {
      final cell = _calendarCellOf(coord, context.model.data[i], i);
      if (cell != null) cells.add(cell);
    }
    if (cells.isEmpty) return group;

    final seriesColor = _seriesColor(context);
    final maps = _visualMaps(context, allowSplitNumber: true);
    final values = <num>[for (final cell in cells) cell.value];
    final piecewise = maps.piecewise ?? _splitNumberVisualMap(context, values);
    final visualMap = _calendarContinuousVisualMap(maps.continuous);
    final border = _itemBorder(context);
    // Calendar cell borders are drawn by the calendar component on cell boundaries; heatmap fills must inset by half a border width, or a 20px cell would fill 20x20 and cover the month / grid lines.
    final inset = coord.model.itemBorderWidth / 2;

    for (final cell in cells) {
      final fill = _styleOf(
        context,
        visualMap,
        piecewise,
        continuousMaps:
            visualMap == null ? const <VisualMap>[] : <VisualMap>[visualMap],
        value: cell.value,
        pieceValue: _calendarPieceValue(piecewise, cell.value),
        seriesColor: seriesColor,
        fallbackColors: context.resolved.gradientColor,
      );
      group.add(_cellElement(
        context,
        dataIndex: cell.dataIndex,
        rect: _insetRect(cell.rect, inset),
        color: fill.color,
        borderColor: border.color,
        borderWidth: border.width,
        baseOpacity: fill.opacity,
      ));
      final dataName = context.model.dataNameAt(cell.dataIndex);
      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: cell.dataIndex,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: dataName.isEmpty ? cell.date.formatted : dataName,
        value: cell.value,
        pixel: cell.rect.center,
        color: fill.color,
      ));
    }
    return group;
  }

  /// The visualMap parse result shared by one build.
  ///
  /// With multiple visualMaps, take the first one in option order that hits this series: continuous → continuous mapping, piecewise → piecewise mapping, no longer "piecewise always wins".
  ///
  /// [allowSplitNumber] is `true` (calendar heatmap): a piecewise config without `pieces` is not parsed here, but handed to [_calendarSplitNumberVisualMap] to bucket by value extremes, avoiding triggering B1's "splitNumber unsupported" log first.
  static ({
    VisualMap? continuous,
    List<VisualMap> continuousMaps,
    PiecewiseVisualMap? piecewise,
  }) _visualMaps(
    SeriesContext context, {
    bool allowSplitNumber = false,
  }) {
    final firstVisualMap = firstVisualMapForSeries(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      series: context.option?['series'],
    );
    final firstIsPiecewise =
        firstVisualMap != null && isPiecewiseVisualMapOption(firstVisualMap);
    // calendar heatmap implements splitNumber bucketing itself; skip fromOption here
    // to avoid first logging the misleading "splitNumber unsupported, skipped" line.
    if (allowSplitNumber &&
        firstIsPiecewise &&
        _isSplitNumberOnly(firstVisualMap)) {
      return (
        continuous: null,
        continuousMaps: const <VisualMap>[],
        piecewise: null,
      );
    }
    // One series can be hit by multiple continuous maps: colors / opacity overlay in declaration order
    // (ECharts visualSolution applies item by item, later declarations override the same channel).
    final continuousMaps = firstVisualMap == null || firstIsPiecewise
        ? const <VisualMap>[]
        : VisualMap.allForSeries(
            context.option?['visualMap'],
            seriesIndex: context.seriesIndex,
            rangeAt: context.visualRangeAt,
            series: context.option?['series'],
          );
    return (
      continuous: continuousMaps.isEmpty ? null : continuousMaps.first,
      continuousMaps: continuousMaps,
      piecewise: firstIsPiecewise
          ? PiecewiseVisualMap.fromOption(
              firstVisualMap,
              seriesIndex: context.seriesIndex,
              series: context.option?['series'],
            )
          : null,
    );
  }

  /// A piecewise config with no usable `pieces` can be handed to `splitNumber` bucketing.
  static bool _isSplitNumberOnly(Map<String, dynamic> option) {
    if (option['categories'] is List) return false;
    final pieces = option['pieces'];
    return pieces is! List || pieces.isEmpty;
  }

  /// The unified distribution of `itemStyle.borderColor` / `borderWidth`.
  static ({Color? color, double width}) _itemBorder(SeriesContext context) {
    final itemStyle = _asMap(context.model.raw['itemStyle']);
    return (
      color: parseColor(itemStyle?['borderColor']),
      width: _asDouble(itemStyle?['borderWidth']) ?? 0,
    );
  }

  /// One heatmap cell's primitive (with emphasis transition).
  static PathElement _cellElement(
    SeriesContext context, {
    required int dataIndex,
    required Rect rect,
    required Color color,
    required Color? borderColor,
    required double borderWidth,
    double baseOpacity = 1.0,
  }) {
    final style = _cellStyle(
      context,
      dataIndex: dataIndex,
      color: color,
      borderColor: borderColor,
      borderWidth: borderWidth,
      baseOpacity: baseOpacity,
    );
    final drawStroke = style.strokeColor == null || style.strokeWidth <= 0
        ? null
        : (Paint()
          ..color = style.strokeColor!
          ..style = PaintingStyle.stroke);
    return PathElement(
      id: seriesItemId(context.seriesIndex, dataIndex),
      path: Path()..addRect(rect),
      fill: Paint()
        ..color = style.color
        ..style = PaintingStyle.fill,
      stroke: drawStroke,
      strokeWidth: style.strokeWidth,
    )..opacity = style.opacity;
  }

  /// A cell's final style (normal color + emphasis transition + visualMap opacity).
  ///
  /// Shared by the old path ([PathElement]) and the batch path ([RectBatchElement]), so the two paths' fill / stroke / opacity rules never fork.
  static ({
    Color color,
    double opacity,
    Color? strokeColor,
    double strokeWidth,
  }) _cellStyle(
    SeriesContext context, {
    required int dataIndex,
    required Color color,
    required Color? borderColor,
    required double borderWidth,
    double baseOpacity = 1.0,
  }) {
    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;
    final state = context.emphasisStateFor(dataIndex);
    final emph = state == EmphasisState.emphasis ? config : null;
    final drawColor = emph == null ? color : emph.fillAt(color, progress);
    final drawBorderWidth =
        emph == null ? borderWidth : emph.borderWidthAt(borderWidth, progress);
    // A border only has a "base color" when the normal state actually draws one; otherwise the emphasis border fades in from transparent (same as SP5's existing heatmap behavior).
    final baseStrokeColor = borderWidth > 0 ? borderColor : null;
    final emphasisStrokeColor = emph?.borderColor;
    final Color? drawStrokeColor;
    if (baseStrokeColor == null) {
      drawStrokeColor = emphasisStrokeColor?.withOpacity(progress);
    } else if (emphasisStrokeColor == null) {
      drawStrokeColor = baseStrokeColor;
    } else {
      drawStrokeColor =
          Color.lerp(baseStrokeColor, emphasisStrokeColor, progress);
    }
    return (
      color: drawColor,
      opacity: (state == EmphasisState.blur
              ? (config?.blurOpacityAt(1, progress) ?? 1.0)
              : (emph?.opacityAt(1, progress) ?? 1.0)) *
          baseOpacity,
      strokeColor: drawStrokeColor,
      strokeWidth: drawBorderWidth,
    );
  }

  /// The large grid's flat-array fast path: a single scan, zero intermediate objects.
  ///
  /// Covers the most common dense large heatmap shape:
  /// - both axes are **category axes** (bandwidth directly gives a uniform grid);
  /// - no per-cell stroke (`itemStyle.borderWidth <= 0`) and no emphasis state;
  /// - color comes only from a single continuous visualMap (or no visualMap).
  ///
  /// Parse while writing flat arrays, interaction points first into a local array: only **after all validation succeeds** does [InteractionCollector.addBulk] register them in one shot. Any data item failing validation returns `false` directly to the generic path, with nothing registered with the collector yet, so the same build never double-registers and the generic path can safely re-register.
  static bool _buildBatchFast(
    SeriesContext context,
    CartesainCoord coord, {
    required GroupElement group,
    required Color seriesColor,
  }) {
    final data = context.model.data;
    final xScale = coord.xScale;
    final yScale = coord.yScale;
    if (xScale is! CategoryScale || yScale is! CategoryScale) return false;
    final columns = xScale.count;
    final rows = yScale.count;
    if (columns <= 0 || rows <= 0) return false;
    // Sparse grids (many empty rows / columns): not worth it when the hit-test index array far exceeds the primitive count.
    if (columns * rows > data.length * 8) return false;

    final border = _itemBorder(context);
    if (border.width > 0) return false;
    final cellWidth = coord.xBandWidth;
    final cellHeight = coord.yBandWidth;
    if (cellWidth == null || cellHeight == null) return false;
    if (!cellWidth.isFinite || !cellHeight.isFinite) return false;
    if (cellWidth <= 0 || cellHeight <= 0) return false;

    // Piecewise mapping (including splitNumber bucketing) needs a first pass over the extremes; hand it to the generic path.
    final firstMap = firstVisualMapForSeries(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      series: context.option?['series'],
    );
    if (firstMap != null && isPiecewiseVisualMapOption(firstMap)) return false;
    final maps = _visualMaps(context);
    if (maps.continuousMaps.length > 1) return false;
    final mapper = maps.continuousMaps.length == 1
        ? VisualMapColorMapper(
            maps.continuousMaps.first,
            fallbackColors: context.resolved.gradientColor,
          )
        : null;

    final plotRect = context.plotRect;
    final xInverse = coord.xAxis.inverse;
    final yInverse = coord.yAxis.inverse;
    final halfWidth = cellWidth / 2;
    final halfHeight = cellHeight / 2;
    final collector = context.collector;
    final seriesIndex = context.seriesIndex;
    final seriesType = context.model.type;
    final seriesName = context.model.name ?? '';
    final labelsShown = _asMap(context.model.raw['label'])?['show'] == true;

    // Theme switch only changes colors; geometry and hit-test indexes are fully unchanged: on a cache hit, reuse the previous frame's flat arrays (vertices / colors / cellToDataIndex / interaction points) and only rebuild the lightweight view and primitive objects. The cache hangs on the series model (the same model is reused across theme rebuilds); any change in data / size / color config makes the signature mismatch and re-scans.
    final cache = _fastBatchCaches[context.model];
    if (cache != null &&
        !labelsShown &&
        cache.matches(
          data: data,
          columns: columns,
          rows: rows,
          plotRect: plotRect,
          cellWidth: cellWidth,
          cellHeight: cellHeight,
          xInverse: xInverse,
          yInverse: yInverse,
          seriesIndex: seriesIndex,
          seriesColor: seriesColor,
          mapperFingerprint: mapper?.fingerprint,
        )) {
      // hover / emphasis only change colors and the target cell border: geometry, hit-test indexes, and interaction points are all reused from the cache, only copying one vertex-color set and patching it (see [_addCachedEmphasisBatch]).
      // On a cache hit, the 20k-cell generic scan below no longer runs.
      final emphasis = _addCachedEmphasisBatch(
        cache,
        context,
        group,
        columns: columns,
        rows: rows,
        cellWidth: cellWidth,
        cellHeight: cellHeight,
        plotRect: plotRect,
      );
      // Unsupported emphasis shapes must fall back **before** registering interaction points, or the generic path would double-register the same batch of data points (the helper has not yet added any primitive to the group).
      if (emphasis == _CachedEmphasis.unsupported) return false;
      if (collector != null) {
        collector.addBulk(BulkPoints(
          seriesIndex: seriesIndex,
          seriesType: seriesType,
          seriesName: seriesName,
          dataIndices: cache.pointDataIndices,
          pixels: cache.pointPixels,
          colors: cache.pointColors,
          values: cache.pointValues,
        ));
      }
      if (emphasis == _CachedEmphasis.none) {
        group.add(
          VerticesBatchElement(
            positions: cache.positions,
            vertexColors: cache.vertexColors,
            colors: cache.colors,
            columns: columns,
            rows: rows,
            origin: cache.origin,
            cellWidth: cellWidth,
            cellHeight: cellHeight,
            seriesIndex: seriesIndex,
            cellToDataIndex: cache.cellToDataIndex,
            bounds: cache.bounds,
            sharedVertices: cache.vertices,
          )..clipRect = plotRect,
        );
      }
      return true;
    }
    // The scan path does not handle emphasis state: it writes the cache (the cache must hold base colors), and the 20k-cell emphasis generic path only happens once when the cache is not yet built (hover on the very first build).
    if (context.emphasis != null) return false;

    // When no data item is a Map like `{name: ...}`, labels and data names cannot exist;
    // skip both branches per cell (saves 20k function calls).
    var hasMapItems = false;
    for (var i = 0; i < data.length; i++) {
      if (data[i] is Map) {
        hasMapItems = true;
        break;
      }
    }
    final labelsPossible = hasMapItems || labelsShown;
    final labels = <Element>[];

    // Allocate by data count as the upper bound, truncate by actual visible cells at the end (a view, no copy).
    final positions = Float32List(data.length * 12);
    final vertexColors = Int32List(data.length * 6);
    final colors = Int32List(data.length);
    // Interaction points likewise register from flat arrays, avoiding building 20k SeriesPoint objects one by one.
    final pointPixels = collector == null ? null : Float32List(data.length * 2);
    final pointValues = collector == null ? null : Float64List(data.length);
    final pointDataIndices = collector == null ? null : Int32List(data.length);
    final pointColors = collector == null ? null : Int32List(data.length);
    final useBulk = collector != null;
    // Only builds with "no possible labels" and a registered batch write the cache: emphasis state is copied per hit from the cached geometry with vertex colors recomputed (see [_addCachedEmphasisBatch]), and the cache always holds base colors.
    final willCache = !labelsPossible && !hasMapItems && useBulk;
    // Recomputing emphasis colors needs "unbaked-opacity fill color + base opacity", otherwise
    // the emphasis / blur multiplication of `_cellStyle` cannot be restored; allocate only when writing the cache.
    final cacheFillColors = willCache ? Int32List(data.length) : null;
    final cacheOpacities = willCache ? Float32List(data.length) : null;
    final cellToDataIndex = Int32List(columns * rows);
    cellToDataIndex.fillRange(0, cellToDataIndex.length, -1);
    debugHeatmapBatchScanCount++;

    // Per-cell allocation-free constants: series color ARGB, whether there is an opacity channel, plot area bounds,
    // and the two divisors for the category axis "boundary + half bandwidth" mapping.
    final seriesColorArgb = seriesColor.value;
    final hasOpacityRamp = mapper?.hasOpacity ?? false;
    final plotLeft = plotRect.left;
    final plotRight = plotRect.right;
    final plotTop = plotRect.top;
    final plotBottom = plotRect.bottom;
    final plotWidth = plotRect.width;
    final plotHeight = plotRect.height;
    final xDivisor = columns > 1 ? columns - 1 : 0;
    final yDivisor = rows > 1 ? rows - 1 : 0;

    var out = 0;
    for (var i = 0; i < data.length; i++) {
      final list = _heatmapListOf(data[i]);
      // Skip unstable data item shapes with the same rule as the generic path: `[x, y]` / `[]` / a Map
      // missing value can all be dirty data; an index out of range must not crash the whole chart.
      if (list == null || list.length < 3) continue;
      final x = _asDouble(list[0]);
      final y = _asDouble(list[1]);
      final value = _asDouble(list[2]);
      if (x == null || y == null || value == null) continue;
      if (!x.isFinite || !y.isFinite || !value.isFinite) continue;
      // Category axis bandwidth mapping computes pixels directly (the same formula as `CartesainCoord.toPixel`):
      // each cell saves one `Offset` allocation and one generic `_normalize` dispatch.
      var xNorm = xDivisor > 0 ? x / xDivisor : 0.5;
      xNorm = (xNorm * xDivisor + 0.5) / columns;
      if (xInverse) xNorm = 1 - xNorm;
      final double px = plotLeft + xNorm * plotWidth;
      var yNorm = yDivisor > 0 ? y / yDivisor : 0.5;
      yNorm = (yNorm * yDivisor + 0.5) / rows;
      if (yInverse) yNorm = 1 - yNorm;
      final double py = plotBottom - yNorm * plotHeight;
      // Points outside the plot area (0.5px tolerance, same rule as `_isDrawablePoint`) are skipped:
      // this must precede index validation, to match the generic path's "out-of-range points do not join grid validation" order.
      if (px < plotLeft - 0.5 ||
          px > plotRight + 0.5 ||
          py < plotTop - 0.5 ||
          py > plotBottom + 0.5) {
        continue;
      }
      // Category axes only accept integer indexes in 0..count-1; other values find no grid
      // index in the generic path and fall back as a whole (the collector has received nothing yet, so no double registration).
      if (x != x.roundToDouble() || y != y.roundToDouble()) return false;
      final columnIndex = x.toInt();
      final rowIndex = y.toInt();
      if (columnIndex < 0 || columnIndex >= columns) return false;
      if (rowIndex < 0 || rowIndex >= rows) return false;

      // Take color: value maps to packed ARGB, missing falls back to the series color; opacity overlays on demand.
      final int argb = mapper?.argbAt(value) ?? -1;
      final int fillArgb = argb < 0 ? seriesColorArgb : argb;
      final double opacity =
          hasOpacityRamp ? (mapper?.opacityAt(value) ?? 1.0) : 1.0;
      final int color = _bakeOpacityArgb(fillArgb, opacity);
      colors[out] = color;
      if (cacheFillColors != null) {
        cacheFillColors[out] = fillArgb;
        cacheOpacities![out] = opacity;
      }

      // Vertices expand as "two triangles / cell"; six vertices of one color means a solid fill.
      final x0 = px - halfWidth;
      final y0 = py - halfHeight;
      final x1 = x0 + cellWidth;
      final y1 = y0 + cellHeight;
      final base = out * 12;
      positions[base] = x0;
      positions[base + 1] = y0;
      positions[base + 2] = x1;
      positions[base + 3] = y0;
      positions[base + 4] = x1;
      positions[base + 5] = y1;
      positions[base + 6] = x0;
      positions[base + 7] = y0;
      positions[base + 8] = x1;
      positions[base + 9] = y1;
      positions[base + 10] = x0;
      positions[base + 11] = y1;
      final colorBase = out * 6;
      for (var k = 0; k < 6; k++) {
        vertexColors[colorBase + k] = color;
      }
      // When the same cell is registered twice, the later registration overrides the earlier one (same as draw order last-wins).
      cellToDataIndex[(yInverse ? rowIndex : rows - 1 - rowIndex) * columns +
          (xInverse ? columns - 1 - columnIndex : columnIndex)] = i;
      if (useBulk) {
        pointPixels![out * 2] = px;
        pointPixels[out * 2 + 1] = py;
        pointValues![out] = value;
        pointDataIndices![out] = i;
        pointColors![out] = fillArgb;
      }
      out++;

      if (!labelsPossible) continue;
      final label = _cartesianLabel(
        context,
        _HeatmapCell(dataIndex: i, x: x, y: y, value: value),
        Offset(px, py),
        Color(fillArgb),
      );
      if (label == null) continue;
      label.id = seriesItemId(seriesIndex, i);
      labels.add(label);
    }
    if (out == 0) return false;
    // Truncate by actual visible cells at the end (a view, no copy): interaction points and geometry share the same set of views.
    final pointIndicesView =
        useBulk ? Int32List.sublistView(pointDataIndices!, 0, out) : null;
    final pointPixelsView =
        useBulk ? Float32List.sublistView(pointPixels!, 0, out * 2) : null;
    final pointColorsView =
        useBulk ? Int32List.sublistView(pointColors!, 0, out) : null;
    final pointValuesView =
        useBulk ? Float64List.sublistView(pointValues!, 0, out) : null;
    if (useBulk) {
      // The fast path only enters at ≥2048 cells, so register in bulk directly here: 2048 `SeriesPoint`s
      // are worth saving. `LargeDataPolicy.interactionIndexThreshold = 4096` constrains
      // `InteractionModel._byKey`'s lazy build, and has nothing to do with `addBulk`.
      collector.addBulk(BulkPoints(
        seriesIndex: seriesIndex,
        seriesType: seriesType,
        seriesName: seriesName,
        dataIndices: pointIndicesView!,
        pixels: pointPixelsView!,
        colors: pointColorsView!,
        values: pointValuesView!,
        dataNames: hasMapItems
            ? <String>[
                for (var i = 0; i < out; i++)
                  context.model.dataNameAt(pointDataIndices![i]),
              ]
            : null,
      ));
    }

    // Grid origin = the 0th column / 0th row center (the smaller pixel of the two ends): with a non-inverse
    // y axis, data 0 sits at the bottom, so the top row is `rows-1`.
    final origin = Offset(
      (xInverse ? coord.xToPixel(columns - 1) : coord.xToPixel(0)) - halfWidth,
      (yInverse ? coord.yToPixel(0) : coord.yToPixel(rows - 1)) - halfHeight,
    );
    final bounds = Rect.fromLTRB(
      origin.dx,
      origin.dy,
      origin.dx + columns * cellWidth,
      origin.dy + rows * cellHeight,
    );
    // Truncate by actual visible cells at the end (a view, no copy); cache and primitive share the same set of views.
    final finalPositions = Float32List.sublistView(positions, 0, out * 12);
    final finalVertexColors = Int32List.sublistView(vertexColors, 0, out * 6);
    final finalColors = Int32List.sublistView(colors, 0, out);
    final batch = VerticesBatchElement(
      positions: finalPositions,
      vertexColors: finalVertexColors,
      colors: finalColors,
      columns: columns,
      rows: rows,
      origin: origin,
      cellWidth: cellWidth,
      cellHeight: cellHeight,
      seriesIndex: seriesIndex,
      cellToDataIndex: cellToDataIndex,
      bounds: bounds,
    )..clipRect = plotRect;
    group.add(batch);
    for (final label in labels) {
      group.add(label);
    }
    // Only "no possible labels" large grids without emphasis state are cached: labels are primitive objects and cannot be reused
    // across builds; emphasis state changes colors every frame, and on a cache hit the vertex colors are copied on demand.
    if (willCache) {
      // A replaced old cache will never be drawn again: first explicitly release the native `ui.Vertices` it holds,
      // so repeated resize / range drags do not pile tens of MB of native memory onto the GC.
      _fastBatchCaches[context.model]?.disposeVertices();
      _fastBatchCaches[context.model] = _FastBatchCache(
        data: data,
        columns: columns,
        rows: rows,
        plotRect: plotRect,
        cellWidth: cellWidth,
        cellHeight: cellHeight,
        xInverse: xInverse,
        yInverse: yInverse,
        seriesIndex: seriesIndex,
        seriesColor: seriesColor,
        mapperFingerprint: mapper?.fingerprint,
        positions: finalPositions,
        vertexColors: finalVertexColors,
        colors: finalColors,
        origin: origin,
        bounds: bounds,
        cellToDataIndex: cellToDataIndex,
        pointDataIndices: pointIndicesView!,
        pointPixels: pointPixelsView!,
        pointColors: pointColorsView!,
        pointValues: pointValuesView!,
        fillColors: Int32List.sublistView(cacheFillColors!, 0, out),
        cellOpacities: Float32List.sublistView(cacheOpacities!, 0, out),
      );
    }
    return true;
  }

  /// The emphasis-state view on a cache hit: geometry / hit testing fully reused, only vertex colors recomputed with a stroke primitive overlaid on the target cell.
  ///
  /// Why it is needed: `_buildBatch`'s emphasis path would first materialize 20k `_HeatmapCell` /
  /// `SeriesPoint` objects, and with translucent fill + stroke it would fall back to 20k `PathElement`s (paying that on every hover frame). Here, on the cached geometry, it only does two things:
  /// - copy the base vertex-color array (`setRange`, one memcpy), writing the emphasis / blur
  ///   colors back into the target cell (`focus: 'self'` writes back all cells);
  /// - draw the target cell border as **one** small `PathElement` overlay, instead of giving the whole batch a stroke.
  ///
  /// Returning [CachedEmphasis.unsupported] only happens for the extreme shape "the whole series is emphasized and needs a border" (which would need 20k overlays), handled by the generic path.
  static _CachedEmphasis _addCachedEmphasisBatch(
    _FastBatchCache cache,
    SeriesContext context,
    GroupElement group, {
    required int columns,
    required int rows,
    required double cellWidth,
    required double cellHeight,
    required Rect plotRect,
  }) {
    final emphasis = context.emphasis;
    if (emphasis == null) return _CachedEmphasis.none;
    final hit = emphasis.target;
    final config = emphasis.config;
    if (hit == null || config.disabled) return _CachedEmphasis.none;
    final progress = emphasis.t;
    final thisSeries = hit.seriesIndex == context.seriesIndex;

    var blurOthers = false;
    var emphasizeAll = false;
    int? targetDataIndex;
    if (thisSeries) {
      switch (hit.scope) {
        case EmphasisScope.item:
          targetDataIndex = hit.dataIndex;
          blurOthers = emphasis.focus == EmphasisConfig.focusSelf;
        case EmphasisScope.series:
          emphasizeAll = true;
        case EmphasisScope.graphic:
          // Data items (cells) stay in normal state under the graphic target.
          return _CachedEmphasis.none;
      }
    } else {
      blurOthers =
          (emphasis.focus == EmphasisConfig.focusSeries &&
                  emphasis.sameCoordinateSystemAsTarget) ||
              (emphasis.focus == EmphasisConfig.focusSelf &&
                  emphasis.selfBlursOtherSeries);
      if (!blurOthers) return _CachedEmphasis.none;
    }

    final count = cache.colors.length;
    final dataIndices = cache.pointDataIndices;
    var emphasizedOut = -1;
    if (targetDataIndex != null) {
      for (var out = 0; out < count; out++) {
        if (dataIndices[out] == targetDataIndex) {
          emphasizedOut = out;
          break;
        }
      }
    }
    if (!emphasizeAll && !blurOthers && emphasizedOut < 0) {
      // Target not in this batch's visible cells (clipped / empty cell): the whole batch stays in normal state.
      return _CachedEmphasis.none;
    }

    final strokeColor = config.borderColor?.withOpacity(progress);
    final strokeWidth = config.borderWidthAt(0, progress);
    final needsStroke = strokeColor != null &&
        strokeColor.alpha > 0 &&
        strokeWidth > 0;
    if (emphasizeAll && needsStroke) return _CachedEmphasis.unsupported;

    final colors = cache.emphasisColors;
    final vertexColors = cache.emphasisVertexColors;
    colors.setRange(0, count, cache.colors);
    vertexColors.setRange(0, vertexColors.length, cache.vertexColors);

    final emphasisOpacity = config.opacityAt(1, progress);
    final blurOpacity = config.blurOpacityAt(1, progress);

    void recolor(int out, {required bool emphasized}) {
      final base = Color(cache.fillColors[out]);
      final baseOpacity = cache.cellOpacities[out];
      final Color fill;
      final double opacity;
      if (emphasized) {
        fill = config.fillAt(base, progress);
        opacity = emphasisOpacity * baseOpacity;
      } else {
        fill = base;
        opacity = blurOpacity * baseOpacity;
      }
      final argb = _bakeOpacity(fill, opacity);
      colors[out] = argb;
      final colorBase = out * 6;
      for (var k = 0; k < 6; k++) {
        vertexColors[colorBase + k] = argb;
      }
    }

    if (emphasizeAll) {
      for (var out = 0; out < count; out++) {
        recolor(out, emphasized: true);
      }
    } else if (blurOthers) {
      for (var out = 0; out < count; out++) {
        recolor(out, emphasized: out == emphasizedOut);
      }
    } else {
      recolor(emphasizedOut, emphasized: true);
    }

    // Emphasis colors can change every frame, so the base image's `ui.Vertices` (the native vertex
    // snapshot) cannot be reused; `sharedVertices` stays empty, built at draw time from the current array and released after recording.
    group.add(
      VerticesBatchElement(
        positions: cache.positions,
        vertexColors: vertexColors,
        colors: colors,
        columns: columns,
        rows: rows,
        origin: cache.origin,
        cellWidth: cellWidth,
        cellHeight: cellHeight,
        seriesIndex: context.seriesIndex,
        cellToDataIndex: cache.cellToDataIndex,
        bounds: cache.bounds,
      )..clipRect = plotRect,
    );

    if (needsStroke && emphasizedOut >= 0) {
      final base = emphasizedOut * 12;
      final rect = Rect.fromLTRB(
        cache.positions[base],
        cache.positions[base + 1],
        cache.positions[base + 2],
        cache.positions[base + 5],
      );
      // Same rule as `_cellStyle` / the old PathElement: `Element.opacity` carries
      // emphasis * base opacity, and the stroke color carries the animation progress alpha.
      group.add(
        PathElement(
          path: Path()..addRect(rect),
          stroke: Paint()
            ..color = strokeColor
            ..style = PaintingStyle.stroke,
          strokeWidth: strokeWidth,
        )
          ..opacity = emphasisOpacity * cache.cellOpacities[emphasizedOut]
          ..hitTestEnabled = false
          ..clipRect = plotRect,
      );
    }
    return _CachedEmphasis.applied;
  }

  /// Data item → `[x, y, value]` list; supports `[x,y,v]` and `{value: [x,y,v]}`.
  static List? _heatmapListOf(Object? item) {
    if (item is List) return item;
    if (item is Map && item['value'] is List) {
      return item['value'] as List;
    }
    return null;
  }

  /// Large grid batch drawing: one [RectBatchElement] instead of N [PathElement]s.
  ///
  /// Returning `null` means the batch conditions are not met, and the caller continues with the per-cell path:
  /// - data item count below [LargeDataPolicy.batchPrimitiveThreshold];
  /// - cell geometry is not a uniform grid (`boundaryGap: false` / non-uniform value axis),
  ///   so keep drawing rectangles one by one to avoid hit-test misalignment.
  ///
  /// Per-cell computation order is exactly the same as the old path: [CartesainCoord.toPixel] first,
  /// out-of-range points skipped, then take color, register the tooltip data point, and add a label when needed.
  static BatchElement? _buildBatch(
    SeriesContext context,
    CartesainCoord coord, {
    required GroupElement group,
    required List<_HeatmapCell> cells,
    required double cellWidth,
    required double cellHeight,
    required VisualMap? visualMap,
    required PiecewiseVisualMap? piecewise,
    required List<VisualMap> continuousMaps,
    required Color seriesColor,
    required ({Color? color, double width}) border,
  }) {
    if (cells.length < LargeDataPolicy.batchPrimitiveThreshold) return null;
    if (!cellWidth.isFinite || !cellHeight.isFinite) return null;
    if (cellWidth <= 0 || cellHeight <= 0) return null;

    // Columns / rows: category axes use the category count, value axes use the distinct coordinate values seen (ascending).
    final xValues = _gridValues(coord, cells, horizontal: true);
    final yValues = _gridValues(coord, cells, horizontal: false);
    if (xValues == null || yValues == null) return null;
    final columns = xValues.length;
    final rows = yValues.length;
    if (columns <= 0 || rows <= 0) return null;
    // Sparse grid (many empty rows / columns) fallback: batch hit testing inverts by grid, and with too many empty cells
    // the index array would far exceed the primitive count — not worth it.
    if (columns * rows > cells.length * 8) return null;
    if (!_uniformSpacing(coord, xValues, cellWidth, horizontal: true)) {
      return null;
    }
    if (!_uniformSpacing(coord, yValues, cellHeight, horizontal: false)) {
      return null;
    }
    final xIndex = <double, int>{
      for (var i = 0; i < xValues.length; i++) xValues[i]: i,
    };
    final yIndex = <double, int>{
      for (var i = 0; i < yValues.length; i++) yValues[i]: i,
    };
    final xInverse = coord.xAxis.inverse;
    final yInverse = coord.yAxis.inverse;

    // Grid origin takes the theoretical center of "column 0 / row 0" (not the actual data minimum coordinate):
    // when an edge category has no data at all, alignment must still follow the column index, or hit testing shifts as a whole.
    var leftmostCenter = double.infinity;
    for (final value in xValues) {
      final pixel = coord.xToPixel(value);
      if (pixel < leftmostCenter) leftmostCenter = pixel;
    }
    var topmostCenter = double.infinity;
    for (final value in yValues) {
      final pixel = coord.yToPixel(value);
      if (pixel < topmostCenter) topmostCenter = pixel;
    }
    if (!leftmostCenter.isFinite || !topmostCenter.isFinite) return null;

    final visible = <_HeatmapCell>[];
    final centers = <Offset>[];
    for (final cell in cells) {
      final point = coord.toPixel(cell.x, cell.y);
      if (!_isDrawablePoint(context.plotRect, point)) continue;
      visible.add(cell);
      centers.add(point);
    }
    if (visible.isEmpty) return null;

    final count = visible.length;
    final cellToDataIndex = Int32List(columns * rows);
    cellToDataIndex.fillRange(0, cellToDataIndex.length, -1);
    final withStroke = border.width > 0 || context.emphasis?.config != null;
    final strokeColors = withStroke ? Int32List(count) : null;
    final strokeWidths = withStroke ? Float32List(count) : null;
    // A single continuous map uses the exact mapper; piecewise / multiple maps still take _styleOf's
    // overlay semantics (later declarations override the same channel).
    final mapper = piecewise == null && continuousMaps.length == 1
        ? VisualMapColorMapper(
            continuousMaps.first,
            fallbackColors: context.resolved.gradientColor,
          )
        : null;

    // The first pass only parses and validates: any cell failing must roll back to the old path as a whole, and at this point
    // **no** data point may have been registered with the collector yet, or the old path would register it twice.
    final prepared = <({
      int column,
      int row,
      Color fillColor,
      ({
        Color color,
        double opacity,
        Color? strokeColor,
        double strokeWidth
      }) style,
    })>[];
    var hasTranslucent = false;
    var hasStroke = false;
    for (var i = 0; i < count; i++) {
      final cell = visible[i];
      final columnIndex = xIndex[cell.x];
      final rowIndex = yIndex[cell.y];
      if (columnIndex == null || rowIndex == null) return null;
      final column = xInverse ? columns - 1 - columnIndex : columnIndex;
      final row = yInverse ? rowIndex : rows - 1 - rowIndex;
      if (column < 0 || column >= columns || row < 0 || row >= rows) {
        return null;
      }

      final ({Color color, double opacity}) fill;
      if (mapper != null) {
        final result = mapper.at(cell.value);
        fill = (
          color: result?.color ?? seriesColor,
          opacity: result?.opacity ?? 1.0,
        );
      } else {
        fill = _styleOf(
          context,
          visualMap,
          piecewise,
          continuousMaps: continuousMaps,
          value: cell.value,
          pieceValue: piecewise == null ? null : _pieceValue(piecewise, cell),
          seriesColor: seriesColor,
          fallbackColors: context.resolved.gradientColor,
        );
      }
      final style = _cellStyle(
        context,
        dataIndex: cell.dataIndex,
        color: fill.color,
        borderColor: border.color,
        borderWidth: border.width,
        baseOpacity: fill.opacity,
      );
      if (style.opacity < 1) hasTranslucent = true;
      if (style.strokeWidth > 0) hasStroke = true;
      prepared.add((
        column: column,
        row: row,
        fillColor: fill.color,
        style: style,
      ));
    }

    // Translucent fill + stroke: the old path composites fill and stroke first with `Element.opacity`'s saveLayer;
    // the batch path can only bake alpha into colors, and a visible difference appears on the border's inner edge
    // (e.g. opacity 0.5 + 2px border), so fall back to the old path to guarantee pixel identity.
    if (hasTranslucent && hasStroke) return null;

    // When no cell needs a stroke, the whole batch composes in 1 `drawVertices` call; otherwise keep the per-rectangle
    // path (strokes cannot be expressed with pure vertex colors). The two paths' hit-testing rules are fully identical.
    final useVertices = !hasStroke;
    // The vertex path tiles with exact bandwidth (adjacent cells share edges + non-AA rasterization means no gaps);
    // the per-rectangle path keeps ECharts' +0.5px gap compensation.
    final rectWidth = useVertices ? cellWidth : cellWidth + 0.5;
    final rectHeight = useVertices ? cellHeight : cellHeight + 0.5;
    final colors = Int32List(count);
    final rects = useVertices ? null : Float32List(count * 4);
    final positions = useVertices ? Float32List(count * 12) : null;
    final vertexColors = useVertices ? Int32List(count * 6) : null;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    final labels = <Element>[];
    for (var i = 0; i < count; i++) {
      final cell = visible[i];
      final point = centers[i];
      final item = prepared[i];
      final style = item.style;

      final color = _bakeOpacity(style.color, style.opacity);
      colors[i] = color;
      if (useVertices) {
        // 2 triangles per cell (6 vertices); six vertices of one color means a solid fill.
        final x0 = point.dx - rectWidth / 2;
        final y0 = point.dy - rectHeight / 2;
        final x1 = x0 + rectWidth;
        final y1 = y0 + rectHeight;
        final base = i * 12;
        positions![base] = x0;
        positions[base + 1] = y0;
        positions[base + 2] = x1;
        positions[base + 3] = y0;
        positions[base + 4] = x1;
        positions[base + 5] = y1;
        positions[base + 6] = x0;
        positions[base + 7] = y0;
        positions[base + 8] = x1;
        positions[base + 9] = y1;
        positions[base + 10] = x0;
        positions[base + 11] = y1;
        final colorBase = i * 6;
        for (var k = 0; k < 6; k++) {
          vertexColors![colorBase + k] = color;
        }
        if (x0 < minX) minX = x0;
        if (y0 < minY) minY = y0;
        if (x1 > maxX) maxX = x1;
        if (y1 > maxY) maxY = y1;
      } else {
        final base = i * 4;
        rects![base] = point.dx - rectWidth / 2;
        rects[base + 1] = point.dy - rectHeight / 2;
        rects[base + 2] = rectWidth;
        rects[base + 3] = rectHeight;
        if (strokeColors != null && strokeWidths != null) {
          final strokeColor = style.strokeColor;
          if (strokeColor != null && style.strokeWidth > 0) {
            strokeColors[i] = _bakeOpacity(strokeColor, style.opacity);
            strokeWidths[i] = style.strokeWidth;
          } else {
            strokeWidths[i] = 0;
          }
        }
      }
      // When the same cell is registered twice, the later registration overrides the earlier one (same as draw order last-wins).
      cellToDataIndex[item.row * columns + item.column] = cell.dataIndex;

      // tooltip marker always takes the normal color; emphasis only changes the paint.
      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: cell.dataIndex,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: context.model.dataNameAt(cell.dataIndex),
        value: cell.value,
        pixel: point,
        color: item.fillColor,
      ));
      final label = _cartesianLabel(context, cell, point, item.fillColor);
      if (label == null) continue;
      if (context.emphasisStateFor(cell.dataIndex) == EmphasisState.blur) {
        final emphasis = context.emphasis;
        if (emphasis != null) {
          label.opacity = emphasis.config.blurOpacityAt(1, emphasis.t);
        }
      }
      label.id = seriesItemId(context.seriesIndex, cell.dataIndex);
      labels.add(label);
    }

    final origin = Offset(
      leftmostCenter - rectWidth / 2,
      topmostCenter - rectHeight / 2,
    );
    final BatchElement batch;
    if (useVertices) {
      batch = VerticesBatchElement(
        positions: positions!,
        vertexColors: vertexColors!,
        colors: colors,
        columns: columns,
        rows: rows,
        origin: origin,
        cellWidth: cellWidth,
        cellHeight: cellHeight,
        seriesIndex: context.seriesIndex,
        cellToDataIndex: cellToDataIndex,
        bounds: Rect.fromLTRB(minX, minY, maxX, maxY),
      );
    } else {
      batch = RectBatchElement(
        rects: rects!,
        colors: colors,
        columns: columns,
        rows: rows,
        origin: origin,
        cellWidth: cellWidth,
        cellHeight: cellHeight,
        seriesIndex: context.seriesIndex,
        cellToDataIndex: cellToDataIndex,
        strokeColors: strokeColors,
        strokeWidths: strokeWidths,
      );
    }
    batch.clipRect = coord.plotRect;
    // Labels must be drawn above the cells.
    group.add(batch);
    for (final label in labels) {
      group.add(label);
    }
    return batch;
  }

  /// One axis of the batch grid: category axes take `0..count-1`, value axes take the distinct values seen.
  static List<double>? _gridValues(
    CartesainCoord coord,
    List<_HeatmapCell> cells, {
    required bool horizontal,
  }) {
    final scale = horizontal ? coord.xScale : coord.yScale;
    if (scale is CategoryScale) {
      final values = <double>[
        for (var i = 0; i < scale.count; i++) i.toDouble(),
      ];
      return values;
    }
    final values = <double>{};
    for (final cell in cells) {
      values.add(horizontal ? cell.x : cell.y);
    }
    if (values.isEmpty) return null;
    final sorted = values.toList()..sort();
    return sorted;
  }

  /// Whether one axis's adjacent pixel spacing equals [cellSize] (batch hit testing inverts by uniform grid).
  static bool _uniformSpacing(
    CartesainCoord coord,
    List<double> values,
    double cellSize, {
    required bool horizontal,
  }) {
    if (values.length <= 1) return true;
    final tolerance = 1e-6 * (1 + cellSize.abs());
    double? previous;
    for (final value in values) {
      final pixel = horizontal ? coord.xToPixel(value) : coord.yToPixel(value);
      if (!pixel.isFinite) return false;
      final last = previous;
      if (last != null && ((pixel - last).abs() - cellSize).abs() > tolerance) {
        return false;
      }
      previous = pixel;
    }
    return true;
  }

  /// ARGB colors bake alpha by [opacity] (batch primitives share a single brush).
  static int _bakeOpacity(Color color, double opacity) {
    final factor = opacity.isFinite ? opacity.clamp(0.0, 1.0).toDouble() : 1.0;
    final alpha = (color.alpha * factor).round().clamp(0, 255);
    return (alpha << 24) | (color.red << 16) | (color.green << 8) | color.blue;
  }

  /// The packed-ARGB equivalent of [_bakeOpacity] for [Color] (batch path avoids allocation).
  static int _bakeOpacityArgb(int argb, double opacity) {
    final factor = opacity.isFinite ? opacity.clamp(0.0, 1.0).toDouble() : 1.0;
    final alpha = (((argb >> 24) & 0xff) * factor).round().clamp(0, 255);
    return (alpha << 24) | (argb & 0x00ffffff);
  }

  static Map<String, dynamic>? _matrixItemStyle(
    SeriesContext context,
    int dataIndex,
  ) {
    if (dataIndex < 0 || dataIndex >= context.model.data.length) return null;
    final item = context.model.data[dataIndex];
    if (item is! Map) return null;
    return _asMap(item['itemStyle']);
  }

  /// decal's two colors: `color` is the pattern color, `backgroundColor` is the base color.
  ///
  /// ECharts actually draws "pattern over base color"; with 20px matrix cells this is visually equivalent to
  /// averaging the two colors. The MBTI example encodes the x / y groups with these two channels respectively; taking only the base color would
  /// dye all cross quadrants with the row group's color.
  static Color? _decalBackground(Object? raw) {
    final decal = _asMap(raw);
    if (decal == null) return null;
    final foreground = parseColor(decal['color']);
    final background = parseColor(decal['backgroundColor']);
    if (foreground != null && background != null) {
      return Color.lerp(foreground, background, 0.5);
    }
    return background ?? foreground;
  }

  /// Cell fill: color + opacity (the unified entry for piecewise / continuous / series color).
  ///
  /// [value] is the cell's main value (component 2 of `[x, y, value]`, or component 1 of calendar `[date, value]`); [pieceValue] is the value on the `visualMap.dimension`-selected mapping dimension,
  /// `null` means that dimension is unsupported (a debug log was written).
  ///
  /// **Color**: piecewise mapping > continuous mapping > explicit series color / palette. When a value falls outside all pieces,
  /// color per ECharts `outOfRange`: an explicit `outOfRange.color` wins, otherwise transparent (the rectangle still keeps tooltip / hit testing). When pieces exist but carry no color, fall back to continuous mapping
  /// (if also present) or the series color. [fallbackColors] are the stops when the continuous mapping's `inRange` is
  /// **missing as a whole** (the builder passes the theme `gradientColor`); when an explicit inRange has no color, `colorAt` returns `null` and the cell keeps the series color.
  ///
  /// **Opacity**: same as ECharts `visualMap`'s `opacity` channel —
  /// - continuous: [VisualMap.opacityAt]: `inRange.opacity` constant / interval maps over the full value range; `outOfRange` unconfigured means alpha 0, an explicit `outOfRange.opacity`
  ///   wins, and an explicit `outOfRange` without opacity keeps 1.0;
  /// - piecewise: [PiecewiseVisualMap.opacityAt]: intervals normalize by piece ordinal,
  ///   and `outOfRange.opacity` in piece gaps defaults to 0;
  /// - with no visualMap or an unsupported dimension, keep 1.0.
  static ({Color color, double opacity}) _styleOf(
    SeriesContext context,
    VisualMap? visualMap,
    PiecewiseVisualMap? piecewise, {
    List<VisualMap> continuousMaps = const <VisualMap>[],
    required num value,
    required num? pieceValue,
    required Color seriesColor,
    required List<Color> fallbackColors,
  }) {
    if (piecewise != null && pieceValue != null) {
      final piece = piecewise.pieceAt(pieceValue);
      if (piece == null) {
        // ECharts: a value inside no piece → VisualMapping returns undefined,
        // `completeInactive` colors with visualDefault's `inactive` (transparent + alpha 0).
        // The rectangle is kept (tooltip / hit testing unchanged), just with no visible fill.
        return (
          color: piecewise.outOfRangeColor ?? const Color(0x00000000),
          opacity: piecewise.opacityAt(pieceValue) ?? 1.0,
        );
      }
      final mapped =
          piecewise.colorAt(pieceValue) ?? piecewise.inRangeColorAt(pieceValue);
      if (mapped != null) {
        return (
          color: mapped,
          opacity: piecewise.inRangeOpacityAt(pieceValue) ?? 1.0,
        );
      }
      debugWarn(
        'heatmap piecewise piece has no color and inRange.color is empty; '
        'cell falls back to the series color.',
        key: 'heatmap.pieceNoColor',
      );
      return (
        color: seriesColor,
        opacity: piecewise.inRangeOpacityAt(pieceValue) ?? 1.0,
      );
    }
    if (visualMap != null) {
      Color? color;
      double? opacity;
      for (final map
          in continuousMaps.isEmpty ? <VisualMap>[visualMap] : continuousMaps) {
        final result = map.visualColorAt(
          value,
          fallbackColors: fallbackColors,
        );
        if (result.color != null) color = result.color;
        if (result.opacity != null) opacity = result.opacity;
      }
      return (
        color: color ?? seriesColor,
        opacity: opacity ?? 1.0,
      );
    }
    return (color: seriesColor, opacity: 1.0);
  }

  /// Cartesian piecewise mapping dimension: 0 = x, 1 = y, 2 / default = value.
  static double? _pieceValue(PiecewiseVisualMap map, _HeatmapCell cell) {
    final dimension = map.dimension;
    if (dimension == null || dimension == 2) return cell.value;
    if (dimension == 0) return cell.x;
    if (dimension == 1) return cell.y;
    debugWarn(
      'heatmap visualMap.dimension $dimension is not supported '
      '(only 0 = x / 1 = y / 2 = value); piecewise color skipped.',
      key: 'heatmap.visualDimension',
    );
    return null;
  }

  /// Calendar continuous mapping dimension: a calendar only has `[date, value]`, default / 1 = value.
  ///
  /// `dimension: 0` is the date (non-numeric); explicitly skip continuous mapping and log it, or the
  /// date string would be silently treated as 0 and hit a wrong color.
  static VisualMap? _calendarContinuousVisualMap(VisualMap? map) {
    if (map == null) return null;
    final dimension = map.dimension;
    if (dimension == null || dimension == 1) return map;
    debugWarn(
      'heatmap calendar visualMap.dimension $dimension is not supported '
      '(calendar dimensions are 0 = date / 1 = value); continuous color '
      'mapping skipped.',
      key: 'heatmap.calendarContinuousDimension',
    );
    return null;
  }

  /// Calendar piecewise mapping dimension: a calendar only has `[date, value]`, default / 1 = value.
  ///
  /// `dimension: 0` is the date (a string) and cannot join numeric piecewise mapping; explicitly skip it and log it,
  /// rather than coercing the date string to 0 and hitting a wrong piece.
  static num? _calendarPieceValue(PiecewiseVisualMap? map, num value) {
    if (map == null) return value;
    final dimension = map.dimension;
    if (dimension == null || dimension == 1) return value;
    debugWarn(
      'heatmap calendar visualMap.dimension $dimension is not supported '
      '(calendar dimensions are 0 = date / 1 = value); piecewise color '
      'skipped.',
      key: 'heatmap.calendarVisualDimension',
    );
    return null;
  }

  /// When `type: 'piecewise'` has no `pieces`, generate equal-width pieces from the [values] extremes + `splitNumber`
  /// (the shape of the official `calendar-heatmap` / `heatmap-large-piecewise` examples).
  ///
  /// Explicit `pieces` are already parsed by [_visualMaps]; this only falls back when the piecewise mapping is missing.
  /// Cartesian and calendar heatmaps share it.
  static PiecewiseVisualMap? _splitNumberVisualMap(
    SeriesContext context,
    List<num> values,
  ) {
    final raw = firstVisualMapForSeries(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      series: context.option?['series'],
    );
    if (raw == null || !isPiecewiseVisualMapOption(raw)) return null;
    double? dataMin;
    double? dataMax;
    for (final value in values) {
      final number = value.toDouble();
      if (!number.isFinite) continue;
      if (dataMin == null || number < dataMin) dataMin = number;
      if (dataMax == null || number > dataMax) dataMax = number;
    }
    return PiecewiseVisualMap.fromSplitNumber(
      raw,
      min: dataMin ?? 0,
      max: dataMax ?? 1,
      fallbackColors: context.resolved.gradientColor,
    );
  }

  /// Cell width / height: category bandwidth wins, otherwise the plot area side length divided by the cell count.
  ///
  /// Value axes have no bandwidth concept, so use the distinct coordinate value count as the cell count; category axes use
  /// [CategoryScale.count] directly (same as the axis label count), unaffected by duplicate data.
  static double? _cellSize(
    SeriesContext context,
    CartesainCoord coord,
    List<_HeatmapCell> cells, {
    required bool horizontal,
  }) {
    final band = horizontal ? coord.xBandWidth : coord.yBandWidth;
    if (band != null && band > 0) return band;

    final scale = horizontal ? coord.xScale : coord.yScale;
    var count = 0;
    if (scale is CategoryScale) {
      count = scale.count;
    } else {
      final distinct = <num>{};
      for (final cell in cells) {
        distinct.add(horizontal ? cell.x : cell.y);
      }
      count = distinct.length;
    }
    if (count <= 0) return null;

    final extent =
        horizontal ? context.plotRect.width : context.plotRect.height;
    if (extent <= 0 || !extent.isFinite) return null;
    return extent / count;
  }

  /// Mapping points must fall inside the plot area (boundaries included): out-of-range data draws no half cell.
  static bool _isDrawablePoint(Rect plotRect, Offset point) {
    if (!point.dx.isFinite || !point.dy.isFinite) return false;
    const tolerance = 0.5;
    return point.dx >= plotRect.left - tolerance &&
        point.dx <= plotRect.right + tolerance &&
        point.dy >= plotRect.top - tolerance &&
        point.dy <= plotRect.bottom + tolerance;
  }

  /// Inset [inset] on all sides; clamp to 0 when it degenerates negative, avoiding an inverted rectangle.
  static Rect _insetRect(Rect rect, double inset) {
    if (inset <= 0 || !inset.isFinite) return rect;
    final horizontal = inset * 2 >= rect.width ? rect.width / 2 : inset;
    final vertical = inset * 2 >= rect.height ? rect.height / 2 : inset;
    return Rect.fromLTRB(
      rect.left + horizontal,
      rect.top + vertical,
      rect.right - horizontal,
      rect.bottom - vertical,
    );
  }

  /// Series color: `itemStyle.color > series.color > theme palette`.
  static Color _seriesColor(SeriesContext context) {
    final raw = context.model.raw;
    return parseColor(_asMap(raw['itemStyle'])?['color']) ??
        parseColor(raw['color']) ??
        context.resolved.colorAt(context.paletteSlot);
  }

  /// Parses a calendar data item `[date, value]` (or `{value: [date, value]}`).
  ///
  /// An illegal date / date outside the calendar range / non-finite value → `null`, no primitive drawn.
  static _CalendarHeatmapCell? _calendarCellOf(
    CalendarCoord coord,
    Object? item,
    int dataIndex,
  ) {
    final list = _listValue(item);
    if (list == null || list.length < 2) return null;
    final value = _asDouble(list[1]);
    if (value == null || !value.isFinite) return null;
    final date = tryParseCalendarDate(list[0]);
    if (date == null) return null;
    final rect = coord.cellRect(date);
    if (rect == null) return null;
    return _CalendarHeatmapCell(
      dataIndex: dataIndex,
      date: date,
      rect: rect,
      value: value,
    );
  }

  /// A list-shaped data value; `{value: [...]}` recurses into the inner layer.
  static List<Object?>? _listValue(Object? item) {
    if (item is List) return item;
    if (item is Map && item['value'] is List) {
      return item['value'] as List;
    }
    return null;
  }

  /// Parses `[x, y, value]` (or `{value: [x, y, value]}`); illegal input returns `null`.
  static _HeatmapCell? _cellOf(Object? item, int dataIndex) {
    final list = item is List
        ? item
        : item is Map && item['value'] is List
            ? item['value'] as List
            : null;
    if (list == null || list.length < 3) return null;
    final x = _asDouble(list[0]);
    final y = _asDouble(list[1]);
    final value = _asDouble(list[2]);
    if (x == null || y == null || value == null) return null;
    if (!x.isFinite || !y.isFinite || !value.isFinite) return null;
    return _HeatmapCell(
      dataIndex: dataIndex,
      x: x,
      y: y,
      value: value,
    );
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

/// One calendar heatmap data item (date + already-computed cell rectangle).
class _CalendarHeatmapCell {
  const _CalendarHeatmapCell({
    required this.dataIndex,
    required this.date,
    required this.rect,
    required this.value,
  });

  final int dataIndex;
  final CalendarDateInfo date;
  final Rect rect;
  final double value;
}

/// One matrix heatmap data item (label + already-positioned merged rectangle).
class _MatrixHeatmapCell {
  const _MatrixHeatmapCell({
    required this.dataIndex,
    required this.xLabel,
    required this.yLabel,
    required this.value,
    required this.rect,
  });

  /// The raw index in `series.data` (interaction ids / data names address by it).
  final int dataIndex;

  final String xLabel;
  final String yLabel;
  final double value;

  /// Data area rectangle (a non-leaf label covers all descendant leaves).
  final Rect rect;
}

/// One heatmap data item (normalized to numeric values).
class _HeatmapCell {
  const _HeatmapCell({
    required this.dataIndex,
    required this.x,
    required this.y,
    required this.value,
  });

  /// The raw index in `series.data` (interaction ids / data names address by it).
  final int dataIndex;

  final double x;
  final double y;
  final double value;
}

/// A large grid batch geometry's cross-build cache (mounted on the series model instance, weakly referenced).
///
/// A theme switch only changes colors, not geometry: the same `SeriesModel` is reused across a theme change,
/// so the previous flat arrays stay on the model as-is, and hit testing only rebuilds the lightweight view and primitive objects.
/// What a 20k-cell heatmap saves per frame is exactly "2 MB array allocation + 20k scans", the two items that
/// dominate a theme-rebuild frame on Android.
final Expando<_FastBatchCache> _fastBatchCaches =
    Expando<_FastBatchCache>('heatmapFastBatch');

/// How many times the large grid fast path **actually scanned** (cache hits do not scan).
///
/// Lets tests assert "a cross-theme rebuild really used the cache"; production only increments it once.
@visibleForTesting
int debugHeatmapBatchScanCount = 0;

/// The number of `ui.Vertices` **explicitly released** when the cache is replaced (a test hook).
@visibleForTesting
int debugHeatmapDisposedVerticesCount = 0;

/// Test-only: force the heatmap batch path (including the fast path) off, reproducing the old PathElement behavior.
///
/// Only used by "batch path vs old path" pixel-for-pixel comparison tests; production code never reads it.
@visibleForTesting
bool debugDisableHeatmapBatch = false;

/// What happens to the emphasis-state view on a cache hit.
enum _CachedEmphasis {
  /// Current emphasis changes no color (the target is in another series / a graphic target / disabled).
  none,

  /// Drawn with cached geometry + recomputed vertex colors.
  applied,

  /// Unsupported shape (the whole series emphasized and needing a border); falls back to the generic path.
  unsupported,
}

/// One large grid batch build's complete product; reused only when the signature matches.
class _FastBatchCache {
  _FastBatchCache({
    required this.data,
    required this.columns,
    required this.rows,
    required this.plotRect,
    required this.cellWidth,
    required this.cellHeight,
    required this.xInverse,
    required this.yInverse,
    required this.seriesIndex,
    required this.seriesColor,
    required this.mapperFingerprint,
    required this.positions,
    required this.vertexColors,
    required this.colors,
    required this.origin,
    required this.bounds,
    required this.cellToDataIndex,
    required this.pointDataIndices,
    required this.pointPixels,
    required this.pointColors,
    required this.pointValues,
    required this.fillColors,
    required this.cellOpacities,
  });

  final List<Object?> data;
  final int columns;
  final int rows;
  final Rect plotRect;
  final double cellWidth;
  final double cellHeight;
  final bool xInverse;
  final bool yInverse;
  final int seriesIndex;
  final Color seriesColor;
  final String? mapperFingerprint;

  final Float32List positions;
  final Int32List vertexColors;
  final Int32List colors;
  final Offset origin;
  final Rect bounds;
  final Int32List cellToDataIndex;
  final Int32List pointDataIndices;
  final Float32List pointPixels;
  final Int32List pointColors;
  final Float64List pointValues;

  /// Each cell's **opacity-unbaked** fill ARGB and base opacity (used to recompute colors in emphasis state).
  final Int32List fillColors;
  final Float32List cellOpacities;

  /// Native vertex object: when the geometry arrays are unchanged, there is no need to copy 1.5 MB into native memory every frame.
  ///
  /// Lazily built (on first draw). When the cache is replaced, [_buildBatchFast] calls
  /// [disposeVertices] to **explicitly release** it; the old primitive was already discarded with the old series root before replacement,
  /// and the `Picture` being recorded holds its own native reference to the vertex data, so releasing the Dart handle
  /// cannot cause use-after-dispose. If the caller skips this step, the object is still reclaimed by the GC as a fallback.
  ui.Vertices get vertices => _vertices ??= ui.Vertices.raw(
        ui.VertexMode.triangles,
        positions,
        colors: vertexColors,
      );

  ui.Vertices? _vertices;

  /// Explicitly releases the cached `ui.Vertices` (idempotent). Tests can assert on [debugHasVertices].
  void disposeVertices() {
    final vertices = _vertices;
    if (vertices == null) return;
    _vertices = null;
    debugHeatmapDisposedVerticesCount++;
    vertices.dispose();
  }

  /// Whether a native vertex object is still held (a test hook).
  bool get debugHasVertices => _vertices != null;

  /// The emphasis-state view's reuse buffer: each hit does only one `setRange` copy, no longer allocating
  /// a 480 KB array. The previous frame's `Picture` already holds a native snapshot at `drawVertices` time,
  /// so rewriting these two arrays on the next build does not affect it.
  Int32List get emphasisColors => _emphasisColors ??= Int32List(colors.length);
  Int32List get emphasisVertexColors =>
      _emphasisVertexColors ??= Int32List(vertexColors.length);

  Int32List? _emphasisColors;
  Int32List? _emphasisVertexColors;

  /// Every **output-affecting** input participates in the comparison; any difference re-scans.
  bool matches({
    required List<Object?> data,
    required int columns,
    required int rows,
    required Rect plotRect,
    required double cellWidth,
    required double cellHeight,
    required bool xInverse,
    required bool yInverse,
    required int seriesIndex,
    required Color seriesColor,
    required String? mapperFingerprint,
  }) {
    return identical(this.data, data) &&
        this.columns == columns &&
        this.rows == rows &&
        this.plotRect == plotRect &&
        this.cellWidth == cellWidth &&
        this.cellHeight == cellHeight &&
        this.xInverse == xInverse &&
        this.yInverse == yInverse &&
        this.seriesIndex == seriesIndex &&
        this.seriesColor == seriesColor &&
        this.mapperFingerprint == mapperFingerprint;
  }
}

import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Paint, PaintingStyle, Path, Rect, Size;

import 'package:flutter/painting.dart' show TextStyle;
import 'package:flutter/rendering.dart' show Matrix4;

import '../chart/series_context.dart';
import '../coord/axis_model.dart' show AxisModel, AxisType;
import '../coord/cartesian_coord.dart';
import '../render/element.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';
import 'bar_grid.dart';
import 'series_label.dart';
import 'symbol.dart';

/// The shared builder for `markLine` / `markPoint` / `markArea`.
///
/// Reference implementation: `.refs/echarts/src/component/marker/Mark{Point,Line,Area}View.ts`
/// and `markerHelper.ts`.
///
/// **Invariants**
/// - Output is a [GroupElement] **not yet `update()`**d, updated uniformly by the upper layer;
/// - each mark item produces "a primitive + an optional label", with label text / position fully computed by
///   [SeriesLabel], measured the same way as series labels;
/// - unparseable items (illegal shape, missing endpoints, unknown statistic type, category name not found) are explicitly skipped with
///   one debug log, never throwing — marks are decoration and must not fail the whole chart;
/// - markPoint still defaults to a fixed-radius [pointRadius] circle (SP3's existing contract); an explicit
///   `symbol` / `symbolSize` goes through [SymbolPath] built-in shapes;
/// - all statistics are computed from [SeriesModel.numericValues] / x-axis values, never reading raw
///   `series.data` (the dataset-materialized model is the single data source).
class MarkBuilder {
  const MarkBuilder._();

  /// Mark point default circle radius (px).
  static const double pointRadius = 4;

  /// Spacing between label and line / point (px).
  static const double labelGap = 2;

  /// Mark label default font size (px).
  static const double defaultLabelFontSize = 12;

  /// Supported statistic types.
  static const Set<String> statisticTypes = <String>{
    'max',
    'min',
    'average',
  };

  /// Reads the series' own `markLine` / `markPoint` and builds primitives.
  ///
  /// Supports:
  /// - markPoint: `{type: 'max'|'min'|'average'}`, `{coord}`,
  ///   `{xAxis, yAxis}`, `{symbol, symbolSize, itemStyle, label}`;
  /// - markLine: `{type: 'max'|'min'|'average'}`, `{yAxis}`, `{xAxis}`,
  ///   `{coord: [[x,y],[x,y]]}`, two-point arrays (each end may be `coord` / `xAxis` /
  ///   `yAxis` / `x` / `y` / `type`), `label.position: start|middle|end`.
  ///
  /// **Invariant**: with no parseable items, returns `null` and the caller attaches no empty group. The returned group is not
  /// `update()`d; the upper layer handles it uniformly.
  static GroupElement? buildSeriesMarks({
    required SeriesContext context,
    required CartesainCoord coord,
    required Color color,
  }) {
    final raw = context.model.raw;
    final lineOption = _asMap(raw['markLine']);
    final pointOption = _asMap(raw['markPoint']);
    if (raw['markLine'] != null && lineOption == null) {
      debugWarn(
        'markLine must be an object ({data: [...]}); array form skipped.',
        key: 'markLine.arrayForm',
      );
    }
    if (raw['markPoint'] != null && pointOption == null) {
      debugWarn(
        'markPoint must be an object ({data: [...]}); array form skipped.',
        key: 'markPoint.arrayForm',
      );
    }
    final lines = markData(raw['markLine']);
    final points = markData(raw['markPoint']);
    if (lines.isEmpty && points.isEmpty) return null;

    final style = context.resolved.textStyle.copyWith(
      fontSize: defaultLabelFontSize,
    );
    final group = GroupElement();
    if (lines.isNotEmpty) {
      group.add(buildLine(
        lines: lines,
        coord: coord,
        style: style,
        color: color,
        measurer: context.measurer,
        context: context,
        option: lineOption,
        chartRect: context.chartRect,
      ));
    }
    if (points.isNotEmpty) {
      group.add(buildPoint(
        points: points,
        coord: coord,
        style: style,
        color: color,
        measurer: context.measurer,
        context: context,
        option: pointOption,
      ));
    }
    return group.children.isEmpty ? null : group;
  }

  /// Builds the `markArea` rectangle group; returns `null` when no area is parseable.
  ///
  /// The caller must attach this group **before** the series data primitives (drawn first → below the data).
  /// Areas are decoration only: the whole group does not participate in hit testing and registers no data points with the interaction collector.
  static GroupElement? buildSeriesAreas({
    required SeriesContext context,
    required CartesainCoord coord,
    required Color color,
  }) {
    final option = _asMap(context.model.raw['markArea']);
    if (option == null) {
      if (context.model.raw['markArea'] != null) {
        debugWarn(
          'markArea must be an object ({data: [...]}); array form skipped.',
          key: 'markArea.arrayForm',
        );
      }
      return null;
    }
    final data = option['data'];
    if (data is! List) {
      debugWarn(
        'markArea.data must be a List of two-endpoint items; markArea skipped.',
        key: 'markArea.data',
      );
      return null;
    }

    final mk = _MarkContext(context: context, coord: coord);
    final topItemStyle = _asMap(option['itemStyle']);
    final topLabel = _asMap(option['label']);
    final group = GroupElement(id: 'markArea')..hitTestEnabled = false;

    for (var i = 0; i < data.length; i++) {
      final item = data[i];
      if (item is! List || item.length < 2) {
        debugWarn(
          'markArea.data[$i] must contain two endpoints; item skipped.',
          key: 'markArea.twoEndpoints',
        );
        continue;
      }
      final from = _areaEndpoint(item[0], mk, isStart: true);
      final to = _areaEndpoint(item[1], mk, isStart: false);
      if (from == null || to == null) {
        debugWarn(
          'markArea.data[$i] has an unresolvable endpoint; item skipped.',
          key: 'markArea.endpoint',
        );
        continue;
      }

      final rawRect = Rect.fromLTRB(
        math.min(from.point.dx, to.point.dx),
        math.min(from.point.dy, to.point.dy),
        math.max(from.point.dx, to.point.dx),
        math.max(from.point.dy, to.point.dy),
      );
      final rect = rawRect.intersect(coord.plotRect);
      if (rect.isEmpty || !rect.isFinite) continue;

      final itemStyle = <String, dynamic>{
        ...?topItemStyle,
        ...?_asMap((item[0] as Map?)?['itemStyle']),
        ...?_asMap((item[1] as Map?)?['itemStyle']),
      };
      final explicit = parseColor(itemStyle['color']);
      final fill = explicit ?? color.withOpacity(0.4);
      final opacity = _asDouble(itemStyle['opacity'])?.clamp(0.0, 1.0);
      // ECharts `MarkAreaModel.defaultOption.itemStyle.borderWidth: 0`:
      // with only borderColor / borderType configured, the line width is 0 (no stroke); an explicit
      // borderWidth > 0 is required to draw a border.
      final hasBorder = itemStyle.containsKey('borderColor') ||
          itemStyle.containsKey('borderWidth') ||
          itemStyle.containsKey('borderType');
      final borderWidth = _asDouble(itemStyle['borderWidth']) ?? 0;
      final borderColor = parseColor(itemStyle['borderColor']);
      final stroke = hasBorder && borderWidth > 0
          ? (Paint()
            ..color = borderColor ?? color
            ..style = PaintingStyle.stroke
            ..strokeWidth = borderWidth)
          : null;
      group.add(
        PathElement(
          path: Path()..addRect(rect),
          fill: Paint()
            ..color = fill
            ..style = PaintingStyle.fill,
          stroke: stroke,
          strokeWidth: borderWidth,
          dashPattern: stroke == null
              ? null
              : _borderDashPattern(itemStyle['borderType'], borderWidth),
        )..opacity = (opacity ?? 1).toDouble(),
      );

      final label = <String, dynamic>{
        ...?topLabel,
        ...?_asMap((item[0] as Map?)?['label']),
        ...?_asMap((item[1] as Map?)?['label']),
      };
      if (label['show'] == false) continue;
      // ECharts' mergeAll([lt, rb]) rule: the end (bottom-right) name overrides the start.
      final name = _firstText(<Object?>[
        (item[1] as Map?)?['name'],
        (item[0] as Map?)?['name'],
      ]);
      final formatter = label['formatter'];
      final text = formatter is String && formatter.isNotEmpty
          ? SeriesLabel.format(
              formatter,
              seriesName: context.model.name,
              name: name,
            )
          : (name ?? '');
      if (text.isEmpty) continue;
      // The series layer uniformly clips to plotRect: a `top` label would be clipped when the area touches the top, so it is
      // fixed to the rectangle's inner top edge (ECharts default `top`, see the deviations note).
      final areaLabel = SeriesLabel.build(
        text: text,
        anchor: Offset(rect.center.dx, rect.top),
        position: 'bottom',
        style: SeriesLabel.resolveLabelStyle(
          label: label,
          position: 'bottom',
          style: _labelStyle(
              label,
              context.resolved.textStyle.copyWith(
                fontSize: defaultLabelFontSize,
              )),
          hostColor: fill,
          isDark: context.theme.isDark,
        ),
        measurer: context.measurer,
        gap: labelGap + 2,
      );
      _clampLabelToPlot(areaLabel, coord.plotRect);
      group.add(areaLabel);
    }
    return group.children.isEmpty ? null : group;
  }

  /// The `data` list of `markLine` / `markPoint` / `markArea`.
  ///
  /// Returns each entry as-is (Map / two-point List / other illegal shapes are all kept), letting each parser
  /// decide whether it can consume it; `null` entries are dropped directly. A non-`{data: List}` shape returns an empty table.
  static List<Object?> markData(Object? value) {
    if (value is! Map) return const <Object?>[];
    final data = value['data'];
    if (data is! List) return const <Object?>[];
    return <Object?>[
      for (final item in data)
        if (item != null) item,
    ];
  }

  /// Horizontal / vertical / two-point segment / statistic line.
  ///
  /// With [context] `null`, statistics cannot be computed (old tests calling this method directly); only
  /// the explicit `yAxis` / `xAxis` / `coord` shapes are usable.
  static GroupElement buildLine({
    required List<Object?> lines,
    required CartesainCoord coord,
    required TextStyle style,
    required Color color,
    required TextMeasurer measurer,
    SeriesContext? context,
    Map<String, dynamic>? option,
    Rect? chartRect,
  }) {
    final group = GroupElement(id: 'markLine');
    final mk =
        context == null ? null : _MarkContext(context: context, coord: coord);
    final topLabel = _asMap(option?['label']);
    final topItemStyle = _asMap(option?['itemStyle']);
    final topLineStyle = _asMap(option?['lineStyle']);
    // ECharts MarkLineModel.defaultOption: start circle + end arrow,
    // symbolSize [8, 16]; the average line's right-end arrow comes from here.
    final topSymbol = option?['symbol'] ?? const <String>['circle', 'arrow'];
    final topSymbolSize = option?['symbolSize'] ?? const <num>[8, 16];
    final defaultPrecision = _precision(option?['precision']) ?? 2;
    final plot = coord.plotRect;

    for (var i = 0; i < lines.length; i++) {
      final spec = _lineSpec(
        lines[i],
        mk,
        coord,
        chartRect ?? plot,
        topLabel: topLabel,
        topItemStyle: topItemStyle,
        topLineStyle: topLineStyle,
        topSymbol: topSymbol,
        topSymbolSize: topSymbolSize,
        defaultPrecision: defaultPrecision,
        index: i,
      );
      if (spec == null) continue;

      final paint = Paint()
        ..color = spec.color ?? color
        ..style = PaintingStyle.stroke
        ..strokeWidth = spec.width;
      group.add(
        PathElement(
          path: spec.dashed
              ? _dashedSegment(spec.start, spec.end, width: spec.width)
              : (Path()
                ..moveTo(spec.start.dx, spec.start.dy)
                ..lineTo(spec.end.dx, spec.end.dy)),
          stroke: paint,
        ),
      );
      for (final symbol in spec.symbols) {
        if (symbol.type == 'none') continue;
        final center = symbol.end == 0 ? spec.start : spec.end;
        var path = SymbolPath.build(
          symbol.type,
          center: center,
          size: symbol.size,
        );
        if (symbol.type == 'arrow') {
          final angle = math.atan2(
            spec.end.dy - spec.start.dy,
            spec.end.dx - spec.start.dx,
          );
          final rotation =
              symbol.end == 0 ? math.pi / 2 - angle : -math.pi / 2 - angle;
          path = _rotatePath(path, center, rotation);
        }
        if (path.getBounds().isEmpty) continue;
        group.add(
          PathElement(
            path: path,
            fill: Paint()
              ..color = paint.color
              ..style = PaintingStyle.fill,
          ),
        );
      }

      final label = spec.label;
      if (label['show'] == false) continue;
      final text = spec.labelText;
      if (text.isEmpty) continue;
      _addLineLabel(
        group: group,
        start: spec.start,
        end: spec.end,
        text: text,
        label: label,
        style: style,
        measurer: measurer,
        plotRect: plot,
        hostColor: spec.color ?? color,
        isDark: context?.theme.isDark ?? false,
      );
    }
    return group;
  }

  /// Point marks.
  ///
  /// Each point is first located by its explicit position (`coord` / `xAxis`+`yAxis` / `type`), then drawn with
  /// built-in shapes by `symbol` / `symbolSize`; when there is displayable text, a label is drawn above the shape (or at
  /// the `label.position`-specified position).
  static GroupElement buildPoint({
    required List<Object?> points,
    required CartesainCoord coord,
    required TextStyle style,
    required Color color,
    required TextMeasurer measurer,
    SeriesContext? context,
    Map<String, dynamic>? option,
  }) {
    final group = GroupElement(id: 'markPoint');
    final mk =
        context == null ? null : _MarkContext(context: context, coord: coord);
    final topLabel = _asMap(option?['label']);
    final topItemStyle = _asMap(option?['itemStyle']);
    // ECharts MarkPointModel.defaultOption: pin + 50px, label inside.
    final topSymbol = option?['symbol'] ?? 'pin';
    final topSymbolSize = option?['symbolSize'] ?? 50;

    for (var i = 0; i < points.length; i++) {
      final spec = _pointSpec(
        points[i],
        mk,
        coord,
        topLabel: topLabel,
        topItemStyle: topItemStyle,
        topSymbol: topSymbol,
        topSymbolSize: topSymbolSize,
        index: i,
      );
      if (spec == null) continue;

      final fillColor = spec.fillColor ?? color;
      if (spec.symbol != 'none') {
        final path = spec.symbol == null
            ? (Path()
              ..addOval(Rect.fromCircle(
                center: spec.center,
                radius: spec.size.width / 2,
              )))
            : SymbolPath.build(spec.symbol!,
                center: spec.center, size: spec.size);
        if (!path.getBounds().isEmpty) {
          final fill = Paint()
            ..color = fillColor
            ..style = PaintingStyle.fill;
          final stroke = spec.borderColor == null || spec.borderWidth <= 0
              ? null
              : (Paint()
                ..color = spec.borderColor!
                ..style = PaintingStyle.stroke
                ..strokeWidth = spec.borderWidth);
          group.add(PathElement(
            path: path,
            fill: fill,
            stroke: stroke,
            strokeWidth: spec.borderWidth,
          ));
        }
      }

      final label = spec.label;
      if (label['show'] == false) continue;
      if (spec.text.isEmpty) continue;
      final labelPosition = _text(label['position']) ?? 'inside';
      // ECharts `Symbol.calculateTextPosition()`: pin + inside uses 40% of the symbol
      // bounding box height (`rect.y + rect.height * 0.4`), so the label center sits closer to the tip
      // than the bulb center; that position is allowed to overflow the grid.
      final anchor = spec.symbol == 'pin' && labelPosition == 'inside'
          ? SymbolPath.pinInsideLabelCenter(tip: spec.center, size: spec.size)
          : spec.center;
      // ECharts `getInsideTextFill`: a pin / symbol's fill color decides the inside text
      // automatically uses #333 / #eee / #ccc; an explicit label.color / 'inherit' is resolved by the unified strategy.
      // Use buildWithRich to keep markPoint's `label.rich` subset.
      final textElement = SeriesLabel.buildWithRich(
        label: label,
        text: spec.text,
        anchor: anchor,
        position: labelPosition,
        style: _labelStyle(label, style),
        measurer: measurer,
        gap: _asDouble(label['distance']) ?? labelGap,
        hostColor: fillColor,
        isDark: context?.theme.isDark ?? false,
      );
      // markPoint labels are not clipped: ECharts allows pins / labels to overflow the grid (only the sub-group
      // holding data primitives is clipped); clamping back to plotRect here would push an inside label near plot.top
      // below the pin. markLine / markArea clamping stays unchanged.
      group.add(textElement);
    }
    return group;
  }

  /// Parses one markLine data item; returns `null` when unparseable (already logged).
  static _LineSpec? _lineSpec(
    Object? raw,
    _MarkContext? mk,
    CartesainCoord coord,
    Rect chartRect, {
    required Map<String, dynamic>? topLabel,
    required Map<String, dynamic>? topItemStyle,
    required Map<String, dynamic>? topLineStyle,
    required Object? topSymbol,
    required Object? topSymbolSize,
    required int defaultPrecision,
    required int index,
  }) {
    if (raw is List) {
      if (raw.length < 2) {
        debugWarn(
          'markLine.data[$index] must contain two endpoints; item skipped.',
          key: 'markLine.twoEndpoints',
        );
        return null;
      }
      final from = _lineEndpoint(
        raw[0],
        mk,
        coord,
        chartRect,
        isStart: true,
        requireBothDimensions: true,
        index: index,
      );
      final to = _lineEndpoint(
        raw[1],
        mk,
        coord,
        chartRect,
        isStart: false,
        requireBothDimensions: true,
        index: index,
      );
      if (from == null || to == null) {
        debugWarn(
          'markLine.data[$index] has an unresolvable endpoint; item skipped.',
          key: 'markLine.endpoint',
        );
        return null;
      }
      final merged = _mergeItemConfigs(raw, topLabel: topLabel);
      return _LineSpec(
        start: from.point,
        end: to.point,
        label: merged.label,
        labelText: _lineLabelText(
          merged.label,
          seriesName: mk?.context.model.name,
          name: merged.name,
          value: from.value ?? to.value,
          precision: _endpointPrecision(raw) ?? 10,
          legacyLabel: merged.legacyLabel,
        ),
        color: parseColor(_asMap(merged.itemStyle)?['color']) ??
            parseColor(_asMap(merged.lineStyle)?['color']) ??
            parseColor(topItemStyle?['color']) ??
            parseColor(topLineStyle?['color']),
        width: _asDouble(_asMap(merged.lineStyle)?['width']) ??
            _asDouble(topLineStyle?['width']) ??
            1,
        dashed: _lineDashed(merged.lineStyle, topLineStyle),
        symbols: _lineSymbols(
          from,
          to,
          topSymbol: topSymbol,
          topSymbolSize: topSymbolSize,
        ),
      );
    }

    if (raw is! Map) {
      debugWarn(
        'markLine.data[$index] is neither an object nor a two-endpoint list; '
        'item skipped.',
        key: 'markLine.itemShape',
      );
      return null;
    }

    final item = Map<String, dynamic>.from(raw);
    final type = item['type'];
    if (type is String && statisticTypes.contains(type)) {
      if (mk == null) {
        debugWarn(
          'markLine.data[$index].type "$type" needs a series context; skipped.',
          key: 'markLine.statNoContext',
        );
        return null;
      }
      final axis = _statisticAxis(coord);
      final precision = _precision(item['precision']) ?? defaultPrecision;
      final value = _statisticValue(mk, type, axis: axis);
      if (value == null) {
        debugWarn(
          'markLine.data[$index].type "$type" has no finite data; skipped.',
          key: 'markLine.statEmpty',
        );
        return null;
      }
      final rounded = _round(value, precision);
      final start = axis == _AxisDim.x
          ? Offset(coord.xToPixel(rounded), coord.plotRect.top)
          : Offset(coord.plotRect.left, coord.yToPixel(rounded));
      final end = axis == _AxisDim.x
          ? Offset(coord.xToPixel(rounded), coord.plotRect.bottom)
          : Offset(coord.plotRect.right, coord.yToPixel(rounded));
      final label = <String, dynamic>{
        ...?topLabel,
        ...?_asMap(item['label']),
      };
      return _LineSpec(
        start: start,
        end: end,
        label: label,
        labelText: _lineLabelText(
          label,
          seriesName: mk.context.model.name,
          name: _text(item['name']),
          value: rounded,
          precision: precision,
          legacyLabel: item['label'] is String ? item['label'] as String : null,
        ),
        color: parseColor(_asMap(item['itemStyle'])?['color']) ??
            parseColor(_asMap(item['lineStyle'])?['color']) ??
            parseColor(topItemStyle?['color']) ??
            parseColor(topLineStyle?['color']),
        width: _asDouble(_asMap(item['lineStyle'])?['width']) ??
            _asDouble(topLineStyle?['width']) ??
            1,
        dashed: _lineDashed(_mapOf(item['lineStyle']), topLineStyle),
        symbols: _lineSymbolsFromItem(
          item,
          topSymbol: topSymbol,
          topSymbolSize: topSymbolSize,
        ),
      );
    }

    // yAxis / xAxis / coord single-point shapes.
    final yAxis = item['yAxis'];
    if (yAxis != null) {
      final value = _axisValue(coord.yAxis, yAxis, mk, dimensionX: false);
      if (value == null) {
        debugWarn(
          'markLine.data[$index].yAxis is not a valid value/category; skipped.',
          key: 'markLine.yAxis',
        );
        return null;
      }
      final label = <String, dynamic>{
        ...?topLabel,
        ...?_asMap(item['label']),
      };
      return _LineSpec(
        start: Offset(coord.plotRect.left, coord.yToPixel(value)),
        end: Offset(coord.plotRect.right, coord.yToPixel(value)),
        label: label,
        labelText: _lineLabelText(
          label,
          seriesName: mk?.context.model.name,
          name: _text(item['name']),
          value: value,
          precision: _precision(item['precision']) ?? 10,
          legacyLabel: item['label'] is String ? item['label'] as String : null,
        ),
        color: parseColor(_asMap(item['itemStyle'])?['color']) ??
            parseColor(_asMap(item['lineStyle'])?['color']) ??
            parseColor(topItemStyle?['color']) ??
            parseColor(topLineStyle?['color']),
        width: _asDouble(_asMap(item['lineStyle'])?['width']) ??
            _asDouble(topLineStyle?['width']) ??
            1,
        dashed: _lineDashed(_mapOf(item['lineStyle']), topLineStyle),
        symbols: _lineSymbolsFromItem(
          item,
          topSymbol: topSymbol,
          topSymbolSize: topSymbolSize,
        ),
      );
    }

    final xAxis = item['xAxis'];
    if (xAxis != null) {
      final value = _axisValue(coord.xAxis, xAxis, mk, dimensionX: true);
      if (value == null) {
        debugWarn(
          'markLine.data[$index].xAxis is not a valid value/category; skipped.',
          key: 'markLine.xAxis',
        );
        return null;
      }
      final label = <String, dynamic>{
        ...?topLabel,
        ...?_asMap(item['label']),
      };
      return _LineSpec(
        start: Offset(coord.xToPixel(value), coord.plotRect.top),
        end: Offset(coord.xToPixel(value), coord.plotRect.bottom),
        label: label,
        labelText: _lineLabelText(
          label,
          seriesName: mk?.context.model.name,
          name: _text(item['name']),
          value: value,
          precision: _precision(item['precision']) ?? 10,
          legacyLabel: item['label'] is String ? item['label'] as String : null,
        ),
        color: parseColor(_asMap(item['itemStyle'])?['color']) ??
            parseColor(_asMap(item['lineStyle'])?['color']) ??
            parseColor(topItemStyle?['color']) ??
            parseColor(topLineStyle?['color']),
        width: _asDouble(_asMap(item['lineStyle'])?['width']) ??
            _asDouble(topLineStyle?['width']) ??
            1,
        dashed: _lineDashed(_mapOf(item['lineStyle']), topLineStyle),
        symbols: _lineSymbolsFromItem(
          item,
          topSymbol: topSymbol,
          topSymbolSize: topSymbolSize,
        ),
      );
    }

    final coordValue = item['coord'];
    if (coordValue is List && coordValue.length >= 2) {
      final from = _coordPoint(coordValue[0], coord, mk);
      final to = _coordPoint(coordValue[1], coord, mk);
      if (from == null || to == null) {
        debugWarn(
          'markLine.data[$index].coord has an invalid endpoint; skipped.',
          key: 'markLine.coord',
        );
        return null;
      }
      final label = <String, dynamic>{
        ...?topLabel,
        ...?_asMap(item['label']),
      };
      return _LineSpec(
        start: from,
        end: to,
        label: label,
        labelText: _lineLabelText(
          label,
          seriesName: mk?.context.model.name,
          name: _text(item['name']),
          value: null,
          precision: _precision(item['precision']) ?? defaultPrecision,
          legacyLabel: item['label'] is String ? item['label'] as String : null,
        ),
        color: parseColor(_asMap(item['itemStyle'])?['color']) ??
            parseColor(_asMap(item['lineStyle'])?['color']) ??
            parseColor(topItemStyle?['color']) ??
            parseColor(topLineStyle?['color']),
        width: _asDouble(_asMap(item['lineStyle'])?['width']) ??
            _asDouble(topLineStyle?['width']) ??
            1,
        dashed: _lineDashed(_mapOf(item['lineStyle']), topLineStyle),
        symbols: _lineSymbolsFromItem(
          item,
          topSymbol: topSymbol,
          topSymbolSize: topSymbolSize,
        ),
      );
    }

    debugWarn(
      'markLine.data[$index] has no supported shape '
      '(type / yAxis / xAxis / coord); item skipped.',
      key: 'markLine.unsupported',
    );
    return null;
  }

  /// Parses one markLine endpoint; returns `null` when unparseable.
  static _Endpoint? _lineEndpoint(
    Object? raw,
    _MarkContext? mk,
    CartesainCoord coord,
    Rect chartRect, {
    required bool isStart,
    bool requireBothDimensions = false,
    int? index,
  }) {
    if (raw is! Map) return null;
    final item = Map<String, dynamic>.from(raw);
    final xPx = _pixelValue(item['x'], chartRect.width);
    final yPx = _pixelValue(item['y'], chartRect.height);

    final coordValue = item['coord'];
    if (coordValue is List && coordValue.length >= 2) {
      final point = _coordPoint(coordValue, coord, mk);
      if (point == null) return null;
      return _Endpoint(
        Offset(xPx ?? point.dx, yPx ?? point.dy),
        _asNum(coordValue[1]),
        symbol: _symbolName(item['symbol']),
        symbolSize: _lineSymbolSize(item['symbolSize']),
      );
    }

    final type = item['type'];
    num? xValue;
    num? yValue;
    num? labelValue;
    if (type is String && statisticTypes.contains(type)) {
      if (mk == null) return null;
      final index = _statisticIndex(mk, type);
      if (index == null) return null;
      final x = _xAt(mk, index);
      final y = _yAt(mk, index);
      if (x == null || y == null) return null;
      xValue = x;
      yValue = y;
      // Labels always use the original data value (ECharts markPoint's value does not settle the stack).
      labelValue = mk.values[index];
    } else {
      if (item['xAxis'] != null) {
        xValue = _axisValue(coord.xAxis, item['xAxis'], mk, dimensionX: true);
        if (xValue == null) return null;
      }
      if (item['yAxis'] != null) {
        yValue = _axisValue(coord.yAxis, item['yAxis'], mk, dimensionX: false);
        if (yValue == null) return null;
      }
      if (xValue == null && yValue == null && xPx == null && yPx == null) {
        return null;
      }
      if (requireBothDimensions) {
        final hasX = xPx != null || item['xAxis'] != null || xValue != null;
        final hasY = yPx != null || item['yAxis'] != null || yValue != null;
        if (!hasX || !hasY) {
          debugWarn(
            'markLine.data[$index] two-point endpoint needs both x and y '
            '(coord / xAxis+yAxis / x+y); endpoint skipped.',
            key: 'markLine.partialEndpoint',
          );
          return null;
        }
      }
      labelValue = yValue;
    }

    final dx = xPx ??
        (xValue == null
            ? (isStart ? coord.plotRect.left : coord.plotRect.right)
            : coord.xToPixel(xValue));
    final dy = yPx ??
        (yValue == null
            ? (isStart ? coord.plotRect.bottom : coord.plotRect.top)
            : coord.yToPixel(yValue));
    return _Endpoint(
      Offset(dx, dy),
      labelValue,
      symbol: _symbolName(item['symbol']),
      symbolSize: _lineSymbolSize(item['symbolSize']),
    );
  }

  /// Parses one markArea endpoint; missing dimensions fall to the plot area boundary by start / end.
  static _Endpoint? _areaEndpoint(
    Object? raw,
    _MarkContext mk, {
    required bool isStart,
  }) {
    if (raw is! Map) return null;
    final item = Map<String, dynamic>.from(raw);
    final coord = mk.coord;
    final chartRect = mk.context.chartRect;
    final xPx = _pixelValue(item['x'], chartRect.width);
    final yPx = _pixelValue(item['y'], chartRect.height);

    num? xValue;
    num? yValue;
    final coordValue = item['coord'];
    if (coordValue is List && coordValue.length >= 2) {
      xValue = _axisValue(coord.xAxis, coordValue[0], mk, dimensionX: true);
      yValue = _axisValue(coord.yAxis, coordValue[1], mk, dimensionX: false);
      // An explicitly given but unparseable component is a config error; `null` / short-array components are handled as default
      // boundaries (ECharts markArea's `retrieve(..., ±Infinity)`), so one endpoint missing a dimension does not make
      // the whole area disappear.
      if (coordValue[0] != null && xValue == null) return null;
      if (coordValue[1] != null && yValue == null) return null;
    } else {
      if (item['xAxis'] != null) {
        xValue = _axisValue(coord.xAxis, item['xAxis'], mk, dimensionX: true);
        if (xValue == null) return null;
      }
      if (item['yAxis'] != null) {
        yValue = _axisValue(coord.yAxis, item['yAxis'], mk, dimensionX: false);
        if (yValue == null) return null;
      }
      if (xValue == null && yValue == null && xPx == null && yPx == null) {
        return null;
      }
    }

    final dx = xPx ??
        (xValue == null
            ? (isStart ? coord.plotRect.left : coord.plotRect.right)
            : coord.xToPixel(xValue));
    final dy = yPx ??
        (yValue == null
            ? (isStart ? coord.plotRect.bottom : coord.plotRect.top)
            : coord.yToPixel(yValue));
    return _Endpoint(Offset(dx, dy), null);
  }

  /// Parses one markPoint data item; returns `null` when unparseable (already logged).
  static _PointSpec? _pointSpec(
    Object? raw,
    _MarkContext? mk,
    CartesainCoord coord, {
    required Map<String, dynamic>? topLabel,
    required Map<String, dynamic>? topItemStyle,
    required Object? topSymbol,
    required Object? topSymbolSize,
    required int index,
  }) {
    if (raw is! Map) {
      debugWarn(
        'markPoint.data[$index] is not an object; item skipped.',
        key: 'markPoint.itemShape',
      );
      return null;
    }
    final item = Map<String, dynamic>.from(raw);
    final label = <String, dynamic>{
      ...?topLabel,
      ...?_asMap(item['label']),
    };
    final itemStyle = <String, dynamic>{
      ...?topItemStyle,
      ...?_asMap(item['itemStyle']),
    };

    final coordValue = item['coord'];
    final xAxis = item['xAxis'];
    final yAxis = item['yAxis'];
    final type = item['type'];
    Offset? center;
    num? value;
    String? name;

    if (coordValue != null) {
      if (coordValue is! List || coordValue.length < 2) {
        debugWarn(
          'markPoint.data[$index].coord must be [x, y]; item skipped.',
          key: 'markPoint.coord',
        );
        return null;
      }
      final point = _coordPoint(coordValue, coord, mk);
      if (point == null) {
        debugWarn(
          'markPoint.data[$index].coord cannot be mapped; item skipped.',
          key: 'markPoint.coordMap',
        );
        return null;
      }
      center = point;
      value = _asNum(item['value']);
      name = _text(item['name']);
    } else if (xAxis != null || yAxis != null) {
      if (xAxis == null || yAxis == null) {
        debugWarn(
          'markPoint.data[$index] needs both xAxis and yAxis; item skipped.',
          key: 'markPoint.axes',
        );
        return null;
      }
      final x = _axisValue(coord.xAxis, xAxis, mk, dimensionX: true);
      final y = _axisValue(coord.yAxis, yAxis, mk, dimensionX: false);
      if (x == null || y == null) {
        debugWarn(
          'markPoint.data[$index] axis value is invalid; item skipped.',
          key: 'markPoint.axisValue',
        );
        return null;
      }
      center = coord.toPixel(x, y);
      value = _asNum(item['value']);
      name = _text(item['name']);
    } else if (type is String && statisticTypes.contains(type)) {
      if (mk == null) {
        debugWarn(
          'markPoint.data[$index].type "$type" needs a series context; skipped.',
          key: 'markPoint.statNoContext',
        );
        return null;
      }
      final valueDim = _text(item['valueDim']);
      // Only candlestick's valueDim (highest / lowest / open / close) needs a different statistic column;
      // other series keep the original stackedValues + axis-direction point taking, so horizontal bar /
      // stacked bar statistic rules are not changed.
      final candlestickDim =
          mk.context.model.type == 'candlestick' && valueDim != null;
      final dimValues =
          candlestickDim ? _valueDimValues(mk, valueDim) : mk.stackedValues;
      final dataIndex = _statisticIndex(mk, type, values: dimValues);
      if (dataIndex == null) {
        debugWarn(
          'markPoint.data[$index].type "$type" has no finite data; skipped.',
          key: 'markPoint.statEmpty',
        );
        return null;
      }
      final x = _xAt(mk, dataIndex);
      final y = candlestickDim
          ? dimValues[dataIndex]?.toDouble()
          : _yAt(mk, dataIndex);
      if (x == null || y == null) return null;
      center = mk.coord.toPixel(x, y);
      // Labels / tooltips use original values; candlestick valueDim uses the corresponding column.
      value = candlestickDim
          ? dimValues[dataIndex] ?? mk.values[dataIndex]
          : mk.values[dataIndex];
      name = _text(item['name']);
    } else {
      debugWarn(
        'markPoint.data[$index] has no supported position '
        '(coord / xAxis+yAxis / type); item skipped.',
        key: 'markPoint.unsupported',
      );
      return null;
    }

    // ECharts `MarkPointView.updateMarkerLayout` first calls
    // `seriesModel.getMarkerPosition`; bar series (`BaseBarSeries`) add `data.getLayout('offset') + data.getLayout('size') / 2` in the base axis
    // direction, i.e. they must land on **this series' own bar column center**, not the category band center. Statistic / xAxis+yAxis /
    // coord positioning all shift here; non-bar series (line / scatter / candlestick, etc.)
    // keep their original pixels unchanged.
    center = _barMarkerCenter(center, mk, coord);

    final symbol = _symbolName(item['symbol']) ?? _symbolName(topSymbol);
    final rawSize =
        item.containsKey('symbolSize') ? item['symbolSize'] : topSymbolSize;
    final size = _symbolSize(rawSize, symbol);
    final text = _pointLabelText(
      label,
      name: name,
      value: value,
      legacyLabel: item['label'] is String ? item['label'] as String : null,
    );
    return _PointSpec(
      center: center,
      symbol: symbol,
      size: size,
      text: text,
      label: label,
      fillColor: parseColor(itemStyle['color']),
      borderColor: parseColor(itemStyle['borderColor']),
      borderWidth: _asDouble(itemStyle['borderWidth']) ?? 0,
    );
  }

  /// A bar series markPoint's final pixel: add this series' column offset in the **base axis direction**.
  ///
  /// Vertical bars (x category) shift on x; horizontal bars (y category) shift on y. Non-bar series or
  /// cases where the category bandwidth / column width cannot be derived return unchanged. markLine does not pass through here: ECharts
  /// markLine uses `startingAtTick`, taking tick boundaries on category axes — different semantics.
  static Offset _barMarkerCenter(
    Offset center,
    _MarkContext? mk,
    CartesainCoord coord,
  ) {
    final offset = mk?.barCategoryOffset;
    if (offset == null || !offset.isFinite || offset == 0) return center;
    return BarGrid.isHorizontal(coord)
        ? center.translate(0, offset)
        : center.translate(offset, 0);
  }

  /// `valueDim` → statistic column. Candlestick supports open / close / lowest / highest;
  /// other series fall back to the main value (ECharts' valueDim semantics).
  static List<num?> _valueDimValues(_MarkContext mk, String? valueDim) {
    final model = mk.context.model;
    if (model.type == 'candlestick') {
      switch (valueDim) {
        case 'highest':
        case 'high':
          return model.highValues;
        case 'lowest':
        case 'low':
          return model.lowValues;
        case 'open':
          return model.componentValues(0);
        case 'close':
          return model.numericValues;
      }
    }
    return mk.stackedValues;
  }

  /// Computes statistics on the series' main value; which of x / y is the value axis is decided by [coord].  /// Computes statistics on the series' main value; which of x / y is the value axis is decided by [coord].
  static _AxisDim _statisticAxis(CartesainCoord coord) {
    if (coord.yAxis.type == AxisType.category) return _AxisDim.x;
    return _AxisDim.y;
  }

  static num? _statisticValue(
    _MarkContext mk,
    String type, {
    _AxisDim axis = _AxisDim.y,
  }) {
    final values = _statisticValues(mk, axis);
    final finite = <num>[
      for (final value in values)
        if (value != null && value.isFinite) value,
    ];
    if (finite.isEmpty) return null;
    switch (type) {
      case 'max':
        return finite.reduce(math.max);
      case 'min':
        return finite.reduce(math.min);
      case 'average':
        final sum = finite.fold<num>(0, (a, b) => a + b);
        return sum / finite.length;
    }
    return null;
  }

  /// The data item index for a statistic (`average` takes the point closest to the mean, same as ECharts).
  static int? _statisticIndex(
    _MarkContext mk,
    String type, {
    List<num?>? values,
  }) {
    final source = values ?? mk.stackedValues;
    final finite = <int>[
      for (var i = 0; i < source.length; i++)
        if (source[i] != null && source[i]!.isFinite) i,
    ];
    if (finite.isEmpty) return null;
    switch (type) {
      case 'max':
        var best = finite.first;
        for (final i in finite) {
          if (source[i]! > source[best]!) best = i;
        }
        return best;
      case 'min':
        var best = finite.first;
        for (final i in finite) {
          if (source[i]! < source[best]!) best = i;
        }
        return best;
      case 'average':
        final sum = finite.fold<num>(0, (a, i) => a + source[i]!);
        final mean = sum / finite.length;
        var best = finite.first;
        var bestDistance = (source[best]! - mean).abs();
        for (final i in finite.skip(1)) {
          final distance = (source[i]! - mean).abs();
          if (distance < bestDistance) {
            best = i;
            bestDistance = distance;
          }
        }
        return best;
    }
    return null;
  }

  /// A statistic value on some **axis dimension** (for configs like `xAxis: 'max'`).
  ///
  /// A category axis's value is just its index; a horizontal bar's x value axis takes the stacked main value; a dual-value-axis
  /// x takes the original `xValues`.
  static List<num?> _axisStatisticValues(
    _MarkContext mk, {
    required bool dimensionX,
  }) {
    final axis = dimensionX ? mk.coord.xAxis : mk.coord.yAxis;
    if (axis.type == AxisType.category) {
      return <num?>[for (var i = 0; i < mk.values.length; i++) i];
    }
    if (dimensionX) {
      if (mk.coord.yAxis.type == AxisType.category) return mk.stackedValues;
      return <num?>[for (final value in mk.context.model.xValues) value];
    }
    return mk.stackedValues;
  }

  /// The statistic's value list on the **value axis** (stacking rule).
  ///
  /// - y value axis: `stackedValues`;
  /// - x value axis with y a category axis (horizontal bar): `stackedValues` (the main value is the x value);
  /// - x category axis: indexes.
  static List<num?> _statisticValues(_MarkContext mk, _AxisDim axis) {
    if (axis == _AxisDim.y) return mk.stackedValues;
    if (mk.coord.xAxis.type == AxisType.category) {
      return <num?>[for (var i = 0; i < mk.values.length; i++) i];
    }
    if (mk.coord.yAxis.type == AxisType.category) return mk.stackedValues;
    return <num?>[for (final value in mk.context.model.xValues) value];
  }

  /// A data item's value on the "value axis": category axes return the index, value axes return the stacked value.
  static num? _xAt(_MarkContext mk, int index) {
    if (index < 0 || index >= mk.values.length) return null;
    if (mk.coord.xAxis.type == AxisType.category) return index;
    if (mk.coord.yAxis.type == AxisType.category) {
      return mk.stackedValues[index];
    }
    if (index >= mk.context.model.xValues.length) return null;
    return mk.context.model.xValues[index];
  }

  /// A data item's value in the y direction: with y a category axis, return the index, otherwise the stacked value.
  static num? _yAt(_MarkContext mk, int index) {
    if (index < 0 || index >= mk.values.length) return null;
    if (mk.coord.yAxis.type == AxisType.category) return index;
    return mk.stackedValues[index];
  }

  /// Axis value → number: supports statistic strings, category names, numbers / numeric strings.
  static num? _axisValue(
    AxisModel axis,
    Object? raw,
    _MarkContext? mk, {
    required bool dimensionX,
  }) {
    if (raw == null) return null;
    if (raw is num) return raw;
    if (raw is! String) return null;
    final text = raw.trim();
    if (text.isEmpty) return null;
    if (statisticTypes.contains(text)) {
      if (mk == null) return null;
      final values = _axisStatisticValues(mk, dimensionX: dimensionX);
      final finite = <num>[
        for (final value in values)
          if (value != null && value.isFinite) value,
      ];
      if (finite.isEmpty) return null;
      switch (text) {
        case 'max':
          return finite.reduce(math.max);
        case 'min':
          return finite.reduce(math.min);
        case 'average':
          return finite.fold<num>(0, (a, b) => a + b) / finite.length;
      }
      return null;
    }

    if (axis.type == AxisType.category) {
      final data = axis.data;
      if (data != null) {
        final numeric = num.tryParse(text);
        for (var i = 0; i < data.length; i++) {
          final candidate = data[i];
          if (candidate == null) continue;
          if (candidate.toString() == text) return i;
          if (numeric != null && candidate is num && candidate == numeric) {
            return i;
          }
        }
        // With an explicit category table, an unknown category name does not land on an arbitrary index: ECharts' 
        // OrdinalScale.parse returns NaN, so explicitly skip here.
        if (data.isNotEmpty) return null;
      }
      final numeric = num.tryParse(text);
      if (numeric != null && numeric.isFinite) return numeric;
      return null;
    }

    final numeric = num.tryParse(text);
    if (numeric != null && numeric.isFinite) return numeric;
    if (axis.type == AxisType.time) {
      debugWarn(
        'mark value "$text" on a time axis must be a numeric timestamp; '
        'value skipped.',
        key: 'mark.timeString',
      );
    }
    return null;
  }

  /// `coord: [x, y]` → pixels; components support category names and statistic strings.
  static Offset? _coordPoint(
    Object? raw,
    CartesainCoord coord,
    _MarkContext? mk,
  ) {
    if (raw is! List || raw.length < 2) return null;
    final x = _axisValue(coord.xAxis, raw[0], mk, dimensionX: true);
    final y = _axisValue(coord.yAxis, raw[1], mk, dimensionX: false);
    if (x == null || y == null) return null;
    return coord.toPixel(x, y);
  }

  /// Number / percentage string → pixels; illegal input returns `null`.
  static double? _pixelValue(Object? raw, double extent) {
    if (raw is num) {
      final number = raw.toDouble();
      return number.isFinite ? number : null;
    }
    if (raw is String) {
      final text = raw.trim();
      if (text.endsWith('%')) {
        final percent = double.tryParse(text.substring(0, text.length - 1));
        if (percent == null || !percent.isFinite) return null;
        return percent / 100 * extent;
      }
      final number = double.tryParse(text);
      return number != null && number.isFinite ? number : null;
    }
    return null;
  }

  /// markLine labels: per-item formatter / string > number > name.
  static String _lineLabelText(
    Map<String, dynamic> label, {
    required String? seriesName,
    required String? name,
    required num? value,
    required int precision,
    required String? legacyLabel,
  }) {
    if (legacyLabel != null) return legacyLabel;
    final formatter = label['formatter'];
    if (formatter is String && formatter.isNotEmpty) {
      return SeriesLabel.format(
        formatter,
        seriesName: seriesName,
        name: name,
        value: value == null ? null : _round(value, precision),
      );
    }
    if (value != null) return _formatRounded(value, precision);
    return name ?? '';
  }

  /// markPoint labels: per-item formatter > string > number > name.
  static String _pointLabelText(
    Map<String, dynamic> label, {
    required String? name,
    required num? value,
    required String? legacyLabel,
  }) {
    if (legacyLabel != null) return legacyLabel;
    final formatter = label['formatter'];
    if (formatter is String && formatter.isNotEmpty) {
      return SeriesLabel.format(
        formatter,
        name: name,
        value: value,
      );
    }
    if (value != null) return SeriesLabel.formatNumber(value);
    return name ?? '';
  }

  /// Merges the two endpoints' configs of a two-point markLine (the latter overrides the former, matching ECharts
  /// `merge(line, from); merge(line, to)` order).
  static _MergedConfig _mergeItemConfigs(
    List<Object?> endpoints, {
    required Map<String, dynamic>? topLabel,
  }) {
    final label = <String, dynamic>{...?topLabel};
    final itemStyle = <String, dynamic>{};
    final lineStyle = <String, dynamic>{};
    String? name;
    String? legacyLabel;
    for (final endpoint in endpoints) {
      if (endpoint is! Map) continue;
      final item = Map<String, dynamic>.from(endpoint);
      label.addAll(_asMap(item['label']) ?? const <String, dynamic>{});
      itemStyle.addAll(_asMap(item['itemStyle']) ?? const <String, dynamic>{});
      lineStyle.addAll(_asMap(item['lineStyle']) ?? const <String, dynamic>{});
      final itemName = _text(item['name']);
      if (itemName != null && itemName.isNotEmpty) name = itemName;
      if (item['label'] is String) legacyLabel = item['label'] as String;
    }
    return _MergedConfig(
      label: label,
      itemStyle: itemStyle,
      lineStyle: lineStyle,
      name: name,
      legacyLabel: legacyLabel,
    );
  }

  /// markLine endpoint symbol list: item level overrides top-level; unconfigured draws nothing.
  static List<_LineSymbol> _lineSymbols(
    _Endpoint from,
    _Endpoint to, {
    required Object? topSymbol,
    required Object? topSymbolSize,
  }) {
    final symbols = <_LineSymbol>[];
    final fromSymbol = from.symbol ?? _symbolForEnd(topSymbol, 0);
    final toSymbol = to.symbol ?? _symbolForEnd(topSymbol, 1);
    if (fromSymbol != null) {
      symbols.add(_LineSymbol(
        fromSymbol,
        from.symbolSize ??
            _lineSymbolSize(topSymbolSize) ??
            const Size.square(8),
        0,
      ));
    }
    if (toSymbol != null) {
      symbols.add(_LineSymbol(
        toSymbol,
        to.symbolSize ?? _lineSymbolSize(topSymbolSize) ?? const Size.square(8),
        1,
      ));
    }
    return symbols;
  }

  /// A single-point markLine's `symbol` / `symbolSize`: a single value applies to both ends.
  static List<_LineSymbol> _lineSymbolsFromItem(
    Map<String, dynamic> item, {
    required Object? topSymbol,
    required Object? topSymbolSize,
  }) {
    final symbol = _symbolName(item['symbol']);
    final rawSymbol = item.containsKey('symbol') ? item['symbol'] : topSymbol;
    final rawSize =
        item.containsKey('symbolSize') ? item['symbolSize'] : topSymbolSize;
    final fromSymbol = symbol ?? _symbolForEnd(rawSymbol, 0);
    final toSymbol = symbol ?? _symbolForEnd(rawSymbol, 1);
    final symbols = <_LineSymbol>[];
    if (fromSymbol != null) {
      symbols.add(_LineSymbol(
        fromSymbol,
        _lineSymbolSize(rawSize) ?? const Size.square(8),
        0,
      ));
    }
    if (toSymbol != null) {
      symbols.add(_LineSymbol(
        toSymbol,
        _lineSymbolSize(rawSize) ?? const Size.square(8),
        1,
      ));
    }
    return symbols;
  }

  /// Top-level `markLine.symbol`: a string applies to both ends, an array is taken by [end].
  static String? _symbolForEnd(Object? raw, int end) {
    if (raw is String) return raw.trim().isEmpty ? null : raw;
    if (raw is List && raw.length > end) {
      final value = raw[end];
      return value is String ? value : null;
    }
    if (raw != null && raw is! String && raw is! List) {
      debugWarn(
        'markLine.symbol must be a string or [from, to] strings; '
        'the value is ignored.',
        key: 'markLine.symbolShape',
      );
    }
    return null;
  }

  /// Top-level / single-point `markLine.symbolSize`: a number applies to both ends, an array is `[w, h]`.
  ///
  /// ECharts `MarkLineView` reads itemModel's `symbolSize` and hands it to
  /// `createSymbol`; the default `[8, 16]` is therefore each endpoint's **width and height**, not
  /// "start 8, end 16". An arrow's visible width is `4 / 3 * w`, a circle takes
  /// `min(w, h)` as its diameter.
  static Size? _lineSymbolSize(Object? raw) {
    if (raw is num && raw.isFinite && raw > 0) {
      return Size.square(raw.toDouble());
    }
    if (raw is String) {
      final number = double.tryParse(raw.trim());
      if (number != null && number.isFinite && number > 0) {
        return Size.square(number);
      }
    }
    if (raw is List && raw.isNotEmpty) {
      final width = _asDouble(raw[0]);
      if (width == null || !width.isFinite || width <= 0) return null;
      final height = raw.length > 1 ? _asDouble(raw[1]) : width;
      if (height == null || !height.isFinite || height <= 0) return null;
      return Size(width, height);
    }
    return null;
  }

  /// Rotates a path around [center] (markLine's arrow endpoint follows the segment direction).
  static Path _rotatePath(Path path, Offset center, double angle) {
    // ECharts / zrender positive angles are counterclockwise; Flutter's Matrix4.rotateZ on a
    // y-downward canvas has positive angles clockwise, so the sign must be negated here.
    final matrix = Matrix4.identity()
      ..translate(center.dx, center.dy)
      ..rotateZ(-angle)
      ..translate(-center.dx, -center.dy);
    return path.transform(matrix.storage);
  }

  /// Label geometry: same as ECharts `chart/helper/Line.ts#beforeUpdate`.
  ///
  /// - `start` / `end` move outward along the segment by `distance[0]`, and on slanted lines also shift along the normal by
  ///   `distance[1]` (ECharts' `label.distance: [along, perpendicular]`);
  /// - `middle` lands above the segment midpoint by `distance[1]`;
  /// - text alignment is decided by whether direction components exceed 0.8, matching ECharts' threshold.
  static void _addLineLabel({
    required GroupElement group,
    required Offset start,
    required Offset end,
    required String text,
    required Map<String, dynamic> label,
    required TextStyle style,
    required TextMeasurer measurer,
    required Rect plotRect,
    required Color hostColor,
    required bool isDark,
  }) {
    final dx = end.dx - start.dx;
    final dy = end.dy - start.dy;
    final length = math.sqrt(dx * dx + dy * dy);
    if (length <= 0 || !length.isFinite) return;
    final ux = dx / length;
    final uy = dy / length;
    // markLine labels attach to the line: an explicit color wins first, 'inherit' follows the line color,
    // default outside uses #333 / #ccc.
    final labelStyle = SeriesLabel.resolveLabelStyle(
      label: label,
      position: 'right',
      style: _labelStyle(label, style),
      hostColor: hostColor,
      isDark: isDark,
    );

    final distance = label['distance'];
    var along = 5.0;
    var perpendicular = 5.0;
    if (distance is num && distance.isFinite) {
      along = distance.toDouble();
      perpendicular = along;
    } else if (distance is List && distance.isNotEmpty) {
      along = _asDouble(distance[0]) ?? 5;
      perpendicular =
          distance.length > 1 ? (_asDouble(distance[1]) ?? along) : along;
    }

    final position = _text(label['position']) ?? 'end';
    final mid = Offset(
      (start.dx + end.dx) / 2,
      (start.dy + end.dy) / 2,
    );
    switch (position) {
      case 'start':
        _addLineText(
          group: group,
          text: text,
          anchor: Offset(start.dx - ux * along, start.dy - uy * along),
          // ECharts start: textAlign right / left, verticalAlign bottom / top.
          alignX: ux > 0.8 ? -1 : (ux < -0.8 ? 1 : 0),
          alignY: uy > 0.8 ? -1 : (uy < -0.8 ? 1 : 0),
          style: labelStyle,
          measurer: measurer,
          plotRect: plotRect,
        );
        break;
      case 'middle':
        final element = _addLineText(
          group: group,
          text: text,
          anchor: Offset(mid.dx, mid.dy - perpendicular),
          alignX: 0,
          alignY: -1,
          style: labelStyle,
          measurer: measurer,
          plotRect: plotRect,
        );
        var rotation = -math.atan2(dy, dx);
        if (end.dx < start.dx) rotation = math.pi + rotation;
        _rotateElement(element, rotation);
        break;
      default:
        _addLineText(
          group: group,
          text: text,
          anchor: Offset(end.dx + ux * along, end.dy + uy * along),
          // ECharts end: textAlign left / right, verticalAlign top / bottom.
          alignX: ux > 0.8 ? 1 : (ux < -0.8 ? -1 : 0),
          alignY: uy > 0.8 ? 1 : (uy < -0.8 ? -1 : 0),
          style: labelStyle,
          measurer: measurer,
          plotRect: plotRect,
        );
    }
  }

  /// Places text directly by ECharts' align / verticalAlign semantics.
  ///
  /// [alignX]: `1` left-aligned (text extends right from the anchor), `-1` right-aligned, `0` centered;
  /// [alignY]: `1` top-aligned (text extends down from the anchor), `-1` bottom-aligned, `0` centered.
  static TextElement _addLineText({
    required GroupElement group,
    required String text,
    required Offset anchor,
    required int alignX,
    required int alignY,
    required TextStyle style,
    required TextMeasurer measurer,
    required Rect plotRect,
  }) {
    final spec = TextSpec(text: text, style: style);
    final size = measurer.measure(spec);
    final left = switch (alignX) {
      1 => anchor.dx,
      -1 => anchor.dx - size.width,
      _ => anchor.dx - size.width / 2,
    };
    final top = switch (alignY) {
      1 => anchor.dy,
      -1 => anchor.dy - size.height,
      _ => anchor.dy - size.height / 2,
    };
    final element = TextElement(
      measurer: measurer,
      spec: spec,
      offset: Offset(left, top),
    );
    _clampLabelToPlot(element, plotRect);
    group.add(element);
    return element;
  }

  /// Rotates around the text center (markLine `middle` labels rotate along the segment direction).
  static void _rotateElement(TextElement element, double angle) {
    if (!angle.isFinite || angle.abs() < 1e-9) return;
    final center = element.boundingRect.center;
    // Same as _rotatePath: zrender positive angles are counterclockwise, Flutter rotateZ positive angles are clockwise.
    element.transform = Matrix4.identity()
      ..translate(center.dx, center.dy)
      ..rotateZ(-angle)
      ..translate(-center.dx, -center.dy);
  }

  /// Clamps the label back into `plotRect`: the series layer uniformly clips to the plot area, so ECharts' start / end labels drawn outside the grid
  /// would be clipped here; after clamping, at least the text stays visible.
  static void _clampLabelToPlot(TextElement element, Rect plot) {
    if (plot.isEmpty || !plot.isFinite) return;
    var dx = 0.0;
    var dy = 0.0;
    var bounds = element.boundingRect;
    if (bounds.right > plot.right) dx = plot.right - bounds.right;
    if (bounds.left + dx < plot.left) dx = plot.left - bounds.left;
    bounds = bounds.shift(Offset(dx, 0));
    if (bounds.bottom > plot.bottom) dy = plot.bottom - bounds.bottom;
    if (bounds.top + dy < plot.top) dy = plot.top - bounds.top;
    if (dx != 0 || dy != 0) {
      element.offset = element.offset + Offset(dx, dy);
    }
  }

  static TextStyle _labelStyle(Map<String, dynamic> label, TextStyle base) {
    return base.copyWith(
      color: parseColor(label['color']),
      fontSize: _asDouble(label['fontSize']),
    );
  }

  static int? _endpointPrecision(List<Object?> endpoints) {
    for (final endpoint in endpoints) {
      final map = _asMap(endpoint);
      if (map == null) continue;
      final precision = _precision(map['precision']);
      if (precision != null) return precision;
    }
    return null;
  }

  static int? _precision(Object? raw) {
    final value = _asNum(raw);
    if (value == null) return null;
    return value.toInt().clamp(0, 20);
  }

  static double _round(num value, int precision) {
    if (!value.isFinite) return value.toDouble();
    return double.parse(value.toStringAsFixed(precision));
  }

  static String _formatRounded(num value, int precision) =>
      SeriesLabel.formatNumber(_round(value, precision));

  static Size _symbolSize(Object? raw, String? symbol) {
    if (raw is num && raw.isFinite && raw > 0) {
      return Size.square(raw.toDouble());
    }
    if (raw is String) {
      final number = double.tryParse(raw.trim());
      if (number != null && number.isFinite && number > 0) {
        return Size.square(number);
      }
    }
    if (raw is List && raw.isNotEmpty) {
      final width = _asDouble(raw[0]);
      if (width != null && width.isFinite && width > 0) {
        final height = raw.length > 1 ? _asDouble(raw[1]) : width;
        if (height != null && height.isFinite && height > 0) {
          return Size(width, height);
        }
      }
    }
    // An explicit symbol uses ECharts' default 50; without a configured symbol, keep the existing r=4 circle.
    return Size.square(symbol == null ? pointRadius * 2 : 50);
  }

  /// Drops decorative marks one leaf at a time to the blur opacity (without changing composition via group opacity).
  static void applyBlur(Element root, double opacity) {
    if (root.children.isEmpty) {
      root.opacity = opacity;
      return;
    }
    for (final child in root.children) {
      applyBlur(child, opacity);
    }
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static String? _symbolName(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    return text.isEmpty ? null : text;
  }

  static String? _text(Object? value) {
    if (value is String) {
      final text = value.trim();
      return text.isEmpty ? null : text;
    }
    if (value == null) return null;
    return value.toString();
  }

  static String? _firstText(List<Object?> values) {
    for (final value in values) {
      final text = _text(value);
      if (text != null) return text;
    }
    return null;
  }

  static num? _asNum(Object? value) {
    if (value is num && value.isFinite) return value;
    if (value is String) {
      final number = num.tryParse(value.trim());
      if (number != null && number.isFinite) return number;
    }
    return null;
  }

  static double? _asDouble(Object? value) => _asNum(value)?.toDouble();
}

/// The context for mark parsing: series model + coordinates + canvas rectangle.
/// The axis dimension (x / y) where mark statistics live, distinct from [AxisType]'s axis type.
enum _AxisDim { x, y }

class _MarkContext {
  _MarkContext({required this.context, required this.coord});

  final SeriesContext context;
  final CartesainCoord coord;

  /// Original main values (the "real data" rule for labels / colors, etc.).
  late final List<num?> values = context.model.numericValues;

  /// Stacked main values (the statistic rule, matching ECharts `getStackedDimension`).
  ///
  /// `stackBase` is injected by `ChartBuilder`; a horizontal bar's "main value" is the x value, so
  /// horizontal bar statistics likewise land on this list.
  late final List<num?> stackedValues = _stackValues();

  /// A bar series' column-center offset within the category band (px); non-bar series / no category band → `null`.
  ///
  /// Same source as the renderer: `bar` uses [BarGrid.barTypes] + the default `barGap`,
  /// `pictorialBar` uses [BarGrid.pictorialBarTypes] + `'-100%'`; column layout comes from
  /// [BarGrid.columnLayout], i.e. ECharts `BaseBarSeries.getMarkerPosition`'s
  /// `offset + size / 2`. markPoint lands on **this series' bar column center**, not the category band center.
  late final double? barCategoryOffset = _barCategoryOffset();

  double? _barCategoryOffset() {
    final Set<String> seriesTypes;
    final double gapDefault;
    if (context.model.type == 'bar') {
      seriesTypes = BarGrid.barTypes;
      gapDefault = BarGrid.defaultBarGapRatio;
    } else if (context.model.type == 'pictorialBar') {
      seriesTypes = BarGrid.pictorialBarTypes;
      gapDefault = BarGrid.defaultPictorialBarGapRatio;
    } else {
      return null;
    }
    final horizontal = BarGrid.isHorizontal(coord);
    final bandWidth = BarGrid.bandWidth(
      context,
      coord,
      horizontal,
      seriesTypes: seriesTypes,
    );
    if (bandWidth == null || bandWidth <= 0) return null;
    final column = BarGrid.columnLayout(
      context,
      bandWidth,
      horizontal,
      seriesTypes: seriesTypes,
      gapDefault: gapDefault,
    );
    final offset = column.centerOffset;
    return offset.isFinite ? offset : null;
  }

  List<num?> _stackValues() {
    final base = context.stackBase;
    return <num?>[
      for (var i = 0; i < values.length; i++)
        if (values[i] == null)
          null
        else if (i < base.length && base[i] != null)
          values[i]! + base[i]!
        else
          values[i],
    ];
  }
}

/// One parsed endpoint: pixels + an optional label value.
class _Endpoint {
  const _Endpoint(
    this.point,
    this.value, {
    this.symbol,
    this.symbolSize,
  });

  final Offset point;
  final num? value;
  final String? symbol;
  final Size? symbolSize;
}

/// One parsed markLine.
/// markLine defaults to dashed (ECharts `MarkLineModel.defaultOption.lineStyle.type`),
/// drawing solid only with an explicit `solid`.
bool _lineDashed(
  Map<String, dynamic>? itemStyle,
  Map<String, dynamic>? topLineStyle,
) {
  final type = itemStyle?['type'] ?? topLineStyle?['type'] ?? 'dashed';
  return type != 'solid';
}

/// markArea `itemStyle.borderType` → dash rhythm (zrender `normalizeLineDash`).
List<double>? _borderDashPattern(Object? type, double width) {
  if (!(width > 0)) return null;
  if (type is num) {
    return type.isFinite && type > 0 ? <double>[type.toDouble()] : null;
  }
  if (type is List) {
    final values = <double>[
      for (final item in type)
        if (item is num && item.isFinite && item > 0) item.toDouble(),
    ];
    return values.isEmpty ? null : values;
  }
  if (type is! String) return null;
  switch (type) {
    case 'dashed':
      return <double>[4 * width, 2 * width];
    case 'dotted':
      return <double>[width];
    case 'solid':
      return null;
  }
  return null;
}

Map<String, dynamic>? _mapOf(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : null;

/// An arbitrary-direction segment's dash approximation: 4×lineWidth solid / 2×lineWidth gap.
Path _dashedSegment(
  Offset from,
  Offset to, {
  required double width,
}) {
  final path = Path();
  final dx = to.dx - from.dx;
  final dy = to.dy - from.dy;
  final length = math.sqrt(dx * dx + dy * dy);
  if (!(width > 0) || !length.isFinite || length <= 0) return path;
  final dash = 4 * width;
  final gap = 2 * width;
  final ux = dx / length;
  final uy = dy / length;
  var position = 0.0;
  var lastEnd = 0.0;
  while (position < length) {
    final end = math.min(position + dash, length);
    path
      ..moveTo(from.dx + ux * position, from.dy + uy * position)
      ..lineTo(from.dx + ux * end, from.dy + uy * end);
    lastEnd = end;
    position += dash + gap;
  }
  // If the last segment stops inside a gap, extend it to the endpoint so the path bounding box matches the solid line's endpoints;
  // visually it just fills in a trailing gap shorter than 4px.
  if (lastEnd < length - 0.01) {
    path.moveTo(to.dx, to.dy);
  }
  return path;
}

class _LineSpec {
  const _LineSpec({
    required this.start,
    required this.end,
    required this.label,
    required this.labelText,
    required this.color,
    required this.width,
    required this.dashed,
    required this.symbols,
  });

  final Offset start;
  final Offset end;
  final Map<String, dynamic> label;
  final String labelText;
  final Color? color;
  final double width;
  final bool dashed;

  /// Explicit `symbol` at both ends (`none` means draw nothing); default is an empty table (no endpoint symbols).
  final List<_LineSymbol> symbols;
}

/// One markLine endpoint's symbol config.
class _LineSymbol {
  const _LineSymbol(this.type, this.size, this.end);

  final String type;
  final Size size;

  /// `0` = start, `1` = end.
  final int end;
}

/// One parsed markPoint.
class _PointSpec {
  const _PointSpec({
    required this.center,
    required this.symbol,
    required this.size,
    required this.text,
    required this.label,
    required this.fillColor,
    required this.borderColor,
    required this.borderWidth,
  });

  final Offset center;
  final String? symbol;
  final Size size;
  final String text;
  final Map<String, dynamic> label;
  final Color? fillColor;
  final Color? borderColor;
  final double borderWidth;
}

/// The merged config of a two-point markLine.
class _MergedConfig {
  const _MergedConfig({
    required this.label,
    required this.itemStyle,
    required this.lineStyle,
    required this.name,
    required this.legacyLabel,
  });

  final Map<String, dynamic> label;
  final Map<String, dynamic> itemStyle;
  final Map<String, dynamic> lineStyle;
  final String? name;
  final String? legacyLabel;
}

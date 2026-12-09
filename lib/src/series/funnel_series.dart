import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Paint, PaintingStyle, Path, Rect;

import 'package:flutter/painting.dart' show TextStyle;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../theme/theme_model.dart' show parseColor;
import 'series_label.dart';
import 'visual_map_color.dart';

/// The `funnel` series renderer: layer-by-layer trapezoids (funnel).
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/funnel/FunnelSeries.ts#defaultOption` (`minSize: '0%'`, `maxSize: '100%'`, `sort: 'descending'`, `gap: 0`, `funnelAlign: 'center'`, `left/right/top/bottom = 80/80/60/65`)
/// - `src/chart/funnel/funnelLayout.ts` (widths linearly mapped by **value** to `[minSize, maxSize]`, layer heights split evenly, the end closed with a 0 value)
///
/// **Invariants**
/// - Vertical funnel: `viewRect` = the canvas inset by `left/top/right/bottom` (defaults 80/60/80/65 px, `'x%'` supported); layer height = `(viewHeight - gap * (n - 1)) / n`.
/// - Each layer's top edge width = `linearMap(value, [min, max], [minSize, maxSize])`, bottom edge width = the next layer's top edge width (the last layer closes at 0 → `minSize`). So with values in descending order, widths shrink layer by layer, matching the `sort: 'descending'` default.
/// - `value` supports `num` and `{value, name}`; non-finite / missing values are treated as 0 and keep their layer placeholder (matching ECharts `value || 0`), so no NaN trapezoid appears.
/// - `gap` is the layer spacing (px, may be 0); `minSize` / `maxSize` support `'x%'` (base is viewRect width) and px.
/// - Layer colors take the palette by `dataIndex` (ECharts funnel defaults to `colorBy: 'data'`), with data item `itemStyle.color` winning.
/// - Empty data / a degenerate `viewRect` returns an empty group without throwing.
///
/// **Known deviations**
/// - Labels support the ECharts default `position: 'outer'` + leader lines (`labelLine`) and the inside set (`inner` / `inside` / `center` / `insideLeft` / `insideRight`); `label.formatter` supports `{b}` / `{c}` / `{a}` templates.
/// - Inside labels only implement automatic contrast colors (light theme); zrender's text stroke (`getInsideTextStroke`) and outside labels' white text stroke are unimplemented.
/// - Dark theme inside labels reuse the global text color `#CBCBCE` (aligned with the current ECharts state) instead of deriving contrast from the fill color.
/// - Only vertical `orient` (default) is supported; `orient: 'horizontal'` and `itemStyle.height` overrides are unsupported; `funnelAlign` supports `center` / `left` / `right` (only affects the layer's left boundary, not layer width).
class FunnelSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const FunnelSeriesRenderer();

  /// The ECharts funnel default left inset (px).
  static const double defaultLeft = 80;

  /// The ECharts funnel default top inset (px).
  static const double defaultTop = 60;

  /// The ECharts funnel default right inset (px).
  static const double defaultRight = 80;

  /// The ECharts funnel default bottom inset (px).
  static const double defaultBottom = 65;

  /// The default sort: descending by value.
  static const String defaultSort = 'descending';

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

    final viewRect = _viewRect(context, chart);
    if (viewRect.width <= 0 || viewRect.height <= 0) return group;

    final items = _items(context.model);
    if (items.isEmpty) return group;
    var sum = 0.0;
    for (final item in items) {
      sum += item.value;
    }

    final indices = _sortedIndices(items, context.model.raw['sort']);
    final gap = _asDouble(context.model.raw['gap']) ?? 0;
    final count = indices.length;
    final viewSize = viewRect.height;
    var itemSize = (viewSize - gap * (count - 1)) / count;
    if (!itemSize.isFinite || itemSize <= 0) return group;

    final sizeExtent = _sizeExtent(context, viewRect.width);
    final valueExtent = _valueExtent(items, context.model.raw);
    final align = _align(context.model.raw['funnelAlign']);

    final label = _asMap(context.model.raw['label']);
    final showLabel = label?['show'] != false;
    final labelStyle = _labelStyle(context);
    final formatter = label?['formatter'];
    final insideLabel = _insideLabelPosition(label?['position']);
    final showLabelLine =
        _asMap(context.model.raw['labelLine'])?['show'] != false;
    final labelLineLength =
        _asDouble(_asMap(context.model.raw['labelLine'])?['length']) ?? 20;
    final config = context.emphasis?.config;
    final progress = context.emphasis?.t ?? 0;
    final itemStyle = _asMap(context.model.raw['itemStyle']);
    final baseBorderColor = parseColor(itemStyle?['borderColor']);
    final baseBorderWidth = _asDouble(itemStyle?['borderWidth']) ?? 1;
    final visual = SeriesVisualMap.parse(context);

    var y = viewRect.top;
    for (var i = 0; i < count; i++) {
      final item = items[indices[i]];
      final next = i + 1 < count ? items[indices[i + 1]] : null;
      final height = itemSize;

      // ECharts' interface width takes "the adjacent data item's value": in descending order this item is above and the next below; in ascending order it is reversed (the top narrow edge is 0, the bottom wide edge is the maximum). A unified formula would draw an ascending funnel as an inverted trapezoid misaligned by one layer each.
      final ascending = context.model.raw['sort'] == 'ascending';
      final double topWidth;
      final double bottomWidth;
      if (ascending) {
        topWidth = _widthFor(
          i == 0 ? 0 : items[indices[i - 1]].value,
          valueExtent,
          sizeExtent,
        );
        bottomWidth = _widthFor(item.value, valueExtent, sizeExtent);
      } else {
        topWidth = _widthFor(item.value, valueExtent, sizeExtent);
        bottomWidth = _widthFor(
          next?.value ?? 0,
          valueExtent,
          sizeExtent,
        );
      }
      final topLeft = _leftFor(viewRect, topWidth, align);
      final bottomLeft = _leftFor(viewRect, bottomWidth, align);

      final path = Path()
        ..moveTo(topLeft, y)
        ..lineTo(topLeft + topWidth, y)
        ..lineTo(bottomLeft + bottomWidth, y + height)
        ..lineTo(bottomLeft, y + height)
        ..close();

      final state = context.emphasisStateFor(item.dataIndex);
      final emph = state == EmphasisState.emphasis ? config : null;
      final visualColor = visual?.colorAtDataIndex(context, item.dataIndex);
      final color = visualColor?.color ?? _colorFor(context, item.dataIndex);
      final drawColor = emph == null ? color : emph.fillAt(color, progress);
      // ECharts `FunnelView` only consumes primitive styles (including visualMap color); opacity still comes from itemStyle.opacity, so `outOfRange` only makes the fill transparent (borders kept).
      final opacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(1, progress) ?? 1.0)
          : (emph?.opacityAt(1, progress) ?? 1.0);
      final targetBorderColor = emph?.borderColor ?? baseBorderColor;
      final effectiveBaseWidth = emph?.borderColor != null
          ? math.max(baseBorderWidth, 1.0)
          : baseBorderWidth;
      final strokeWidth = targetBorderColor == null
          ? 0.0
          : (emph == null
              ? effectiveBaseWidth
              : emph.borderWidthAt(effectiveBaseWidth, progress));
      final drawBorderColor = targetBorderColor == null
          ? null
          : Color.lerp(
              baseBorderColor ?? const Color(0x00000000),
              targetBorderColor,
              progress,
            );
      final stroke = drawBorderColor == null || strokeWidth <= 0
          ? null
          : (Paint()
            ..color = drawBorderColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth);
      final center = Offset(
        (topLeft + topLeft + topWidth + bottomLeft + bottomLeft + bottomWidth) /
            4,
        y + height / 2,
      );
      // Left / right waist midpoints: the ECharts funnelLayout insideLeft / insideRight anchors.
      final leftMidX = (topLeft + bottomLeft) / 2;
      final rightMidX = (topLeft + topWidth + bottomLeft + bottomWidth) / 2;
      group.add(
        PathElement(
          id: seriesItemId(context.seriesIndex, item.dataIndex),
          path: path,
          fill: Paint()
            ..color = drawColor
            ..style = PaintingStyle.fill,
          stroke: stroke,
          strokeWidth: strokeWidth,
        )..opacity = opacity,
      );
      // Only real positive values register interaction points: null / '-' / non-finite / <= 0 layers are still drawn in place with their original geometry (layout unchanged), but should not produce hoverable data points.
      if (item.interactive) {
        _registerPoint(
          context,
          item: item,
          pixel: center,
          percent: sum > 0 && sum.isFinite ? item.value / sum * 100 : null,
          color: color,
        );
      }

      if (showLabel) {
        final text = _labelText(
          context.model,
          item: item,
          formatter: formatter is String ? formatter : null,
        );
        // Outside labels: the leader line runs from the right waist midpoint to outside the viewRect, then the text lines up to the right.
        // Inside-set anchors follow ECharts funnelLayout: insideLeft / insideRight land on the left / right waist midpoints, inner / inside / center land on the trapezoid center.
        final anchor = switch (insideLabel) {
          'insideLeft' => Offset(leftMidX, center.dy),
          'insideRight' => Offset(rightMidX, center.dy),
          'center' => center,
          _ => Offset(rightMidX + labelLineLength, center.dy),
        };
        if (insideLabel == null && showLabelLine) {
          group.add(PathElement(
            path: Path()
              ..moveTo(rightMidX, center.dy)
              ..lineTo(anchor.dx, anchor.dy),
            strokeWidth: 1,
            stroke: Paint()
              ..color = drawColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1,
          )
            ..id = seriesItemId(context.seriesIndex, item.dataIndex)
            ..opacity = opacity);
        }
        group.add(SeriesLabel.buildWithRich(
          label: label,
          text: text,
          anchor: anchor,
          position: insideLabel ?? 'right',
          style: labelStyle,
          measurer: context.measurer,
          // funnel labels are standalone text: light-theme inside uses contrast against the layer color, dark theme reuses the theme global text color (#CBCBCE) without attached contrast.
          hostColor: color,
          isDark: context.theme.isDark,
          standalone: true,
          inheritPolicy: LabelInheritPolicy.outsideHost,
        )
          ..id = seriesItemId(context.seriesIndex, item.dataIndex)
          ..opacity = opacity);
      }

      y += height + gap;
    }
    return group;
  }

  /// ECharts `funnelLayout`'s inside set: `inner` / `inside` / `center` / `insideLeft` / `insideRight`.
  ///
  /// Returns the normalized label position; `inner` / `inside` / `center` unify to `center` (aligned with ECharts' trapezoid center anchor), insideLeft / insideRight keep their left/right waist anchor semantics. Other values (default `outer` / `outside` etc.) return `null` and take the outside leader line.
  static String? _insideLabelPosition(Object? position) {
    if (position is! String) return null;
    return switch (position.trim().toLowerCase()) {
      'inner' || 'inside' || 'center' => 'center',
      'insideleft' => 'insideLeft',
      'insideright' => 'insideRight',
      _ => null,
    };
  }

  /// Registers one layer's interaction point: the anchor is the trapezoid center, and `percent` is the percentage of all layers' values.
  static void _registerPoint(
    SeriesContext context, {
    required _FunnelItem item,
    required Offset pixel,
    required double? percent,
    required Color color,
  }) {
    final collector = context.collector;
    if (collector == null) return;
    if (!pixel.dx.isFinite || !pixel.dy.isFinite) return;
    collector.add(SeriesPoint(
      seriesIndex: context.seriesIndex,
      dataIndex: item.dataIndex,
      seriesType: context.model.type,
      seriesName: context.model.name ?? '',
      dataName: context.model.dataNameAt(item.dataIndex),
      value: item.value,
      pixel: pixel,
      color: color,
      percent: percent != null && percent.isFinite ? percent : null,
    ));
  }

  /// The draw area: the canvas inset by `left/top/right/bottom` (defaults 80/60/80/65).
  static Rect _viewRect(SeriesContext context, Rect chart) {
    final raw = context.model.raw;
    final left = _inset(raw['left'], chart.width, defaultLeft);
    final top = _inset(raw['top'], chart.height, defaultTop);
    final width = _parsePercent(raw['width'], chart.width);
    final height = _parsePercent(raw['height'], chart.height);
    final right = _inset(raw['right'], chart.width, defaultRight);
    final bottom = _inset(raw['bottom'], chart.height, defaultBottom);
    final rightEdge =
        width != null ? chart.left + left + width : chart.right - right;
    final bottomEdge =
        height != null ? chart.top + top + height : chart.bottom - bottom;
    return Rect.fromLTRB(
      chart.left + left,
      chart.top + top,
      rightEdge.clamp(chart.left + left, chart.right),
      bottomEdge.clamp(chart.top + top, chart.bottom),
    );
  }

  /// A data item: non-finite `value` counts as 0; the name comes from `name`.
  static List<_FunnelItem> _items(SeriesModel model) {
    final items = <_FunnelItem>[];
    for (var i = 0; i < model.data.length; i++) {
      final item = model.data[i];
      final rawValue = item is Map ? item['value'] : item;
      final value = _asDouble(rawValue);
      items.add(_FunnelItem(
        dataIndex: i,
        value: value == null || !value.isFinite ? 0 : value,
        // Interaction points only register real positive values; 0 / null / '-' / non-finite layers are still drawn in place.
        interactive: value != null && value.isFinite && value > 0,
        name: item is Map && item['name'] is String
            ? item['name'] as String
            : null,
      ));
    }
    return items;
  }

  /// The sorted data item indexes: `descending` (default) / `ascending` / `none`.
  ///
  /// Like ECharts, only stably sorts by value; a function `sort` is outside this implementation's scope.
  static List<int> _sortedIndices(List<_FunnelItem> items, Object? sort) {
    final indices = <int>[for (var i = 0; i < items.length; i++) i];
    if (sort == 'none') return indices;
    final ascending = sort == 'ascending';
    indices.sort((a, b) {
      final compare = items[a].value.compareTo(items[b].value);
      return ascending ? compare : -compare;
    });
    return indices;
  }

  /// The size range `[minSize, maxSize]` (px, base is viewRect width).
  static ({double min, double max}) _sizeExtent(
    SeriesContext context,
    double viewWidth,
  ) {
    final raw = context.model.raw;
    final min = _parsePercent(raw['minSize'], viewWidth) ?? 0;
    final max = _parsePercent(raw['maxSize'], viewWidth) ?? viewWidth;
    if (!max.isFinite || max < min) return (min: min, max: min);
    return (min: min, max: max);
  }

  /// The numeric range `[min, max]`: explicit `min/max` wins, otherwise `[min(dataMin, 0), dataMax]`; degenerates return `(0, 1)` to guard against division by zero.
  static ({double min, double max}) _valueExtent(
    List<_FunnelItem> items,
    Map<String, dynamic> raw,
  ) {
    var dataMin = double.infinity;
    var dataMax = double.negativeInfinity;
    for (final item in items) {
      dataMin = math.min(dataMin, item.value);
      dataMax = math.max(dataMax, item.value);
    }
    if (!dataMin.isFinite) dataMin = 0;
    if (!dataMax.isFinite) dataMax = 0;
    final min = _asDouble(raw['min']) ?? math.min(dataMin, 0);
    final max = _asDouble(raw['max']) ?? dataMax;
    final span = max - min;
    if (!span.isFinite || span <= 0) return (min: min, max: min + 1);
    return (min: min, max: max);
  }

  /// Value → width: linearly mapped, then clamped to `[minSize, maxSize]`.
  static double _widthFor(
    double value,
    ({double min, double max}) extent,
    ({double min, double max}) size,
  ) {
    final ratio =
        ((value - extent.min) / (extent.max - extent.min)).clamp(0.0, 1.0);
    return size.min + ratio * (size.max - size.min);
  }

  /// The layer's left boundary: centered by default; `left` / `right` hug the draw area's left / right edges respectively.
  static double _leftFor(Rect viewRect, double width, String align) {
    switch (align) {
      case 'left':
        return viewRect.left;
      case 'right':
        return viewRect.right - width;
      case 'center':
      default:
        return viewRect.left + (viewRect.width - width) / 2;
    }
  }

  static String _align(Object? value) {
    if (value == 'left' || value == 'right' || value == 'center') {
      return value as String;
    }
    return 'center';
  }

  /// Label text: `label.formatter` wins; otherwise `name value` (name missing leaves only the value).
  static String _labelText(
    SeriesModel model, {
    required _FunnelItem item,
    required String? formatter,
  }) {
    final displayValue = SeriesLabel.formatNumber(
      item.value == item.value.roundToDouble()
          ? item.value.round()
          : item.value,
    );
    if (formatter != null) {
      return SeriesLabel.format(
        formatter,
        seriesName: model.name,
        name: item.name,
        value: item.value == item.value.roundToDouble()
            ? item.value.round()
            : item.value,
      );
    }
    // ECharts funnel default labels only show the data name; showing values needs an explicit `{b} {c}`.
    return item.name ?? displayValue;
  }

  /// Label style: theme text style + `label.color` / `label.fontSize`.
  static TextStyle _labelStyle(SeriesContext context) {
    final label = _asMap(context.model.raw['label']);
    return context.resolved.textStyle.copyWith(
      color: parseColor(label?['color']),
      fontSize: _asDouble(label?['fontSize']),
    );
  }

  /// Layer color: data item `itemStyle.color` > series `itemStyle.color` > palette.
  static Color _colorFor(SeriesContext context, int dataIndex) {
    final model = context.model;
    final item = dataIndex < model.data.length ? model.data[dataIndex] : null;
    final itemStyle = item is Map ? _asMap(item['itemStyle']) : null;
    final explicit = parseColor(itemStyle?['color']) ??
        parseColor(_asMap(model.raw['itemStyle'])?['color']);
    if (explicit != null) return explicit;
    return context.dataColors?.colorForData(context.seriesIndex, dataIndex) ??
        context.resolved.colorAt(dataIndex);
  }

  /// A single-side inset: number px, `'x%'` converts by [extent], negative values clamp to 0.
  static double _inset(Object? value, double extent, double fallback) {
    final parsed = _parsePercent(value, extent);
    if (parsed == null || !parsed.isFinite) return fallback;
    return parsed < 0 ? 0 : parsed;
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

/// A single funnel data item (value already normalized to a finite double).
class _FunnelItem {
  const _FunnelItem({
    required this.dataIndex,
    required this.value,
    required this.interactive,
    required this.name,
  });

  /// The raw data index, deciding the palette color position.
  final int dataIndex;

  /// The raw value; non-finite values already treated as 0.
  final double value;

  /// Whether the raw value is a finite positive value: `null` / `'-'` / non-finite / `<= 0` do not register interaction points.
  final bool interactive;

  /// The data item name (`{name, value}` form), possibly empty.
  final String? name;
}

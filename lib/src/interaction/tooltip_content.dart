import 'dart:ui' show Color, Locale;

import '../chart/chart_builder.dart';
import '../chart/chart_model.dart' show SeriesModel;
import '../coord/axis_model.dart' show AxisModel, AxisType;
import '../coord/cartesian_coord.dart';
import '../coord/category_scale.dart' show CategoryScale;
import '../coord/time_formatter.dart';
import 'interaction_model.dart';

/// One tooltip row: marker color, name, and the already-formatted value.
///
/// For item triggers, the row name is the data item's name (falling back to the category label by default); for axis triggers, it is the series name;
/// values are always formatted into final text by [buildItemTooltip] / [buildAxisTooltip],
/// and the render layer does no further numeric formatting.
class TooltipRow {
  /// Creates one content row.
  const TooltipRow({
    required this.name,
    required this.value,
    required this.color,
  });

  /// Row name; an empty string means only the value is shown (the render layer no longer appends a colon).
  final String name;

  /// The already-formatted value text.
  final String value;

  /// Marker color, taken from the data point's actual drawn color.
  final Color color;
}

/// A tooltip's full content: an optional title + zero or more rows.
///
/// With an item trigger, a string `formatter` takes over the whole content: the result goes into [title] and [rows] is empty.
/// With an axis trigger, a `formatter` applies row by row: each row’s text is still [TooltipRow.value], the title stays
/// the axis value, and `name` is empty so the render layer does not append “name:” again.
class TooltipContent {
  /// Creates the content.
  const TooltipContent({this.title, required this.rows});

  /// Title (series name / category label / formatter result); when empty, the render layer does not draw a title.
  final String? title;

  /// Body rows; order is draw order.
  final List<TooltipRow> rows;

  /// `true` when there is no displayable content at all.
  bool get isEmpty => (title == null || title!.isEmpty) && rows.isEmpty;
}

/// Reads `option['tooltip']`; non-Map or missing values return an empty table, treated as unconfigured.
///
/// Component-configuration type errors are uniformly degraded to “unconfigured” in SP4 (technical design §8),
/// never letting one bad field fail the whole chart.
Map<String, dynamic> tooltipOptionOf(Map<String, dynamic>? option) {
  final raw = option?['tooltip'];
  if (raw is! Map) return const <String, dynamic>{};
  return <String, dynamic>{
    for (final entry in raw.entries) entry.key.toString(): entry.value,
  };
}

/// The display text of the [index]-th x category; returns an empty string when the axis is not a category axis or the index is out of range.
///
/// When [coord] is non-null, the corresponding x axis is used (multi-axis / multi-x-axis scenes); when null, it falls back to
/// [InteractionModel.cartesian] (SP4 single-axis compatibility). The axis-label convention is exactly
/// the same as `CategoryScale.ticks()` (`null` categories output an empty string); the tooltip title and
/// the axisPointer label share this method, avoiding two separate copies of the formatting.
String categoryLabelOf(
  InteractionModel model,
  int index, {
  CartesainCoord? coord,
}) {
  if (index < 0) return '';
  final scale = (coord ?? model.cartesian)?.xScale;
  if (scale is! CategoryScale) return '';
  return scale.valueAt(index)?.toString() ?? '';
}

/// An axis value converted from the pointer's x → display text.
///
/// - `value` / `log`: reuses the tooltip’s numeric format (integers without `.0`, only stripping the tail error introduced by float
///   back-conversion, otherwise keeping the original precision);
/// - `time`: reuses SP2's [TimeFormatter], with `useUTC` following the axis configuration,
///   [locale] controlling month / weekday names, and [template] able to override the default time template;
/// - `category`: the axis value is the category index, degrading to `toString` (the normal path never reaches here).
String formatAxisValue(
  AxisModel axis,
  num value, {
  Locale locale = const Locale('en'),
  String? template,
}) {
  switch (axis.type) {
    case AxisType.time:
      if (!value.isFinite) return value.toString();
      return TimeFormatter.format(
        value,
        useUTC: axis.useUTC,
        template: template,
        locale: locale,
      );
    case AxisType.value:
    case AxisType.log:
      return _formatAxisNumber(value);
    case AxisType.category:
      return value.toString();
  }
}

/// Builds the tooltip content for an item trigger.
///
/// - Title: the series name (when non-empty);
/// - Ordinary series: one row “data name: value”, with the data name falling back to the x category label when empty;
/// - pie / funnel: `(xx.xx%)` is appended after the value;
/// - candlestick: four rows for Open / Close / Low / High;
/// - boxplot: five rows for low / Q1 / median / Q3 / high;
/// - radar: one row per dimension (dimension names come from `option.radar.indicator[i].name`).
///
/// When `tooltip.formatter` is a string, it takes over all content (see [TooltipContent]);
/// the function form is explicitly unsupported and treated as unconfigured. Returns `null` when there is no displayable content at all.
/// [locale] is passed in by the caller as the chart's language; the current item value contains no time text, so it is kept for later
/// use in time-field formatting.
TooltipContent? buildItemTooltip({
  required InteractionModel model,
  required SeriesPoint point,
  required Map<String, dynamic> option,
  Locale locale = const Locale('en'),
}) {
  final tooltip = tooltipOptionOf(option);
  final formatter = tooltip['formatter'];
  if (formatter is String && formatter.isNotEmpty) {
    final text = _applyFormatter(formatter, point, model);
    if (text.isEmpty) return null;
    return TooltipContent(title: text, rows: const <TooltipRow>[]);
  }

  final title = _itemTitle(point);
  final rows = <TooltipRow>[];

  if (point.seriesType == 'candlestick') {
    final value = point.value;
    if (value is List && value.length >= 4) {
      const labels = <String>['Open', 'Close', 'Low', 'High'];
      for (var i = 0; i < labels.length; i++) {
        final text = _formatValue(value[i]);
        if (text == null) continue;
        rows.add(TooltipRow(
          name: labels[i],
          value: text,
          color: point.color,
        ));
      }
    }
  } else if (point.seriesType == 'boxplot') {
    // Five-number summary: order matches the data item `[low, Q1, median, Q3, high]`.
    final value = point.value;
    if (value is List && value.length >= 5) {
      const labels = <String>['low', 'Q1', 'median', 'Q3', 'high'];
      for (var i = 0; i < labels.length; i++) {
        final text = _formatValue(value[i]);
        if (text == null) continue;
        rows.add(TooltipRow(
          name: labels[i],
          value: text,
          color: point.color,
        ));
      }
    }
  } else if (point.seriesType == 'radar') {
    final dimensions = point.dimensions;
    if (dimensions != null) {
      final names = _radarIndicatorNames(option);
      for (var i = 0; i < dimensions.length; i++) {
        final name =
            i < names.length && names[i].isNotEmpty ? names[i] : 'dim ${i + 1}';
        rows.add(TooltipRow(
          name: name,
          value: _formatNum(dimensions[i]),
          color: point.color,
        ));
      }
    }
  } else if (point.seriesType == 'parallel') {
    // Parallel coordinates: one row per dimension, with dimension names from `parallelAxis[i].name` (default `dim N`).
    final texts = point.dimensionTexts;
    if (texts != null) {
      final names = _parallelAxisNames(option);
      for (var i = 0; i < texts.length; i++) {
        final name =
            i < names.length && names[i].isNotEmpty ? names[i] : 'dim ${i + 1}';
        rows.add(TooltipRow(
          name: name,
          value: texts[i],
          color: point.color,
        ));
      }
    }
  } else if (point.seriesType == 'chord') {
    // Chord diagram: one row for the node's total + one row for the incoming link count (dimensionTexts[1]).
    final texts = point.dimensionTexts;
    final total = texts != null && texts.isNotEmpty
        ? texts[0]
        : _formatValue(point.value);
    if (total != null) {
      rows.add(TooltipRow(
        name: 'total',
        value: total,
        color: point.color,
      ));
    }
    if (texts != null && texts.length > 1) {
      rows.add(TooltipRow(
        name: 'links',
        value: texts[1],
        color: point.color,
      ));
    }
  } else {
    final valueText = _formatValue(point.value);
    if (valueText != null) {
      final percent = point.percent;
      final withPercent =
          (point.seriesType == 'pie' || point.seriesType == 'funnel') &&
                  percent != null
              ? '$valueText (${percent.toStringAsFixed(2)}%)'
              : valueText;
      final name = point.dataName.isNotEmpty
          ? point.dataName
          : _categoryLabelForPoint(model, point);
      rows.add(TooltipRow(
        name: name,
        value: withPercent,
        color: point.color,
      ));
    }
  }

  if (rows.isEmpty && (title == null || title.isEmpty)) return null;
  return TooltipContent(title: title, rows: rows);
}

/// Builds the tooltip content for an axis trigger.
///
/// Two hit modes:
/// - category x: pass [categoryIndex], with the title taken from that category’s label;
/// - value / time / log x: pass [points] (the result of `pointsNearX`) and [title]
///   (the axis-value text converted from the pointer's x).
///
/// The body follows series declaration order, with at most one row per series. When `tooltip.formatter` is a string, it replaces placeholders **row by row**:
/// `{a}` series name, `{b}` data name, `{c}` value, `{d}` percentage; unknown placeholders are kept as-is,
/// and the row text degrades to a bare value (the render layer no longer appends “name:”).
///
/// Returns `null` when there are no rows at all (empty data / all breaks / out of range / no nearby points); the caller
/// hides the tooltip from that.
///
/// [locale] is passed in by the caller as the chart's language; the axis-value text for time axes is generated by the caller using
/// [formatAxisValue] and put into [title]; this function only assembles the content.
TooltipContent? buildAxisTooltip({
  required ChartBuilder builder,
  int? categoryIndex,
  List<SeriesPoint>? points,
  String? title,
  CartesainCoord? coord,
  Locale locale = const Locale('en'),
}) {
  final model = builder.interaction;
  final target = coord ?? builder.cartesian;
  if (model == null) return null;
  if (target == null && points == null) return null;

  final List<SeriesPoint> hits;
  final String? heading;
  if (points != null) {
    if (points.isEmpty) return null;
    hits = <SeriesPoint>[
      for (final point in points)
        if (coord == null || identical(model.coordForPoint(point), coord))
          point,
    ];
    if (hits.isEmpty) return null;
    heading = title;
  } else if (categoryIndex != null &&
      target != null &&
      target.xAxis.type == AxisType.category &&
      categoryIndex >= 0) {
    final label = categoryLabelOf(model, categoryIndex, coord: target);
    heading = label.isEmpty ? null : label;
    hits = <SeriesPoint>[];
    for (var i = 0; i < model.series.length; i++) {
      if (!model.series[i].isCartesian) continue;
      // A multi-axis axis tooltip only takes points bound to the coord hit by the pointer; with a single axis (coord is null),
      // SP4 behavior is kept: all cartesian series participate.
      if (coord != null && !identical(model.coordForSeries(i), coord)) {
        continue;
      }
      final point = model.itemAt(i, categoryIndex);
      if (point != null) hits.add(point);
    }
  } else {
    return null;
  }

  final formatter = tooltipOptionOf(builder.option)['formatter'];
  final template =
      formatter is String && formatter.isNotEmpty ? formatter : null;
  final rows = <TooltipRow>[];
  for (final point in hits) {
    if (template != null) {
      final text = _applyFormatter(template, point, model);
      if (text.isEmpty) continue;
      rows.add(TooltipRow(name: '', value: text, color: point.color));
      continue;
    }
    final value = _formatValue(point.value);
    if (value == null) continue;
    rows.add(TooltipRow(
      name: point.seriesName,
      value: value,
      color: point.color,
    ));
  }
  if (rows.isEmpty) return null;
  return TooltipContent(title: heading, rows: rows);
}

/// The title of an item tooltip.
///
/// For candlestick / boxplot / radar / parallel, the data item's name is not a body row (the body is fixed fields /
/// the five-number summary / dimensions), so when a name exists it is merged into the title: `seriesName (dataName)`;
/// when only one of them exists, that one is used directly.
/// Series whose candidate data-item names are merged into the title: the body is fixed fields / dimensions, and the name takes no row.
String? _itemTitle(SeriesPoint point) {
  // For chord, the body rows are total / links, and the node name only goes into the title; when a series name is present, only the node name is shown
  // (ECharts chord's tooltip title is just the node name).
  if (point.seriesType == 'chord') {
    if (point.dataName.isNotEmpty) return point.dataName;
    return point.seriesName.isEmpty ? null : point.seriesName;
  }
  final includeDataName = point.seriesType == 'candlestick' ||
      point.seriesType == 'boxplot' ||
      point.seriesType == 'radar' ||
      point.seriesType == 'parallel';
  final dataName = includeDataName ? point.dataName : '';
  if (point.seriesName.isEmpty) {
    return dataName.isEmpty ? null : dataName;
  }
  if (dataName.isEmpty) return point.seriesName;
  return '${point.seriesName} ($dataName)';
}

/// The label of the x category the data item belongs to; returns an empty string for non-cartesian / non-category axes / out-of-range indices.
String _categoryLabelForPoint(InteractionModel model, SeriesPoint point) {
  if (point.seriesType == 'heatmap') return '';
  final index = point.seriesIndex;
  if (index < 0 || index >= model.series.length) return '';
  if (model.series[index].isPolar) {
    return _polarCategoryLabel(model, point);
  }
  if (!model.series[index].isCartesian) return '';
  return categoryLabelOf(
    model,
    point.dataIndex,
    coord: model.coordForPoint(point),
  );
}

/// The category label of a polar data item: the angle axis first, then the radius axis.
String _polarCategoryLabel(InteractionModel model, SeriesPoint point) {
  final polar = model.polar;
  if (polar == null) return '';
  final series = model.series[point.seriesIndex];
  // A polar category axis rotates with the series' axis binding; with SP6-B3's single polar there is only axis 0,
  // so judging directly by scale type suffices.
  final angle = polar.angleScale;
  final radius = polar.radiusScale;
  if (angle is CategoryScale && radius is CategoryScale) {
    // When there are two category axes, dataIndex is not the angle index (the angle is in component 1), so it cannot be used alone to
    // restore the correct category from SeriesPoint; fall back to the data item’s name to avoid showing a wrong label.
    return series.dataNameAt(point.dataIndex);
  }
  if (angle is CategoryScale) {
    // The second component of a `[radius, angle]` list may be a category name or an index; when the data order does not match the axis'
    // category order, dataIndex cannot be used directly as the label.
    final pairAngle = _polarAngleComponent(series, point.dataIndex);
    if (pairAngle != null) {
      final numeric = pairAngle is num
          ? pairAngle
          : num.tryParse(pairAngle.toString().trim());
      if (numeric != null) {
        final label = angle.valueAt(numeric.toInt());
        if (label != null) return '$label';
      } else {
        return pairAngle.toString();
      }
    }
    return angle.valueAt(point.dataIndex)?.toString() ?? '';
  }
  if (radius is CategoryScale) {
    return radius.valueAt(point.dataIndex)?.toString() ?? '';
  }
  return series.dataNameAt(point.dataIndex);
}

/// The second component of list data / `{value: [...]}`; scalars return `null`.
Object? _polarAngleComponent(SeriesModel series, int dataIndex) {
  final data = series.data;
  if (dataIndex < 0 || dataIndex >= data.length) return null;
  final item = data[dataIndex];
  final values = item is List
      ? item
      : item is Map && item['value'] is List
          ? item['value'] as List
          : null;
  if (values == null || values.length < 2) return null;
  return values[1];
}

/// `{a}` / `{b}` / `{c}` / `{d}` replacement; unknown placeholders are kept as-is.
String _applyFormatter(
  String template,
  SeriesPoint point,
  InteractionModel model,
) {
  final name = point.dataName.isNotEmpty
      ? point.dataName
      : _categoryLabelForPoint(model, point);
  final values = <String, String>{
    'a': point.seriesName,
    'b': name,
    'c': _formatValue(point.value) ?? '',
    'd': point.percent == null ? '' : point.percent!.toStringAsFixed(2),
  };
  return template.replaceAllMapped(
    _placeholderPattern,
    (match) => values[match.group(1)] ?? match.group(0)!,
  );
}

/// Only matches known placeholders; unknown `{x}` is not swallowed.
final RegExp _placeholderPattern = RegExp(r'\{(a|b|c|d)\}');

/// Radar dimension names: `option.radar.indicator[].name`, with illegal forms degrading to empty strings item by item.
List<String> _radarIndicatorNames(Map<String, dynamic> option) {
  final raw = option['radar'];
  final radar = raw is List ? (raw.isEmpty ? null : raw.first) : raw;
  if (radar is! Map) return const <String>[];
  final indicator = radar['indicator'];
  if (indicator is! List) return const <String>[];
  return <String>[
    for (final item in indicator)
      item is Map ? (item['name']?.toString() ?? '') : '',
  ];
}

/// Parallel axis names: `option.parallelAxis[].name`, with illegal forms degrading to empty strings item by item.
///
/// Same convention as `ChartModel`'s axis parsing: the array form follows declaration order, and when `name` is missing,
/// the tooltip falls back to `dim N`.
List<String> _parallelAxisNames(Map<String, dynamic> option) {
  final raw = option['parallelAxis'];
  final axes =
      raw is List ? raw : (raw == null ? const <Object?>[] : <Object?>[raw]);
  return <String>[
    for (final item in axes)
      item is Map ? (item['name']?.toString() ?? '') : '',
  ];
}

/// Formats a raw value into display text; unsupported types return `null`.
String? _formatValue(Object? value) {
  if (value is num) return _formatNum(value);
  if (value is String) return value;
  if (value is List) {
    final parts = <String>[];
    for (final item in value) {
      final text = _formatValue(item);
      if (text != null) parts.add(text);
    }
    return parts.isEmpty ? null : parts.join(', ');
  }
  return null;
}

/// Integer values without `.0` (consistent with ECharts `toString`); everything else keeps its original precision.
String _formatNum(num value) {
  if (value is int) return value.toString();
  if (!value.isFinite) return value.toString();
  if (value == value.truncateToDouble()) return value.toStringAsFixed(0);
  return value.toString();
}

/// Axis-value text: at most 6 decimal places, then trailing zeros in the fractional part are stripped.
///
/// Back-conversion `invert((pixel - left) / width)` may yield `30.000000000000004` when a pixel lands exactly on a data point; fixing to 6 decimal places rounds such float tail errors to `30`, while
/// real decimals like `1700000000.25` are unaffected. Only zeros after the decimal point are trimmed; zeros in the integer part
/// (e.g. `1700000000`) are kept as-is; tiny non-zero values other than `v == 0` (`< 5e-7`)
/// would round to 0, so fall back to the original precision
/// to avoid showing a non-zero value as 0.
String _formatAxisNumber(num value) {
  if (value is int) return value.toString();
  final double v = value.toDouble();
  if (!v.isFinite) return v.toString();
  var text = v.toStringAsFixed(6);
  if (!text.contains('.')) return text;
  text = text.replaceFirst(RegExp(r'0+$'), '');
  if (text.endsWith('.')) {
    text = text.substring(0, text.length - 1);
  }
  if (v != 0 && (text == '0' || text == '-0')) return _formatNum(v);
  return text == '-0' ? '0' : text;
}

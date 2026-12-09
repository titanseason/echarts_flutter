import 'dart:ui' show Color;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/data_color_palette.dart';
import '../chart/visual_map.dart';
import '../theme/theme_model.dart' show parseColor;

/// radar data items' palette and style parsing.
///
/// Reference implementation (`tools/node_modules/echarts` 6.1.0):
/// - `src/visual/style.js#dataColorPaletteTask`: the `radar-data` scope is shared,
///   traversing **all radar data items** in option order for colors; same-named data items reuse
///   the same color (`getColorFromPalette(name, scope)`'s name map).
/// - `src/chart/radar/RadarView.js`: polygon fill / symbols use the item's
///   `style.fill`, and strokes only fall back to that fill when `lineStyle.color` is missing;
///   `lineStyle.color` does not affect fill and symbols.
///
/// **Invariants**
/// - The shared palette advances by option's radar series declaration order and each series' data
///   order; only data items whose final color really comes from the palette take a slot (explicit
///   `itemStyle.color`, visualMap-hit items take no slot); `colorBy: 'series'`
///   series take no per-item palette slot.
/// - Data item keys prefer `name`; without a name, use the raw `dataIndex` (aligned with ECharts
///   `dataAll.getName(rawIdx) || rawIdx + ''`).
/// - Color priority: data item `itemStyle.color` ?? visualMap ?? series
///   `itemStyle.color` ?? shared palette.
/// - Stroke priority: data item `lineStyle.color` ?? series `lineStyle.color` ??
///   fill color. `lineStyle` never participates in fill / symbol color taking.
class RadarColorResolver {
  /// Builds the resolver from the full option + currently visible series.
  ///
  /// When [option] has a `series` array, traverse by it (colors are unaffected by legend hiding);
  /// otherwise fall back to the radar models in [series] (callers rendering directly without the builder).
  /// [visualMapFallbackColors] is used to judge whether visualMap hit: hit items take no shared
  /// palette slot (ECharts `colorFromPalette == false`).
  RadarColorResolver({
    required Map<String, dynamic>? option,
    required List<SeriesModel> series,
    required List<Color> palette,
    List<Color> visualMapFallbackColors = const <Color>[],
    DataColorPalette? dataColors,
  })  : _palette = palette,
        _option = option,
        _visualMapFallbackColors = visualMapFallbackColors,
        _dataColors = dataColors {
    var next = 0;
    final rawSeries = option?['series'];
    if (rawSeries is List) {
      for (var seriesIndex = 0; seriesIndex < rawSeries.length; seriesIndex++) {
        final raw = _asMap(rawSeries[seriesIndex]);
        if (raw == null || raw['type'] != 'radar') continue;
        _rawByIndex[seriesIndex] = raw;
        next = _assign(seriesIndex, raw, next);
      }
    }
    if (_rawByIndex.isEmpty) {
      for (var seriesIndex = 0; seriesIndex < series.length; seriesIndex++) {
        final model = series[seriesIndex];
        if (model.type != 'radar') continue;
        _rawByIndex[seriesIndex] = model.raw;
        next = _assign(seriesIndex, model.raw, next);
      }
    }
  }

  final List<Color> _palette;
  final Map<String, dynamic>? _option;
  final List<Color> _visualMapFallbackColors;
  final DataColorPalette? _dataColors;
  final Map<int, Map<String, dynamic>> _rawByIndex =
      <int, Map<String, dynamic>>{};
  final Map<String, Color> _colorByKey = <String, Color>{};

  /// The shared palette color; falls back to the [fallbackIndex] palette slot when unresolvable.
  Color paletteColor({
    required int seriesIndex,
    required int dataIndex,
    Object? dataItem,
    int? fallbackIndex,
  }) {
    final raw = _rawByIndex[seriesIndex];
    if (raw != null && raw['colorBy'] == 'series') {
      // ECharts `colorBy:'series'` goes through the global palette scope; when an explicit-color series takes no slot, it
      // must share the same slot with legend / other series.
      return _dataColors?.colorForSeries(seriesIndex) ??
          _colorAt(seriesIndex);
    }
    final color = _colorByKey[_itemKey(dataItem, dataIndex)];
    if (color != null) return color;
    return _colorAt(fallbackIndex ?? dataIndex);
  }

  /// Allocates colors for one radar series' per-item palette; returns the next free slot.
  ///
  /// Only items whose final color really comes from the shared palette advance the slot (ECharts
  /// `dataColorPaletteTask` only handles items with `colorFromPalette == true`):
  /// - series `itemStyle.color`: the whole series takes no slot;
  /// - data item `itemStyle.color`: that item takes no slot;
  /// - visualMap-hit item: that item takes no slot;
  /// - same-named items reuse the already allocated color without taking a slot again.
  int _assign(int seriesIndex, Map<String, dynamic> raw, int next) {
    if (raw['colorBy'] == 'series') return next;
    final data = raw['data'];
    if (data is! List) return next;
    final seriesItemStyle = _asMap(raw['itemStyle']);
    if (parseColor(seriesItemStyle?['color']) != null) return next;

    RadarVisualMapResolver? visualMap;
    final visualMapOption = _option?['visualMap'];
    if (visualMapOption != null) {
      visualMap = RadarVisualMapResolver(
        option: visualMapOption,
        seriesIndex: seriesIndex,
        fallbackColors: _visualMapFallbackColors,
        series: _option?['series'],
      );
    }

    for (var dataIndex = 0; dataIndex < data.length; dataIndex++) {
      final item = data[dataIndex];
      final key = _itemKey(item, dataIndex);
      if (_colorByKey.containsKey(key)) continue;
      if (item is Map) {
        final itemStyle = _asMap(item['itemStyle']);
        if (parseColor(itemStyle?['color']) != null) continue;
      }
      if (visualMap != null && visualMap.colorOf(radarValuesOf(item)) != null) {
        continue;
      }
      _colorByKey[key] = _colorAt(next++);
    }
    return next;
  }

  Color _colorAt(int index) {
    if (_palette.isEmpty) return const Color(0xFF5070DD);
    final normalized = index % _palette.length;
    return _palette[normalized < 0 ? normalized + _palette.length : normalized];
  }

  static String _itemKey(Object? item, int dataIndex) {
    if (item is Map) {
      final name = item['name'];
      if (name is String && name.isNotEmpty) return 'name:$name';
    }
    return 'raw:$dataIndex';
  }
}

/// radar data item → fill / symbol color.
///
/// [visualMapColor] is precomputed by [radarVisualMapColor]; the caller passes `null` to mean
/// visualMap did not hit that data item.
Color radarFillColor({
  required RadarColorResolver palette,
  required int seriesIndex,
  required Map<String, dynamic> seriesRaw,
  required int dataIndex,
  Object? dataItem,
  Color? visualMapColor,
}) {
  final itemStyle = dataItem is Map ? _asMap(dataItem['itemStyle']) : null;
  final itemColor = parseColor(itemStyle?['color']);
  if (itemColor != null) return itemColor;
  if (visualMapColor != null) return visualMapColor;

  final seriesItemStyle = _asMap(seriesRaw['itemStyle']);
  final seriesColor = parseColor(seriesItemStyle?['color']);
  if (seriesColor != null) return seriesColor;

  return palette.paletteColor(
    seriesIndex: seriesIndex,
    dataIndex: dataIndex,
    dataItem: dataItem,
  );
}

/// radar data item → stroke color.
///
/// `lineStyle.color` only affects strokes, never feeding back into [radarFillColor].
Color radarLineColor({
  required Map<String, dynamic> seriesRaw,
  Object? dataItem,
  required Color fill,
}) {
  final itemStyle = dataItem is Map ? _asMap(dataItem['lineStyle']) : null;
  final itemColor = parseColor(itemStyle?['color']);
  if (itemColor != null) return itemColor;
  final seriesLineStyle = _asMap(seriesRaw['lineStyle']);
  return parseColor(seriesLineStyle?['color']) ?? fill;
}

/// One radar series' visualMap parse cache.
///
/// `VisualMap.fromOption` traverses the full visualMap config; radar renders row by row, so each series only needs
/// one parse, with later steps only doing value → color mapping (P3-14).
class RadarVisualMapResolver {
  /// Parses the first continuous visualMap acting on [seriesIndex].
  RadarVisualMapResolver({
    required Object? option,
    required int seriesIndex,
    num? rangeMin,
    num? rangeMax,
    ({num? min, num? max})? Function(int componentIndex)? rangeAt,
    List<Color> fallbackColors = const <Color>[],
    Object? series,
  })  : _map = VisualMap.fromOption(
          option,
          seriesIndex: seriesIndex,
          rangeMin: rangeMin,
          rangeMax: rangeMax,
          rangeAt: rangeAt,
          series: series,
        ),
        _fallbackColors = fallbackColors;

  final VisualMap? _map;
  final List<Color> _fallbackColors;

  /// Whether a usable continuous visualMap was parsed.
  bool get active => _map != null;

  /// Data item value → visualMap color; returns `null` when unconfigured / piecewise / an explicit `inRange`
  /// has no color (keep the series color).
  Color? colorOf(List<num> values) {
    final map = _map;
    if (map == null || values.isEmpty) return null;

    var dimension = map.dimension?.toInt() ?? values.length - 1;
    if (dimension < 0 || dimension >= values.length) {
      dimension = values.length - 1;
    }
    final value = values[dimension].toDouble();
    if (!value.isFinite) return null;
    // ECharts continuous mapping's default range is `0..200` (not derived from data extremes);
    // only a wholly missing `inRange` uses gradientColor; an explicit inRange without color keeps the series color.
    return map.visualColorAt(
      value,
      fallbackColors: _fallbackColors,
      rounded: true,
    ).color;
  }
}

/// The color after visualMap hits a radar data item; returns `null` when unconfigured / piecewise.
///
/// ECharts `VisualMapModel.defaultOption`'s default range is `min: 0` / `max: 200`;
/// radar's `dimension` defaults to the **last** indicator (`getDataDimensionIndex`
/// searches backward from the end of `data.dimensions` for a non-computed dimension).
/// Out-of-range values clamp to the endpoint color per ECharts linear mapping's clamp behavior.
Color? radarVisualMapColor({
  required Object? visualMapOption,
  required int seriesIndex,
  required List<num> values,
  num? rangeMin,
  num? rangeMax,
  ({num? min, num? max})? Function(int componentIndex)? rangeAt,
  List<Color> fallbackColors = const <Color>[],
  Object? series,
}) {
  return RadarVisualMapResolver(
    option: visualMapOption,
    seriesIndex: seriesIndex,
    rangeMin: rangeMin,
    rangeMax: rangeMax,
    rangeAt: rangeAt,
    fallbackColors: fallbackColors,
    series: series,
  ).colorOf(values);
}

/// Data item → indicator-aligned values; returns an empty table when unparseable.
///
/// Same rule as the renderer's `_rows`: supports scalars / `[v0, v1, ...]` / `{value: ...}`.
/// Length and finiteness are not validated here; the legend only needs a best-effort last dimension.
List<num> radarValuesOf(Object? item) {
  final rawValue = item is Map ? item['value'] : item;
  final values = <num>[];
  if (rawValue is num) {
    values.add(rawValue);
  } else if (rawValue is String) {
    final value = num.tryParse(rawValue.trim());
    if (value != null) values.add(value);
  } else if (rawValue is List) {
    for (final component in rawValue) {
      if (component is num) {
        values.add(component);
      } else if (component is String) {
        final value = num.tryParse(component.trim());
        if (value == null) break;
        values.add(value);
      } else {
        break;
      }
    }
  }
  return values;
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

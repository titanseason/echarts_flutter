import 'dart:ui' show Color;

import '../series/fill_style.dart';
import '../theme/theme_model.dart' show parseColor;
import 'chart_model.dart' show SeriesModel;
import 'visual_map.dart';

/// Palette resolver shared within one build.
///
/// Reference implementation (`.refs/echarts` 6.1):
/// - `src/visual/style.ts#seriesStyleTask`: `colorBy: 'series'` (and the
///   series-level fallback color for `colorBy: 'data'`) takes colors from
///   the **global** palette scope; series with an explicit
///   `itemStyle.color` never call `getColorFromPalette`, so they take no slot.
/// - `src/visual/style.ts#dataColorPaletteTask`: `colorBy: 'data'` series
///   share a scope grouped by `type + colorBy`; the data item name is the
///   `paletteNameMap` key, reused when names match; explicit data item
///   colors / visualMap hits take no slot.
/// - `src/model/mixin/palette.ts#getColorFromPalette`: slots advance modulo
///   within the scope.
///
/// **Invariants**
/// - Computed once at construction in series declaration order, so lookups
///   do not depend on call order; legend and renderers therefore see the
///   same colors.
/// - Series without a name use an internal unique key (aligned with the
///   ECharts auto name `series\0N`), so they never share a color just
///   because they are all named `''`.
/// - With `colorBy: 'series'`, all data of the same series share one color;
///   explicit-color series do not advance the slot, and later series
///   continue from the current slot.
class DataColorPalette {
  /// Builds the resolver from [series] (in option declaration order) and
  /// the theme [palette].
  ///
  /// [option] is used to read `visualMap`: hit data items take no
  /// per-item palette slot (ECharts `setItemVisualFromData` sets
  /// `colorFromPalette` to false). [visualMapFallbackColors] is the theme
  /// `gradientColor` used when `inRange` is missing as a whole.
  DataColorPalette({
    required List<SeriesModel> series,
    required List<Color> palette,
    Map<String, dynamic>? option,
    List<Color> visualMapFallbackColors = const <Color>[],
  })  : _palette = palette,
        _option = option,
        _visualMapFallbackColors = visualMapFallbackColors {
    var seriesCursor = 0;
    final nameMap = <String, Color>{};
    final nameSlots = <String, int>{};
    for (var i = 0; i < series.length; i++) {
      final model = series[i];
      final colorBy = colorByOf(model);
      final consumes = !blocksSeriesPalette(model);
      final fill = _seriesFill(model);
      final display = _seriesDrawColor(model, fill);
      if (fill != null && fill.isGradient) _seriesFills[i] = fill;
      if (consumes) {
        final key = _seriesKey(model, i);
        final assigned = nameMap[key];
        if (assigned != null) {
          _seriesSlots[i] = nameSlots[key] ?? 0;
          _seriesColors[i] = display ?? assigned;
        } else {
          final color = colorAt(seriesCursor);
          nameMap[key] = color;
          nameSlots[key] = seriesCursor;
          _seriesSlots[i] = seriesCursor;
          _seriesColors[i] = display ?? color;
          seriesCursor++;
        }
      } else {
        // An explicit color takes no slot: later series still start from the
        // current cursor. Record the cursor here instead of null, for
        // renderers that still go through `resolved.colorAt(paletteSlot)`.
        _seriesSlots[i] = seriesCursor;
        _seriesColors[i] = display ?? colorAt(seriesCursor);
      }
      if (colorBy == 'data') {
        _assignDataColors(model, i);
      }
    }
  }

  final List<Color> _palette;
  final Map<String, dynamic>? _option;
  final List<Color> _visualMapFallbackColors;
  final Map<int, Color> _seriesColors = <int, Color>{};
  final Map<int, FillStyle> _seriesFills = <int, FillStyle>{};
  final Map<int, int> _seriesSlots = <int, int>{};
  final Map<int, Map<int, Color>> _dataColors = <int, Map<int, Color>>{};
  final Map<String, _DataScope> _scopes = <String, _DataScope>{};

  /// Default `colorBy`: each data item of these types takes its own color.
  static const Set<String> _dataColorByTypes = <String>{
    'pie',
    'funnel',
    'gauge',
    'radar',
    'chord',
    'themeRiver',
  };

  /// The `colorBy` a series actually uses (defaults differ per series type, ECharts 6.1).
  static String colorByOf(SeriesModel model) {
    final raw = model.raw['colorBy'];
    if (raw == 'series' || raw == 'data') return raw as String;
    return _dataColorByTypes.contains(model.type) ? 'data' : 'series';
  }

  /// Whether a series consumes no global palette slot because of an
  /// explicit **draw color key**.
  ///
  /// Matches the ECharts `seriesStyleTask` `colorKey` decision:
  /// - `boxplot`: `visualDrawType: 'stroke'` → `itemStyle.borderColor`;
  /// - `parallel` / `lines`: `visualStyleAccessPath: 'lineStyle'` →
  ///   `lineStyle.color`;
  /// - Everything else (including line): `itemStyle.color` (fill); a line's
  ///   `lineStyle.color` only changes the stroke and does **not** stop the
  ///   series from consuming a slot. Gradient objects also count as explicit
  ///   colors (ECharts only does a truthiness check) and likewise take no slot.
  /// - Top-level `series.color` is a shorthand supported by this repo and
  ///   also counts as an explicit color.
  static bool blocksSeriesPalette(SeriesModel model) {
    final raw = model.raw;
    if (parseColor(raw['color']) != null) return true;
    final type = model.type;
    if (type == 'boxplot') {
      return parseColor(_asMap(raw['itemStyle'])?['borderColor']) != null;
    }
    if (type == 'parallel' || type == 'lines') {
      return parseColor(_asMap(raw['lineStyle'])?['color']) != null;
    }
    return _hasExplicitPaint(_asMap(raw['itemStyle'])?['color']);
  }

  /// Whether `itemStyle.color` is explicit: a solid color or a gradient object (ECharts truthiness check).
  static bool _hasExplicitPaint(Object? value) {
    if (value is Map) return true;
    return parseColor(value) != null;
  }

  /// Explicit gradient fill (legend icons need to keep the shader instead
  /// of degrading to the first color).
  ///
  /// Only parses `itemStyle.color`; boxplot (legend takes the stroke) and
  /// parallel / lines (legend takes `lineStyle.color`) are not in this
  /// list. Solid colors are not registered; callers keep using the [Color]
  /// path of [colorForSeries].
  static FillStyle? _seriesFill(SeriesModel model) {
    final type = model.type;
    if (type == 'boxplot' || type == 'parallel' || type == 'lines') {
      return null;
    }
    return FillStyle.parse(
      _asMap(model.raw['itemStyle'])?['color'],
      key: 'series.legendFill',
    );
  }

  /// The series' main draw color (legend icons should match it).
  ///
  /// - `line`: `lineStyle.color > itemStyle.color > series.color`;
  /// - `radar`: the legend icon is the fill color; `lineStyle` only changes
  ///   the stroke;
  /// - `boxplot`: `visualDrawType: 'stroke'`, so the legend color only takes
  ///   the **series-level** `itemStyle.borderColor`, falling back to the
  ///   palette when unconfigured (ECharts legend does not read data item
  ///   `borderColor`). `itemStyle.color` is the box fill (white by default)
  ///   and does **not** participate in the legend color;
  /// - Everything else: `itemStyle.color > lineStyle.color > series.color`.
  static Color? _seriesDrawColor(SeriesModel model, FillStyle? fill) {
    final raw = model.raw;
    final itemStyle = _asMap(raw['itemStyle']);
    final lineStyle = _asMap(raw['lineStyle']);
    final itemColor = parseColor(itemStyle?['color']) ?? fill?.color;
    final lineColor = parseColor(lineStyle?['color']);
    final base = parseColor(raw['color']);
    if (model.type == 'line') return lineColor ?? itemColor ?? base;
    if (model.type == 'radar') return itemColor ?? base;
    if (model.type == 'boxplot') {
      return parseColor(itemStyle?['borderColor']);
    }
    return itemColor ?? lineColor ?? base;
  }

  /// The series' color in the global palette scope (legend series items /
  /// renderer fallback).
  ///
  /// Returns [explicit] directly when it is non-null (the caller already
  /// resolved a higher-priority explicit color).
  Color colorForSeries(
    int seriesIndex, {
    String? seriesName,
    Color? explicit,
  }) {
    if (explicit != null) return explicit;
    // All series were registered in declaration order at construction time;
    // for unregistered ones (detached from the builder / out of range), fall
    // back to modulo on the series index to keep the old behavior.
    // seriesName stays in the signature so callers can express intent.
    return _seriesColors[seriesIndex] ?? colorAt(seriesIndex);
  }

  /// The gradient fill of a series icon; returns `null` for solid colors /
  /// unregistered series.
  ///
  /// Legend's rounded-rectangle icons use it to generate the shader,
  /// preserving the ECharts `itemStyle.color` gradient object (e.g. the
  /// teal-to-green bars of PICTO-01). Solid colors still go through
  /// [colorForSeries]; the hidden state is uniformly replaced with grey by
  /// legend.
  FillStyle? fillForSeries(int seriesIndex) => _seriesFills[seriesIndex];

  /// Data item color (per-item legend / `colorBy: 'data'` renderers).
  ///
  /// Registered series return the value assigned at construction time;
  /// `colorBy: 'series'` series fall back to the series color; unregistered
  /// series use modulo on [dataIndex] (the unit-test path detached from the
  /// builder).
  Color colorForData(
    int seriesIndex,
    int dataIndex, {
    String? dataName,
    Color? explicit,
  }) {
    if (explicit != null) return explicit;
    final assigned = _dataColors[seriesIndex]?[dataIndex];
    if (assigned != null) return assigned;
    if (_dataColors.containsKey(seriesIndex)) {
      // data out of range: keep the series color instead of jumping back to palette[0].
      return colorForSeries(seriesIndex);
    }
    if (_seriesColors.containsKey(seriesIndex)) {
      return colorForSeries(seriesIndex);
    }
    return colorAt(dataIndex);
  }

  /// The series' palette slot in the current build.
  ///
  /// Explicit-color series return the "next unoccupied slot": renderers
  /// should check the explicit color first and only use it when a palette
  /// fallback is really needed (e.g. a boxplot stroke).
  int paletteSlotForSeries(int seriesIndex) =>
      _seriesSlots[seriesIndex] ?? seriesIndex;

  /// Takes a theme color by slot (modulo; falls back to a fixed blue for an empty palette).
  Color colorAt(int index) {
    if (_palette.isEmpty) return const Color(0xFF5070DD);
    final normalized = index % _palette.length;
    return _palette[normalized < 0 ? normalized + _palette.length : normalized];
  }

  void _assignDataColors(SeriesModel model, int seriesIndex) {
    final rawColorBy = model.raw['colorBy'];
    final colorBy = rawColorBy == 'series' ? 'series' : 'data';
    final scope = _scopes.putIfAbsent(
      '${model.type}|$colorBy',
      _DataScope.new,
    );
    // Chord node colors allow the `series.color` shorthand (same rule in
    // the renderer); other data item series only accept itemStyle.color.
    final seriesExplicit =
        parseColor(_asMap(model.raw['itemStyle'])?['color']) ??
            (model.type == 'chord'
                ? parseColor(model.raw['color'])
                : null);
    final visualMap = _visualMapFor(model, seriesIndex);
    final colors = <int, Color>{};
    for (var dataIndex = 0; dataIndex < model.data.length; dataIndex++) {
      final item = model.data[dataIndex];
      final itemExplicit = item is Map
          ? parseColor(_asMap(item['itemStyle'])?['color'])
          : null;
      if (itemExplicit != null) {
        colors[dataIndex] = itemExplicit;
        continue;
      }
      if (seriesExplicit != null) {
        colors[dataIndex] = seriesExplicit;
        continue;
      }
      final mapped = _visualMapColor(model, visualMap, dataIndex);
      if (mapped != null) {
        colors[dataIndex] = mapped;
        continue;
      }
      colors[dataIndex] = scope.colorFor(
        _dataKey(item, dataIndex),
        colorAt,
      );
    }
    _dataColors[seriesIndex] = colors;
  }

  VisualMap? _visualMapFor(SeriesModel model, int seriesIndex) {
    if (!VisualMapCapabilities.of(model.type).continuousColor) return null;
    if (colorByOf(model) != 'data') return null;
    return VisualMap.fromOption(
      _option?['visualMap'],
      seriesIndex: seriesIndex,
      series: _option?['series'],
    );
  }

  Color? _visualMapColor(SeriesModel model, VisualMap? map, int dataIndex) {
    if (map == null) return null;
    final value = model.datasetValueAt(dataIndex, map.dimensionToken);
    if (value == null || !value.isFinite) return null;
    return map
        .visualColorAt(
          value,
          fallbackColors: _visualMapFallbackColors,
          rounded: model.type == 'radar',
        )
        .color;
  }

  /// Series name key; falls back to the declaration index when there is no name (ECharts auto names are unique too).
  static String _seriesKey(SeriesModel model, int seriesIndex) {
    final name = model.name;
    return name != null && name.isNotEmpty ? 'name:$name' : 'raw:$seriesIndex';
  }

  /// Data item name key; falls back to the raw data index when there is no
  /// name (ECharts `dataAll.getName(rawIdx) || rawIdx + ''`).
  static String _dataKey(Object? item, int dataIndex) {
    final name = item is Map
        ? item['name']
        : (item is String ? item : null);
    if (name is String && name.isNotEmpty) return 'name:$name';
    if (name is num && name.isFinite) return 'name:$name';
    return 'raw:$dataIndex';
  }
}

/// A single palette scope: name → color + next slot.
class _DataScope {
  final Map<String, Color> _colors = <String, Color>{};
  int _cursor = 0;

  Color colorFor(String key, Color Function(int index) colorAt) {
    final existing = _colors[key];
    if (existing != null) return existing;
    final color = colorAt(_cursor++);
    _colors[key] = color;
    return color;
  }
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

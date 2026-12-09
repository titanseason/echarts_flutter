import 'dart:ui' show Color;

import '../chart/chart_model.dart' show SeriesModel;
import '../theme/theme_model.dart' show parseColor;

/// The cross-series shared palette for pie data items.
///
/// Reference implementation (`.refs/echarts/src/visual/style.ts#dataColorPaletteTask` +
/// `src/model/mixin/palette.ts#getColorFromPalette`):
/// - the palette scope groups by `type + '-' + colorBy`; all pie series with (`colorBy: 'data'`)
///   share one scope; `colorBy: 'series'` does not enter the per-item palette.
/// - the scope's `paletteNameMap` keys by data item `name` to reuse colors; without a name it
///   falls back to the raw `dataIndex` (ECharts `dataAll.getName(rawIdx) || rawIdx + ''`).
/// - only data items whose final color really comes from the palette advance the slot: series / data item explicit
///   `itemStyle.color` takes no slot (ECharts `colorFromPalette == false`).
///
/// So multiple pies consume the same palette slots in turn, and same-named data items (e.g. "Other") keep
/// the same color across series, instead of each series restarting from `palette[0]`.
///
/// **Invariants**
/// - Advance by option's pie series declaration order and each series' data order;
/// - legend hiding does not affect color taking (traverse the raw option, not the visible series);
/// - the renderer still prefers explicit `itemStyle.color`; this class only handles the palette fallback.
class PieColorResolver {
  /// Builds the resolver from the full option + model series.
  ///
  /// When [option] has a `series` array, traverse by it; otherwise fall back to the pie
  /// models in [series] (callers rendering directly without the builder). When dataset materialization leaves the original
  /// `series.data` missing, use the model's `data` as the fallback.
  PieColorResolver({
    required Map<String, dynamic>? option,
    required List<SeriesModel> series,
    required List<Color> palette,
  }) : _palette = palette {
    final modelByIndex = <int, SeriesModel>{
      for (var i = 0; i < series.length; i++) i: series[i],
    };
    var next = 0;
    final rawSeries = option?['series'];
    if (rawSeries is List) {
      for (var seriesIndex = 0; seriesIndex < rawSeries.length; seriesIndex++) {
        final raw = _asMap(rawSeries[seriesIndex]);
        if (raw == null || raw['type'] != 'pie') continue;
        _rawByIndex[seriesIndex] = raw;
        final rawData = raw['data'];
        final data = rawData is List
            ? rawData
            : modelByIndex[seriesIndex]?.data ?? const <Object?>[];
        next = _assign(seriesIndex, raw, data, next);
      }
    }
    if (_rawByIndex.isEmpty) {
      for (var seriesIndex = 0; seriesIndex < series.length; seriesIndex++) {
        final model = series[seriesIndex];
        if (model.type != 'pie') continue;
        _rawByIndex[seriesIndex] = model.raw;
        next = _assign(seriesIndex, model.raw, model.data, next);
      }
    }
  }

  final List<Color> _palette;
  final Map<int, Map<String, dynamic>> _rawByIndex =
      <int, Map<String, dynamic>>{};
  final Map<String, Color> _colorByKey = <String, Color>{};

  /// A data item's color in the shared palette; returns `null` when unresolvable, and the caller falls back to
  /// single-series `dataIndex` color taking (keeping the old behavior without the builder).
  ///
  /// With `colorBy: 'series'`, returns that series' palette color (ECharts does not enter the per-item palette).
  Color? colorOf({
    required int seriesIndex,
    required int dataIndex,
    Object? dataItem,
    int? seriesSlot,
  }) {
    final raw = _rawByIndex[seriesIndex];
    if (raw == null) return null;
    if (raw['colorBy'] == 'series') {
      return _colorAt(seriesSlot ?? seriesIndex);
    }
    final color = _colorByKey[_itemKey(dataItem, dataIndex)];
    if (color != null) return color;
    return _colorAt(dataIndex);
  }

  /// Allocates colors for one pie series' per-item palette; returns the next free slot.
  int _assign(
    int seriesIndex,
    Map<String, dynamic> raw,
    List<Object?> data,
    int next,
  ) {
    if (raw['colorBy'] == 'series') return next;
    if (parseColor(_asMap(raw['itemStyle'])?['color']) != null) return next;

    for (var dataIndex = 0; dataIndex < data.length; dataIndex++) {
      final item = data[dataIndex];
      final key = _itemKey(item, dataIndex);
      if (_colorByKey.containsKey(key)) continue;
      if (item is Map) {
        final itemStyle = _asMap(item['itemStyle']);
        if (parseColor(itemStyle?['color']) != null) continue;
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

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

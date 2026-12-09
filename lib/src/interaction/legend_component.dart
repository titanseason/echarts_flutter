import 'dart:math' as math;
import 'dart:ui'
    show Color, Offset, Paint, PaintingStyle, Path, Radius, RRect, Rect, Size;

import '../chart/chart_model.dart';
import '../chart/data_color_palette.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart';
import '../theme/theme_resolver.dart';
import '../series/fill_style.dart';
import '../series/radar_color.dart';
import '../series/theme_river_data.dart';

/// A legend item: an immutable layout result, with drawing and hit testing sharing the same geometry.
class LegendItem {
  /// Creates a legend item.
  const LegendItem({
    required this.seriesIndex,
    required this.label,
    required this.color,
    required this.hitRect,
    this.seriesType = '',
    this.lineWidth = 2,
    this.symbolSize = 6,
    this.emptySymbol = true,
    this.fill,
    this.dataIndex,
    this.selected = true,
  });

  /// The corresponding series' index in the option.
  final int seriesIndex;

  /// Display text (`legend.data` takes priority; defaults to the series name).
  final String label;

  /// Series color (hidden state is replaced by [buildLegend] with `#CCCCCC`).
  final Color color;

  /// The whole item's hit rectangle: icon + gap + text, with height uniformly the configured `itemHeight`.
  final Rect hitRect;

  /// Series type; `line` / `radar` draw a line + center-dot legend.
  final String seriesType;

  /// Line width of a line legend; `0` draws only the center dot (ECharts `lineStyle.width: 0`).
  final double lineWidth;

  /// Legend center-dot diameter (px).
  final double symbolSize;

  /// `emptyCircle` is a hollow circle; `circle` is a solid circle.
  final bool emptySymbol;

  /// Icon gradient fill; `null` for solid-color series ([color] is the icon color).
  ///
  /// From an ECharts `itemStyle.color` linear-gradient object (e.g. the cyan→green gradient
  /// of the PICTO-01 bar legend). Hidden state is replaced by [buildLegend] with [kLegendHiddenColor].
  final FillStyle? fill;

  /// The data-item index for pie / funnel / themeRiver; `null` for series-level legends.
  final int? dataIndex;

  /// Static selected state (`false` when `legend.selected[name] == false`).
  ///
  /// Interaction visibility of series-level legends is still decided by `hiddenSeries`; this only carries the selected state
  /// already declared in the option (themeRiver can currently only statically close categories).
  final bool selected;
}

/// A legend layout result: height is used for bottom positioning, and [items] are ordered row-major.
///
/// `legend.type: 'scroll'` additionally carries paging info; a plain legend has empty [pages],
/// [pageCount] of 1, and [items] as all legend items (exactly the same as SP4).
class LegendLayout {
  /// Creates the layout.
  const LegendLayout({
    required this.height,
    required this.items,
    required this.config,
    this.chartRect = Rect.zero,
    this.pages = const <List<int>>[],
    this.pageIndex = 0,
    this.pageCount = 1,
    this.showPageController = false,
    this.pagePrevRect,
    this.pageNextRect,
    this.pagePrevIconRect,
    this.pageNextIconRect,
    this.pageTextRect,
    this.pageContentRect,
    this.pageText = '',
  });

  /// The height occupied by the whole legend (excluding the `bottom` offset).
  ///
  /// When scroll shows a paging control bar, the height already includes the row / column space the control bar occupies.
  final double height;

  /// The current page's visible legend items, row-major.
  ///
  /// Only the current page for scroll paging; other items' indices are in [pages].
  final List<LegendItem> items;

  /// The size / text configuration used by this layout; [buildLegend] draws with the same configuration,
  /// ensuring hit geometry and the picture match exactly.
  final LegendConfig config;

  /// The whole canvas size; `global: true` gradient icons use it to convert pixel coordinates.
  final Rect chartRect;

  /// The legend-item indices contained in each page (full legend order, 0-based).
  ///
  /// Empty for plain legends; scroll legends give `[[0, 1, ...]]` even with a single page.
  final List<List<int>> pages;

  /// Current page index (0-based); out-of-range requests are clamped by layout.
  final int pageIndex;

  /// Total page count. 1 for plain legends; 0 for scroll legends with no legend items.
  final int pageCount;

  /// Whether to draw the paging control bar.
  ///
  /// Only looks at whether content overflows the available window (consistent with ECharts' `showController`),
  /// **not** at [pageCount]: a single over-wide item also shows arrows and `1/1`.
  final bool showPageController;

  /// The previous-page arrow's hit rectangle; `null` when the control bar is not shown.
  ///
  /// Expanded to touch-screen size (32×32 by default), centered on [pagePrevIconRect].
  final Rect? pagePrevRect;

  /// The next-page arrow's hit rectangle; `null` when the control bar is not shown.
  final Rect? pageNextRect;

  /// The previous-page triangle arrow’s draw rectangle (about 9×15 horizontal, 15×15 vertical).
  final Rect? pagePrevIconRect;

  /// The next-page triangle arrow’s draw rectangle (about 9×15 horizontal, 15×15 vertical).
  final Rect? pageNextIconRect;

  /// The page-number text `{current}/{total}`’s layout rectangle (top-left + measured size).
  final Rect? pageTextRect;

  /// The current page's content clipping window (legend-local coordinates); `null` when the control bar is not shown.
  ///
  /// When the control bar appears, current-page legend items must be drawn inside this window; over-wide / over-long content is clipped,
  /// never covering arrows or drawing outside the canvas.
  final Rect? pageContentRect;

  /// The page-number text, defaulting to `{current}/{total}`, e.g. `1/2`.
  final String pageText;

  /// Whether the current page can go backward (not the first page).
  bool get canGoPrev => pageIndex > 0;

  /// Whether the current page can go forward (not the last page).
  bool get canGoNext => pageIndex < pageCount - 1;
}

/// Legend layout parameters: parsed from the `legend` option, with illegal values falling back to defaults item by item.
///
/// Supports `itemWidth` / `itemHeight` / `itemGap` / `padding` (positive / non-negative numbers)
/// and `textStyle.color` / `textStyle.fontSize`. The 5px gap between icon and text
/// is not part of the ECharts option and is still fixed by [kLegendIconTextGap].
///
/// `legend.type: 'scroll'` additionally parses `pageButtonPosition` / `pageIconSize` /
/// `pageIconColor` / `pageIconInactiveColor` / `pageTextStyle`.
class LegendConfig {
  /// Creates the configuration; defaults match ECharts plain legends.
  const LegendConfig({
    this.itemWidth = kLegendItemWidth,
    this.itemHeight = kLegendItemHeight,
    this.itemGap = kLegendItemGap,
    this.padding = kLegendPadding,
    this.textColor,
    this.fontSize = kLegendFontSize,
    this.orient = 'horizontal',
    this.type = 'plain',
    this.pageButtonPosition = 'end',
    this.pageIconSize = kLegendPageIconSize,
    this.pageIconColor = kLegendPageIconColor,
    this.pageIconInactiveColor = kLegendPageIconInactiveColor,
    this.pageTextColor = kLegendPageTextColor,
    this.pageTextFontSize = kLegendPageTextFontSize,
  });

  /// Icon width (px).
  final double itemWidth;

  /// Icon height (px), also each item’s hit height.
  final double itemHeight;

  /// Same-row item spacing and row-gap increment (px).
  final double itemGap;

  /// Four-side padding (px).
  final double padding;

  /// Text color; `null` means following the theme text color.
  final Color? textColor;

  /// Text font size (px).
  final double fontSize;

  /// `horizontal` / `vertical` (ECharts `legend.orient`).
  final String orient;

  /// `plain` / `scroll` (ECharts `legend.type`); unknown values become `plain`.
  final String type;

  /// Paging control bar position: `start` (left / top) or `end` (right / bottom).
  final String pageButtonPosition;

  /// Page-turn arrow icon side length (px).
  final double pageIconSize;

  /// Turnable-arrow color; defaults to 6.1 accent50 `#6578BA`.
  final Color pageIconColor;

  /// First / last page unturnable-arrow color; defaults to 6.1 accent10 `#E0E4F2`.
  final Color pageIconInactiveColor;

  /// Page-number text color; defaults to 6.1 `tokens.color.tertiary` `#6D6E73`.
  final Color pageTextColor;

  /// Page-number text font size (px).
  final double pageTextFontSize;

  /// Whether this is currently a scroll legend.
  bool get isScroll => type == 'scroll';

  /// Parses the `legend` configuration from the full option; returns defaults when unconfigured.
  ///
  /// The array form takes the first item (consistent with [layoutLegend]). Non-positive sizes / font sizes, negative
  /// spacing / padding, and non-finite numbers are all treated as unconfigured and fall back item by item.
  static LegendConfig fromOption(Map<String, dynamic>? option) {
    final legend = _legendOption(option);
    if (legend == null) return const LegendConfig();
    final textStyle = legend['textStyle'];
    final style = textStyle is Map ? textStyle : const <Object?, Object?>{};
    final pageTextStyle = legend['pageTextStyle'];
    final pageStyle =
        pageTextStyle is Map ? pageTextStyle : const <Object?, Object?>{};
    return LegendConfig(
      itemWidth: _positive(legend['itemWidth']) ?? kLegendItemWidth,
      itemHeight: _positive(legend['itemHeight']) ?? kLegendItemHeight,
      itemGap: _nonNegative(legend['itemGap']) ?? kLegendItemGap,
      padding: _nonNegative(legend['padding']) ?? kLegendPadding,
      textColor: parseColor(style['color']),
      fontSize: _positive(style['fontSize']) ?? kLegendFontSize,
      orient: legend['orient'] == 'vertical' ? 'vertical' : 'horizontal',
      type: legend['type'] == 'scroll' ? 'scroll' : 'plain',
      pageButtonPosition:
          legend['pageButtonPosition'] == 'start' ? 'start' : 'end',
      pageIconSize: _positive(legend['pageIconSize']) ?? kLegendPageIconSize,
      pageIconColor:
          parseColor(legend['pageIconColor']) ?? kLegendPageIconColor,
      pageIconInactiveColor: parseColor(legend['pageIconInactiveColor']) ??
          kLegendPageIconInactiveColor,
      pageTextColor: parseColor(pageStyle['color']) ?? kLegendPageTextColor,
      pageTextFontSize:
          _positive(pageStyle['fontSize']) ?? kLegendPageTextFontSize,
    );
  }
}

/// Legend icon width default (px).
const double kLegendItemWidth = 25;

/// Legend icon height default (px).
const double kLegendItemHeight = 14;

/// Default horizontal gap between adjacent legend items (px).
const double kLegendItemGap = 8;

/// Default legend left / right / top / bottom padding (px).
const double kLegendPadding = 5;

/// Gap between icon and text (px), not changing with the option.
const double kLegendIconTextGap = 5;

/// Legend text font size default (px).
const double kLegendFontSize = 12;

/// Page-turn arrow icon side-length default (px, ECharts `pageIconSize: 15`).
const double kLegendPageIconSize = 15;

/// Gap between page-turn arrows and page number (px, ECharts `pageButtonItemGap: 5`).
const double kLegendPageButtonItemGap = 5;

/// Page-turn arrow touch hit side length (px); drawing still follows [kLegendPageIconSize].
const double kLegendPageHitSize = 32;

/// Turnable-arrow default color (ECharts 6.1 `tokens.color.accent50`).
const Color kLegendPageIconColor = Color(0xFF6578BA);

/// First / last page unturnable-arrow default color (ECharts 6.1 `tokens.color.accent10`).
const Color kLegendPageIconInactiveColor = Color(0xFFE0E4F2);

/// Page-number text default color (ECharts 6.1 `tokens.color.tertiary`).
const Color kLegendPageTextColor = Color(0xFF6D6E73);

/// Page-number text default font size (px).
const double kLegendPageTextFontSize = 12;

/// Page-number width reservation text: ECharts uses `xx/xx` to estimate the control bar width, avoiding repeated
/// re-layout when the total page count changes (the same trade-off as `ScrollableLegendView`'s FIXME).
const String kLegendPageTextPlaceholder = 'xx/xx';

/// ECharts 6.1 default bottom spacing (`tokens.size.m`).
const double kLegendBottom = 15;

/// The uniform color for hidden items' icons and text.
const Color kLegendHiddenColor = Color(0xFFCCCCCC);

/// Data-item name: `{name: ...}` or array data falling back to category names; returns null when there is no name.
String? _dataItemName(Object? item) {
  if (item is Map) {
    final name = item['name'];
    if (name is String && name.isNotEmpty) return name;
    return null;
  }
  return null;
}

/// The name used by a data-item legend; chord additionally accepts string nodes and numeric `name`s.
String? _legendDataItemName(SeriesModel series, Object? item) {
  if (series.type != 'chord') return _dataItemName(item);
  if (item is String) {
    final text = item.trim();
    return text.isEmpty ? null : item;
  }
  if (item is Map) {
    final name = item['name'];
    if (name is String && name.trim().isNotEmpty) return name;
    if (name is num && name.isFinite) return '$name';
  }
  return null;
}

/// Data-item legend color: a data item's `itemStyle.color` takes priority; chord then falls back to the series'
/// `color` / series `itemStyle.color` (same convention as the renderer's node coloring).
Color _dataItemColor(
  SeriesModel series,
  int dataIndex,
  Object? item,
  DataColorPalette colors,
  int seriesIndex,
) {
  final itemStyle = item is Map ? item['itemStyle'] : null;
  final explicit = parseColor(itemStyle is Map ? itemStyle['color'] : null) ??
      parseColor(series.raw['color']) ??
      parseColor(_asMap(series.raw['itemStyle'])?['color']);
  if (explicit != null) return explicit;
  return colors.colorForData(seriesIndex, dataIndex);
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

double _legendLineWidth(Map<String, dynamic> raw) {
  final lineStyle = raw['lineStyle'];
  final value = lineStyle is Map ? lineStyle['width'] : null;
  return value is num && value.isFinite && value >= 0 ? value.toDouble() : 2;
}

bool _legendEmptySymbol(Map<String, dynamic> raw, ThemeModel theme) {
  final symbol = raw['symbol'];
  if (symbol is String) return symbol != 'circle';
  // ECharts 6.1 dark themes override line.symbol as a solid circle.
  return theme.backgroundColor.computeLuminance() >= 0.5;
}

double _legendSymbolSize(Map<String, dynamic> raw, String type) {
  final value = raw['symbolSize'];
  if (value is num && value.isFinite && value > 0) return value.toDouble();
  if (value is List && value.isNotEmpty) {
    final first = value.first;
    if (first is num && first.isFinite && first > 0) return first.toDouble();
  }
  return type == 'line' || type == 'radar' ? 6 : 10;
}

/// Takes `option['legend']`: the array form takes the first item; non-[Map] values are treated as unconfigured.
Map<Object?, Object?>? _legendOption(Map<String, dynamic>? option) {
  final raw = option?['legend'];
  final first = raw is List ? (raw.isEmpty ? null : raw.first) : raw;
  return first is Map ? first : null;
}

/// Whether `legend.selected[name]` is visible; unconfigured / non-false values are all visible.
bool _legendSelected(Map<Object?, Object?>? legend, String name) {
  final selected = legend?['selected'];
  if (selected is! Map) return true;
  return selected[name] != false;
}

/// What `legend.selectedMode: 'single'` does for different legend forms.
///
/// - [single]: whether single-select mode is on;
/// - [selectedSeries]: the series that should initially be shown in single-select mode (`null` means the current legend
///   is data-item level and cannot be mapped to a series / is not implemented yet);
/// - [coveredSeries]: the candidate series set (the set of series names hit by `legend.data`;
///   when `legend.data` is unconfigured, series with names, consistent with ECharts `LegendModel`'s
///   `potentialData` convention).
///
/// ECharts `LegendModel.optionUpdated`: in single-select mode, the first still-selected item in `legend.selected` wins; when nothing is declared, `legend.data[0]` is picked; when `legend.data` is
/// unconfigured, candidates come from series names (`potentialData`). Data-item names (radar / pie /
/// themeRiver) do not map to series and return an empty [coveredSeries];
/// the caller keeps the existing “data-item click-to-hide is not implemented yet”
/// convention.
({bool single, int? selectedSeries, Set<int> coveredSeries})
    legendSingleSeriesSelection(
  ChartModel model,
  Map<String, dynamic>? option,
) {
  final legend = _legendOption(option);
  if (legend?['selectedMode'] != 'single') {
    return (
      single: false,
      selectedSeries: null,
      coveredSeries: const <int>{},
    );
  }
  final rawData = legend?['data'];
  final names = <String>[];
  if (rawData is List) {
    for (final raw in rawData) {
      if (raw is String) names.add(raw);
    }
  } else {
    for (final series in model.series) {
      final name = series.name;
      if (name != null && name.isNotEmpty) names.add(name);
    }
  }
  if (names.isEmpty) {
    return (
      single: true,
      selectedSeries: null,
      coveredSeries: const <int>{},
    );
  }

  final covered = <int, String>{};
  for (final name in names) {
    final index = _seriesIndexOf(model.series, name);
    if (index < 0 || covered.containsKey(index)) continue;
    covered[index] = name;
  }
  if (covered.isEmpty) {
    return (
      single: true,
      selectedSeries: null,
      coveredSeries: const <int>{},
    );
  }

  final indexByName = <String, int>{
    for (final entry in covered.entries) entry.value: entry.key,
  };
  String? chosen;
  for (final name in names) {
    if (!indexByName.containsKey(name)) continue;
    if (_legendSelected(legend, name)) {
      chosen = name;
      break;
    }
  }
  chosen ??= covered.values.first;
  final selectedSeries =
      covered.entries.firstWhere((entry) => entry.value == chosen).key;
  return (
    single: true,
    selectedSeries: selectedSeries,
    coveredSeries: Set<int>.unmodifiable(covered.keys),
  );
}

/// Finite positive-number parsing: `<= 0` / non-finite / non-numeric values return `null`.
double? _positive(Object? value) {
  if (value is! num) return null;
  final number = value.toDouble();
  return number.isFinite && number > 0 ? number : null;
}

/// Finite non-negative-number parsing: negative / non-finite / non-numeric values return `null`.
double? _nonNegative(Object? value) {
  if (value is! num) return null;
  final number = value.toDouble();
  return number.isFinite && number >= 0 ? number : null;
}

/// Legend `top` offset (px, defaults to 0); only kept for compatibility with old callers.
///
/// Since 6.1, legends default to the bottom and grids no longer make room for legends; new code should read `legend.bottom`.
double legendTopOf(Map<String, dynamic>? option) {
  final legend = _legendOption(option);
  if (legend == null) return 0;
  final top = legend['top'];
  return top is num && top.isFinite ? top.toDouble() : 0;
}

/// Legend `top` / `bottom`: numbers are px, `'15%'` is a percentage of canvas height.
double? _legendOffset(Object? value, double extent) {
  if (value is num) {
    return value.isFinite ? value.toDouble() : null;
  }
  if (value is String) {
    final text = value.trim();
    if (text.endsWith('%')) {
      final pct = double.tryParse(text.substring(0, text.length - 1));
      if (pct != null) return extent * pct / 100;
    }
    return double.tryParse(text);
  }
  return null;
}

/// The legend block's vertical start (canvas-local coordinates, excluding content `padding`).
///
/// Aligned with ECharts `getLayoutRect`'s keyword convention:
/// - `top: 'top'` → 0; `'middle'` / `'center'` → vertically centered;
/// - `top: 'bottom'` → bottom-aligned (`height - blockHeight`);
/// - Explicit numbers / percentages keep the legacy behavior (relative to the canvas top);
/// - When there is no usable `top`, read `bottom` (numbers / percentages are distances from the bottom),
///   defaulting to `bottom: 15`.
double _legendBlockTop(
  Map<Object?, Object?> legend,
  double height,
  double blockHeight,
) {
  final topRaw = legend['top'];
  if (topRaw != null && topRaw != 'auto') {
    if (topRaw is String) {
      switch (topRaw.trim().toLowerCase()) {
        case 'top':
          return 0;
        case 'middle':
        case 'center':
          return (height - blockHeight) / 2;
        case 'bottom':
          return height - blockHeight;
      }
    }
    final offset = _legendOffset(topRaw, height);
    // An explicit but unparsable top matches ECharts' `top = 0` after `parseFloat` fails.
    return offset ?? 0;
  }
  final bottomRaw = legend['bottom'];
  if (bottomRaw != null && bottomRaw != 'auto') {
    if (bottomRaw is String) {
      switch (bottomRaw.trim().toLowerCase()) {
        case 'bottom':
          return height - blockHeight;
        case 'middle':
        case 'center':
          return (height - blockHeight) / 2;
        case 'top':
          return 0;
      }
    }
    final offset = _legendOffset(bottomRaw, height);
    if (offset != null) return height - offset - blockHeight;
  }
  return height - kLegendBottom - blockHeight;
}

/// A legend row's horizontal start (canvas-local coordinates, already carrying the content `padding` semantics).
///
/// ECharts `getLayoutRect`'s legal keywords for `left` / `right`:
/// `'left'` (0), `'center'` (centered), `'right'` (right-aligned). Numbers / percentages
/// are still handled as “distances from the corresponding edge”; when there is no `left`, `right` takes effect.
double _legendRowLeft(
  Map<Object?, Object?> legend,
  double width,
  double rowWidth,
  double padding,
) {
  double? align(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'left':
        return padding;
      case 'center':
      case 'middle':
        return (width - rowWidth) / 2;
      case 'right':
        return width - rowWidth - padding;
    }
    return null;
  }

  final leftRaw = legend['left'];
  if (leftRaw is String) {
    final aligned = align(leftRaw);
    if (aligned != null) return aligned;
  }
  final left = _legendOffset(leftRaw, width);
  if (left != null) return left + padding;
  final rightRaw = legend['right'];
  if (rightRaw is String) {
    final aligned = align(rightRaw);
    if (aligned != null) return aligned;
  }
  final right = _legendOffset(rightRaw, width);
  if (right != null) return width - right - rowWidth - padding;
  return (width - rowWidth) / 2;
}

/// Computes the legend layout; returns `null` when unconfigured / `show: false` / the canvas has no size.
///
/// Arranged horizontally, wrapping automatically by `chartRect.width - padding * 2`; each row is aligned by `left`
/// (`center` default / `left` / `right`). When `legend.data` is unconfigured, generate from the ECharts candidate set:
/// data-item types (pie / funnel / chord / radar / themeRiver) use data-item names, other types only take named series;
/// the candidate set is deduplicated by name, keeping the first occurrence, and unnamed series are not shown.
/// When `legend.data` is configured, it is a **name allowlist**: each item matches the first same-named series in data order,
/// unmatched items are ignored, and unlisted series are not shown (consistent with ECharts);
/// the allowlist itself is also deduplicated
/// by name.
///
/// With `legend.type: 'scroll'`, horizontal is always a single row and vertical always a single column, paged by available width /
/// height; [page] is the requested page (0-based), clamped by this function when out of range.
LegendLayout? layoutLegend({
  required ChartModel model,
  required Map<String, dynamic> option,
  required ThemeModel theme,
  required TextMeasurer measurer,
  required Rect chartRect,
  required Set<int> hiddenSeries,
  int page = 0,
  DataColorPalette? dataColors,
}) {
  final legend = _legendOption(option);
  if (legend == null || legend['show'] == false) return null;
  if (!chartRect.width.isFinite || !chartRect.height.isFinite) return null;
  if (chartRect.width <= 0 || chartRect.height <= 0) return null;

  final labelsRaw = legend['data'];
  final legendData = labelsRaw is List ? labelsRaw : null;
  final config = LegendConfig.fromOption(option);
  final style = theme.textStyle.copyWith(
    fontSize: config.fontSize,
    color: config.textColor ?? theme.axisLabelColor,
  );
  final optionResolved = resolveTheme(
    theme: theme,
    optionOverrides: option,
  );
  // Shares the same slot / name map with ChartBuilder; when layoutLegend is called standalone,
  // build immediately by the same convention, ensuring legend colors match the actual drawing.
  final colors = dataColors ??
      DataColorPalette(
        series: model.series,
        palette: optionResolved.colorPalette,
        option: option,
        visualMapFallbackColors: optionResolved.gradientColor,
      );
  final radarColors = RadarColorResolver(
    option: option,
    series: model.series,
    palette: optionResolved.colorPalette,
    visualMapFallbackColors: optionResolved.gradientColor,
    dataColors: colors,
  );
  final radarVisualMaps = <int, RadarVisualMapResolver>{};

  /// Data-item legend color: radar follows the shared palette / visualMap; other `colorBy:'data'`
  /// types follow the public resolver's per-item scope, while `colorBy:'series'` falls back to the series color.
  Color dataItemColor(
    SeriesModel series,
    int seriesIndex,
    int dataIndex,
    Object? item,
  ) {
    if (series.type != 'radar') {
      final itemStyle = item is Map ? item['itemStyle'] : null;
      final Color? explicit = parseColor(
        itemStyle is Map ? itemStyle['color'] : null,
      );
      if (series.type == 'chord') {
        // A chord's node-color priority has one more layer than the generic per-item scope: series.color /
        // series itemStyle.color; explicit colors never occupy a slot anyway.
        return _dataItemColor(series, dataIndex, item, colors, seriesIndex);
      }
      return colors.colorForData(
        seriesIndex,
        dataIndex,
        dataName: _legendDataItemName(series, item),
        explicit: explicit,
      );
    }
    final visualMap = radarVisualMaps.putIfAbsent(
      seriesIndex,
      () => RadarVisualMapResolver(
        option: option['visualMap'],
        seriesIndex: seriesIndex,
        fallbackColors: optionResolved.gradientColor,
      ),
    );
    final visualColor = visualMap.colorOf(radarValuesOf(item));
    return radarFillColor(
      palette: radarColors,
      seriesIndex: seriesIndex,
      seriesRaw: series.raw,
      dataIndex: dataIndex,
      dataItem: item,
      visualMapColor: visualColor,
    );
  }

  _LegendEntry entryFor(SeriesModel series, int seriesIndex, String label) {
    final textSize = measurer.measure(TextSpec(text: label, style: style));
    return _LegendEntry(
      seriesIndex: seriesIndex,
      label: label,
      color: colors.colorForSeries(seriesIndex),
      fill: colors.fillForSeries(seriesIndex),
      width: config.itemWidth + kLegendIconTextGap + textSize.width,
      seriesType: series.type,
      lineWidth: _legendLineWidth(series.raw),
      symbolSize: _legendSymbolSize(series.raw, series.type),
      emptySymbol: _legendEmptySymbol(series.raw, theme),
      dataIndex: null,
    );
  }

  /// themeRiver category legend items: the text is the category name, and the color is taken by the category’s first-appearance index.
  ///
  /// Items with `legend.selected[name] == false` are still drawn, but [LegendItem.selected]
  /// is false; the renderer removes that category from the stack using the same option.
  _LegendEntry themeRiverEntryFor(
    SeriesModel series,
    int seriesIndex,
    String label,
    int categoryIndex,
  ) {
    final textSize = measurer.measure(TextSpec(text: label, style: style));
    final resolved = resolveTheme(
      theme: theme,
      optionOverrides: option,
      seriesOverrides: series.raw,
    );
    return _LegendEntry(
      seriesIndex: seriesIndex,
      label: label,
      color: resolved.colorAt(categoryIndex),
      width: config.itemWidth + kLegendIconTextGap + textSize.width,
      seriesType: series.type,
      lineWidth: 2,
      symbolSize: 10,
      emptySymbol: false,
      dataIndex: categoryIndex,
      selected: _legendSelected(legend, label),
    );
  }

  final entries = <_LegendEntry>[];
  if (legendData != null) {
    // Consistent with ECharts: legend.data is a **name allowlist**, displayed in data order;
    // each entry matches the first same-named series, and unmatched entries are ignored directly.
    // The allowlist itself must also be deduplicated by name (LegendModel#_updateData uses
    // legendNameMap to filter duplicates, keeping the first).
    final seen = <String>{};
    for (final raw in legendData) {
      if (raw is! String) continue;
      if (!seen.add(raw)) continue;
      final seriesIndex = _seriesIndexOf(model.series, raw);
      if (seriesIndex >= 0) {
        entries.add(entryFor(model.series[seriesIndex], seriesIndex, raw));
        continue;
      }
      // For pie / funnel / chord / radar, `legend.data` is data-item names, not series names.
      var matched = false;
      for (var i = 0; i < model.series.length; i++) {
        final series = model.series[i];
        if (series.type != 'pie' &&
            series.type != 'funnel' &&
            series.type != 'chord' &&
            series.type != 'radar') {
          continue;
        }
        for (var d = 0; d < series.data.length; d++) {
          final item = series.data[d];
          if (_legendDataItemName(series, item) != raw) continue;
          final color = dataItemColor(series, i, d, item);
          final textSize = measurer.measure(TextSpec(text: raw, style: style));
          entries.add(_LegendEntry(
            seriesIndex: i,
            label: raw,
            color: color,
            width: config.itemWidth + kLegendIconTextGap + textSize.width,
            seriesType: series.type,
            lineWidth: 2,
            symbolSize: 10,
            emptySymbol: false,
            dataIndex: d,
          ));
          matched = true;
          break;
        }
        if (matched) break;
      }
      if (matched) continue;
      // For themeRiver, `legend.data` is category names (component 2 of `[x, value, category]`),
      // not dataIndex.
      for (var i = 0; i < model.series.length; i++) {
        final series = model.series[i];
        if (series.type != 'themeRiver') continue;
        final categories = ThemeRiverData.categoriesOf(series.data);
        final categoryIndex = categories.indexOf(raw);
        if (categoryIndex < 0) continue;
        entries.add(themeRiverEntryFor(series, i, raw, categoryIndex));
        break;
      }
    }
  } else {
    // When `legend.data` is unconfigured, generate from the ECharts `LegendModel#_updateData` candidate set:
    // data-item types (pie / funnel / chord / radar / themeRiver) collect each series' data-item names, other types only take **named** series;
    // the whole candidate set is deduplicated by name, keeping the first occurrence (same-named items across series show only one).
    // Unnamed series do not enter the legend
    // (no more `series$i` fallback names).
    //
    // Known gap: a data-item-level legend click only hides the first matching series' data item;
    // same-named data items across pies do not toggle together (the existing convention of `LegendItem.dataIndex`).
    final seen = <String>{};
    for (var i = 0; i < model.series.length; i++) {
      final series = model.series[i];
      // For pie / funnel, legend items are **data-item names**, not series names (ECharts default).
      if (series.type == 'themeRiver') {
        final categories = ThemeRiverData.categoriesOf(series.data);
        for (var c = 0; c < categories.length; c++) {
          if (!seen.add(categories[c])) continue;
          entries.add(themeRiverEntryFor(series, i, categories[c], c));
        }
        continue;
      }
      if (series.type == 'pie' ||
          series.type == 'funnel' ||
          series.type == 'chord' ||
          series.type == 'radar') {
        for (var d = 0; d < series.data.length; d++) {
          final item = series.data[d];
          final label = _legendDataItemName(series, item);
          if (label == null || label.isEmpty) continue;
          if (!seen.add(label)) continue;
          final color = dataItemColor(series, i, d, item);
          final textSize =
              measurer.measure(TextSpec(text: label, style: style));
          entries.add(_LegendEntry(
            seriesIndex: i,
            label: label,
            color: color,
            width: config.itemWidth + kLegendIconTextGap + textSize.width,
            seriesType: series.type,
            lineWidth: 2,
            symbolSize: 10,
            emptySymbol: false,
            dataIndex: d,
          ));
        }
        continue;
      }
      final name = series.name;
      if (name == null || name.isEmpty) continue;
      if (!seen.add(name)) continue;
      entries.add(entryFor(series, i, name));
    }
  }

  // `selectedMode: 'single'`: initially only the first selected item is kept (the one explicitly declared in `legend.selected`
  // takes priority), and the rest are greyed out. Series-level legend visibility is synced by ChartBuilder's
  // hiddenSeries; data-item-level click-to-hide is still a gap (see LegendItem.dataIndex).
  if (legend['selectedMode'] == 'single' && entries.isNotEmpty) {
    String? chosen;
    // Runtime state takes priority: after a click toggles, ChartBuilder puts the “only visible series” into
    // hiddenSeries; layout must follow it, or all items would be greyed out.
    for (final entry in entries) {
      if (entry.dataIndex == null &&
          !hiddenSeries.contains(entry.seriesIndex)) {
        chosen = entry.label;
        break;
      }
    }
    if (chosen == null) {
      for (final entry in entries) {
        if (_legendSelected(legend, entry.label)) {
          chosen = entry.label;
          break;
        }
      }
    }
    chosen ??= entries.first.label;
    for (var i = 0; i < entries.length; i++) {
      entries[i] = entries[i].copyWith(selected: entries[i].label == chosen);
    }
  }

  if (config.isScroll) {
    return _layoutScrollLegend(
      entries: entries,
      legend: legend,
      config: config,
      chartRect: chartRect,
      theme: theme,
      measurer: measurer,
      page: page,
    );
  }

  final vertical = config.orient == 'vertical';
  final availableWidth = chartRect.width - config.padding * 2;
  final rows = <List<_LegendEntry>>[];
  if (vertical) {
    // Vertical legends: one item per row, with the whole block width taken from the widest item.
    for (final entry in entries) {
      rows.add(<_LegendEntry>[entry]);
    }
  } else {
    var row = <_LegendEntry>[];
    var rowWidth = 0.0;
    for (final entry in entries) {
      final gap = row.isEmpty ? 0.0 : config.itemGap;
      if (row.isNotEmpty && rowWidth + gap + entry.width > availableWidth) {
        rows.add(row);
        row = <_LegendEntry>[];
        rowWidth = 0;
      }
      rowWidth += (row.isEmpty ? 0.0 : config.itemGap) + entry.width;
      row.add(entry);
    }
    if (row.isNotEmpty) rows.add(row);
  }

  final height = rows.isEmpty
      ? 0.0
      : math.max(
          0.0,
          rows.length * (config.itemHeight + config.itemGap) +
              config.padding * 2 -
              config.itemGap,
        );
  // ECharts `getLayoutRect`: top / bottom support top|middle|bottom keywords;
  // 6.1 defaults to placing the legend at the canvas bottom (bottom: 15).
  final blockTop = _legendBlockTop(legend, chartRect.height, height);
  final items = <LegendItem>[];
  var y = chartRect.top + blockTop + config.padding;
  final blockWidth =
      vertical ? entries.fold<double>(0, (w, e) => math.max(w, e.width)) : 0.0;
  for (final rowItems in rows) {
    final rowWidth =
        vertical ? blockWidth : _rowWidth(rowItems, config.itemGap);
    final startX = chartRect.left +
        _legendRowLeft(legend, chartRect.width, rowWidth, config.padding);
    var x = startX;
    for (final entry in rowItems) {
      items.add(LegendItem(
        seriesIndex: entry.seriesIndex,
        label: entry.label,
        color: entry.color,
        hitRect: Rect.fromLTWH(x, y, entry.width, config.itemHeight),
        seriesType: entry.seriesType,
        lineWidth: entry.lineWidth,
        symbolSize: entry.symbolSize,
        emptySymbol: entry.emptySymbol,
        fill: entry.fill,
        dataIndex: entry.dataIndex,
        selected: entry.selected,
      ));
      x += entry.width + config.itemGap;
    }
    y += config.itemHeight + config.itemGap;
  }

  return LegendLayout(
    height: height,
    items: List<LegendItem>.unmodifiable(items),
    config: config,
    chartRect: chartRect,
  );
}

/// Scroll legend paging layout.
///
/// Horizontal: a single row, with the content window = available width - control bar width - gap; vertical: a single column,
/// with the content window = available height - control bar height - gap. When content fits, the control bar is not shown
/// (consistent with ECharts `showController = contentRect > maxSize`).
LegendLayout _layoutScrollLegend({
  required List<_LegendEntry> entries,
  required Map<Object?, Object?> legend,
  required LegendConfig config,
  required Rect chartRect,
  required ThemeModel theme,
  required TextMeasurer measurer,
  required int page,
}) {
  final vertical = config.orient == 'vertical';
  final padding = config.padding;
  final pageStyle = theme.textStyle.copyWith(
    fontSize: config.pageTextFontSize,
    color: config.pageTextColor,
  );
  final placeholderSize = measurer.measure(
    TextSpec(text: kLegendPageTextPlaceholder, style: pageStyle),
  );
  final iconSize = config.pageIconSize;
  // ECharts horizontal arrow path is 12x20, about 9x15 after aspect-fitting into 15x15;
  // vertical arrow path is 20x20, still 15x15 after aspect-fitting.
  final iconSlotWidth = vertical ? iconSize : iconSize * 0.6;
  final hitSize = math.max(kLegendPageHitSize, iconSize);
  final controllerHeight = math.max(iconSize, placeholderSize.height);
  final totalWidth = chartRect.width - padding * 2;
  // Vertical paging must compute the window from the actual top / bottom positioning, or with bottom:15 the legend
  // would exceed the available area, blockTop would go negative, and the first row would be clipped.
  // Keyword top / bottom windows are computed from the conservative default bottom; the final block position is still decided by
  // `_legendBlockTop` (keywords do not affect paging content size).
  final topOffset = _legendOffset(legend['top'], chartRect.height);
  final bottomOffset =
      _legendOffset(legend['bottom'], chartRect.height) ?? kLegendBottom;
  final verticalWindowHeight = math.max(
    0.0,
    topOffset != null
        ? chartRect.height - topOffset - padding * 2
        : chartRect.height - bottomOffset - padding * 2,
  );

  // The control bar width depends on the page-number text width; the page-number text depends on the total page count. First reserve with `xx/xx`
  // placeholder (same as ECharts), then iterate with the actual `1/N` until stable, avoiding the over-wide
  // placeholder text shrinking each page’s capacity and producing an extra page.
  var pageTextWidth = placeholderSize.width;
  var controllerWidth =
      iconSlotWidth * 2 + kLegendPageButtonItemGap * 2 + pageTextWidth;
  final List<List<int>> pages;
  final bool showController;
  if (entries.isEmpty) {
    pages = <List<int>>[];
    showController = false;
  } else if (vertical) {
    final contentHeight =
        _stackHeight(entries.length, config.itemHeight, config.itemGap);
    if (contentHeight <= verticalWindowHeight) {
      pages = <List<int>>[
        <int>[for (var i = 0; i < entries.length; i++) i],
      ];
      showController = false;
    } else {
      final available = math.max(
        1.0,
        verticalWindowHeight - controllerHeight - config.itemGap,
      );
      pages = _paginateEntries(entries, available, config, vertical: true);
      // On overflow, show the controller: even a single over-tall item gets `1/1` and unturnable arrows.
      showController = true;
    }
  } else {
    final contentWidth = _rowWidth(entries, config.itemGap);
    if (contentWidth <= totalWidth) {
      pages = <List<int>>[
        <int>[for (var i = 0; i < entries.length; i++) i],
      ];
      showController = false;
    } else {
      var computed = const <List<int>>[];
      for (var attempt = 0; attempt < 4; attempt++) {
        controllerWidth =
            iconSlotWidth * 2 + kLegendPageButtonItemGap * 2 + pageTextWidth;
        final available =
            math.max(1.0, totalWidth - controllerWidth - config.itemGap);
        computed =
            _paginateEntries(entries, available, config, vertical: false);
        final measured = measurer.measure(TextSpec(
          text: '1/${computed.length}',
          style: pageStyle,
        ));
        if ((measured.width - pageTextWidth).abs() < 0.001) break;
        pageTextWidth = measured.width;
      }
      pages = computed;
      controllerWidth =
          iconSlotWidth * 2 + kLegendPageButtonItemGap * 2 + pageTextWidth;
      showController = true;
    }
  }

  final pageCount = pages.length;
  final pageIndex = pageCount == 0 ? 0 : page.clamp(0, pageCount - 1).toInt();
  final pageText = pageCount == 0 ? '0/0' : '${pageIndex + 1}/$pageCount';
  final actualPageTextSize = pageCount == 0
      ? Size.zero
      : measurer.measure(TextSpec(text: pageText, style: pageStyle));
  if (vertical) {
    // Vertical paging only depends on text height; widths are tightened by the actual page numbers once the page count is known,
    // avoiding the over-wide placeholder text inflating the whole column width.
    pageTextWidth = actualPageTextSize.width;
    controllerWidth =
        iconSlotWidth * 2 + kLegendPageButtonItemGap * 2 + pageTextWidth;
  }

  final maxPageHeight = pages.isEmpty
      ? 0.0
      : pages
          .map((List<int> indexes) =>
              _stackHeight(indexes.length, config.itemHeight, config.itemGap))
          .reduce(math.max);
  final rowHeight = showController
      ? math.max(config.itemHeight, controllerHeight)
      : config.itemHeight;
  final height = entries.isEmpty
      ? 0.0
      : vertical
          ? maxPageHeight +
              (showController ? controllerHeight + config.itemGap : 0) +
              padding * 2
          : rowHeight + padding * 2;

  final anchoredTop = chartRect.top +
      _legendBlockTop(legend, chartRect.height, height) +
      padding;
  // An extremely narrow / short canvas may not fit even one row + control bar; at least ensure the start does not land outside the canvas
  // above, with the remaining content clipped by clip.
  final blockTop = math.max(chartRect.top + padding, anchoredTop);

  final items = <LegendItem>[];
  Rect? pagePrevRect;
  Rect? pageNextRect;
  Rect? pagePrevIconRect;
  Rect? pageNextIconRect;
  Rect? pageTextRect;
  Rect? pageContentRect;

  void addItem(_LegendEntry entry, Rect hitRect) {
    items.add(LegendItem(
      seriesIndex: entry.seriesIndex,
      label: entry.label,
      color: entry.color,
      hitRect: hitRect,
      seriesType: entry.seriesType,
      lineWidth: entry.lineWidth,
      symbolSize: entry.symbolSize,
      emptySymbol: entry.emptySymbol,
      dataIndex: entry.dataIndex,
      selected: entry.selected,
    ));
  }

  /// Horizontal control bar: prev / page number / next laid out in order, hugging the content window’s start/end edges.
  void layoutHorizontalController(double rowTop) {
    final x0 = chartRect.left + padding;
    final controllerX = config.pageButtonPosition == 'start'
        ? x0
        : chartRect.right - padding - controllerWidth;
    final iconTop = rowTop + (rowHeight - iconSize) / 2;
    final prevX = controllerX;
    final textX = prevX + iconSlotWidth + kLegendPageButtonItemGap;
    final nextX = textX + pageTextWidth + kLegendPageButtonItemGap;
    pagePrevIconRect = Rect.fromLTWH(prevX, iconTop, iconSlotWidth, iconSize);
    pageNextIconRect = Rect.fromLTWH(nextX, iconTop, iconSlotWidth, iconSize);
    pagePrevRect = Rect.fromCenter(
      center: pagePrevIconRect!.center,
      width: hitSize,
      height: hitSize,
    );
    pageNextRect = Rect.fromCenter(
      center: pageNextIconRect!.center,
      width: hitSize,
      height: hitSize,
    );
    pageTextRect = Rect.fromLTWH(
      textX + (pageTextWidth - actualPageTextSize.width) / 2,
      rowTop + (rowHeight - actualPageTextSize.height) / 2,
      actualPageTextSize.width,
      actualPageTextSize.height,
    );
  }

  if (vertical) {
    final contentTop = showController && config.pageButtonPosition == 'start'
        ? blockTop + controllerHeight + config.itemGap
        : blockTop;
    final controllerTop = showController && config.pageButtonPosition == 'start'
        ? blockTop
        : blockTop + maxPageHeight + config.itemGap;
    final contentHeight =
        math.max(0.0, verticalWindowHeight - controllerHeight - config.itemGap);
    var blockWidth = entries.fold<double>(
      0,
      (double width, _LegendEntry entry) => math.max(width, entry.width),
    );
    if (showController) {
      blockWidth = math.min(
        math.max(blockWidth, controllerWidth),
        totalWidth,
      );
    }
    final startX = chartRect.left +
        _legendRowLeft(legend, chartRect.width, blockWidth, padding);
    if (showController) {
      pageContentRect = Rect.fromLTWH(
        startX,
        contentTop,
        blockWidth,
        contentHeight,
      );
    }
    var y = contentTop;
    for (final index in pages.isEmpty ? const <int>[] : pages[pageIndex]) {
      final entry = entries[index];
      addItem(entry, Rect.fromLTWH(startX, y, entry.width, config.itemHeight));
      y += config.itemHeight + config.itemGap;
    }
    if (showController) {
      final controllerX = startX + (blockWidth - controllerWidth) / 2;
      final iconTop = controllerTop + (controllerHeight - iconSize) / 2;
      final prevX = controllerX;
      final textX = prevX + iconSlotWidth + kLegendPageButtonItemGap;
      final nextX = textX + pageTextWidth + kLegendPageButtonItemGap;
      pagePrevIconRect = Rect.fromLTWH(prevX, iconTop, iconSlotWidth, iconSize);
      pageNextIconRect = Rect.fromLTWH(nextX, iconTop, iconSlotWidth, iconSize);
      pagePrevRect = Rect.fromCenter(
        center: pagePrevIconRect!.center,
        width: hitSize,
        height: hitSize,
      );
      pageNextRect = Rect.fromCenter(
        center: pageNextIconRect!.center,
        width: hitSize,
        height: hitSize,
      );
      pageTextRect = Rect.fromLTWH(
        textX + (pageTextWidth - actualPageTextSize.width) / 2,
        controllerTop + (controllerHeight - actualPageTextSize.height) / 2,
        actualPageTextSize.width,
        actualPageTextSize.height,
      );
    }
  } else {
    final itemTop = blockTop + (rowHeight - config.itemHeight) / 2;
    final pageIndexes = pages.isEmpty ? const <int>[] : pages[pageIndex];
    double startX;
    if (showController) {
      // When the control bar appears, the content window fills the available width; the start edge is decided by pageButtonPosition.
      startX = chartRect.left + padding;
      layoutHorizontalController(blockTop);
      if (config.pageButtonPosition == 'start') {
        startX += controllerWidth + config.itemGap;
      }
      pageContentRect = Rect.fromLTWH(
        startX,
        blockTop,
        math.max(0.0, totalWidth - controllerWidth - config.itemGap),
        rowHeight,
      );
    } else {
      // When there is no control bar, align the whole row by left, same as plain legends.
      final rowWidth = _rowWidth(entries, config.itemGap);
      startX = chartRect.left +
          _legendRowLeft(legend, chartRect.width, rowWidth, padding);
    }
    var x = startX;
    for (final index in pageIndexes) {
      final entry = entries[index];
      addItem(entry, Rect.fromLTWH(x, itemTop, entry.width, config.itemHeight));
      x += entry.width + config.itemGap;
    }
  }

  return LegendLayout(
    height: height,
    items: List<LegendItem>.unmodifiable(items),
    config: config,
    chartRect: chartRect,
    pages: List<List<int>>.unmodifiable(
      pages.map((List<int> indexes) => List<int>.unmodifiable(indexes)),
    ),
    pageIndex: pageIndex,
    pageCount: pageCount,
    showPageController: showController,
    pagePrevRect: pagePrevRect,
    pageNextRect: pageNextRect,
    pagePrevIconRect: pagePrevIconRect,
    pageNextIconRect: pageNextIconRect,
    pageTextRect: pageTextRect,
    pageContentRect: pageContentRect,
    pageText: pageText,
  );
}

/// The stacked size of n items in one column / row (including item gaps).
double _stackHeight(int count, double itemHeight, double itemGap) {
  if (count <= 0) return 0;
  return count * itemHeight + (count - 1) * itemGap;
}

/// Pages entries by the main-axis available size; each page has at least one item, and pages do not overlap.
List<List<int>> _paginateEntries(
  List<_LegendEntry> entries,
  double available,
  LegendConfig config, {
  required bool vertical,
}) {
  final pages = <List<int>>[];
  var current = <int>[];
  var used = 0.0;
  for (var i = 0; i < entries.length; i++) {
    final extent = vertical ? config.itemHeight : entries[i].width;
    final gap = current.isEmpty ? 0.0 : config.itemGap;
    if (current.isNotEmpty && used + gap + extent > available) {
      pages.add(current);
      current = <int>[];
      used = 0;
    }
    used += (current.isEmpty ? 0.0 : config.itemGap) + extent;
    current.add(i);
  }
  if (current.isNotEmpty) pages.add(current);
  return pages;
}

/// Builds the legend element tree: outer id `legend`, each item group id `legend:{seriesIndex}`.
///
/// Child elements (icons / text) carry no id; after a hit they resolve to the legend item via the parent chain; hidden items can still be hit
/// (clicking restores visibility), only their icons and text are uniformly [kLegendHiddenColor].
/// `update()` is not called before returning; the caller (foreground root) refreshes uniformly.
GroupElement buildLegend({
  required LegendLayout layout,
  required ThemeModel theme,
  required TextMeasurer measurer,
  required Set<int> hiddenSeries,
}) {
  final group = GroupElement(id: 'legend');
  final config = layout.config;
  final style = theme.textStyle.copyWith(
    fontSize: config.fontSize,
    color: config.textColor ?? theme.axisLabelColor,
  );
  // When the control bar appears, current-page content is uniformly placed in a container with a clipRect: over-wide / over-long items
  // are drawn from a stable start then clipped, never covering arrows or drawing outside the canvas.
  final GroupElement? pageContent =
      layout.showPageController && layout.pageContentRect != null
          ? (GroupElement()..clipRect = layout.pageContentRect)
          : null;
  for (final item in layout.items) {
    final hidden = hiddenSeries.contains(item.seriesIndex) || !item.selected;
    final color = hidden ? kLegendHiddenColor : item.color;
    final textColor = hidden ? kLegendHiddenColor : style.color;
    final itemGroup = GroupElement(
      id: item.dataIndex == null
          ? 'legend:${item.seriesIndex}'
          : 'legend:${item.seriesIndex}:${item.dataIndex}',
    );
    final iconRect = Rect.fromLTWH(
      item.hitRect.left,
      item.hitRect.top,
      config.itemWidth,
      config.itemHeight,
    );
    // Gradient icons generate their shader from the icon’s own bounding box; a `global: true` gradient needs whole-
    // canvas coordinates, falling back to the icon rectangle when layout carries no chartRect (a hand-built LegendLayout).
    final gradientRect = layout.chartRect.isEmpty ? iconRect : layout.chartRect;
    final iconFill = hidden ? null : item.fill;
    if (item.seriesType == 'line') {
      // ECharts 6.1 line/radar legends: a horizontal line + center dot; when lineStyle.width = 0, only
      // the center dot remains (the gradient stacked area chart legend is this form).
      final midY = iconRect.center.dy;
      if (item.lineWidth > 0) {
        itemGroup.add(PathElement(
          path: Path()
            ..moveTo(iconRect.left, midY)
            ..lineTo(iconRect.right, midY),
          stroke: Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = item.lineWidth,
          strokeWidth: item.lineWidth,
        ));
      }
      final radius = config.itemHeight * 0.4;
      itemGroup.add(PathElement(
        path: Path()
          ..addOval(Rect.fromCircle(center: iconRect.center, radius: radius)),
        fill: Paint()..color = item.emptySymbol ? theme.backgroundColor : color,
        stroke: item.emptySymbol
            ? (Paint()
              ..color = color
              ..style = PaintingStyle.stroke)
            : null,
        strokeWidth: item.emptySymbol ? 1 : 0,
      ));
    } else if (item.seriesType == 'scatter') {
      final circle = Rect.fromCircle(
        center: iconRect.center,
        radius: config.itemHeight * 0.4,
      );
      itemGroup.add(PathElement(
        path: Path()..addOval(circle),
        fill: iconFill?.paint(circle, chartRect: gradientRect) ??
            (Paint()..color = color),
      ));
    } else {
      itemGroup.add(PathElement(
        path: Path()
          ..addRRect(
              RRect.fromRectAndRadius(iconRect, const Radius.circular(2))),
        fill: iconFill?.paint(iconRect, chartRect: gradientRect) ??
            (Paint()..color = color),
      ));
    }
    itemGroup.add(TextElement(
      measurer: measurer,
      spec: TextSpec(text: item.label, style: style.copyWith(color: textColor)),
      offset: Offset(
        item.hitRect.left + config.itemWidth + kLegendIconTextGap,
        item.hitRect.top,
      ),
    ));
    (pageContent ?? group).add(itemGroup);
  }
  if (pageContent != null) group.add(pageContent);
  if (layout.showPageController &&
      layout.pagePrevRect != null &&
      layout.pageNextRect != null) {
    final vertical = config.orient == 'vertical';
    final prevColor =
        layout.canGoPrev ? config.pageIconColor : config.pageIconInactiveColor;
    final nextColor =
        layout.canGoNext ? config.pageIconColor : config.pageIconInactiveColor;

    Path triangle(Rect rect, {required bool pointsBack}) {
      final path = Path();
      if (vertical) {
        // Vertical: prev points up, next points down.
        if (pointsBack) {
          path
            ..moveTo(rect.left, rect.bottom)
            ..lineTo(rect.right, rect.bottom)
            ..lineTo(rect.center.dx, rect.top);
        } else {
          path
            ..moveTo(rect.left, rect.top)
            ..lineTo(rect.right, rect.top)
            ..lineTo(rect.center.dx, rect.bottom);
        }
      } else if (pointsBack) {
        // Horizontal: prev points left, next points right.
        path
          ..moveTo(rect.right, rect.top)
          ..lineTo(rect.right, rect.bottom)
          ..lineTo(rect.left, rect.center.dy);
      } else {
        path
          ..moveTo(rect.left, rect.top)
          ..lineTo(rect.left, rect.bottom)
          ..lineTo(rect.right, rect.center.dy);
      }
      return path..close();
    }

    group.add(PathElement(
      id: 'legend:pagePrev',
      path: triangle(layout.pagePrevIconRect!, pointsBack: true),
      fill: Paint()..color = prevColor,
      hitRect: layout.pagePrevRect,
    ));
    final textRect = layout.pageTextRect;
    if (textRect != null) {
      group.add(
        TextElement(
          measurer: measurer,
          spec: TextSpec(
            text: layout.pageText,
            style: theme.textStyle.copyWith(
              fontSize: config.pageTextFontSize,
              color: config.pageTextColor,
            ),
          ),
          offset: textRect.topLeft,
        )..hitTestEnabled = false,
      );
    }
    group.add(PathElement(
      id: 'legend:pageNext',
      path: triangle(layout.pageNextIconRect!, pointsBack: false),
      fill: Paint()..color = nextColor,
      hitRect: layout.pageNextRect,
    ));
  }
  return group;
}

/// The index of the first series whose name equals [name]; returns `-1` when there is none.
///
/// On duplicate names, take the first, consistent with ECharts legend’s “bind by name” convention.
int _seriesIndexOf(List<SeriesModel> series, String name) {
  for (var i = 0; i < series.length; i++) {
    if (series[i].name == name) return i;
  }
  return -1;
}

double _rowWidth(List<_LegendEntry> row, double gap) {
  var width = 0.0;
  for (var i = 0; i < row.length; i++) {
    if (i > 0) width += gap;
    width += row[i].width;
  }
  return width;
}

class _LegendEntry {
  const _LegendEntry({
    required this.seriesIndex,
    required this.label,
    required this.color,
    required this.width,
    required this.seriesType,
    required this.lineWidth,
    required this.symbolSize,
    required this.emptySymbol,
    this.fill,
    this.dataIndex,
    this.selected = true,
  });

  final int seriesIndex;
  final String label;
  final Color color;
  final double width;
  final String seriesType;
  final double lineWidth;
  final double symbolSize;
  final bool emptySymbol;
  final FillStyle? fill;
  final int? dataIndex;
  final bool selected;

  _LegendEntry copyWith({bool? selected}) => _LegendEntry(
        seriesIndex: seriesIndex,
        label: label,
        color: color,
        width: width,
        seriesType: seriesType,
        lineWidth: lineWidth,
        symbolSize: symbolSize,
        emptySymbol: emptySymbol,
        fill: fill,
        dataIndex: dataIndex,
        selected: selected ?? this.selected,
      );
}

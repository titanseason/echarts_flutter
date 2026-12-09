import '../coord/single_axis.dart' show parseSingleAxisValue;

/// One parsed themeRiver data item (`[x, value, category]`) sample.
class ThemeRiverSample {
  /// Creates a sample.
  const ThemeRiverSample({
    required this.dataIndex,
    required this.x,
    required this.value,
    required this.category,
    required this.rawX,
  });

  /// The raw `series.data` index (for interaction ids / tooltips).
  final int dataIndex;

  /// The parsed x (milliseconds for a time axis, numbers for a value axis).
  final double x;

  /// The parsed value.
  final double value;

  /// The category name.
  final String category;

  /// The raw x component (for debugging / tests).
  final Object? rawX;
}

/// One category's river layer: samples in ascending x.
class ThemeRiverLayer {
  /// Creates a layer.
  const ThemeRiverLayer({
    required this.name,
    required this.categoryIndex,
    required this.samples,
    required this.valuesByX,
    required this.dataIndexByX,
  });

  /// The category name.
  final String name;

  /// The category's first-appearance order in the data (decides coloring and stacking order).
  final int categoryIndex;

  /// Samples already sorted by ascending x, beyond the raw data order.
  final List<ThemeRiverSample> samples;

  /// x → value; a missing x counts as 0 (ECharts `fixData`'s zero-fill semantics).
  final Map<double, double> valuesByX;

  /// x → raw dataIndex; a missing x has no real sample.
  final Map<double, int> dataIndexByX;

  /// The value at the [x]-th time point; missing returns 0.
  double valueAt(double x) => valuesByX[x] ?? 0;
}

/// The themeRiver data normalization result: category groups + global x axis sequence.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/themeRiver/ThemeRiverSeries.ts#fixData` (group by category, fill missing
///   x with 0)
/// - `#getLayerSeries` (layers in ascending time order)
/// - `src/chart/themeRiver/themeRiverLayout.ts#computeBaseline` (centered baseline)
///
/// **Invariants**
/// - Only accepts `[x, value, category]` (or `{value: [...]}`) triples; data items with non-finite x / value,
///   an empty category, or illegal item shapes are **skipped as a whole**, without affecting other
///   layers.
/// - Category order = first-appearance order in the data; [xs] is all legal samples' x, deduplicated and ascending.
/// - When a category is missing at some x, it joins stacking as 0 (same as ECharts `fixData`).
class ThemeRiverData {
  ThemeRiverData._({
    required this.layers,
    required this.xs,
    required this.xIndex,
    required this.categories,
    required this.categoryByDataIndex,
    required this.skippedX,
  });

  /// Layers in category first-appearance order.
  final List<ThemeRiverLayer> layers;

  /// The global deduplicated ascending x sequence.
  final List<double> xs;

  /// x → [xs] index; replaces linear `List.indexOf` lookups in the renderer.
  final Map<double, int> xIndex;

  /// All categories (first-appearance order).
  final List<String> categories;

  /// Raw dataIndex → category name; used for reverse lookup of interaction targets.
  final Map<int, String> categoryByDataIndex;

  /// The count of data items whose value / category are legal but x is unparseable (unknown category names / illegal dates).
  final int skippedX;

  /// Parses `series.data`; returns `null` when no data is legal.
  ///
  /// When [categoryLabels] is non-empty, map x strings to indexes by the `singleAxis.type: 'category'` category table; otherwise parse x as numbers / dates. Unparseable x counts into
  /// [skippedX], with the renderer logging one de-dupe debug line — never silently pushed to 0.
  static ThemeRiverData? parse(
    List<Object?> data, {
    List<Object?>? categoryLabels,
  }) {
    final categories = <String>[];
    final byCategory = <String, List<ThemeRiverSample>>{};
    final categoryByDataIndex = <int, String>{};
    final xs = <double>{};
    var skippedX = 0;

    for (var i = 0; i < data.length; i++) {
      final triple = _tripleOf(data[i]);
      if (triple == null) continue;
      final categoryRaw = triple[2];
      if (categoryRaw is! String || categoryRaw.trim().isEmpty) continue;
      final category = categoryRaw.trim();
      final value = _numberOf(triple[1]);
      if (value == null || !value.isFinite) continue;
      final x = _resolveX(triple[0], categoryLabels);
      if (x == null || !x.isFinite) {
        skippedX++;
        continue;
      }

      if (!byCategory.containsKey(category)) {
        categories.add(category);
        byCategory[category] = <ThemeRiverSample>[];
      }
      byCategory[category]!.add(ThemeRiverSample(
        dataIndex: i,
        x: x,
        value: value,
        category: category,
        rawX: triple[0],
      ));
      categoryByDataIndex[i] = category;
      xs.add(x);
    }
    if (categories.isEmpty || xs.isEmpty) return null;

    final sortedX = xs.toList()..sort();
    final xIndex = <double, int>{
      for (var i = 0; i < sortedX.length; i++) sortedX[i]: i,
    };
    final layers = <ThemeRiverLayer>[];
    for (var c = 0; c < categories.length; c++) {
      final name = categories[c];
      final samples = byCategory[name]!..sort((a, b) => a.x.compareTo(b.x));
      layers.add(ThemeRiverLayer(
        name: name,
        categoryIndex: c,
        samples: List<ThemeRiverSample>.unmodifiable(samples),
        valuesByX: <double, double>{
          for (final sample in samples) sample.x: sample.value,
        },
        dataIndexByX: <double, int>{
          for (final sample in samples) sample.x: sample.dataIndex,
        },
      ));
    }
    return ThemeRiverData._(
      layers: List<ThemeRiverLayer>.unmodifiable(layers),
      xs: List<double>.unmodifiable(sortedX),
      xIndex: Map<double, int>.unmodifiable(xIndex),
      categories: List<String>.unmodifiable(categories),
      categoryByDataIndex: Map<int, String>.unmodifiable(categoryByDataIndex),
      skippedX: skippedX,
    );
  }

  /// Only extracts category names (for legend layout; x / value legality not required).
  ///
  /// Matches [parse]'s category order: first-appearance order in the data.
  static List<String> categoriesOf(List<Object?> data) {
    final categories = <String>[];
    for (final item in data) {
      final triple = _tripleOf(item);
      if (triple == null) continue;
      final raw = triple[2];
      if (raw is! String || raw.trim().isEmpty) continue;
      final name = raw.trim();
      if (!categories.contains(name)) categories.add(name);
    }
    return List<String>.unmodifiable(categories);
  }

  /// The total height of visible layers at the [x]-th time point (the stacked sum).
  double totalAt(
    double x, {
    required Iterable<ThemeRiverLayer> layers,
  }) {
    var total = 0.0;
    for (final layer in layers) {
      total += layer.valueAt(x);
    }
    return total;
  }

  /// x component → number: category axes map by `singleAxis.data`, other axes go through generic parsing.
  ///
  /// Category axis match order: numeric index (0..count-1) → category name string. Unknown category names /
  /// out-of-range indexes return `null` (counted into [skippedX]), never silently landing on 0.
  static double? _resolveX(Object? raw, List<Object?>? categoryLabels) {
    if (categoryLabels == null || categoryLabels.isEmpty) {
      return parseSingleAxisValue(raw);
    }
    final count = categoryLabels.length;
    if (raw is num) {
      final index = raw.toDouble();
      return index.isFinite && index >= 0 && index < count ? index : null;
    }
    if (raw is! String) return null;
    final text = raw.trim();
    if (text.isEmpty) return null;
    final numeric = double.tryParse(text);
    if (numeric != null) {
      return numeric.isFinite && numeric >= 0 && numeric < count
          ? numeric
          : null;
    }
    for (var i = 0; i < count; i++) {
      if ('${categoryLabels[i]}' == text) return i.toDouble();
    }
    return null;
  }

  /// An `[x, value, category]` triple; `{value: [...]}` is likewise accepted.
  static List<Object?>? _tripleOf(Object? item) {
    final values = item is List
        ? item
        : item is Map && item['value'] is List
            ? item['value'] as List
            : null;
    if (values == null || values.length < 3) return null;
    return values;
  }

  static double? _numberOf(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }
}

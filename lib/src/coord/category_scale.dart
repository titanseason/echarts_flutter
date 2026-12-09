import 'scale.dart';
import 'tick.dart';

/// Category scale (category axis), aligned with ECharts' `OrdinalScale`.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/scale/Ordinal.ts` (range `[0, count - 1]`, `getLabel`)
/// - `src/scale/helper.ts#ordinalScaleCreateTicks` (one tick per category)
///
/// **Invariant**: the range is the index range `[0, count - 1]`, `normalize(i) = i / (count - 1)`.
/// `boundaryGap` does **not** belong to the scale layer: the half-step offset is the coordinate layer’s (`CartesianCoord`) job,
/// so ticks land at the two ends of `[0, 1]`, not at the centers.
///
/// Degenerate cases: when `count == 1`, [`normalize`] is fixed at `0.5` (the single category is centered);
/// when `count == 0`, [`normalize`] returns `0` and [`ticks`] is empty.
class CategoryScale implements Scale {
  /// Creates a category scale.
  ///
  /// [data] is the category list, in display order on the axis; `null` is a legal category placeholder.
  /// Consistent with the ECharts `OrdinalScale` constructor: for `Map` elements, the `value` key is taken
  /// (`{'value': 'Mon'}` → `'Mon'`).
  CategoryScale({required List<Object?> data})
      : _data = List<Object?>.unmodifiable(data.map(_unwrapValue));

  final List<Object?> _data;

  /// Number of categories.
  int get count => _data.length;

  /// The [index]-th category; out of bounds returns `null` (aligned with `List` out-of-bounds semantics, without throwing).
  Object? valueAt(int index) =>
      index >= 0 && index < _data.length ? _data[index] : null;

  /// Lower bound of the data domain: always `0` (category indices start at 0).
  @override
  num get min => 0;

  /// Upper bound of the data domain: `count - 1`; `0` for empty data (degenerate interval).
  @override
  num get max => _data.isEmpty ? 0 : _data.length - 1;

  @override
  double normalize(num value) {
    final n = _data.length;
    if (n == 0) {
      return 0;
    }
    if (n == 1) {
      return 0.5;
    }
    // Out-of-range indices are not clipped (see the `Scale.normalize` contract).
    return value / (n - 1);
  }

  /// The inverse of [normalize], returning a category index.
  ///
  /// Consistent with ECharts' `OrdinalScale.scale`: `mathRound` takes the nearest index, and
  /// out-of-range values are not clipped, so upper layers can judge.
  @override
  num invert(double t) {
    final n = _data.length;
    if (n <= 1) {
      return 0;
    }
    return (t * (n - 1)).round();
  }

  /// One tick per category, with `value` as the index and `label` as the category text.
  ///
  /// Category axes have no “segment count”, so [count] is ignored (aligned with ECharts
  /// `ordinalScaleCreateTicks`: ticks are produced one by one per category).
  @override
  List<Tick> ticks({int? count}) => List<Tick>.unmodifiable(
        List<Tick>.generate(
          _data.length,
          (i) => Tick(i, _formatLabel(_data[i])),
          growable: false,
        ),
      );

  /// ECharts `getLabel`: a `null` category outputs an empty string; everything else uses `toString`.
  static String _formatLabel(Object? value) => value?.toString() ?? '';

  /// `OrdinalScale` construction: `isObject(item) ? item.value : item`.
  static Object? _unwrapValue(Object? item) =>
      item is Map && item.containsKey('value') ? item['value'] : item;
}

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../coord/category_scale.dart' show CategoryScale;
import '../coord/polar_coord.dart';

/// Polar axis roles (judged by the caller from PolarCoord's scales).
typedef PolarAxisRole = ({bool angleCategory, bool radiusCategory});

  /// Polar axis role: a category scale is a `CategoryScale`.
PolarAxisRole polarAxisRoleOf(PolarCoord coord) => (
      angleCategory: coord.angleScale is CategoryScale,
      radiusCategory: coord.radiusScale is CategoryScale,
    );

/// One polar data item's `(radius, angle)` under the `line` / `scatter` rules.
///
/// Value-taking rules aligned with ECharts `pointsLayout` + `polarDimensions = ['radius', 'angle']`:
/// - two value axes: `[radius, angle]`, radius takes component 0, angle takes component 1;
///   stacking accumulates by ECharts' first dimension (radius);
/// - angle axis category + radius value: radius takes **component 0** (a scalar is itself), angle takes
///   the component's category value (index / category name match), defaulting back to dataIndex;
/// - radius axis category + angle value: radius takes dataIndex, angle takes component 1 (a scalar is itself);
/// - two categories: radius takes component 0, angle takes component 1 (scatter punch card rule).
///
/// Returning `null` means the point lacks a value / component, and the caller should handle it as a breakpoint.
class PolarDataReader {
  /// Precompute the component columns once, avoiding O(n²) from repeating `componentValues` per point.
  PolarDataReader(SeriesContext context, this.role, {PolarCoord? coord})
      : _model = context.model,
        _stackBase = context.stackBase,
        _components0 = context.model.componentValues(0),
        _components1 = context.model.componentValues(1),
        _values = context.model.polarValues(
          angleCategory: role.angleCategory,
          radiusCategory: role.radiusCategory,
        ),
        _coord = coord;

  final SeriesModel _model;
  final PolarAxisRole role;
  final List<num?> _stackBase;
  final List<num?> _components0;
  final List<num?> _components1;
  final List<num?> _values;
  final PolarCoord? _coord;

  /// Data item count.
  int get length => _model.data.length;

  /// The [index]-th data item's stack baseline; no stacking / out of range returns `null`.
  num? stackBaseAt(int index) =>
      index >= 0 && index < _stackBase.length ? _stackBase[index] : null;

  /// The [index]-th data item's main value (before stacking); missing returns `null`.
  num? valueAt(int index) =>
      index >= 0 && index < _values.length ? _values[index] : null;

  /// The main value column (before stacking), reused by tooltip / label / interaction registration.
  List<num?> get values => _values;

  /// The [index]-th polar data item; missing / breakpoint returns `null`.
  ({num radius, num angle, num value})? at(int index) {
    final rawValue = valueAt(index);
    final base = stackBaseAt(index);

    if (role.angleCategory && !role.radiusCategory) {
      if (rawValue == null) return null;
      return (
        radius: rawValue + (base ?? 0),
        angle: _angleAt(index),
        value: rawValue,
      );
    }
    if (role.radiusCategory && !role.angleCategory) {
      if (rawValue == null) return null;
      return (
        radius: _radiusAt(index),
        angle: rawValue + (base ?? 0),
        value: rawValue,
      );
    }

    // Two value axes / two category axes: component 0 = radius, component 1 = angle.
    final radiusRaw = _component(_components0, index);
    final angleRaw = _component(_components1, index);
    if (radiusRaw == null || angleRaw == null) return null;
    if (role.angleCategory || role.radiusCategory) {
      // With both category axes, no stacking is needed (indexes themselves carry no numeric semantics).
      return (radius: radiusRaw, angle: angleRaw, value: rawValue ?? angleRaw);
    }
    return (
      radius: radiusRaw + (base ?? 0),
      angle: angleRaw,
      value: rawValue ?? angleRaw,
    );
  }

  /// Angle axis category value: the list's second component wins (numeric index or category name), otherwise dataIndex.
  ///
  /// A scalar's component 1 falls back to itself and cannot count as an angle value; use [SeriesModel.componentCountAt]
  /// to distinguish "only a main value" from a real `[radius, angle]` list.
  num _angleAt(int index) {
    if (_model.componentCountAt(index) < 2) return index;
    final pairAngle = _pointComponent(index, 1);
    final numeric = _asNum(pairAngle);
    if (numeric != null) return numeric;
    final category = _categoryIndex(_coord?.angleScale, pairAngle);
    return category ?? index;
  }

  /// Radius axis category value: the list's first component wins (numeric index or category name), otherwise dataIndex.
  num _radiusAt(int index) {
    if (_model.componentCountAt(index) < 2) return index;
    final pairRadius = _pointComponent(index, 0);
    final numeric = _asNum(pairRadius);
    if (numeric != null) return numeric;
    final category = _categoryIndex(_coord?.radiusScale, pairRadius);
    return category ?? index;
  }

  /// Reads the [index]-th data item's [position]-th raw component.
  Object? _pointComponent(int index, int position) {
    if (index < 0 || index >= _model.data.length) return null;
    final item = _model.data[index];
    final values = item is List
        ? item
        : item is Map && item['value'] is List
            ? item['value'] as List
            : null;
    if (values == null || position < 0 || position >= values.length) {
      return null;
    }
    return values[position];
  }

  static num? _component(List<num?> values, int index) =>
      index >= 0 && index < values.length ? values[index] : null;

  static num? _asNum(Object? value) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value.trim());
    return null;
  }

  /// Category name → index; returns `null` when the scale is not a category axis / not found.
  static int? _categoryIndex(Object? scale, Object? value) {
    if (scale is! CategoryScale || value == null) return null;
    final text = value.toString();
    for (var i = 0; i < scale.count; i++) {
      if (scale.valueAt(i)?.toString() == text) return i;
    }
    return null;
  }
}

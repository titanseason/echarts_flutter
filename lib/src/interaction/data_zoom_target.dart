/// A dataZoom entry → the x-axis / y-axis target it actually binds to.
///
/// This round supports initial windows and interactive zooming (inside wheel / drag) for x axis 0 / y axis 0,
/// so the builder / slider / initial state must first determine which axis a dataZoom binds to:
/// - Explicit `xAxisIndex`: the listed axes;
/// - Only `yAxisIndex` written: a y target, not participating in x filtering; the initial window and inside interaction both
///   act on y axis 0;
/// - Neither written: ECharts binds the first axis in that direction by default, by `orient` (default horizontal);
/// this implementation binds y axis 0 for `orient: 'vertical'`, and horizontal (default)
/// is handled as an x target, equivalent to axis 0 for a single x axis, and explicitly rejected by
/// the builder for multiple x axes because not all axes can be supported.
class DataZoomXTarget {
  /// Creates a target-parsing result.
  const DataZoomXTarget({
    required this.targetsX,
    required this.implicitAllX,
    required this.axisIndices,
  });

  /// Whether it is an x-axis zoom entry.
  final bool targetsX;

  /// With no `xAxisIndex` / `yAxisIndex` written and orient not vertical, the default binding covers
  /// all x axes.
  final bool implicitAllX;

  /// Explicitly listed x-axis indices (deduplicated, in declaration order); empty when implicitly covering all axes.
  final List<int> axisIndices;

  /// Whether x axis 0 is covered explicitly / implicitly.
  bool get targetsX0 => targetsX && (implicitAllX || axisIndices.contains(0));
}

/// Parses the x target of a dataZoom entry.
DataZoomXTarget dataZoomXTargetOf(Map<Object?, Object?> entry) {
  final rawX = entry['xAxisIndex'];
  if (rawX != null) {
    final indices = _axisIndices(rawX);
    return DataZoomXTarget(
      targetsX: indices.isNotEmpty,
      implicitAllX: false,
      axisIndices: List<int>.unmodifiable(indices),
    );
  }
  final rawY = entry['yAxisIndex'];
  if (rawY != null) {
    return const DataZoomXTarget(
      targetsX: false,
      implicitAllX: false,
      axisIndices: <int>[],
    );
  }
  // With no axis written: ECharts' `_fillAutoTargetAxisByOrient` picks axes by orient.
  if (entry['orient'] == 'vertical') {
    return const DataZoomXTarget(
      targetsX: false,
      implicitAllX: false,
      axisIndices: <int>[],
    );
  }
  return const DataZoomXTarget(
    targetsX: true,
    implicitAllX: true,
    axisIndices: <int>[],
  );
}

/// Whether this dataZoom entry targets x axis 0 (y-only / non-0 axes do not count).
bool dataZoomTargetsX0(Map<Object?, Object?> entry) =>
    dataZoomXTargetOf(entry).targetsX0;

/// The y-axis target of a dataZoom entry.
///
/// Symmetric to [DataZoomXTarget], with rules following ECharts'
/// `DataZoomModel#_fillAutoTargetAxisByOrient`：
/// - Explicit `yAxisIndex`: the listed axes;
/// - Only `xAxisIndex` written: does not auto-bind y;
/// - Neither written and `orient: 'vertical'`: binds the first y axis (handled as 0 in this implementation);
/// - Otherwise (default horizontal): does not bind y.
/// Empty arrays / `'none'` / illegal items do not count.
class DataZoomYTarget {
  /// Creates a target-parsing result.
  const DataZoomYTarget({
    required this.targetsY,
    required this.axisIndices,
    this.implicitFirstY = false,
  });

  /// Whether y-axis targets are listed.
  final bool targetsY;

  /// Explicitly listed y-axis indices (deduplicated, in declaration order); empty for an implicit first axis.
  final List<int> axisIndices;

  /// With no axis target written and `orient: 'vertical'`, the first y axis is bound per ECharts.
  final bool implicitFirstY;

  /// Whether y axis 0 is covered explicitly / implicitly.
  bool get targetsY0 => targetsY && (implicitFirstY || axisIndices.contains(0));
}

/// Parses the y target of a dataZoom entry.
DataZoomYTarget dataZoomYTargetOf(Map<Object?, Object?> entry) {
  final rawY = entry['yAxisIndex'];
  if (rawY != null) {
    final indices = _axisIndices(rawY);
    return DataZoomYTarget(
      targetsY: indices.isNotEmpty,
      axisIndices: List<int>.unmodifiable(indices),
    );
  }
  // When xAxisIndex is written, ECharts already has an explicit target and no longer auto-adds y by orient.
  if (entry['xAxisIndex'] != null) {
    return const DataZoomYTarget(targetsY: false, axisIndices: <int>[]);
  }
  if (entry['orient'] == 'vertical') {
    return const DataZoomYTarget(
      targetsY: true,
      axisIndices: <int>[],
      implicitFirstY: true,
    );
  }
  return const DataZoomYTarget(targetsY: false, axisIndices: <int>[]);
}

/// Whether this dataZoom entry targets y axis 0 as the initial window / inside interaction target.
bool dataZoomTargetsY0(Map<Object?, Object?> entry) =>
    dataZoomYTargetOf(entry).targetsY0;

/// dataZoom's `filterMode`, defaulting to `'filter'` (ECharts `DataZoomModel`).
///
/// Only legal strings are passed through; `null` / non-strings / unknown values are all handled as the default `'filter'`,
/// consistent with ECharts' `get('filterMode')` default convention. The y category window currently
/// only implements `'filter'` / `'weakFilter'`; `'none'` / `'empty'` are explicitly
/// warned about by the model layer (see `zoomedChartModel`).
String dataZoomFilterModeOf(Map<Object?, Object?> entry) {
  final raw = entry['filterMode'];
  if (raw == 'none' || raw == 'weakFilter' || raw == 'empty') {
    return raw as String;
  }
  return 'filter';
}

/// Enumerates the type-legal dataZoom entries in an option.
///
/// `type` defaults to `slider`; unknown types (including `select`) are skipped, avoiding mistaking an unrecognized
/// component for x-axis zooming.
Iterable<Map<Object?, Object?>> dataZoomOptionEntries(Object? raw) sync* {
  final entries = raw is List ? raw : <Object?>[raw];
  for (final entry in entries) {
    if (entry is! Map) continue;
    final type = entry['type'];
    if (type != null && type != 'inside' && type != 'slider') continue;
    yield entry;
  }
}

/// `xAxisIndex` supports numbers / numeric strings / lists; illegal items are ignored and results are deduplicated.
List<int> _axisIndices(Object? raw) {
  final values = raw is List ? raw : <Object?>[raw];
  final out = <int>[];
  for (final value in values) {
    final index = _asInt(value);
    if (index == null || out.contains(index)) continue;
    out.add(index);
  }
  return out;
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

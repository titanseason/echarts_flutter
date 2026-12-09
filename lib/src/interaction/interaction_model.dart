import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data' show Float32List, Float64List, Int32List;
import 'dart:ui' show Color, Offset, Rect;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/large_data_policy.dart';
import '../coord/cartesian_coord.dart';
import '../coord/polar_coord.dart';

/// A render-time snapshot of an interactive data point: value, pixel anchor, color, and stable id.
///
/// Reference implementation: SP4 technical design §3.2. Registered by each series renderer while drawing via
/// `SeriesContext.collector`, and aggregated by [ChartBuilder] into [InteractionModel].
///
/// **Invariants**
/// - [pixel] is an **anchor** (bar top / sector midpoint / cell center, etc., see §3.3), not
///   an element bounding box; tooltip positioning and axis snapping only recognize it.
/// - [color] is the color the renderer draws in the **normal state**, and must match the no-emphasis case;
///   on hover, an element may be lightened, but the tooltip marker still takes this normal color (same as ECharts).
/// - [value] is the raw data value (stacked series are not replaced by cumulative values): `num`, a candlestick is
///   `[open, close, low, high]`; radar’s per-dimension values go in [dimensions].
/// - Anchors must be finite coordinates; they are never modified after construction (immutable).
class SeriesPoint {
  /// Creates a data point; normally constructed by renderers, not directly by callers.
  const SeriesPoint({
    required this.seriesIndex,
    required this.dataIndex,
    required this.seriesType,
    required this.seriesName,
    required this.dataName,
    required this.value,
    required this.pixel,
    required this.color,
    this.percent,
    this.dimensions,
    this.dimensionTexts,
  });

  /// The series' index in the option (matching `series:{seriesIndex}:item:{dataIndex}`).
  final int seriesIndex;

  /// The data item's original index in `series.data` (no misalignment after filtering nulls).
  final int dataIndex;

  /// Series type (`line` / `bar` / ...).
  final String seriesType;

  /// Series name; an empty string when unconfigured.
  final String seriesName;

  /// Data item name (the `{name, value}` form); an empty string when unconfigured.
  final String dataName;

  /// Raw data value: `num` (a four-element list for candlesticks); `null` for radar, see [dimensions].
  final Object? value;

  /// The data point's anchor pixel; guaranteed finite.
  final Offset pixel;

  /// The color the renderer actually draws (the tooltip marker takes it).
  final Color color;

  /// Percentage (0..100, pie / funnel); `null` for other series.
  final double? percent;

  /// Radar multi-dimension values (in indicator order); `null` for other series.
  final List<num>? dimensions;

  /// Per-dimension display texts (in axis / indicator order); used by `parallel` and `chord`.
  ///
  /// Difference from [dimensions]: category dimensions (e.g. `"Good"`) cannot fit in a `List<num>`;
  /// the **already-formatted** per-dimension texts are saved here, and the tooltip displays them row by row without re-parsing the
  /// raw data. `chord` convention: item 0 is the node total, item 1 is the incoming link count.
  final List<String>? dimensionTexts;

  @override
  String toString() => 'SeriesPoint(series: $seriesIndex, item: $dataIndex, '
      'type: $seriesType, value: $value, pixel: $pixel)';
}

/// The render-time data point collector: created fresh each frame by [ChartBuilder] and injected into
/// `SeriesContext.collector`; series renderers only register.
///
/// **Invariants**
/// - Points with non-finite anchors (`NaN` / `Infinity`) are dropped directly: the interaction layer never propagates NaN;
/// - Append-only: renderers cannot get a reference list of registered points to pollute in reverse;
/// - [points] is a read-only view, with length matching registration order.
class InteractionCollector {
  /// Segments in registration order: a single [SeriesPoint] or a batch of [BulkPoints].
  ///
  /// Using “segments” instead of “a per-point list + a bulk list” keeps the relative order of interleaved
  /// `add → addBulk → add` registrations after materialization:
  /// when tooltip / axisPointer hit the same position, points are taken by **first-registered priority**, and a wrong order
  /// would display a different data item.
  final List<Object> _segments = <Object>[];

  /// The materialized point list after bulk registration; any new registration invalidates it.
  List<SeriesPoint>? _materialized;

  /// The read-only point list in registration order.
  ///
  /// Materialization on bulk registration ([addBulk]) is deferred until the first real read: a build frame only pays the cost of flattening
  /// the array, and interaction paths like tooltip / axisPointer are what construct [SeriesPoint].
  List<SeriesPoint> get points {
    final cached = _materialized;
    if (cached != null) return cached;
    final result = <SeriesPoint>[];
    for (final segment in _segments) {
      if (segment is SeriesPoint) {
        result.add(segment);
      } else {
        result.addAll((segment as BulkPoints).materialize());
      }
    }
    return _materialized = UnmodifiableListView<SeriesPoint>(result);
  }

  /// The number of registered points before materialization.
  int get length {
    final cached = _materialized;
    if (cached != null) return cached.length;
    var total = 0;
    for (final segment in _segments) {
      total += segment is SeriesPoint ? 1 : (segment as BulkPoints).length;
    }
    return total;
  }

  /// Registers one data point; silently drops it when the anchor is non-finite (defensive fallback; normal renderers already filter).
  void add(SeriesPoint point) {
    if (!point.pixel.dx.isFinite || !point.pixel.dy.isFinite) return;
    _segments.add(point);
    _materialized = null;
  }

  /// Bulk-registers a batch of same-series data points: flat arrays are booked without constructing [SeriesPoint] one by one.
  ///
  /// Materialization only happens when a point-access path of [points] / [InteractionModel] is called;
  /// interleaved registration with per-point [add] keeps the overall registration order (per-point first, then bulk, in-array order within a bulk,
  /// in call order between segments).
  void addBulk(BulkPoints bulk) {
    if (bulk.length <= 0) return;
    _segments.add(bulk);
    _materialized = null;
  }
}

/// The flat registration of a batch of same-series data points.
///
/// One-to-one with [SeriesPoint], only replacing per-point objects with flat arrays: a 20k-cell heatmap and similar
/// scenes save 20k object allocations per build frame, with materialization cost deferred to interaction paths.
class BulkPoints {
  BulkPoints({
    required this.seriesIndex,
    required this.seriesType,
    required this.seriesName,
    required Int32List dataIndices,
    required Float32List pixels,
    required Int32List colors,
    required Float64List values,
    this.dataNames,
  })  : _dataIndices = dataIndices,
        _pixels = pixels,
        _colors = colors,
        _values = values {
    assert(
      pixels.length == dataIndices.length * 2,
      'pixels must hold two doubles per point',
    );
    assert(colors.length == dataIndices.length, 'colors length mismatch');
    assert(
      values.length == dataIndices.length,
      'values must hold one double per point',
    );
    assert(
      dataNames == null || dataNames!.length == dataIndices.length,
      'dataNames length mismatch',
    );
  }

  final int seriesIndex;
  final String seriesType;
  final String seriesName;
  final List<String>? dataNames;
  final Int32List _dataIndices;
  final Float32List _pixels;
  final Int32List _colors;
  final Float64List _values;

  /// The number of points in this batch.
  int get length => _dataIndices.length;

  /// Materializes into a [SeriesPoint] list (in array order).
  List<SeriesPoint> materialize() => <SeriesPoint>[
        for (var i = 0; i < length; i++) pointAt(i),
      ];

  /// The [index]-th point; out of range throws [RangeError] (same as [List]).
  SeriesPoint pointAt(int index) {
    RangeError.checkValidIndex(index, this, 'index', length);
    final dx = _pixels[index * 2];
    final dy = _pixels[index * 2 + 1];
    return SeriesPoint(
      seriesIndex: seriesIndex,
      dataIndex: _dataIndices[index],
      seriesType: seriesType,
      seriesName: seriesName,
      dataName: dataNames?[index] ?? '',
      value: _values[index],
      pixel: Offset(dx, dy),
      color: Color(_colors[index]),
    );
  }
}

/// A frame's interaction model: all data points + coordinate systems + layout rectangles + series list.
///
/// Reference implementation: SP4 technical design §3.2. tooltip / axisPointer only read this model; this class holds no
/// Widget and knows no component configuration.
///
/// **Invariants**
/// - [points] is a snapshot copy of [InteractionCollector], unchanged after building;
/// - `itemAt` hits uniquely by `(seriesIndex, dataIndex)` (duplicate registrations take the first);
/// - `pointsNearX` only considers finite anchors of **cartesian** series, returning at most
///   one point per series (the x-nearest one); non-cartesian series (pie / radar / gauge / funnel) do not participate.
class InteractionModel {
  /// Creates the model; normally assembled by [ChartBuilder.buildInto] after rendering completes.
  InteractionModel({
    required List<SeriesPoint> points,
    required this.cartesian,
    required this.plotRect,
    required this.chartRect,
    required List<SeriesModel> series,
    this.polar,
    List<CartesainCoord> coords = const <CartesainCoord>[],
    Map<int, CartesainCoord>? coordBySeries,
    this.xAxisPositions = const <String>[],
    this.yAxisPositions = const <String>[],
  })  : _explicitPoints = List<SeriesPoint>.unmodifiable(points),
        _collector = null,
        series = List<SeriesModel>.unmodifiable(series),
        coords = List<CartesainCoord>.unmodifiable(
          coords.isNotEmpty
              ? coords
              : <CartesainCoord>[if (cartesian != null) cartesian],
        ),
        _coordBySeries = coordBySeries == null
            ? null
            : Map<int, CartesainCoord>.unmodifiable(coordBySeries) {
    // Small point sets build the index immediately; point sets above the threshold defer the 10k–20k hash insertions to the first
    // `itemAt` (see performance design §4.6), so a build frame only pays the cost of one traversal copy.
    if (this.points.length <= LargeDataPolicy.interactionIndexThreshold) {
      _byKey = _buildItemIndex();
    }
  }

  /// Builds the model directly from a collector: bulk-registered points stay lazy and are not materialized in the build frame.
  ///
  /// Identical to the main constructor except for the point source, for [ChartBuilder] to use on the bulk path.
  InteractionModel.fromCollector({
    required InteractionCollector collector,
    required this.cartesian,
    required this.plotRect,
    required this.chartRect,
    required List<SeriesModel> series,
    this.polar,
    List<CartesainCoord> coords = const <CartesainCoord>[],
    Map<int, CartesainCoord>? coordBySeries,
    this.xAxisPositions = const <String>[],
    this.yAxisPositions = const <String>[],
  })  : _explicitPoints = null,
        _collector = collector,
        series = List<SeriesModel>.unmodifiable(series),
        coords = List<CartesainCoord>.unmodifiable(
          coords.isNotEmpty
              ? coords
              : <CartesainCoord>[if (cartesian != null) cartesian],
        ),
        _coordBySeries = coordBySeries == null
            ? null
            : Map<int, CartesainCoord>.unmodifiable(coordBySeries) {
    if (collector.length <= LargeDataPolicy.interactionIndexThreshold) {
      _byKey = _buildItemIndex();
    }
  }

  List<SeriesPoint>? _explicitPoints;
  final InteractionCollector? _collector;

  /// All data points, in render registration order.
  ///
  /// On bulk registration ([InteractionCollector.addBulk]), [SeriesPoint] is only materialized on first access;
  /// a build frame only pays the cost of the flat array.
  List<SeriesPoint> get points => _explicitPoints ??= _collector!.points;

  /// `(0, 0)` compatibility coordinate; purely pie and other non-cartesian charts also keep the coordinate object built by the builder.
  ///
  /// For multi-axis cases, use [coordForSeries] / [coordForPoint] for a specific series' coordinate.
  final CartesainCoord? cartesian;

  /// The plot area (with the `grid` insets deducted).
  final Rect plotRect;

  /// The polar coordinate (SP6-B3 single polar); `null` when there is no `polar` component.
  final PolarCoord? polar;

  /// The whole canvas rectangle.
  final Rect chartRect;

  /// The series list, with indices aligned with [SeriesPoint.seriesIndex].
  final List<SeriesModel> series;

  /// All cartesian coordinates of this build (one per x/y combination for multi-axis single-grid).
  ///
  /// Degrades to `[cartesian]` when not explicitly passed, keeping SP4 single-axis callers compatible.
  final List<CartesainCoord> coords;

  /// The effective position of each x / y axis (`top` / `bottom` / `left` / `right`), injected by
  /// `ChartBuilder` after parsing by ECharts' default edge-selection rules; falls back to the axis configuration when empty.
  final List<String> xAxisPositions;
  final List<String> yAxisPositions;

  final Map<int, CartesainCoord>? _coordBySeries;

  /// `(seriesIndex, dataIndex)` → first registered point; built on first `itemAt` for large datasets.
  ///
  /// `null` means no index yet: the point set exceeds
  /// [LargeDataPolicy.interactionIndexThreshold] and has not been queried yet.
  /// [_buildItemIndex] is built synchronously and assigned once, with no observable “building” state.
  Map<({int seriesIndex, int dataIndex}), SeriesPoint>? _byKey;

  /// Whether the `(seriesIndex, dataIndex)` index is built; a test hook.
  ///
  /// Small point sets are `true` at construction time; large point sets are `false` before the first [itemAt].
  @visibleForTesting
  bool get hasItemIndex => _byKey != null;

  /// The coord bound to [seriesIndex]; returns `null` for non-cartesian / out-of-range indices.
  ///
  /// Old callers without an injected `coordBySeries` (SP4 single-axis) fall back to [cartesian],
  /// so single-axis behavior is exactly the same as before.
  CartesainCoord? coordForSeries(int seriesIndex) {
    if (seriesIndex < 0 || seriesIndex >= series.length) return null;
    if (!series[seriesIndex].isCartesian) return null;
    final mapped = _coordBySeries;
    if (mapped != null) return mapped[seriesIndex];
    return cartesian;
  }

  /// The coord of the series a data point belongs to; returns `null` for unregistered / non-cartesian points.
  CartesainCoord? coordForPoint(SeriesPoint point) =>
      coordForSeries(point.seriesIndex);

  /// Whether [seriesIndex] uses polar coordinates; if so, returns [polar].
  PolarCoord? polarForSeries(int seriesIndex) {
    if (polar == null) return null;
    if (seriesIndex < 0 || seriesIndex >= series.length) return null;
    return series[seriesIndex].isPolar ? polar : null;
  }

  /// The polar coordinate of the series a data point belongs to; returns `null` for non-polar points.
  PolarCoord? polarForPoint(SeriesPoint point) =>
      polarForSeries(point.seriesIndex);

  /// Polar axis tooltip: returns the point **angularly** nearest to [position] in each polar series
  /// (at most one per series).
  ///
  /// - Distance is approximated by arc length: `|Δangle| * pointRadius`, with the [tolerance] threshold in pixels;
  /// - Only points of polar series are counted; points outside the ring (inside the inner circle / outside the outer circle) are skipped;
  /// - Return order matches point registration order.
  List<SeriesPoint> pointsNearPolar(
    Offset position, {
    double tolerance = 24,
    PolarCoord? coord,
  }) {
    final p = coord ?? polar;
    if (p == null || !position.dx.isFinite || !position.dy.isFinite) {
      return const <SeriesPoint>[];
    }
    final limit = tolerance.isFinite && tolerance > 0 ? tolerance : 0.0;
    final pointerAngle = p.angleOfPixel(position);
    final best = <int, SeriesPoint>{};
    final bestDistance = <int, double>{};
    for (final point in points) {
      if (polarForPoint(point) == null) continue;
      if (coord != null && !identical(polarForPoint(point), coord)) continue;
      final dx = point.pixel.dx - p.center.dx;
      final dy = point.pixel.dy - p.center.dy;
      final radius = math.sqrt(dx * dx + dy * dy);
      if (radius < p.innerRadius - 1e-6 || radius > p.radius + 1e-6) continue;
      final angle = p.angleOfPixel(point.pixel);
      var delta = (angle - pointerAngle).abs();
      if (delta > 180) delta = 360 - delta;
      final arc = delta * math.pi / 180 * math.max(radius, 1);
      if (arc > limit) continue;
      final previous = bestDistance[point.seriesIndex];
      if (previous == null || arc < previous) {
        best[point.seriesIndex] = point;
        bestDistance[point.seriesIndex] = arc;
      }
    }
    return <SeriesPoint>[...best.values];
  }

  /// The registered point nearest to [position] by Euclidean distance in polar coordinates; pass [seriesIndex] to limit to a series.
  SeriesPoint? nearestPolarPoint(Offset position, {int? seriesIndex}) {
    if (!position.dx.isFinite || !position.dy.isFinite) return null;
    SeriesPoint? nearest;
    var nearestDistance = double.infinity;
    for (final point in points) {
      if (seriesIndex != null && point.seriesIndex != seriesIndex) continue;
      if (polarForPoint(point) == null) continue;
      final dx = point.pixel.dx - position.dx;
      final dy = point.pixel.dy - position.dy;
      final distance = dx * dx + dy * dy;
      if (distance < nearestDistance) {
        nearest = point;
        nearestDistance = distance;
      }
    }
    return nearest;
  }

  /// The effective position (`top` / `bottom` / `left` / `right`) of the coord's x / y axis.
  String xAxisPositionOf(CartesainCoord coord) => _positionAt(
        xAxisPositions,
        coord.xAxisIndex,
        fallback: coord.xAxis.position == 'top' ? 'top' : 'bottom',
        valid: const <String>{'top', 'bottom'},
      );

  String yAxisPositionOf(CartesainCoord coord) => _positionAt(
        yAxisPositions,
        coord.yAxisIndex,
        fallback: coord.yAxis.position == 'right' ? 'right' : 'left',
        valid: const <String>{'left', 'right'},
      );

  /// The coord hit by the pointer: first find candidates by `contains`, then take the one nearest to that axis' **axis line**;
  /// all coords of a multi-axis single grid share `plotRect`, so rectangle containment alone cannot decide.
  ///
  /// Edge-selection rules:
  /// - x axis: a `top` axis looks at the distance from the pointer to `plotRect.top - offset`, a `bottom` axis to
  ///   `plotRect.bottom + offset`; multiple same-side axes are further distinguished by offset;
  /// - y axis: `left` / `right` likewise;
  /// - On an exact tie, take the combo earlier in declaration order (axis 0 first) for determinism.
  CartesainCoord? coordAt(Offset position) {
    if (!position.dx.isFinite || !position.dy.isFinite) return null;
    final candidates = <CartesainCoord>[
      for (final coord in coords)
        if (coord.plotRect.contains(position)) coord,
    ];
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.first;

    CartesainCoord best = candidates.first;
    var bestScore = _axisDistance(best, position);
    for (final coord in candidates.skip(1)) {
      final score = _axisDistance(coord, position);
      if (score < bestScore) {
        best = coord;
        bestScore = score;
      }
    }
    return best;
  }

  /// The sum of the pointer's minimum distances to the coord's two axis lines; uses the axis configuration / defaults when there is no position info.
  double _axisDistance(CartesainCoord coord, Offset position) {
    final xPosition = _positionAt(
      xAxisPositions,
      coord.xAxisIndex,
      fallback: coord.xAxis.position == 'top' ? 'top' : 'bottom',
      valid: const <String>{'top', 'bottom'},
    );
    final yPosition = _positionAt(
      yAxisPositions,
      coord.yAxisIndex,
      fallback: coord.yAxis.position == 'right' ? 'right' : 'left',
      valid: const <String>{'left', 'right'},
    );
    final xAxisY = xPosition == 'top'
        ? coord.plotRect.top - coord.xAxis.offset
        : coord.plotRect.bottom + coord.xAxis.offset;
    final yAxisX = yPosition == 'right'
        ? coord.plotRect.right + coord.yAxis.offset
        : coord.plotRect.left - coord.yAxis.offset;
    return (position.dy - xAxisY).abs() + (position.dx - yAxisX).abs();
  }

  static String _positionAt(
    List<String> positions,
    int index, {
    required String fallback,
    required Set<String> valid,
  }) {
    if (index >= 0 && index < positions.length) {
      final value = positions[index];
      if (valid.contains(value)) return value;
    }
    return fallback;
  }

  /// Takes a point by `(seriesIndex, dataIndex)`; returns `null` when unregistered.
  ///
  /// When the point set exceeds [LargeDataPolicy.interactionIndexThreshold], the index is only built here on first call;
  /// afterwards the same cache is reused, with unchanged semantics.
  SeriesPoint? itemAt(int seriesIndex, int dataIndex) {
    final index = _byKey ??= _buildItemIndex();
    return index[(seriesIndex: seriesIndex, dataIndex: dataIndex)];
  }

  /// Builds the `(seriesIndex, dataIndex)` index; duplicate registrations take the first.
  Map<({int seriesIndex, int dataIndex}), SeriesPoint> _buildItemIndex() {
    final index = <({int seriesIndex, int dataIndex}), SeriesPoint>{};
    for (final point in points) {
      index.putIfAbsent(
        (seriesIndex: point.seriesIndex, dataIndex: point.dataIndex),
        () => point,
      );
    }
    return index;
  }

  /// Each series' x-nearest point near [pixelX] (`|dx - pixelX| <= tolerance`).
  ///
  /// - Only series whose [`SeriesModel.isCartesian`] is true are counted;
  /// - Candidate points must fall within [plotRect]'s horizontal range (including boundaries): clipped points outside dataZoom / axis
  ///   min / max are still in [points] but cannot be hit by an axis tooltip; y does not participate in filtering, since axis triggers are by x by nature;
  /// - At most one point per series;
  /// a negative [tolerance] is treated as 0;
  /// - When [coord] is non-null, only series bound to that coordinate are counted (for multi-axis axis tooltips);
  /// - Return order matches point registration order (i.e. series declaration order).
  List<SeriesPoint> pointsNearX(
    double pixelX, {
    double tolerance = 24,
    CartesainCoord? coord,
  }) {
    if (!pixelX.isFinite) return const <SeriesPoint>[];
    final limit = tolerance.isFinite && tolerance > 0 ? tolerance : 0.0;
    final rect = coord?.plotRect ?? plotRect;
    final best = <int, SeriesPoint>{};
    final bestDistance = <int, double>{};
    for (final point in points) {
      if (!_isCartesianPoint(point)) continue;
      if (coord != null && !identical(coordForPoint(point), coord)) continue;
      if (!point.pixel.dx.isFinite || !point.pixel.dy.isFinite) continue;
      if (point.pixel.dx < rect.left || point.pixel.dx > rect.right) {
        continue;
      }
      final distance = (point.pixel.dx - pixelX).abs();
      if (distance > limit) continue;
      final previous = bestDistance[point.seriesIndex];
      if (previous == null || distance < previous) {
        best[point.seriesIndex] = point;
        bestDistance[point.seriesIndex] = distance;
      }
    }
    return <SeriesPoint>[...best.values];
  }

  /// The point in [pointsNearX] nearest to [pixelX]; returns `null` when there is no hit.
  SeriesPoint? nearestByX(
    double pixelX, {
    double tolerance = 24,
    CartesainCoord? coord,
  }) {
    SeriesPoint? nearest;
    var nearestDistance = double.infinity;
    for (final point
        in pointsNearX(pixelX, tolerance: tolerance, coord: coord)) {
      final distance = (point.pixel.dx - pixelX).abs();
      if (distance < nearestDistance) {
        nearest = point;
        nearestDistance = distance;
      }
    }
    return nearest;
  }

  /// Whether the series the point belongs to consumes cartesian coordinates (out-of-range / unknown are treated as non-cartesian).
  bool _isCartesianPoint(SeriesPoint point) {
    final index = point.seriesIndex;
    if (index < 0 || index >= series.length) return false;
    return series[index].isCartesian;
  }
}

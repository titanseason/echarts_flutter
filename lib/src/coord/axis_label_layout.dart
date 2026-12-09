import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:flutter/painting.dart' show TextOverflow, TextStyle;

import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import 'axis_model.dart';
import 'tick.dart';

/// The direction an axis extends on screen (determines along which axis labels are laid out).
///
/// - [left] / [right]: a horizontal axis, labels laid out along x, with `unitW` deciding thinning;
/// - [up] / [down]: a vertical axis, labels laid out along y, with `unitH` deciding thinning.
///
/// Only describes the geometric direction, not “which side the labels grow toward” — that side is decided by the axis position,
/// which is the paint layer’s (`AxisGeometryBuilder`) responsibility.
enum AxisDirection { up, down, left, right }

/// Layout result of a single label: position + rotation + bounding-box size.
///
/// A pure value object, holding no paint resources; the paint layer places the box by [offset] and rotates by [rotation].
class AxisLabelPlacement {
  const AxisLabelPlacement({
    required this.tick,
    required this.offset,
    required this.text,
    required this.rotation,
    required this.width,
    required this.height,
  });

  /// The tick this label belongs to.
  final Tick tick;

  /// The label's **anchor** pixel position along the axis.
  ///
  /// Synonymous with ECharts' `axis.dataToCoord(tick.value)`: when the caller passes `positions`,
  /// this is the value it passed in (passed through as-is, without equidistant rewriting; y axes decrease).
  /// Falls back to `index * unitSpan` when not passed. Labels are centered on this anchor, with the bounding box starting at
  /// `offset - extentAlong(direction) / 2`; the first/last labels may fall outside the axis (negative or beyond the
  /// axis length), and callers handle clamping when needed.
  final double offset;

  /// Display text (the untruncated original; `maxWidth` / `overflow` only produce a box consistent with this object when the paint layer reuses the same
  /// [TextSpec]).
  final String text;

  /// Rotation angle (degrees), taken from the constructor parameter `rotate`; 0 when not explicitly configured.
  final double rotation;

  /// Width (px) of the rotated bounding box in the x direction. Equals the text width when `rotation == 0`.
  final double width;

  /// Height (px) of the rotated bounding box in the y direction. Equals the text height when `rotation == 0`.
  final double height;

  /// Length occupied along the axis direction: [width] for horizontal axes, [height] for vertical axes.
  double extentAlong(AxisDirection direction) =>
      direction == AxisDirection.left || direction == AxisDirection.right
          ? width
          : height;

  @override
  String toString() => 'AxisLabelPlacement(${tick.value}, "$text", '
      'offset: $offset, size: $width x $height, rotation: $rotation)';
}

/// Axis label layout: thinning, first/last preservation, overlap prevention.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/axisTickLabelBuilder.ts#calculateCategoryInterval` (automatic `interval`)
/// - `src/coord/axisTickLabelBuilder.ts#makeTicksLabelsByCategoryIntervalNumOrCb`
///   → `src/scale/helper.ts#ordinalScaleCreateTicks` (aligning to multiples of 0 + forcing first/last in)
/// - `src/component/axis/AxisBuilder.ts#dealShowMinMaxLabel` (when first/last labels overlap their neighbors,
///   keep the **outer** one)
///
/// **Invariants**
/// - Automatic thinning only happens for [AxisType.category]; value / time / log return everything by default,
///   with [hideOverlap] as the fallback.
/// - The automatic `interval` is computed strictly by the ECharts formula
///   `max(0, floor(min(maxW / unitW, maxH / unitH)))`: label bounding boxes multiplied by 1.3,
///   a minimum of 7px per item, and `0 / 0` treated as infinity.
/// - Thinned label indices align to multiples of 0; when [showMinLabel] / [showMaxLabel] are
///   `null` (default), the auto semantics of ECharts `fixMinMaxLabelShow` apply: first/last ticks
///   not on the `interval` grid (e.g. a forced-in last tick) are hidden directly; when on the grid but
///   overlapping the inner neighbor, the **outer** one is hidden too. When `true`, first/last labels always appear,
///   squeezing out the inner neighbor on overlap; when `false`, first/last labels never appear. With an explicit
///   `interval: 0` (draw all) on a category axis, no first/last yielding happens at all, and all labels are placed
///   (same convention as ECharts `shouldShowAllLabels`: only category axes + `interval: 0`).
/// - [effectiveCategoryStep] exposes the step actually used by this layout (`interval + 1`),
///   so axis geometry can align `axisTick` / `splitLine` / `splitArea` to the same tick set
///   (ECharts `makeCategoryTicks` reuses the `axisLabel` computation
///   when `axisTick.interval: 'auto'`).
/// - Output is in ascending tick order; `offset` is the anchor (see [AxisLabelPlacement.offset]),
///   for callers to compute avoidance directly.
///
/// **Known limitations and contracts**
/// - Position source: prefer the caller-passed `positions` (each tick’s `dataToCoord` result).
///   **time / log axes must pass `positions`** — their tick spacings are uneven, and the equidistant approximation of `index * unitSpan`
///   would place labels at wrong positions. `positions` are the axis’s **pixel coordinates**, which may increase with axis direction
///   (x axes) or decrease (y axes: `bottom - normalize(v) * height`); both directions are supported.
/// - The `index * unitSpan` fallback without `positions` **only suits equidistant ticks** (category axes,
///   and value axes made equidistant by hand).
/// - Under extreme density (axis shorter than a label’s width), only the first tick may remain; ECharts likewise hides down to one by
///   `interval` / first/last auto rules, and the overlap-rate target only holds for configurations where “each tick
///   gets at least one label width”.
class AxisLabelLayout {
  /// Creates a label layouter.
  ///
  /// [interval] takes `'auto'` (default), an integer, or
  /// `bool Function(int index, String label)`; when [interval] is an int it means “how many ticks to skip between two adjacent
  /// displayed labels”, i.e. take one per `interval + 1`, with `0` meaning no thinning.
  /// `-1` is equivalent to `'auto'` (ECharts' auto convention).
  ///
  /// [showMinLabel] / [showMaxLabel] are tri-state: `null` (default) follows ECharts' auto
  /// yielding, `true` forces display, `false` forces hiding.
  ///
  /// An illegal [interval] (less than -1, non-integer, a string other than `'auto'`, or another type) throws [ArgumentError] at
  /// **construction time**, instead of exploding later in [layout].
  AxisLabelLayout({
    required this.axisType,
    required this.measurer,
    required this.style,
    this.rotate = 0,
    Object? interval,
    this.maxWidth,
    this.overflow = TextOverflow.clip,
    this.hideOverlap = false,
    this.showMinLabel,
    this.showMaxLabel,
  }) : interval = _checkedInterval(interval ?? 'auto');

  /// Axis type: decides whether automatic thinning is enabled.
  final AxisType axisType;

  /// The only text measurement entry point.
  final TextMeasurer measurer;

  /// Label style (font size, color, etc.).
  final TextStyle style;

  /// Label rotation angle (degrees). Only participates in output when explicitly non-0, but always participates in `unitW` / `unitH` computation.
  final double rotate;

  /// Thinning configuration; see the constructor docs.
  final Object? interval;

  /// Layout-width constraint handed to [measurer]; null means unconstrained.
  final double? maxWidth;

  /// Truncation mode when exceeding [maxWidth].
  final TextOverflow overflow;

  /// Overlap fallback for value / time / log axes: judge overlap by bounding box, keeping the first one.
  final bool hideOverlap;

  /// Whether to show the minimum-value label: `null` = ECharts auto (hidden when off-interval / overlapping
  /// the outer side), `true` = force display and squeeze out the inner neighbor, `false` = force hiding.
  final bool? showMinLabel;

  /// Whether to show the maximum-value label; same semantics as [showMinLabel].
  final bool? showMaxLabel;

  /// The category step actually used by the last [layout] (`interval + 1`; 1 when not thinned).
  ///
  /// Axis geometry uses it to filter `axisTick` / `splitLine` / `splitArea` onto the same tick set as the labels
  /// (the `interval: 'auto'` branch of ECharts `makeCategoryTicks`).
  int get effectiveCategoryStep => _effectiveCategoryStep;
  int _effectiveCategoryStep = 1;

  /// ECharts' empirical factor: a label's actual footprint is 30% wider than measured.
  static const double labelSizeFactor = 1.3;

  /// Minimum edge length of a label footprint (px, ECharts' magic number of the same name).
  static const double minLabelSize = 7;

  /// Sampling cap for the automatic `interval`: with very long categories, sample by step to avoid O(n) measuring.
  static const int maxSampleCount = 40;

  /// Jitter suppression: the last automatic `interval` (ECharts `lastAutoInterval`).
  int? _lastAutoInterval;

  /// Jitter suppression: the last tick count (ECharts `lastTickCount`).
  int? _lastTickCount;

  /// Jitter suppression: the last axis length (equivalent to ECharts' “axisExtent unchanged” check).
  double? _lastAxisLength;

  /// Validates [interval] at construction time; illegal values throw immediately.
  static Object _checkedInterval(Object value) {
    if (value is String) {
      if (value == 'auto') return value;
      throw ArgumentError.value(
        value,
        'interval',
        "Strings only support 'auto'",
      );
    }
    if (value is num) {
      if (!value.isFinite || value != value.truncateToDouble()) {
        throw ArgumentError.value(
          value,
          'interval',
          'Must be an integer; 0 means no thinning, -1 means auto',
        );
      }
      final intValue = value.toInt();
      if (intValue < -1) {
        throw ArgumentError.value(
          value,
          'interval',
          '-1 means auto; 0 means no thinning',
        );
      }
      return intValue == -1 ? 'auto' : intValue;
    }
    if (value is bool Function(int index, String label)) return value;
    throw ArgumentError.value(
      value,
      'interval',
      "Only 'auto', integers (-1 means auto), or bool Function(int, String) are supported",
    );
  }

  /// Computes the label layout.
  ///
  /// [axisLength] is the axis's on-screen length (px); [unitSpan] is the axial distance (px) between two adjacent ticks,
  /// **only used when [positions] is not passed**.
  ///
  /// [positions] are the pixel positions of the ticks on the axis (`axis.dataToCoord(tick.value)`),
  /// which must be the same length as [ticks] and **strictly monotonic** (increasing or decreasing in the same direction, with no equal / NaN /
  /// mid-way reversal values), or [ArgumentError] is thrown. Once passed:
  /// - `offset` equals `positions[i]` as-is (no equidistant assumption, no direction flipping);
  /// - the automatic `interval`'s `unitSpan` uses `(positions[1] - positions[0]).abs()`,
  ///   isomorphic to ECharts' `dataToCoord(v + 1) - dataToCoord(v)`.
  ///
  /// Decreasing is a normal input, not an error: y-axis pixels are `bottom - normalize(v) * height`,
  /// so increasing data values correspond to **decreasing** pixels. Layout mirrors positions to ascending order internally for overlap checks,
  /// while output still uses the original pixels, so tick order is not disturbed.
  List<AxisLabelPlacement> layout({
    required List<Tick> ticks,
    required double axisLength,
    required double unitSpan,
    required AxisDirection direction,
    List<double>? positions,
  }) {
    var ascending = true;
    if (positions != null) {
      if (positions.length != ticks.length) {
        throw ArgumentError.value(
          positions.length,
          'positions',
          'Length must match ticks (${ticks.length})',
        );
      }
      var previousSign = 0;
      for (var i = 1; i < positions.length; i++) {
        final delta = positions[i] - positions[i - 1];
        if (delta.isNaN || delta == 0) {
          throw ArgumentError.value(
            positions,
            'positions',
            'Must be strictly monotonic (equal values or NaN are not accepted); at index $i the value is '
                '${positions[i]}, the previous one is ${positions[i - 1]}',
          );
        }
        final sign = delta > 0 ? 1 : -1;
        if (previousSign != 0 && sign != previousSign) {
          throw ArgumentError.value(
            positions,
            'positions',
            'Must be strictly monotonic in the same direction; the direction reverses at index $i',
          );
        }
        previousSign = sign;
      }
      ascending = previousSign >= 0;
    } else if (unitSpan <= 0) {
      throw ArgumentError.value(
        unitSpan,
        'unitSpan',
        'Must be positive when positions are not provided (the equal-spacing fallback needs the tick spacing)',
      );
    }
    if (ticks.isEmpty) return const <AxisLabelPlacement>[];

    final anchors = <double>[
      for (var i = 0; i < ticks.length; i++)
        positions != null ? positions[i] : i * unitSpan,
    ];
    // Overlap checks require “increasing index ⇒ increasing coordinate”; a decreasing axis (e.g. y axis) only needs one mirroring,
    // and output still uses anchors (original pixels), so tick order is unaffected.
    final coords = <double>[
      for (final anchor in anchors) ascending ? anchor : -anchor,
    ];
    final rotation = rotate * math.pi / 180;
    final horizontal =
        direction == AxisDirection.left || direction == AxisDirection.right;
    // Two-phase measuring: the automatic interval only measures sampled indices and the last one; only selected labels are measured at the end.
    // Raw sizes and rotated bounding boxes are lazily cached per index, each index measured at most once.
    final measured = <int, Size>{};
    final boxes = <int, Size>{};
    Size measureAt(int index) =>
        measured.putIfAbsent(index, () => _measure(ticks[index].label));
    Size boxAt(int index) => boxes.putIfAbsent(index, () {
          final size = measureAt(index);
          // Rotated bounding box: rotation only changes the bounding box, not the text itself.
          return rotate == 0
              ? size
              : Size(
                  (size.width * math.cos(rotation)).abs() +
                      (size.height * math.sin(rotation)).abs(),
                  (size.width * math.sin(rotation)).abs() +
                      (size.height * math.cos(rotation)).abs(),
                );
        });
    double extentAt(int index) {
      final box = boxAt(index);
      return horizontal ? box.width : box.height;
    }

    final indices = _selectIndices(
      ticks: ticks,
      measure: measureAt,
      extent: extentAt,
      axisLength: axisLength,
      // The automatic interval's unitSpan: prefer the real spacing of the first two ticks.
      unitSpan: positions != null && positions.length >= 2
          ? (positions[1] - positions[0]).abs()
          : unitSpan,
      direction: direction,
      coords: coords,
    );

    final placements = <AxisLabelPlacement>[
      for (final i in indices)
        AxisLabelPlacement(
          tick: ticks[i],
          offset: anchors[i],
          text: ticks[i].label,
          rotation: rotate,
          width: boxAt(i).width,
          height: boxAt(i).height,
        ),
    ];

    return hideOverlap
        ? _dropOverlaps(placements, direction, ascending ? 1.0 : -1.0)
        : placements;
  }

  /// Measures a label by [TextSpec]; empty text does not enter the cache ([TextMeasurer]'s existing semantics).
  Size _measure(String text) => measurer.measure(
        TextSpec(
          text: text,
          style: style,
          maxWidth: maxWidth,
          overflow: overflow,
        ),
      );

  /// Selects the tick indices to display (thinning → first/last auto / force / hide).
  ///
  /// [coords] are **increasing-normalized** axial coordinates (decreasing axes already mirrored), used only for overlap checks;
  /// the output `offset` is still the original pixel.
  ///
  /// [measure] / [extent] are lazy per-index callbacks: only measure the ticks actually used
  /// (sampled indices of the automatic interval, boundary and neighbor checks for first/last, and finally selected labels).
  List<int> _selectIndices({
    required List<Tick> ticks,
    required Size Function(int index) measure,
    required double Function(int index) extent,
    required double axisLength,
    required double unitSpan,
    required AxisDirection direction,
    required List<double> coords,
  }) {
    final lastIndex = ticks.length - 1;
    final config = interval;
    // Whether this is a “thin” list: decides whether first/last inclusion / yielding is needed.
    // When the effective step is 1 (`interval: 0` or an automatically computed 0), all labels are present anyway,
    // and yielding would only eat away at “inner labels”, conflicting with the `interval: 0 shows all` semantics.
    var thinned = true;
    var step = 1;

    // 1. Thinning
    final List<int> indices;
    if (config is bool Function(int index, String label)) {
      indices = <int>[
        for (var i = 0; i <= lastIndex; i++)
          if (config(i, ticks[i].label)) i,
      ];
    } else if (config is int) {
      step = config <= 0 ? 1 : config + 1;
      thinned = step > 1;
      indices = _takeEvery(lastIndex, step);
    } else {
      // config == 'auto' (validated at construction time; no other branch is reachable)
      if (axisType == AxisType.category) {
        final auto = _autoInterval(
          tickCount: ticks.length,
          measure: measure,
          axisLength: axisLength,
          unitSpan: unitSpan,
          direction: direction,
        );
        step = auto + 1;
        thinned = auto > 0;
        indices = _takeEvery(lastIndex, step);
      } else {
        thinned = false;
        indices = <int>[for (var i = 0; i <= lastIndex; i++) i];
      }
    }
    _effectiveCategoryStep = step;

    // ECharts `shouldShowAllLabels`: with an explicit `interval: 0` on a **category axis**, all labels
    // are drawn, without even first/last yielding (even when they overlap on a narrow axis). A continuous axis’s `interval`
    // does not take effect (see the class comment); first/last auto rules still apply as a fallback.
    final showAllExplicit =
        axisType == AxisType.category && config is int && config == 0;

    bool onInterval(int index) {
      if (config is bool Function(int index, String label)) {
        return config(index, ticks[index].label);
      }
      return step <= 1 || index % step == 0;
    }

    // 2. Continuous axes (value / time / log) also follow ECharts’
    //    `fixMinMaxLabelShow`; category axes with an explicit `interval: 0` skip it.
    if (!showAllExplicit && indices.isNotEmpty) {
      _dealBoundary(
        indices,
        minBoundary: true,
        lastIndex: lastIndex,
        onInterval: onInterval,
        coords: coords,
        extent: extent,
        forced: thinned,
      );
      _dealBoundary(
        indices,
        minBoundary: false,
        lastIndex: lastIndex,
        onInterval: onInterval,
        coords: coords,
        extent: extent,
        forced: thinned,
      );
    }

    return indices;
  }

  /// Single-boundary handling of ECharts `fixMinMaxLabelShow`.
  ///
  /// When [forced] is `false` (not thinned, all labels present), the auto rules still apply:
  /// when the first/last is on the interval grid and overlaps its neighbor, hide the outer one. When `true`, a first/last that lands
  /// outside the grid (`offInterval`) is first added to the candidates, then the auto rules decide whether it stays.
  void _dealBoundary(
    List<int> indices, {
    required bool minBoundary,
    required int lastIndex,
    required bool Function(int index) onInterval,
    required List<double> coords,
    required double Function(int index) extent,
    required bool forced,
  }) {
    final boundaryIndex = minBoundary ? 0 : lastIndex;
    final option = minBoundary ? showMinLabel : showMaxLabel;
    bool isBoundary(int index) => index == boundaryIndex;
    final hasBoundary = indices.isNotEmpty &&
        isBoundary(minBoundary ? indices.first : indices.last);

    // `false`: the first/last labels never appear.
    if (option == false) {
      if (hasBoundary) {
        if (minBoundary) {
          indices.removeAt(0);
        } else {
          indices.removeLast();
        }
      }
      return;
    }

    // auto / true: the first/last need to participate in the check. When the thinned result does not land on the first (last), add it as an
    // off-interval candidate (the extent boundary of ECharts `ordinalScaleCreateTicks`).
    if (!hasBoundary) {
      if (!forced) return;
      if (minBoundary) {
        indices.insert(0, boundaryIndex);
      } else {
        indices.add(boundaryIndex);
      }
    }
    if (indices.length < 2) return;

    final neighborIndex =
        minBoundary ? indices[1] : indices[indices.length - 2];
    // `_overlaps` requires the left coordinate first: the min boundary on the left, the max boundary on the right.
    final leftIndex = minBoundary ? boundaryIndex : neighborIndex;
    final rightIndex = minBoundary ? neighborIndex : boundaryIndex;
    final overlapping = _overlaps(
      coords[leftIndex],
      extent(leftIndex),
      coords[rightIndex],
      extent(rightIndex),
    );

    if (option == null) {
      // auto: an off-interval endpoint label is not shown (the last category of the official heatmap,
      // `11p`, is hidden this way); when on the grid but overlapping the inner neighbor, the outer one is hidden too.
      // ignore: avoid_print
      if (!onInterval(boundaryIndex)) {
        if (minBoundary) {
          indices.removeAt(0);
        } else {
          indices.removeLast();
        }
        return;
      }
      if (overlapping) {
        if (minBoundary) {
          indices.removeAt(0);
        } else {
          indices.removeLast();
        }
      }
      return;
    }

    // true: keep the outer one, hide the inner one.
    if (overlapping) {
      if (minBoundary) {
        indices.removeAt(1);
      } else {
        indices.removeAt(indices.length - 2);
      }
    }
  }

  /// Takes one per [step] starting from 0 (aligned to multiples of 0, consistent with ECharts).
  List<int> _takeEvery(int lastIndex, int step) =>
      <int>[for (var i = 0; i <= lastIndex; i += step) i];

  /// The Dart version of ECharts' `calculateCategoryInterval` (including jitter suppression).
  ///
  /// [measure] is a lazy measuring callback: only scans sampled indices and the last one, without requiring full sizes.
  int _autoInterval({
    required int tickCount,
    required Size Function(int index) measure,
    required double axisLength,
    required double unitSpan,
    required AxisDirection direction,
  }) {
    final lastIndex = tickCount - 1;
    // Rotation angle: (axis orientation - label rotation), isomorphic to ECharts' (axisRotate - labelRotate).
    final axisRotate =
        direction == AxisDirection.left || direction == AxisDirection.right
            ? 0.0
            : math.pi / 2;
    final rotation = axisRotate - rotate * math.pi / 180;
    final unitW = (unitSpan * math.cos(rotation)).abs();
    final unitH = (unitSpan * math.sin(rotation)).abs();

    var maxW = 0.0;
    var maxH = 0.0;
    void scan(Size size) {
      maxW =
          math.max(math.max(maxW, size.width * labelSizeFactor), minLabelSize);
      maxH =
          math.max(math.max(maxH, size.height * labelSizeFactor), minLabelSize);
    }

    // Sample step rounded up: `maxSampleCount` is the true upper bound (ECharts uses floor,
    // so the actual sample count under long categories would exceed 40); the last tick is measured separately, or an axis whose only wide label is the last one
    // would underestimate the interval (ECharts' loop misses it the same way).
    final step = math.max(1, (tickCount / maxSampleCount).ceil());
    for (var i = 0; i < tickCount; i += step) {
      scan(measure(i));
    }
    if (lastIndex % step != 0) scan(measure(lastIndex));

    // 0/0 = NaN, x/0 = Infinity, consistent with ECharts' comment.
    var dw = unitW == 0 ? double.infinity : maxW / unitW;
    var dh = unitH == 0 ? double.infinity : maxH / unitH;
    if (dw.isNaN) dw = double.infinity;
    if (dh.isNaN) dh = double.infinity;
    final raw = math.min(dw, dh);

    var result = lastIndex;
    if (raw.isFinite) {
      result = math.max(0, raw.floor());
      result = math.min(result, lastIndex);
    }

    // Jitter suppression: when the axis length is unchanged, the tick count differs by ≤ 1, the spacing differs by ≤ 1, and the previous value was larger, reuse the previous one,
    // avoiding oscillation between two intervals near a zoom threshold.
    final lastAuto = _lastAutoInterval;
    final lastCount = _lastTickCount;
    if (lastAuto != null &&
        lastCount != null &&
        (lastAuto - result).abs() <= 1 &&
        (lastCount - tickCount).abs() <= 1 &&
        lastAuto > result &&
        _lastAxisLength == axisLength) {
      return lastAuto;
    }
    _lastAutoInterval = result;
    _lastTickCount = tickCount;
    _lastAxisLength = axisLength;
    return result;
  }

  /// Whether the bounding boxes of two labels intersect along the axis (both centered on their anchors).
  bool _overlaps(double aPos, double aExtent, double bPos, double bExtent) =>
      aPos + aExtent / 2 > bPos - bExtent / 2;

  /// Overlap fallback: keep the first one in order.
  List<AxisLabelPlacement> _dropOverlaps(
    List<AxisLabelPlacement> placements,
    AxisDirection direction,
    double coordSign,
  ) {
    final kept = <AxisLabelPlacement>[];
    for (final placement in placements) {
      if (kept.isNotEmpty) {
        final prev = kept.last;
        if (_overlaps(
          prev.offset * coordSign,
          prev.extentAlong(direction),
          placement.offset * coordSign,
          placement.extentAlong(direction),
        )) {
          continue;
        }
      }
      kept.add(placement);
    }
    return kept;
  }
}

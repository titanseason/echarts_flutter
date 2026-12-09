import 'package:flutter/foundation.dart' show mapEquals, setEquals;

/// The runtime **range** (inRange selection) override of a single visualMap.
///
/// `null` means following the option's `range` / `auto`; either end can be missing on its own, and a missing end is
/// left to the layout / consumers to fall back to the full value-range endpoint.
typedef VisualMapRange = ({num? min, num? max});

/// Interactive persistent state: legend visibility / paging, dataZoom ranges, visualMap value ranges.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/component/legend/LegendModel.ts`（`selected`）
/// - `src/component/dataZoom/DataZoomModel.ts`（`start` / `end`）
/// - `src/component/visualMap/VisualMapModel.ts`（`range`）
///
/// **Responsibility boundary**: this class is just an immutable value object; it holds no Widget / reads no option.
/// [EChartsChart] is the sole owner: pointer interaction only modifies this object, then hands it to `ChartBuilder` for a
/// full rebuild (technical design §2 rebuild strategy). Component modules (legend / slider / visualMap)
/// are read-only and never modify state in reverse.
///
/// **Invariants**
/// - [zoomStart] / [zoomEnd] are x-axis percentages `0..100`; full range by default.
/// - [zoomYStart] / [zoomYEnd] are y-axis percentages `0..100`; seeded by the option's y-only
///   dataZoom, updated by inside wheel / drag; full range by default.
/// - Ranges keep at least 1% (see dataZoom drag math); illegal ranges fall back to the full range in the model layer.
/// - [visualMin] / [visualMax] only take effect as the visualMap's **range** (inRange selection):
/// colors are always mapped by the option's `min/max` full value range, with out-of-range values going to `outOfRange`.
///   `null` by default means following the option's `range` / `auto`.
/// - [visualRanges] saves each map’s range override by visualMap **component index**;
///   [visualMin] / [visualMax] are the index-0 compatibility fields (old callers only know this pair).
/// - [legendPage] is the current page (0-based) of `legend.type: 'scroll'`; it resets to 0 when the option changes,
///   and is clamped to a valid page by the widget when the page count shrinks.
class ChartInteractionState {
  /// Creates the interaction state; by default equivalent to “full data + all series visible”.
  const ChartInteractionState({
    this.hiddenSeries = const <int>{},
    this.legendPage = 0,
    this.zoomStart = 0,
    this.zoomEnd = 100,
    this.zoomYStart = 0,
    this.zoomYEnd = 100,
    this.visualMin,
    this.visualMax,
    this.visualRanges = const <int, VisualMapRange>{},
  });

  /// The indices of series hidden by legend.
  final Set<int> hiddenSeries;

  /// The current page index (0-based) of `legend.type: 'scroll'`.
  ///
  /// Only meaningful for scroll legends; plain legends are always 0. Illegal pages are clamped by the layout layer;
  /// this field does no range validation.
  final int legendPage;

  /// x-axis dataZoom window start percentage (`0..100`).
  final double zoomStart;

  /// x-axis dataZoom window end percentage (`0..100`).
  final double zoomEnd;

  /// y-axis dataZoom window start percentage (`0..100`).
  ///
  /// From the option's y-only dataZoom, and updated with inside wheel / drag; the slider
  /// still only drives the x window.
  final double zoomYStart;

  /// y-axis dataZoom window end percentage (`0..100`).
  final double zoomYEnd;

  /// visualMap's current range lower bound; `null` means following the option's `range` / `auto`.
  ///
  /// Compatibility field: equivalent to the lower bound of [visualRanges]`[0]`; new code should use
  /// [visualRangeFor] / [visualRanges] to distinguish multiple maps.
  final num? visualMin;

  /// visualMap's current range upper bound; `null` means following the option's `range` / `auto`.
  ///
  /// Compatibility field: equivalent to the corresponding end of [visualRanges]`[0]`; new code should use
  /// [visualRangeFor] / [visualRanges] to distinguish multiple maps.
  final num? visualMax;

  /// Range overrides saved by visualMap component index (`null` end = following the option).
  ///
  /// Indices are the declaration indices of the `option['visualMap']` array; 0 for a single-object form. Maps without
  /// an entry do not participate in overrides, and the option's `range` still applies.
  final Map<int, VisualMapRange> visualRanges;

  /// Takes the range override of the [componentIndex]-th visualMap.
  ///
  /// Prefers [visualRanges]; index 0 falls back to the legacy fields
  /// [visualMin] / [visualMax] when there is no explicit entry, keeping callers that only know the legacy fields behaving the same.
  VisualMapRange? visualRangeFor(int componentIndex) {
    final range = visualRanges[componentIndex];
    if (range != null) return range;
    if (componentIndex == 0 && (visualMin != null || visualMax != null)) {
      return (min: visualMin, max: visualMax);
    }
    return null;
  }

  /// “Not passed” sentinel for value-range fields: distinguishes `copyWith(visualMin: null)` (clearing) from
  /// not passing (keeping the original value).
  static const Object _unset = Object();

  /// Copies and overrides some fields; fields not passed keep their original values.
  ///
  /// [visualMin] / [visualMax] use a sentinel to distinguish “not passed” from “explicit null”:
  /// `copyWith(visualMin: null)` clears the value-range lower bound, making it easy to
  /// return to the option convention after a visualMap is removed.
  ChartInteractionState copyWith({
    Set<int>? hiddenSeries,
    int? legendPage,
    double? zoomStart,
    double? zoomEnd,
    double? zoomYStart,
    double? zoomYEnd,
    Object? visualMin = _unset,
    Object? visualMax = _unset,
    Object? visualRanges = _unset,
  }) {
    return ChartInteractionState(
      hiddenSeries: hiddenSeries ?? this.hiddenSeries,
      legendPage: legendPage ?? this.legendPage,
      zoomStart: zoomStart ?? this.zoomStart,
      zoomEnd: zoomEnd ?? this.zoomEnd,
      zoomYStart: zoomYStart ?? this.zoomYStart,
      zoomYEnd: zoomYEnd ?? this.zoomYEnd,
      visualMin:
          identical(visualMin, _unset) ? this.visualMin : visualMin as num?,
      visualMax:
          identical(visualMax, _unset) ? this.visualMax : visualMax as num?,
      visualRanges: identical(visualRanges, _unset)
          ? this.visualRanges
          : visualRanges as Map<int, VisualMapRange>,
    );
  }

  /// Replaces only the [componentIndex]-th visualMap’s range.
  ///
  /// Index 0 also syncs the legacy fields [visualMin] / [visualMax], ensuring `copyWith` /
  /// legacy callers see the same selection; indices > 0 only change [visualRanges] without also changing
  /// the first map.
  ChartInteractionState withVisualRange(
    int componentIndex,
    VisualMapRange range,
  ) {
    final next = Map<int, VisualMapRange>.of(visualRanges)
      ..[componentIndex] = range;
    if (componentIndex != 0) return copyWith(visualRanges: next);
    return copyWith(
      visualRanges: next,
      visualMin: range.min,
      visualMax: range.max,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChartInteractionState &&
        setEquals(other.hiddenSeries, hiddenSeries) &&
        other.legendPage == legendPage &&
        other.zoomStart == zoomStart &&
        other.zoomEnd == zoomEnd &&
        other.zoomYStart == zoomYStart &&
        other.zoomYEnd == zoomYEnd &&
        other.visualMin == visualMin &&
        other.visualMax == visualMax &&
        mapEquals(other.visualRanges, visualRanges);
  }

  @override
  int get hashCode => Object.hash(
        Object.hashAllUnordered(hiddenSeries),
        legendPage,
        zoomStart,
        zoomEnd,
        zoomYStart,
        zoomYEnd,
        visualMin,
        visualMax,
        Object.hashAllUnordered(
          visualRanges.entries.map(
            (entry) => Object.hash(entry.key, entry.value),
          ),
        ),
      );

  @override
  String toString() => 'ChartInteractionState(hiddenSeries: $hiddenSeries, '
      'legendPage: $legendPage, '
      'zoomStart: $zoomStart, zoomEnd: $zoomEnd, '
      'zoomYStart: $zoomYStart, zoomYEnd: $zoomYEnd, '
      'visualMin: $visualMin, visualMax: $visualMax, '
      'visualRanges: $visualRanges)';
}

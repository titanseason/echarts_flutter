import 'dart:ui' show Color;

import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';

/// Default lower bound of a continuous visualMap (ECharts `VisualMapModel.defaultOption.min`).
const double kVisualMapDefaultMin = 0;

/// Default upper bound of a continuous visualMap (ECharts `VisualMapModel.defaultOption.max`).
///
/// ECharts continuous mapping does **not** auto-expand to the data extremes
/// (the `VisualMapModel#resetExtent` comment explicitly says auto min/max
/// is not supported); the default is fixed at `0..200`.
const double kVisualMapDefaultMax = 200;

/// Default color of the controller background track (inactive) (`tokens.color.disabled`).
const Color kVisualMapInactiveColor = Color(0xFFCFD2D7);

/// Default color of the controller active color band (`tokens.color.theme[0]` / contentColor).
const Color kVisualMapContentColor = Color(0xFF5070DD);

/// Fallback two-end colors when the controller has no usable color ramp (inactive → contentColor).
///
/// Note: the actual ECharts controller has **two layers** — a solid
/// background track [kVisualMapInactiveColor], and an active color band from
/// `inRange.color` / the theme `gradientColor`; when an explicit `inRange`
/// (e.g. only `opacity`) has no color, the active band is solid
/// [kVisualMapContentColor], not this gradient.
const List<Color> kVisualMapControllerDefaultRamp = <Color>[
  kVisualMapInactiveColor,
  kVisualMapContentColor,
];

/// Color mapping of a continuous `visualMap` (SP3 only supports `inRange.color`).
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/component/visualMap/VisualMapModel.ts#getColorVisual` (color stops)
/// - `src/component/visualMap/ContinuousModel.ts` (continuous mapping / clamp semantics)
/// - `src/visual/visualSolution.ts#linearMap` (`[min, max]` → `[0, 1]` linear normalization)
///
/// **Invariants**
/// - Colors are always mapped against the **full value domain** `[min, max]`
///   (ECharts `ContinuousModel` `mappingOption.dataExtent = getExtent()`).
///   [range] only decides whether a data item falls in `inRange` or
///   `outOfRange`, and never participates in color normalization.
/// - A missing `range` (`auto` / unconfigured) means the whole `[min, max]`;
///   an explicit `range` and interaction drag intervals are first clamped
///   into the full value domain (ECharts `ContinuousModel#_resetRange`).
/// - When `outOfRange` is unconfigured, take **transparent** per ECharts
///   `visualDefault.color.inactive` (`Color(0x00000000)`), with `opacity: 0`;
///   never fall back to the series color. An explicit `outOfRange` only
///   overrides the channels it configures.
/// - Values outside the `[min, max]` domain (while still inside `range`)
///   are **clamped to the endpoint colors** (`clamp`).
/// - `piecewise` is parsed separately by [PiecewiseVisualMap]; this class
///   only handles the continuous type.
/// - When the color list is `null` / empty: a wholly missing `inRange` uses
///   the caller's theme `gradientColor`, and an explicit `inRange` without
///   `color` returns `null` (the renderer keeps the series color). If still
///   empty, the renderer decides the series color.
/// - `min` / `max` default to fixed `0 / 200` (ECharts
///   `VisualMapModel.defaultOption`) and never auto-expand to the data extremes.
/// - When `min == max` (zero span), always take the low-end color and never
///   produce NaN.
/// - ECharts 6 `seriesTargets`: each target may override `dimension` /
///   `min` / `max` / `range` / `inRange` / `outOfRange` / `unboundedRange`
///   by `seriesIndex` / `seriesId`; when `seriesTargets` exists, the
///   top-level `seriesIndex` / `seriesId` / `dimension` are ignored
///   (aligned with `VisualMapModel#getDimension`).
/// - `unboundedRange` defaults to `true`: an interval touching a domain
///   endpoint is treated as unbounded; with `false`, strict closed-interval
///   judgment applies and all outliers outside the domain are outOfRange.
/// - One series may be hit by multiple visualMaps: `allForSeries` /
///   [VisualMapChannelResolver] apply them one by one in declaration order;
///   for the same channel the later declaration wins, and different channels
///   stack (ECharts `visualSolution.incrementalApplyVisual`).
class VisualMap {
  /// Creates a color mapping; normally parsed from an option via [fromOption].
  const VisualMap({
    this.min,
    this.max,
    this.range,
    this.unboundedRange = true,
    this.inRangeColors = const <Color>[],
    this.inRangeOpacity,
    this.inRangeOpacityRange,
    this.inRangeSymbolSize,
    this.inRangeColorLightness,
    this.outOfRangeColor,
    this.outOfRangeOpacity,
    this.outOfRangeOpacityRange,
    this.outOfRangeSpecified = false,
    this.dimension,
    this.dimensionToken,
    this.seriesIndex,
    this.inRangeSpecified = true,
  });

  /// Explicit lower bound; `null` means using the ECharts default [kVisualMapDefaultMin].
  final double? min;

  /// Explicit upper bound; `null` means using the ECharts default [kVisualMapDefaultMax].
  final double? max;

  /// The effective selected interval (option `range` / interaction drag
  /// result), already clamped into the full value domain.
  ///
  /// `null` means `range: 'auto'` / unconfigured: the whole domain counts
  /// as `inRange`. Color mapping does **not** use this interval (see the
  /// class doc).
  final ({double min, double max})? range;

  /// Whether a `range` touching a domain endpoint is treated as "unbounded"
  /// (ECharts `unboundedRange`).
  ///
  /// - `true` (default): `range[0] <= min` counts as `[-Inf, range[1]]` and
  ///   `range[1] >= max` counts as `[range[0], +Inf]`; outliers outside the
  ///   domain are still inRange;
  /// - `false`: strict closed-interval `[range[0], range[1]]` judgment;
  ///   values outside the domain are always outOfRange (even when the
  ///   interval touches an endpoint); values exactly on an interval endpoint
  ///   are still inRange.
  final bool unboundedRange;

  /// Stop colors parsed from `inRange.color` (ascending by value, low end to high end).
  final List<Color> inRangeColors;

  /// Whether the config has an `outOfRange` object (to distinguish "missing
  /// → transparent" from "explicitly configured but no color → keep the
  /// series color").
  final bool outOfRangeSpecified;

  /// `outOfRange.color`; `null` when unconfigured (the default is decided by [visualColorAt]).
  final Color? outOfRangeColor;

  /// The `outOfRange.opacity` constant.
  final double? outOfRangeOpacity;

  /// The `outOfRange.opacity: [low, high]` opacity interval, varying linearly with the value.
  final List<double>? outOfRangeOpacityRange;

  /// Whether the config has an `inRange` object.
  ///
  /// ECharts `VisualMapModel#completeVisualOption` injects `gradientColor`
  /// only when `inRange` is missing **as a whole**; an explicit `inRange`
  /// (even without `color`, e.g. only `opacity`) gets no default color, and
  /// primitives keep the series color.
  final bool inRangeSpecified;

  /// `inRange.opacity`: the opacity of target primitives (an ECharts visual channel).
  final double? inRangeOpacity;

  /// `inRange.opacity: [low, high]`: the opacity interval varying linearly with the value.
  final List<double>? inRangeOpacityRange;

  /// `inRange.symbolSize`: the symbol size interval `[min, max]` (an ECharts visual channel).
  final List<double>? inRangeSymbolSize;

  /// `inRange.colorLightness`: the HSL lightness interval `[min, max]` (low value → high value).
  final List<double>? inRangeColorLightness;

  /// The mapped data dimension (`dimension`); only the **numeric** form is
  /// kept, for old callers to check.
  ///
  /// A string dimension (a dataset dimension name) cannot be converted to
  /// an index; it must be handed to `SeriesModel.datasetValueAt` together
  /// with [dimensionToken] for resolution, and `dimension` is `null` then.
  final num? dimension;

  /// The raw `dimension` config: a numeric index or a dimension name.
  ///
  /// Aligned with ECharts `dimension?: DimensionIndex`: when missing, the
  /// consumer takes the "last non-calculated dimension". The raw token is
  /// kept so string dimensions lose no information.
  final Object? dimensionToken;

  /// The target series index; `null` means it applies to all series.
  final int? seriesIndex;

  /// Parses the continuous mapping usable for [seriesIndex] from
  /// `option['visualMap']`.
  ///
  /// Accepts a single object or an array (both forms are legal in ECharts).
  /// Tries items one by one and returns the **first** continuous config whose
  /// target series matches; returns `null` when no item is usable.
  ///
  /// [rangeMin] / [rangeMax] are the runtime **selected-interval** overrides
  /// from the interaction layer (`ChartInteractionState.visualMin/Max`):
  /// when non-`null` and finite they take priority over the option's `range`.
  /// When only one end is overridden, the other end takes the full domain
  /// endpoint. They **no longer** override `min` / `max` — colors are always
  /// mapped against the option value domain (ECharts `ContinuousModel`).
  /// When [rangeAt] is non-empty, each map's override is taken by
  /// **component index**, ignoring [rangeMin] / [rangeMax] (per-controller
  /// interaction for multiple controllers).
  static VisualMap? fromOption(
    Object? option, {
    int? seriesIndex,
    num? rangeMin,
    num? rangeMax,
    ({num? min, num? max})? Function(int componentIndex)? rangeAt,
    Object? series,
  }) {
    final entries = option is List ? option : <Object?>[option];
    for (var index = 0; index < entries.length; index++) {
      final map = _asMap(entries[index]);
      if (map == null) continue;
      if (map['type'] == 'piecewise') continue;
      if (!_targets(map, seriesIndex, series: series)) continue;
      // Merge the `seriesTargets` per-target overrides (dimension / min / max /
      // inRange / outOfRange / unboundedRange) into a copy first.
      final effective =
          resolveForSeries(map, seriesIndex: seriesIndex, series: series);
      // `rangeAt` is the authoritative **per-component-index** override: when
      // provided, the global `rangeMin/rangeMax` are no longer applied to
      // every map (otherwise dragging the first one would change all maps).
      final range = rangeAt == null ? null : rangeAt(index);
      final overrideMin = rangeAt == null ? rangeMin : range?.min;
      final overrideMax = rangeAt == null ? rangeMax : range?.max;

      final inRange = _asMap(effective['inRange']);
      final outOfRange = _asMap(effective['outOfRange']);
      final colors = _colors(inRange?['color']);
      return VisualMap(
        min: _asFiniteDouble(effective['min']),
        max: _asFiniteDouble(effective['max']),
        range: resolveRange(
          extent: _optionExtent(effective),
          optionRange: effective['range'],
          overrideMin: _asFiniteDouble(overrideMin),
          overrideMax: _asFiniteDouble(overrideMax),
        ),
        unboundedRange: effective['unboundedRange'] != false,
        inRangeColors: colors,
        inRangeSpecified: inRange != null,
        inRangeOpacity: _opacity(inRange?['opacity']),
        inRangeOpacityRange: _opacityRange(inRange?['opacity']),
        inRangeSymbolSize: _symbolSize(inRange?['symbolSize']),
        inRangeColorLightness: _lightness(inRange?['colorLightness']),
        outOfRangeColor:
            outOfRange == null ? null : parseColor(outOfRange['color']),
        outOfRangeOpacity: _opacity(outOfRange?['opacity']),
        outOfRangeOpacityRange: _opacityRange(outOfRange?['opacity']),
        outOfRangeSpecified: outOfRange != null,
        dimension: _asNum(effective['dimension']),
        dimensionToken: _dimensionToken(effective['dimension']),
        seriesIndex: _asInt(effective['seriesIndex']),
      );
    }
    return null;
  }

  /// All continuous visualMaps applying to [seriesIndex] (in declaration order).
  ///
  /// ECharts allows one series to be controlled by multiple visualMaps at
  /// once (e.g. one for symbolSize, another for colorLightness); taking only
  /// the first would silently drop the later visual channels. For the same
  /// channel (e.g. color), the **later declared** item wins, matching the
  /// item-by-item apply order of ECharts
  /// `visualSolution.incrementalApplyVisual`.
  ///
  /// When [rangeAt] is non-empty, each map's runtime range is taken by
  /// **component index** (multiple controllers do not interfere with each
  /// other); [rangeMin] / [rangeMax] are then no longer applied to all items
  /// and are only kept for old callers.
  static List<VisualMap> allForSeries(
    Object? option, {
    int? seriesIndex,
    Object? series,
    num? rangeMin,
    num? rangeMax,
    ({num? min, num? max})? Function(int componentIndex)? rangeAt,
  }) {
    final entries = option is List ? option : <Object?>[option];
    final result = <VisualMap>[];
    for (var index = 0; index < entries.length; index++) {
      final map = _asMap(entries[index]);
      if (map == null) continue;
      if (map['type'] == 'piecewise') continue;
      if (!_targets(map, seriesIndex, series: series)) continue;
      final effective =
          resolveForSeries(map, seriesIndex: seriesIndex, series: series);
      final range = rangeAt == null ? null : rangeAt(index);
      final overrideMin = rangeAt == null ? rangeMin : range?.min;
      final overrideMax = rangeAt == null ? rangeMax : range?.max;
      final inRange = _asMap(effective['inRange']);
      final outOfRange = _asMap(effective['outOfRange']);
      result.add(VisualMap(
        min: _asFiniteDouble(effective['min']),
        max: _asFiniteDouble(effective['max']),
        range: resolveRange(
          extent: _optionExtent(effective),
          optionRange: effective['range'],
          overrideMin: _asFiniteDouble(overrideMin),
          overrideMax: _asFiniteDouble(overrideMax),
        ),
        unboundedRange: effective['unboundedRange'] != false,
        inRangeColors: _colors(inRange?['color']),
        inRangeSpecified: inRange != null,
        inRangeOpacity: _opacity(inRange?['opacity']),
        inRangeOpacityRange: _opacityRange(inRange?['opacity']),
        inRangeSymbolSize: _symbolSize(inRange?['symbolSize']),
        inRangeColorLightness: _lightness(inRange?['colorLightness']),
        outOfRangeColor:
            outOfRange == null ? null : parseColor(outOfRange['color']),
        outOfRangeOpacity: _opacity(outOfRange?['opacity']),
        outOfRangeOpacityRange: _opacityRange(outOfRange?['opacity']),
        outOfRangeSpecified: outOfRange != null,
        dimension: _asNum(effective['dimension']),
        dimensionToken: _dimensionToken(effective['dimension']),
        seriesIndex: _asInt(effective['seriesIndex']),
      ));
    }
    return result;
  }

  /// The full value domain after normalizing option `min` / `max` (missing items default to `0 / 200`, reversed ones are swapped).
  static ({double min, double max}) _optionExtent(Map<String, dynamic> map) {
    final lo = _asFiniteDouble(map['min']) ?? kVisualMapDefaultMin;
    final hi = _asFiniteDouble(map['max']) ?? kVisualMapDefaultMax;
    return hi < lo ? (min: hi, max: lo) : (min: lo, max: hi);
  }

  /// Resolves the effective selected interval: runtime override > option
  /// `range` > the whole value domain.
  ///
  /// Aligned with ECharts `ContinuousModel#_resetRange`: a reversed interval
  /// is swapped first, then clamped into the full value domain. Invalid /
  /// non-finite configs return `null` (the whole domain counts as `inRange`).
  static ({double min, double max})? resolveRange({
    required ({double min, double max}) extent,
    Object? optionRange,
    num? overrideMin,
    num? overrideMax,
  }) {
    double? lo;
    double? hi;
    if (overrideMin != null || overrideMax != null) {
      lo = _asFiniteDouble(overrideMin);
      hi = _asFiniteDouble(overrideMax);
      lo ??= extent.min;
      hi ??= extent.max;
    } else if (optionRange is List && optionRange.length >= 2) {
      lo = _asFiniteDouble(optionRange[0]);
      hi = _asFiniteDouble(optionRange[1]);
    }
    if (lo == null || hi == null || !lo.isFinite || !hi.isFinite) {
      return null;
    }
    if (lo > hi) {
      final swap = lo;
      lo = hi;
      hi = swap;
    }
    lo = lo.clamp(extent.min, extent.max).toDouble();
    hi = hi.clamp(extent.min, extent.max).toDouble();
    return (min: lo, max: hi);
  }

  /// The resolved full value domain: explicit `min` / `max` take priority,
  /// and missing items are filled with the ECharts defaults `0 / 200`.
  ///
  /// ECharts `VisualMapModel#resetExtent` only reads the option's `min` /
  /// `max`: continuous mapping does not support "auto-expanding to the data
  /// extremes", and the defaults are fixed at `0..200`
  /// (`VisualMapModel.defaultOption`). [values] is only kept for caller
  /// signature compatibility and does not participate in domain derivation.
  ({double min, double max}) resolveExtent([
    Iterable<num> values = const <num>[],
  ]) {
    var lo = min ?? kVisualMapDefaultMin;
    var hi = max ?? kVisualMapDefaultMax;
    if (!lo.isFinite) lo = kVisualMapDefaultMin;
    if (!hi.isFinite) hi = kVisualMapDefaultMax;
    if (hi < lo) {
      final swap = lo;
      lo = hi;
      hi = swap;
    }
    return (min: lo, max: hi);
  }

  /// Whether [value] currently falls in `inRange` or `outOfRange`.
  ///
  /// Aligned with ECharts `ContinuousModel#getValueState`: a missing `range`
  /// means the whole domain; an interval side touching a domain endpoint is
  /// treated as unbounded under `unboundedRange: true` (the default), so
  /// values outside the domain must stay `inRange` while not narrowed (with
  /// colors clamped to the endpoints).
  VisualMapState stateAt(num value) {
    final selected = range;
    final number = value.toDouble();
    if (!number.isFinite) return VisualMapState.outOfRange;
    final extent = resolveExtent();
    if (selected == null) {
      // `range: 'auto'` == the whole value domain (ECharts `_resetRange` writes it as dataExtent).
      if (unboundedRange) return VisualMapState.inRange;
      return number < extent.min || number > extent.max
          ? VisualMapState.outOfRange
          : VisualMapState.inRange;
    }
    if (!unboundedRange) {
      // Strict closed interval: endpoints touching min / max no longer expand
      // to infinity; outliers outside the domain are always outOfRange, while
      // values exactly equal to an endpoint still count as inRange.
      return number < selected.min || number > selected.max
          ? VisualMapState.outOfRange
          : VisualMapState.inRange;
    }
    final lowerBounded = selected.min > extent.min;
    final upperBounded = selected.max < extent.max;
    if (lowerBounded && number < selected.min) {
      return VisualMapState.outOfRange;
    }
    if (upperBounded && number > selected.max) {
      return VisualMapState.outOfRange;
    }
    return VisualMapState.inRange;
  }

  /// The color of [value] after linear mapping on the **full value domain**
  /// `[min, max]`.
  ///
  /// Out-of-bounds values are clamped to `[0, 1]` (endpoint colors).
  /// [fallbackColors] is only used as stops when `inRange` is missing **as
  /// a whole** (ECharts injects the theme `gradientColor` then); an explicit
  /// `inRange` without `color` returns `null`, and the caller keeps the
  /// series color.
  Color? colorAt(
    num value, {
    List<Color> fallbackColors = const <Color>[],
    bool rounded = false,
  }) {
    final colors = inRangeColors.isNotEmpty
        ? inRangeColors
        : (inRangeSpecified ? const <Color>[] : fallbackColors);
    if (colors.isEmpty) return null;

    final extent = resolveExtent();
    double t;
    final span = extent.max - extent.min;
    if (span <= 0 || !span.isFinite) {
      t = 0;
    } else {
      final number = value.toDouble();
      if (!number.isFinite) return null;
      t = ((number - extent.min) / span).clamp(0.0, 1.0).toDouble();
    }
    return rounded ? _rampRounded(colors, t) : _ramp(colors, t);
  }

  /// Unified entry point for "value → color + state + opacity".
  ///
  /// All continuous consumers go through here instead of each parsing
  /// `min/max/range` on their own:
  /// - `inRange`: colors are mapped against the full value domain; `opacity`
  ///   is non-null only when `inRange.opacity` is configured.
  /// - `outOfRange`: transparent by default + `opacity: 0` (ECharts
  ///   `visualDefault.color.inactive` / `opacity.inactive`); an explicit
  ///   `outOfRange` only overrides the channels it configures and never
  ///   falls back to the series color.
  VisualColorResult visualColorAt(
    num value, {
    List<Color> fallbackColors = const <Color>[],
    bool rounded = false,
  }) {
    if (stateAt(value) == VisualMapState.outOfRange) {
      final color =
          outOfRangeSpecified ? outOfRangeColor : const Color(0x00000000);
      final opacity =
          _outOfRangeOpacityAt(value) ?? (outOfRangeSpecified ? null : 0.0);
      return VisualColorResult(
        color: color,
        outOfRange: true,
        opacity: opacity,
      );
    }
    return VisualColorResult(
      color: colorAt(
        value,
        fallbackColors: fallbackColors,
        rounded: rounded,
      ),
      opacity: _inRangeOpacityAt(value),
    );
  }

  /// The opacity of [value] (the ECharts `opacity` visual channel).
  ///
  /// - `inRange`: the `inRange.opacity` constant or `[low, high]` interval
  ///   (linearly mapped against the full value domain); returns `null` when
  ///   unconfigured (the caller keeps 1.0).
  /// - `outOfRange`: an explicit `outOfRange.opacity` wins; when `outOfRange`
  ///   is missing as a whole, returns `0` per
  ///   `visualDefault.opacity.inactive`; when an explicit `outOfRange` has no
  ///   opacity, returns `null` (ECharts does not fill in a default channel,
  ///   and primitives keep 1.0).
  double? opacityAt(num value) {
    if (stateAt(value) == VisualMapState.outOfRange) {
      return _outOfRangeOpacityAt(value) ?? (outOfRangeSpecified ? null : 0.0);
    }
    return _inRangeOpacityAt(value);
  }

  /// The value of `inRange.symbolSize` at [value]; returns `null` when
  /// unconfigured / outOfRange.
  ///
  /// Matches the ECharts `VisualMapping` linear normalizer: normalizes
  /// against the **full value domain** to `[0, 1]`, then linearly
  /// interpolates within `[minSize, maxSize]`.
  double? symbolSizeAt(num value) {
    final sizes = inRangeSymbolSize;
    if (sizes == null || sizes.length < 2) return null;
    if (stateAt(value) == VisualMapState.outOfRange) return null;
    final extent = resolveExtent();
    final span = extent.max - extent.min;
    if (!span.isFinite || span <= 0) return sizes.first;
    final number = value.toDouble();
    if (!number.isFinite) return null;
    final t = ((number - extent.min) / span).clamp(0.0, 1.0).toDouble();
    return sizes[0] + (sizes[1] - sizes[0]) * t;
  }

  /// The value of `inRange.colorLightness` at [value]; returns `null` when
  /// unconfigured / outOfRange. The interval is linearly mapped against the
  /// full value domain (matching the ECharts linear normalizer).
  double? colorLightnessAt(num value) {
    final range = inRangeColorLightness;
    if (range == null || range.length < 2) return null;
    if (stateAt(value) == VisualMapState.outOfRange) return null;
    final extent = resolveExtent();
    final span = extent.max - extent.min;
    if (!span.isFinite || span <= 0) return range.first;
    final number = value.toDouble();
    if (!number.isFinite) return null;
    final t = ((number - extent.min) / span).clamp(0.0, 1.0).toDouble();
    return range[0] + (range[1] - range[0]) * t;
  }

  /// Whether `inRange.opacity` / `outOfRange.opacity` is configured (a fixed
  /// value or an interval).
  ///
  /// The batch path uses this to skip per-cell opacity parsing; when
  /// unconfigured, opacity is always 1.
  bool get _hasOpacityChannel =>
      inRangeOpacity != null ||
      (inRangeOpacityRange?.length ?? 0) >= 2 ||
      outOfRangeOpacity != null ||
      (outOfRangeOpacityRange?.length ?? 0) >= 2;

  /// The value of `inRange.opacity` at [value]; returns `null` when unconfigured.
  double? _inRangeOpacityAt(num value) {
    final fixed = inRangeOpacity;
    if (fixed != null) return fixed;
    return _opacityAtRange(inRangeOpacityRange, value);
  }

  /// The value of `outOfRange.opacity` at [value]; returns `null` when unconfigured.
  double? _outOfRangeOpacityAt(num value) {
    final fixed = outOfRangeOpacity;
    if (fixed != null) return fixed;
    return _opacityAtRange(outOfRangeOpacityRange, value);
  }

  double? _opacityAtRange(List<double>? range, num value) {
    if (range == null || range.length < 2) return null;
    final extent = resolveExtent();
    final span = extent.max - extent.min;
    if (!span.isFinite || span <= 0) return range[0];
    final number = value.toDouble();
    if (!number.isFinite) return range[0];
    final t = ((number - extent.min) / span).clamp(0.0, 1.0).toDouble();
    return range[0] + (range[1] - range[0]) * t;
  }

  /// Multi-stop linear interpolation: `n` colors split `[0, 1]` evenly into
  /// `n - 1` segments.
  ///
  /// With two colors this is the `min → low-end color / max → high-end
  /// color` linear gradient; with one color it always outputs that color.
  static Color _ramp(List<Color> colors, double t) {
    if (colors.length == 1) return colors.first;
    final scaled = t * (colors.length - 1);
    final index = scaled.floor().clamp(0, colors.length - 2);
    final local = (scaled - index).clamp(0.0, 1.0).toDouble();
    return Color.lerp(colors[index], colors[index + 1], local) ?? colors[index];
  }

  /// Matches ECharts `zrender` `stringify`: channels are rounded, not
  /// truncated as in Flutter [Color.lerp]. Used when piecewise legends /
  /// parallel coordinates must match official screenshots bit-for-bit.
  static Color _rampRounded(List<Color> colors, double t) {
    if (colors.length == 1) return colors.first;
    final scaled = t.clamp(0.0, 1.0).toDouble() * (colors.length - 1);
    final index = scaled.floor().clamp(0, colors.length - 2);
    final local = (scaled - index).clamp(0.0, 1.0).toDouble();
    final a = colors[index];
    final b = colors[index + 1];
    int channel(int from, int to) => (from + (to - from) * local).round();
    return Color.fromARGB(
      channel(a.alpha, b.alpha),
      channel(a.red, b.red),
      channel(a.green, b.green),
      channel(a.blue, b.blue),
    );
  }

  /// The target series set; `null` means it applies to all series.
  ///
  /// Aligned with ECharts `VisualMapModel#getTargetSeriesIndices`:
  /// - When `seriesTargets` (ECharts 6) exists, it takes **priority**:
  ///   collect each target's `seriesIndex` / `seriesId`; the top-level
  ///   `seriesIndex` / `seriesId` are ignored (the ECharts comment states
  ///   "seriesIndex, seriesId, and dimension are ignored");
  /// - `seriesIndex` accepts a single number / numeric string / array / `'all'`;
  /// - `seriesId` accepts a single id / id array, mapped to **declaration
  ///   indexes** via the option `series` `id` field;
  /// - When both exist, `seriesIndex` wins (the ECharts `queryComponents`
  ///   `index != null` branch ignores id outright).
  ///
  /// [series] is `option['series']` (an object or an array). Without a series
  /// list, `seriesId` cannot be mapped: returns an empty set (this visualMap
  /// applies to no series) instead of wrongly applying to all series. The
  /// return value is the **normalized index set**: an empty set means targets
  /// were configured but nothing matched legally.
  static Set<int>? targetSeriesIndexes(
    Map<String, dynamic> map, {
    Object? series,
  }) {
    final rawTargets = map['seriesTargets'];
    if (rawTargets is List) {
      final targets = <int>{};
      final seriesEntries = _seriesEntries(series);
      for (final raw in rawTargets) {
        final target = _asMap(raw);
        if (target == null) continue;
        final index = _targetIndex(target, seriesEntries);
        if (index != null) targets.add(index);
      }
      return Set<int>.unmodifiable(targets);
    }
    final rawIndex = map['seriesIndex'];
    if (rawIndex != null) {
      // ECharts only expands all series for a **scalar** `'all'`; an `'all'`
      // inside an array is ignored as an illegal index.
      if (rawIndex == 'all') return null;
      final entries = rawIndex is List ? rawIndex : <Object?>[rawIndex];
      final targets = <int>{};
      for (final item in entries) {
        final index = _asInt(item);
        if (index != null) targets.add(index);
      }
      return Set<int>.unmodifiable(targets);
    }
    final rawId = map['seriesId'];
    if (rawId != null) {
      return _seriesIdTargets(rawId, _seriesEntries(series));
    }
    return null;
  }

  /// The declaration index hit by a single `seriesTargets` item; `seriesIndex` takes priority over `seriesId`.
  static int? _targetIndex(
    Map<String, dynamic> target,
    List<Object?>? series,
  ) {
    final index = _asInt(target['seriesIndex']);
    if (target['seriesIndex'] != null) return index;
    final id = target['seriesId'];
    if (id == null) return null;
    final targets = _seriesIdTargets(<Object?>[id], series);
    if (targets.isEmpty) return null;
    return targets.first;
  }

  /// The target in `seriesTargets` that applies to [seriesIndex]; returns
  /// `null` when unconfigured or unmatched.
  ///
  /// ECharts `VisualMapModel#getDimension(seriesIndex)` only matches targets
  /// by `seriesIndex` / `seriesId`; here the whole item is additionally
  /// returned for per-target overrides of `min` / `max` / `inRange` etc. When
  /// `seriesIndex` is missing, the first item is taken (the caller's "any
  /// target" semantics without series context).
  static Map<String, dynamic>? targetForSeries(
    Map<String, dynamic> map, {
    int? seriesIndex,
    Object? series,
  }) {
    final rawTargets = map['seriesTargets'];
    if (rawTargets is! List) return null;
    final seriesEntries = _seriesEntries(series);
    for (final raw in rawTargets) {
      final target = _asMap(raw);
      if (target == null) continue;
      if (seriesIndex == null) return target;
      if (_targetIndex(target, seriesEntries) == seriesIndex) return target;
    }
    return null;
  }

  /// Merges the `seriesTargets` per-target overrides into a parseable copy
  /// of the option.
  ///
  /// Override keys: `dimension` / `min` / `max` / `range` / `unboundedRange`
  /// override directly; `inRange` / `outOfRange` are shallow-merged (keys
  /// inside the target win), so a target that only overrides `color` does not
  /// drop the top-level `opacity`. Returns the input unchanged (zero copy)
  /// when there are no `seriesTargets` or no hit.
  static Map<String, dynamic> resolveForSeries(
    Map<String, dynamic> map, {
    int? seriesIndex,
    Object? series,
  }) {
    final rawTargets = map['seriesTargets'];
    if (rawTargets is! List) return map;
    final target = targetForSeries(
      map,
      seriesIndex: seriesIndex,
      series: series,
    );
    if (target == null) return map;
    final resolved = Map<String, dynamic>.of(map);
    for (final key in <String>[
      'dimension',
      'min',
      'max',
      'range',
      'unboundedRange',
    ]) {
      if (target.containsKey(key)) resolved[key] = target[key];
    }
    for (final key in <String>['inRange', 'outOfRange']) {
      final base = _asMap(map[key]);
      final override = _asMap(target[key]);
      if (base == null && override == null) continue;
      resolved[key] = <String, dynamic>{
        ...?base,
        ...?override,
      };
    }
    return resolved;
  }

  /// `seriesId` → option series index.
  ///
  /// ECharts default ids are internally generated `'\0name\0n'`, so users
  /// can only reference explicitly configured `series.id`; here only the raw
  /// `id` field is matched, by the same rule. Numeric ids and string spellings
  /// are equivalent (`convertOptionIdName`).
  static Set<int> _seriesIdTargets(Object rawId, List<Object?>? series) {
    final ids = rawId is List ? rawId : <Object?>[rawId];
    final wanted = <String>{
      for (final id in ids)
        if (id != null) '$id',
    };
    if (wanted.isEmpty || series == null) return const <int>{};
    final targets = <int>{};
    for (var i = 0; i < series.length; i++) {
      final entry = _asMap(series[i]);
      if (entry == null) continue;
      final id = entry['id'];
      if (id != null && wanted.contains('$id')) targets.add(i);
    }
    return Set<int>.unmodifiable(targets);
  }

  /// Normalizes `option['series']` into a list; returns `null` when unconfigured.
  static List<Object?>? _seriesEntries(Object? series) {
    if (series is List) return series;
    if (series is Map) return <Object?>[series];
    return null;
  }

  /// Target matching; a missing `seriesIndex` / `seriesId` means it applies to all series.
  static bool _targets(
    Map<String, dynamic> map,
    int? target, {
    Object? series,
  }) {
    if (target == null) return true;
    final targets = targetSeriesIndexes(map, series: series);
    return targets == null || targets.contains(target);
  }

  /// Normalizes `seriesId` / `seriesIndex: 'all'` into numeric `seriesIndex`.
  ///
  /// Returns a **shallow copy** (never mutates the caller's option): the
  /// `seriesId` in every visualMap entry is expanded into a `seriesIndex`
  /// array, and `'all'` removes `seriesIndex` (missing means all). Consumers
  /// such as line / bar / pie that read `option['visualMap']` directly
  /// therefore share the same target semantics as heatmap / scatter / the
  /// controller.
  ///
  /// Returns the original object (zero copy) when no entry needs normalizing.
  static Map<String, dynamic>? normalizeTargets(
    Map<String, dynamic>? option,
  ) {
    if (option == null) return null;
    final raw = option['visualMap'];
    if (raw == null) return option;
    final series = option['series'];
    final entries = raw is List ? raw : <Object?>[raw];
    var changed = false;
    final normalized = <Object?>[];
    for (final entry in entries) {
      final map = _asMap(entry);
      if (map == null) {
        normalized.add(entry);
        continue;
      }
      final hasIndex = map['seriesIndex'] != null;
      final hasId = map['seriesId'] != null;
      if (!hasIndex && !hasId) {
        normalized.add(entry);
        continue;
      }
      final targets = targetSeriesIndexes(map, series: series);
      final copy = Map<String, dynamic>.of(map)..remove('seriesId');
      copy.remove('seriesIndex');
      if (targets != null) {
        final sorted = targets.toList(growable: false)..sort();
        copy['seriesIndex'] = sorted;
      }
      normalized.add(copy);
      changed = true;
    }
    if (!changed) return option;
    return <String, dynamic>{
      ...option,
      'visualMap': raw is List ? normalized : normalized.first,
    };
  }

  /// The component index specified by `dimension` in a data row; defaults to
  /// the last numeric component.
  ///
  /// `data` accepts a `List` (a row may be an array or `{value: [...]}`). An
  /// explicit `dimension` only accepts numbers: non-numeric values return
  /// `null`, and the caller decides whether to skip mapping. When missing,
  /// each row is scanned from the tail forward for the first component that
  /// parses to a finite number; returns `null` when the data is empty / has
  /// no numeric component.
  static int? resolveDataDimension(Object? data, num? dimension) {
    if (dimension != null) {
      if (!dimension.isFinite) return null;
      return dimension.toInt();
    }
    if (data is! List) return null;
    for (final row in data) {
      final values = _rowList(row);
      if (values == null) continue;
      for (var i = values.length - 1; i >= 0; i--) {
        if (_asFiniteDouble(values[i]) != null) return i;
      }
    }
    return null;
  }

  /// The raw component of a data row at the [dimension] index; returns `null` when the row / index is invalid.
  static Object? dimensionValue(Object? row, int dimension) {
    final values = _rowList(row);
    if (values == null || dimension < 0 || dimension >= values.length) {
      return null;
    }
    return values[dimension];
  }

  static List<Object?>? _rowList(Object? row) {
    if (row is List) return row;
    if (row is Map && row['value'] is List) return row['value'] as List;
    return null;
  }

  /// `color` accepts a single color string or a color array; invalid items are dropped.
  static List<double>? _lightness(Object? raw) {
    final sizes = _symbolSize(raw);
    if (sizes == null) return null;
    return List<double>.unmodifiable(<double>[
      sizes[0].clamp(0.0, 1.0),
      sizes[1].clamp(0.0, 1.0),
    ]);
  }

  static List<double>? _symbolSize(Object? raw) {
    if (raw is! List || raw.length < 2) return null;
    final sizes = <double>[];
    for (final item in raw.take(2)) {
      final value = _asFiniteDouble(item);
      if (value == null || value < 0) return null;
      sizes.add(value);
    }
    return List<double>.unmodifiable(sizes);
  }

  static List<double>? _opacityRange(Object? raw) {
    if (raw is! List || raw.length < 2) return null;
    final values = <double>[];
    for (final item in raw.take(2)) {
      final value = _asFiniteDouble(item);
      if (value == null) return null;
      values.add(value.clamp(0.0, 1.0));
    }
    return List<double>.unmodifiable(values);
  }

  static double? _opacity(Object? raw) {
    final value = _asFiniteDouble(raw);
    if (value == null) return null;
    return value.clamp(0.0, 1.0).toDouble();
  }

  static List<Color> _colors(Object? raw) {
    final values = raw is List ? raw : <Object?>[raw];
    final colors = <Color>[];
    for (final item in values) {
      final color = parseColor(item);
      if (color != null) colors.add(color);
    }
    return List<Color>.unmodifiable(colors);
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static num? _asNum(Object? value) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value.trim());
    return null;
  }

  /// The raw `dimension` token: a finite number / non-empty string; anything
  /// else counts as unconfigured.
  ///
  /// Unlike [PiecewiseVisualMap], the continuous type allows string dimension
  /// names (dataset `dimensions` names), resolved by
  /// `SeriesModel.datasetValueAt`.
  static Object? _dimensionToken(Object? value) {
    if (value is num) return value.isFinite ? value : null;
    if (value is String) return value.isEmpty ? null : value;
    return null;
  }

  static double? _asDouble(Object? value) => _asNum(value)?.toDouble();

  /// Finite-number parsing: `NaN` / `Infinity` count as unconfigured, so they never pollute the value domain.
  static double? _asFiniteDouble(Object? value) {
    final number = value is num ? value.toDouble() : _asDouble(value);
    if (number == null || !number.isFinite) return null;
    return number;
  }

  static int? _asInt(Object? value) => _asNum(value)?.toInt();
}

/// The two value states of a continuous visualMap (ECharts `stateList`).
enum VisualMapState {
  /// The value falls inside `range` (the whole domain by default).
  inRange,

  /// The value falls outside `range`.
  outOfRange,
}

/// The result of [VisualMap.visualColorAt]: color + state + the mapped opacity.
///
/// A `null` [color] means the state has no color channel (an explicit
/// `inRange` without `color` / an explicit `outOfRange` without `color`),
/// and the caller keeps the series color. When `outOfRange` with no
/// explicitly configured color, [color] is transparent and never falls back
/// to the series color.
class VisualColorResult {
  /// Creates a result.
  const VisualColorResult({
    this.color,
    this.outOfRange = false,
    this.opacity,
  });

  /// The mapped color; `null` means keeping the series color.
  final Color? color;

  /// Whether it falls outside `range`.
  final bool outOfRange;

  /// The mapped opacity; `null` when unconfigured (and not the default outOfRange).
  final double? opacity;
}

/// Pre-parsed continuous visualMap color mapper (for batch primitives).
///
/// **Semantically identical and bit-for-bit equal** to
/// [VisualMap.visualColorAt]: no quantization, no color changes, and no
/// change to the `range` / `unboundedRange` decisions. The only difference
/// is that `extent` / `span` / stop colors are computed once at construction
/// time for the heatmap batch path to reuse per cell, instead of re-parsing
/// `min` / `max` for every cell.
///
/// Reuses no cache beyond the [VisualMap] instance state: one map can build
/// multiple mappers (`rounded` / fallback colors differ) without interfering
/// with each other.
class VisualMapColorMapper {
  /// Parses [map] and caches the constants needed for mapping.
  VisualMapColorMapper(
    VisualMap map, {
    List<Color> fallbackColors = const <Color>[],
    bool rounded = false,
  })  : _map = map,
        _rounded = rounded,
        _extent = map.resolveExtent(),
        _range = map.range,
        _unboundedRange = map.unboundedRange,
        _outOfRangeSpecified = map.outOfRangeSpecified,
        _outOfRangeColor = map.outOfRangeColor,
        _colors = map.inRangeColors.isNotEmpty
            ? map.inRangeColors
            : (map.inRangeSpecified ? const <Color>[] : fallbackColors) {
    final span = _extent.max - _extent.min;
    _span = span.isFinite && span > 0 ? span : 0;
  }

  final VisualMap _map;
  final bool _rounded;
  final ({double min, double max}) _extent;
  final ({double min, double max})? _range;
  final bool _unboundedRange;
  final bool _outOfRangeSpecified;
  final Color? _outOfRangeColor;
  final List<Color> _colors;
  late final double _span;

  /// The mapping result of [value]; semantically identical to [VisualMap.visualColorAt].
  VisualColorResult? at(num value) {
    if (_stateAt(value) == VisualMapState.outOfRange) {
      final color =
          _outOfRangeSpecified ? _outOfRangeColor : const Color(0x00000000);
      final opacity = _map._outOfRangeOpacityAt(value) ??
          (_outOfRangeSpecified ? null : 0.0);
      return VisualColorResult(
        color: color,
        outOfRange: true,
        opacity: opacity,
      );
    }
    return VisualColorResult(
      color: _colorAt(value),
      opacity: _map._inRangeOpacityAt(value),
    );
  }

  /// Same branch semantics as [VisualMap.stateAt], using the cached domain / interval.
  VisualMapState _stateAt(num value) {
    final selected = _range;
    final number = value.toDouble();
    if (!number.isFinite) return VisualMapState.outOfRange;
    final extent = _extent;
    if (selected == null) {
      if (_unboundedRange) return VisualMapState.inRange;
      return number < extent.min || number > extent.max
          ? VisualMapState.outOfRange
          : VisualMapState.inRange;
    }
    if (!_unboundedRange) {
      return number < selected.min || number > selected.max
          ? VisualMapState.outOfRange
          : VisualMapState.inRange;
    }
    final lowerBounded = selected.min > extent.min;
    final upperBounded = selected.max < extent.max;
    if (lowerBounded && number < selected.min) {
      return VisualMapState.outOfRange;
    }
    if (upperBounded && number > selected.max) {
      return VisualMapState.outOfRange;
    }
    return VisualMapState.inRange;
  }

  /// Same branch semantics as [VisualMap.colorAt] (colors are interpolated after clamping against the full value domain).
  Color? _colorAt(num value) {
    final argb = argbAt(value);
    // `-1` is the "no color" sentinel of [argbAt] (inRange unconfigured and no fallback).
    return argb < 0 ? null : Color(argb);
  }

  /// Allocation-free color entry point: returns packed ARGB, with `-1`
  /// meaning "this value has no color".
  ///
  /// Bit-for-bit consistent with the color channel of [at] (outOfRange is
  /// transparent by default; returns `-1` when `inRange` has no `color`
  /// configured and no fallback, and the caller falls back to the series
  /// color). The batch path takes colors per cell through here to avoid
  /// constructing a [VisualColorResult] / [Color] per cell — a 20k-cell
  /// heatmap takes 20k colors per frame on theme switch, and object
  /// allocation would directly become GC pressure.
  int argbAt(num value) {
    if (_stateAt(value) == VisualMapState.outOfRange) {
      // Same rule as [at]: an explicit `outOfRange` without `color` (e.g.
      // only `{opacity: 0.25}`) has no color channel, so return `-1` and let
      // the caller keep the series color; never assume `_outOfRangeColor` is
      // non-null, or an out-of-range value would crash on null.
      return _outOfRangeSpecified
          ? (_outOfRangeColor?.value ?? -1)
          : const Color(0x00000000).value;
    }
    final colors = _colors;
    if (colors.isEmpty) return -1;
    double t;
    if (_span <= 0) {
      t = 0;
    } else {
      final number = value.toDouble();
      if (!number.isFinite) return -1;
      t = ((number - _extent.min) / _span).clamp(0.0, 1.0).toDouble();
    }
    return _rounded
        ? _rampRoundedArgb(colors, t)
        : _rampArgb(colors, t);
  }

  /// Whether an opacity channel is configured (a fixed value or interval in
  /// `inRange` / `outOfRange`).
  ///
  /// When unconfigured, the batch path skips [opacityAt] outright to avoid
  /// re-parsing the value domain per cell.
  bool get hasOpacity => _map._hasOpacityChannel;

  /// Fingerprint of the color configuration: all inputs of the color and
  /// opacity channels.
  ///
  /// Only used to decide "whether geometry + color output can be reused
  /// across builds": identical fingerprints ⇒ [argbAt] and [opacityAt] give
  /// bit-for-bit identical results for any value. Computed once per build,
  /// with cost proportional to the number of color stops (usually ≤ 11).
  String get fingerprint {
    final buffer = StringBuffer()
      ..write(_rounded ? 'r' : 'l')
      ..write('|')
      ..write(_extent.min)
      ..write(',')
      ..write(_extent.max)
      ..write('|')
      ..write(_range?.min)
      ..write(',')
      ..write(_range?.max)
      ..write('|')
      ..write(_unboundedRange ? 1 : 0)
      ..write(_outOfRangeSpecified ? 1 : 0)
      ..write(',')
      ..write(_outOfRangeColor?.value)
      ..write('|');
    for (final color in _colors) {
      buffer
        ..write(color.value)
        ..write(',');
    }
    buffer
      ..write('|')
      ..write(_map.inRangeOpacity)
      ..write(',')
      ..write(_map.inRangeOpacityRange)
      ..write(',')
      ..write(_map.outOfRangeOpacity)
      ..write(',')
      ..write(_map.outOfRangeOpacityRange);
    return buffer.toString();
  }

  /// The allocation-free opacity channel of [at]; returns `null` when unconfigured (the caller keeps 1.0).
  double? opacityAt(num value) {
    if (_stateAt(value) == VisualMapState.outOfRange) {
      return _map._outOfRangeOpacityAt(value) ??
          (_outOfRangeSpecified ? null : 0.0);
    }
    return _map._inRangeOpacityAt(value);
  }

  /// The integer version, bit-for-bit consistent with [VisualMap._ramp] (the `Color.lerp` channel-truncation rule).
  static int _rampArgb(List<Color> colors, double t) {
    if (colors.length == 1) return colors.first.value;
    final scaled = t * (colors.length - 1);
    final index = scaled.floor().clamp(0, colors.length - 2);
    final local = (scaled - index).clamp(0.0, 1.0).toDouble();
    final a = colors[index];
    final b = colors[index + 1];
    if (local == 0) return a.value;
    if (local == 1) return b.value;
    int channel(int from, int to) {
      final value = (from + (to - from) * local).toInt();
      return value < 0 ? 0 : (value > 255 ? 255 : value);
    }

    return (channel(a.alpha, b.alpha) << 24) |
        (channel(a.red, b.red) << 16) |
        (channel(a.green, b.green) << 8) |
        channel(a.blue, b.blue);
  }

  /// The integer version, bit-for-bit consistent with [VisualMap._rampRounded] (the round-half-up rule).
  static int _rampRoundedArgb(List<Color> colors, double t) {
    if (colors.length == 1) return colors.first.value;
    final scaled = t.clamp(0.0, 1.0).toDouble() * (colors.length - 1);
    final index = scaled.floor().clamp(0, colors.length - 2);
    final local = (scaled - index).clamp(0.0, 1.0).toDouble();
    final a = colors[index];
    final b = colors[index + 1];
    int channel(int from, int to) =>
        (from + (to - from) * local).round().clamp(0, 255);
    return (channel(a.alpha, b.alpha) << 24) |
        (channel(a.red, b.red) << 16) |
        (channel(a.green, b.green) << 8) |
        channel(a.blue, b.blue);
  }
}

/// The single-point visual channel result after stacking multiple visualMaps.
///
/// The same channel is overridden by the **later declared** map (ECharts
/// `visualSolution` applies item by item); different channels (color /
/// opacity / symbolSize / colorLightness) never override each other.
class VisualMapChannelResult {
  /// Creates a result.
  const VisualMapChannelResult({
    this.color,
    this.opacity,
    this.symbolSize,
    this.colorLightness,
    this.outOfRange = false,
  });

  /// The final color; `null` means no map provides a color (keep the series color).
  final Color? color;

  /// The final opacity; `null` means no map configures opacity (keep 1.0).
  final double? opacity;

  /// The final symbolSize; `null` means no map configures symbolSize.
  final double? symbolSize;

  /// The final HSL lightness; `null` means no map configures colorLightness.
  final double? colorLightness;

  /// The final color comes from the outOfRange state.
  final bool outOfRange;

  /// All channels are empty.
  bool get isEmpty =>
      color == null &&
      opacity == null &&
      symbolSize == null &&
      colorLightness == null;
}

/// Stacker for multiple continuous visualMaps of [seriesIndex].
///
/// [resolve] applies them one by one in declaration order; the caller uses
/// [valueOf] to provide each map with its value on its own `dimension`
/// (different maps may look at different dimensions).
class VisualMapChannelResolver {
  VisualMapChannelResolver._(this.maps);

  /// The continuous maps hitting [seriesIndex] (in declaration order).
  final List<VisualMap> maps;

  /// Parses the continuous maps applying to [seriesIndex]; returns `null` when nothing hits.
  static VisualMapChannelResolver? forSeries(
    Object? option, {
    int? seriesIndex,
    Object? series,
    num? rangeMin,
    num? rangeMax,
    ({num? min, num? max})? Function(int componentIndex)? rangeAt,
  }) {
    final maps = VisualMap.allForSeries(
      option,
      seriesIndex: seriesIndex,
      series: series,
      rangeMin: rangeMin,
      rangeMax: rangeMax,
      rangeAt: rangeAt,
    );
    if (maps.isEmpty) return null;
    return VisualMapChannelResolver._(
      List<VisualMap>.unmodifiable(maps),
    );
  }

  /// Stacks the dimension values returned by [valueOf] item by item.
  ///
  /// When [valueOf] returns `null` / a non-finite value, that item is
  /// skipped and later maps still apply — matching how ECharts handles
  /// targets whose dimension cannot be taken (that map produces no channel).
  VisualMapChannelResult resolve(
    num? Function(VisualMap map) valueOf, {
    List<Color> fallbackColors = const <Color>[],
    bool rounded = false,
  }) {
    Color? color;
    double? opacity;
    double? symbolSize;
    double? colorLightness;
    var outOfRange = false;
    for (final map in maps) {
      final value = valueOf(map);
      if (value == null || !value.isFinite) continue;
      final visual = map.visualColorAt(
        value,
        fallbackColors: fallbackColors,
        rounded: rounded,
      );
      if (visual.color != null) {
        color = visual.color;
        outOfRange = visual.outOfRange;
      }
      if (visual.opacity != null) opacity = visual.opacity;
      final size = map.symbolSizeAt(value);
      if (size != null) symbolSize = size;
      final lightness = map.colorLightnessAt(value);
      if (lightness != null) colorLightness = lightness;
    }
    return VisualMapChannelResult(
      color: color,
      opacity: opacity,
      symbolSize: symbolSize,
      colorLightness: colorLightness,
      outOfRange: outOfRange,
    );
  }
}

/// The visual channels a visualMap can act on (a subset of the ECharts `VisualMapModel` target visuals).
enum VisualMapChannel {
  /// Continuous color mapping.
  continuousColor,

  /// Piecewise color mapping.
  piecewiseColor,

  /// `inRange.opacity` / `outOfRange.opacity`.
  opacity,

  /// `inRange.symbolSize`.
  symbolSize,

  /// `inRange.colorLightness`.
  colorLightness,
}

/// Capability table: series type → the visualMap channels it actually consumes.
///
/// This table is the single source for the **controller drawing gate** and
/// `chart_support.optionRenderGaps`: a controller is only drawn when at
/// least one visible target series supports that visualMap's type / channel,
/// so readers are never given the false impression that "there is a
/// consumer". One series may be hit by multiple visualMaps: the gate checks
/// them one by one (`allVisualMapOptionsForSeries`), passing when any hit
/// supports it. Continuous controllers are drawn one by one in option
/// declaration order (`ChartBuilder.visualMapControllers`); piecewise still
/// draws only the first one.
///
/// Rules (aligned item by item with this repo's renderers):
/// - `bar`: continuous color + opacity; piecewise color not implemented
///   (the renderer issues a debugWarn);
/// - `heatmap`: continuous color + piecewise color + `inRange.opacity`
///   (cartesian / calendar / matrix branches, including interval opacity and
///   `outOfRange.opacity`);
/// - `line`: continuous color (LinearGradient along x / y + per-symbol
///   colors) + piecewise color; non-coordinate dimensions only color symbols,
///   while lines / areas fall back to the series color; polar continuous
///   mapping is explicitly skipped (debug log);
/// - `scatter`: continuous color + piecewise color + opacity + symbolSize +
///   colorLightness (cartesian / matrix / calendar branches; the polar branch
///   has its own log);
/// - `radar` / `parallel`: continuous color;
/// - `gauge` / `boxplot` / `candlestick`: continuous color + opacity in this round;
/// - `funnel`: continuous color in this round (opacity still comes from
///   itemStyle, matching FunnelView);
/// - `pie`: piecewise color not implemented yet (the renderer issues a debugWarn).
class VisualMapCapabilities {
  /// Creates a capability table entry.
  const VisualMapCapabilities({
    this.continuousColor = false,
    this.piecewiseColor = false,
    this.opacity = false,
    this.symbolSize = false,
    this.colorLightness = false,
  });

  /// The continuous color channel.
  final bool continuousColor;

  /// The piecewise color channel.
  final bool piecewiseColor;

  /// The opacity channel.
  final bool opacity;

  /// The symbol size channel.
  final bool symbolSize;

  /// The HSL lightness channel.
  final bool colorLightness;

  /// Whether a series type supports [channel].
  bool supports(VisualMapChannel channel) => switch (channel) {
        VisualMapChannel.continuousColor => continuousColor,
        VisualMapChannel.piecewiseColor => piecewiseColor,
        VisualMapChannel.opacity => opacity,
        VisualMapChannel.symbolSize => symbolSize,
        VisualMapChannel.colorLightness => colorLightness,
      };

  /// Types that are unregistered / have no visualMap capability.
  static const VisualMapCapabilities none = VisualMapCapabilities();

  /// Looks up the table by series type; unknown types return [none].
  static VisualMapCapabilities of(String type) => _byType[type] ?? none;

  static const Map<String, VisualMapCapabilities> _byType =
      <String, VisualMapCapabilities>{
    'bar': VisualMapCapabilities(continuousColor: true, opacity: true),
    'heatmap': VisualMapCapabilities(
      continuousColor: true,
      piecewiseColor: true,
      opacity: true,
    ),
    'line': VisualMapCapabilities(
      continuousColor: true,
      piecewiseColor: true,
    ),
    'scatter': VisualMapCapabilities(
      continuousColor: true,
      piecewiseColor: true,
      opacity: true,
      symbolSize: true,
      colorLightness: true,
    ),
    'radar': VisualMapCapabilities(continuousColor: true),
    'parallel': VisualMapCapabilities(continuousColor: true),
    'gauge': VisualMapCapabilities(continuousColor: true, opacity: true),
    'funnel': VisualMapCapabilities(continuousColor: true),
    'boxplot': VisualMapCapabilities(continuousColor: true, opacity: true),
    'candlestick': VisualMapCapabilities(continuousColor: true, opacity: true),
  };
}

/// The visual channels a visualMap config actually needs (derived from its
/// type and `inRange` / `outOfRange`).
///
/// Piecewise only declares [VisualMapChannel.piecewiseColor]; continuous
/// collects explicit channels item by item, and when there is no visual
/// channel at all, falls back to [VisualMapChannel.continuousColor] per the
/// ECharts `completeVisualOption` default `inRange.color`.
Set<VisualMapChannel> visualMapChannels(Map<String, dynamic> option) {
  if (isPiecewiseVisualMapOption(option)) {
    return const <VisualMapChannel>{VisualMapChannel.piecewiseColor};
  }
  final channels = <VisualMapChannel>{};
  void scan(Object? raw) {
    final map = VisualMap._asMap(raw);
    if (map == null) return;
    if (map['color'] != null) channels.add(VisualMapChannel.continuousColor);
    if (map['opacity'] != null) channels.add(VisualMapChannel.opacity);
    if (map['symbolSize'] != null) channels.add(VisualMapChannel.symbolSize);
    if (map['colorLightness'] != null) {
      channels.add(VisualMapChannel.colorLightness);
    }
  }

  scan(option['inRange']);
  scan(option['outOfRange']);
  if (channels.isEmpty) channels.add(VisualMapChannel.continuousColor);
  return channels;
}

/// Whether [seriesType] actually consumes at least one visual channel of this visualMap config.
bool visualMapSupportedBySeries(
  String seriesType,
  Map<String, dynamic> option,
) {
  final capabilities = VisualMapCapabilities.of(seriesType);
  for (final channel in visualMapChannels(option)) {
    if (capabilities.supports(channel)) return true;
  }
  return false;
}

/// One piece of a piecewise `visualMap`: a closed / open interval + a color.
///
/// Reference implementation:
/// `.refs/echarts/src/component/visualMap/PiecewiseModel.ts#pieces` and
/// `src/visual/VisualMapping.ts#findPieceIndex`.
///
/// **Invariants**
/// - `min == null` means `-Infinity`, `max == null` means `+Infinity`;
/// - Boundary inclusiveness is controlled by [minInclusive] / [maxInclusive]:
///   `gte` / `lte` are closed, `gt` / `lt` are open; ECharts legacy `min` /
///   `max` are open on the open-interval side;
/// - Values inside no piece return `null` (the caller decides the fallback
///   color); never guess a piece.
class VisualMapPiece {
  /// Creates a piece.
  const VisualMapPiece({
    this.min,
    this.max,
    this.minInclusive = true,
    this.maxInclusive = true,
    this.color,
    this.label = '',
  });

  /// Lower bound; `null` means negative infinity.
  final double? min;

  /// Upper bound; `null` means positive infinity.
  final double? max;

  /// Whether the lower bound is inclusive (`true` = `>=`, `false` = `>`).
  final bool minInclusive;

  /// Whether the upper bound is inclusive (`true` = `<=`, `false` = `<`).
  final bool maxInclusive;

  /// The color of this piece; `null` means the piece covers no color (keep the series color).
  final Color? color;

  /// `label`, for the (not yet implemented) piecewise legend; parsing strictly preserves the original text.
  final String label;

  /// Whether [value] falls inside this piece.
  bool contains(double value) {
    final lo = min;
    if (lo != null) {
      if (minInclusive ? value < lo : value <= lo) return false;
    }
    final hi = max;
    if (hi != null) {
      if (maxInclusive ? value > hi : value >= hi) return false;
    }
    return true;
  }
}

/// Piecewise legend text (a static subset of ECharts `VisualMapModel#formatValueText`).
///
/// - An explicit `label` is returned as-is;
/// - A single-value piece (`min == max`) shows only that value;
/// - A two-ended interval shows `min - max`;
/// - A half-open interval shows `< max` / `> min` (matching the ECharts
///   default edgeSymbols).
///
/// [precision] is the number of decimal places: splitNumber auto-derives the
/// smallest precision at which boundaries are exactly representable, while
/// explicit pieces use the option `precision` (default 0, matching ECharts).
String formatPieceLabel(VisualMapPiece piece, {int precision = 0}) {
  final label = piece.label;
  if (label.isNotEmpty) return label;
  final min = piece.min;
  final max = piece.max;
  String fixed(double value) => value.toStringAsFixed(precision);
  if (min != null && max != null) {
    if (min == max) return fixed(min);
    return '${fixed(min)} - ${fixed(max)}';
  }
  if (max != null) return '< ${fixed(max)}';
  if (min != null) return '> ${fixed(min)}';
  return '';
}

/// Takes item [componentIndex] from the `option['visualMap']` array; returns
/// `null` for non-Map / out-of-range items.
///
/// Component indexes match the ECharts visualMap declaration order (0 for
/// the single-object form); controller `visualMap:{i}` hit ids and series
/// per-map ranges share the same indexes.
Map<String, dynamic>? visualMapOptionAt(
  Object? option,
  int componentIndex,
) {
  if (componentIndex < 0) return null;
  final entries = option is List ? option : <Object?>[option];
  if (componentIndex >= entries.length) return null;
  return VisualMap._asMap(entries[componentIndex]);
}

/// Returns the first visualMap item hitting [seriesIndex], in option order.
///
/// A missing `seriesIndex` / `seriesId` / `seriesTargets` means "all
/// series"; [series] is the complete `option['series']`, used to map
/// `seriesId` to declaration indexes. Illegal / non-Map items are skipped.
/// Callers use this to decide the type of the "first drawable item", so
/// there is a priority when continuous / piecewise configs coexist.
Map<String, dynamic>? firstVisualMapForSeries(
  Object? option, {
  int? seriesIndex,
  Object? series,
}) {
  final entries = option is List ? option : <Object?>[option];
  for (final entry in entries) {
    final map = VisualMap._asMap(entry);
    if (map == null) continue;
    if (!VisualMap._targets(map, seriesIndex, series: series)) continue;
    final type = map['type'];
    if (type != null &&
        type != 'continuous' &&
        !isPiecewiseVisualMapOption(map)) {
      continue;
    }
    return map;
  }
  return null;
}

/// All visualMap items hitting [seriesIndex] (in declaration order,
/// including piecewise / unknown types).
///
/// Used by the controller gate and capability checks: one ECharts series may
/// be hit by multiple visualMaps, and looking at only the first would
/// misjudge a channel supported only by the second as having no consumer.
List<Map<String, dynamic>> allVisualMapOptionsForSeries(
  Object? option, {
  int? seriesIndex,
  Object? series,
}) {
  final entries = option is List ? option : <Object?>[option];
  final result = <Map<String, dynamic>>[];
  for (final entry in entries) {
    final map = VisualMap._asMap(entry);
    if (map == null) continue;
    if (!VisualMap._targets(map, seriesIndex, series: series)) continue;
    final type = map['type'];
    if (type != null &&
        type != 'continuous' &&
        !isPiecewiseVisualMapOption(map)) {
      continue;
    }
    result.add(map);
  }
  return result;
}

/// Whether a visualMap item is piecewise (including ECharts' omitted-`type` inference).
///
/// Aligned with `src/component/visualMap/typeDefaulter.ts`: an explicit
/// `type` wins; when omitted, non-empty `pieces` / existing `categories` /
/// `splitNumber > 0` count as piecewise. An existing `calculable` pushes the
/// default type back to continuous; this subset does not support piecewise
/// interaction, so those are also treated as continuous.
bool isPiecewiseVisualMapOption(Map<String, dynamic> map) {
  final type = map['type'];
  if (type == 'piecewise') return true;
  if (type != null) return false;
  if (map['calculable'] == true) return false;
  if (map['categories'] is List) return true;
  final pieces = map['pieces'];
  if (pieces is List) return pieces.isNotEmpty;
  final splitNumber = map['splitNumber'];
  return splitNumber is num && splitNumber > 0;
}

/// Static color-mapping subset of `visualMap: {type: 'piecewise', pieces: [...]}`.
///
/// Only consumes `value` / `gt` / `gte` / `lt` / `lte` / legacy `min` /
/// `max` and `color` of `pieces`; `categories` / `selected` interactive
/// filtering is **not supported** and is explicitly skipped during parsing
/// with a debug log. `outOfRange.color` / `opacity` are consumed by heatmap
/// (when unconfigured, heatmap draws values outside all pieces as
/// transparent + alpha 0).
///
/// **Exception**: for calendar heatmap, missing `pieces` + `splitNumber`
/// generate equal-width pieces via [fromSplitNumber] (the official
/// `calendar-heatmap` shape); cartesian heatmap / legends use the same
/// bucketing.
///
/// With multiple visualMaps, scans item by item and returns the first
/// `type: 'piecewise'` config whose target series matches — the same
/// "take the first usable item" rule as continuous parsing. The piece list
/// is normalized per ECharts `reformIntervals` (ascending order, overlapping
/// parts clipped), and `colorAt` takes the first hit in ascending order.
class PiecewiseVisualMap {
  /// Creates a mapping; normally parsed from an option via [fromOption].
  const PiecewiseVisualMap({
    required this.pieces,
    this.inRangeColors = const <Color>[],
    this.inRangeOpacity,
    this.inRangeOpacityRange,
    this.outOfRangeOpacity,
    this.outOfRangeOpacityRange,
    this.outOfRangeSpecified = false,
    this.dimension,
    this.seriesIndex,
    this.precision = 0,
    this.outOfRangeColor,
  });

  /// Normalized pieces (ascending by value).
  final List<VisualMapPiece> pieces;

  /// The mapped data dimension: `0` = x, `1` = y, `null` = the main numeric dimension.
  final num? dimension;

  /// The target series index; `null` means it applies to all series.
  final int? seriesIndex;

  /// Colors parsed from `inRange.color`; falls back by piece index when pieces have no color of their own.
  final List<Color> inRangeColors;

  /// The `inRange.opacity` constant (an ECharts visual channel).
  final double? inRangeOpacity;

  /// `inRange.opacity: [low, high]`: linearly mapped after normalizing by piece index.
  final List<double>? inRangeOpacityRange;

  /// The `outOfRange.opacity` constant.
  final double? outOfRangeOpacity;

  /// `outOfRange.opacity: [low, high]`: linearly mapped across the total piece span for gaps between pieces.
  final List<double>? outOfRangeOpacityRange;

  /// Whether the config has an `outOfRange` object (distinguishing "missing
  /// → transparent + alpha 0" from "explicitly configured but no opacity →
  /// keep 1.0").
  final bool outOfRangeSpecified;

  /// Decimal places for interval text (ECharts `precision`); `splitNumber`
  /// auto-raises it to the smallest precision at which boundaries are
  /// exactly representable (at most 5).
  final int precision;

  /// `outOfRange.color`; `null` when unconfigured. Heatmap uses it to color
  /// values outside all pieces; other renderers still fall back by their own
  /// rules (lines keep the series color / areas stay empty).
  final Color? outOfRangeColor;

  /// Parses a piecewise mapping from `option['visualMap']`.
  ///
  /// Accepts a single object or an array. Returns `null` for non-piecewise
  /// items, target mismatches, `categories` / `splitNumber` forms, or when
  /// there is no legal piece at all.
  static PiecewiseVisualMap? fromOption(
    Object? option, {
    int? seriesIndex,
    Object? series,
  }) {
    final entries = option is List ? option : <Object?>[option];
    for (final entry in entries) {
      final rawMap = VisualMap._asMap(entry);
      if (rawMap == null) continue;
      if (!isPiecewiseVisualMapOption(rawMap)) continue;
      if (!VisualMap._targets(rawMap, seriesIndex, series: series)) continue;
      // ECharts 6 `seriesTargets`: merge the per-target overrides first
      // (dimension / inRange / outOfRange / min / max).
      final map = VisualMap.resolveForSeries(
        rawMap,
        seriesIndex: seriesIndex,
        series: series,
      );
      final rawDimension = map['dimension'];
      final dimension = VisualMap._asNum(rawDimension);
      if (rawDimension != null && dimension == null) {
        _warn(
          'visualMap.dimension "$rawDimension" is not a numeric index; '
          'piecewise mapping skipped.',
        );
        return null;
      }
      if (map['outOfRange'] != null) {
        final outOfRange = VisualMap._asMap(map['outOfRange']);
        final hasColor =
            outOfRange != null && parseColor(outOfRange['color']) != null;
        final hasOpacity = outOfRange != null &&
            (VisualMap._opacity(outOfRange['opacity']) != null ||
                VisualMap._opacityRange(outOfRange['opacity']) != null);
        if (!hasColor && !hasOpacity) {
          _warn(
            'visualMap.outOfRange is only supported as an explicit '
            '`outOfRange.color` / `outOfRange.opacity`; other out-of-range '
            'visuals are ignored.',
          );
        }
      }
      if (map['selected'] != null || map['selectedMode'] != null) {
        _warn(
          'visualMap.selected / selectedMode are not supported; '
          'pieces are always all active.',
        );
      }
      final parsed = _parse(map);
      if (parsed == null) return null;
      final inRange = VisualMap._asMap(map['inRange']);
      final outOfRange = VisualMap._asMap(map['outOfRange']);
      return PiecewiseVisualMap(
        pieces: parsed,
        inRangeColors: VisualMap._colors(inRange?['color']),
        inRangeOpacity: VisualMap._opacity(inRange?['opacity']),
        inRangeOpacityRange: VisualMap._opacityRange(inRange?['opacity']),
        outOfRangeOpacity: VisualMap._opacity(outOfRange?['opacity']),
        outOfRangeOpacityRange: VisualMap._opacityRange(outOfRange?['opacity']),
        outOfRangeSpecified: outOfRange != null,
        dimension: dimension,
        seriesIndex: VisualMap._asInt(map['seriesIndex']),
        precision: _precision(map),
        outOfRangeColor:
            outOfRange == null ? null : parseColor(outOfRange['color']),
      );
    }
    return null;
  }

  /// Generates equal-width pieces from `splitNumber` when there are no
  /// `pieces` (the ECharts `PiecewiseModel#_getPieces` splitNumber branch).
  ///
  /// Only for calendar heatmap: the B1 static piecewise subset still requires
  /// explicit `pieces`. Bucket boundaries align with ECharts: `[min, b1]`,
  /// `(b1, b2]` … `(bn, max]` — the first piece's lower bound is closed and
  /// all pieces' upper bounds are closed, so boundary values land in the
  /// **lower** piece instead of being pushed to the higher one. Colors go
  /// through piece index → the `inRange.color` / [fallbackColors] ramp.
  static PiecewiseVisualMap? fromSplitNumber(
    Map<String, dynamic> option, {
    required double min,
    required double max,
    List<Color> fallbackColors = const <Color>[],
  }) {
    final pieces = option['pieces'];
    if (pieces is List && pieces.isNotEmpty) return null;
    if (option['categories'] is List) return null;
    final rawSplit = VisualMap._asInt(option['splitNumber']) ?? 5;
    final splitNumber = rawSplit.clamp(1, 1000);
    var lo = VisualMap._asFiniteDouble(option['min']) ?? min;
    var hi = VisualMap._asFiniteDouble(option['max']) ?? max;
    if (!lo.isFinite || !hi.isFinite) return null;
    if (hi < lo) {
      final swap = lo;
      lo = hi;
      hi = swap;
    }
    if (hi <= lo) return null;

    // ECharts `PiecewiseModel#splitNumber` precision auto-raise: starts from
    // the option precision (default 0) until the step is exactly
    // representable at that precision (at most 5). 0..1 / 8 → 3 places,
    // 0..10000 / 5 → 0 places.
    var precision = _precision(option);
    final rawStep = (hi - lo) / splitNumber;
    while (precision < 5 &&
        double.parse(rawStep.toStringAsFixed(precision)) != rawStep) {
      precision++;
    }
    final step = double.parse(rawStep.toStringAsFixed(precision));

    final parsed = <VisualMapPiece>[
      for (var i = 0; i < splitNumber; i++)
        VisualMapPiece(
          min: i == 0 ? lo : lo + step * i,
          max: i == splitNumber - 1 ? hi : lo + step * (i + 1),
          minInclusive: i == 0,
          maxInclusive: true,
        ),
    ];
    final inRange = VisualMap._asMap(option['inRange']);
    final outOfRange = VisualMap._asMap(option['outOfRange']);
    final colors = VisualMap._colors(inRange?['color']);
    return PiecewiseVisualMap(
      pieces: List<VisualMapPiece>.unmodifiable(parsed),
      inRangeColors:
          colors.isEmpty ? List<Color>.unmodifiable(fallbackColors) : colors,
      inRangeOpacity: VisualMap._opacity(inRange?['opacity']),
      inRangeOpacityRange: VisualMap._opacityRange(inRange?['opacity']),
      outOfRangeOpacity: VisualMap._opacity(outOfRange?['opacity']),
      outOfRangeOpacityRange: VisualMap._opacityRange(outOfRange?['opacity']),
      outOfRangeSpecified: outOfRange != null,
      dimension: VisualMap._asNum(option['dimension']),
      seriesIndex: VisualMap._asInt(option['seriesIndex']),
      precision: precision,
      outOfRangeColor:
          outOfRange == null ? null : parseColor(outOfRange['color']),
    );
  }

  static int _precision(Map<String, dynamic> option) {
    final raw = VisualMap._asInt(option['precision']);
    if (raw == null) return 0;
    return raw.clamp(0, 20);
  }

  /// Value → piece color; returns `null` when the value is inside no piece /
  /// the piece has no explicit color.
  ///
  /// Use [pieceAt] when "piece gap" must be distinguished from "piece exists
  /// but has no color": the former should fall back to the series color /
  /// skip drawing the segment, while the latter can fall back to the palette
  /// via [inRangeColorAt].
  Color? colorAt(num value) {
    final number = value.toDouble();
    if (!number.isFinite) return null;
    for (final piece in pieces) {
      if (piece.contains(number) && piece.color != null) {
        return piece.color;
      }
    }
    return null;
  }

  /// The piece hit by a value; returns `null` when inside no piece (a true gap).
  VisualMapPiece? pieceAt(num value) {
    final number = value.toDouble();
    if (!number.isFinite) return null;
    for (final piece in pieces) {
      if (piece.contains(number)) return piece;
    }
    return null;
  }

  /// The piece index; returns `null` when inside no piece.
  int? pieceIndexAt(num value) {
    final number = value.toDouble();
    if (!number.isFinite) return null;
    for (var i = 0; i < pieces.length; i++) {
      if (pieces[i].contains(number)) return i;
    }
    return null;
  }

  /// Fallback color when a piece has no explicit `color`: maps `inRange.color`
  /// by piece index.
  ///
  /// Matches the ECharts `VisualMapping` piecewise normalizer: normalizes
  /// the piece index to `[0, 1]` and then follows the color ramp. Returns
  /// `null` when `inRange.color` is empty, and the caller falls back to the
  /// series color.
  Color? inRangeColorAt(num value) {
    final index = pieceIndexAt(value);
    if (index == null || inRangeColors.isEmpty) return null;
    if (pieces.length <= 1 || inRangeColors.length == 1) {
      return inRangeColors.first;
    }
    final t = index / (pieces.length - 1);
    return VisualMap._rampRounded(inRangeColors, t);
  }

  /// The value of `inRange.opacity` at [value]; returns `null` when
  /// unconfigured / the value is inside no piece.
  ///
  /// Matches the ECharts `VisualMapping` piecewise normalizer: interval
  /// opacity is normalized by **piece index** (`index / (n - 1)`), not
  /// linearly interpolated by value.
  double? inRangeOpacityAt(num value) {
    final fixed = inRangeOpacity;
    if (fixed != null) return fixed;
    final range = inRangeOpacityRange;
    if (range == null || range.length < 2) return null;
    final index = pieceIndexAt(value);
    if (index == null) return null;
    if (pieces.length <= 1) return range[0];
    final t = index / (pieces.length - 1);
    return range[0] + (range[1] - range[0]) * t;
  }

  /// The value of `outOfRange.opacity` on piece gaps; returns `null` when
  /// unconfigured.
  ///
  /// The ECharts normalizer for out-of-piece values has no piece index to
  /// normalize by; an explicit interval is linearly mapped here across the
  /// "first piece's lower bound → last piece's upper bound" span and clamped
  /// to both ends, as a reproducible approximation.
  double? outOfRangeOpacityAt(num value) {
    final fixed = outOfRangeOpacity;
    if (fixed != null) return fixed;
    final range = outOfRangeOpacityRange;
    if (range == null || range.length < 2) return null;
    double? lo;
    double? hi;
    for (final piece in pieces) {
      final min = piece.min;
      final max = piece.max;
      if (min != null && min.isFinite && (lo == null || min < lo)) lo = min;
      if (max != null && max.isFinite && (hi == null || max > hi)) hi = max;
    }
    if (lo == null || hi == null || !hi.isFinite || hi <= lo) return range[0];
    final number = value.toDouble();
    if (!number.isFinite) return range[0];
    final t = ((number - lo) / (hi - lo)).clamp(0.0, 1.0).toDouble();
    return range[0] + (range[1] - range[0]) * t;
  }

  /// The opacity of [value] (including outOfRange semantics).
  ///
  /// Values inside a piece go through [inRangeOpacityAt]; values outside all
  /// pieces: an explicit `outOfRange.opacity` wins, a wholly missing
  /// `outOfRange` returns `0` per ECharts
  /// `visualDefault.opacity.inactive`, and an explicit `outOfRange` without
  /// opacity returns `null` (the caller keeps 1.0).
  double? opacityAt(num value) {
    if (pieceIndexAt(value) == null) {
      return outOfRangeOpacityAt(value) ?? (outOfRangeSpecified ? null : 0.0);
    }
    return inRangeOpacityAt(value);
  }

  static List<VisualMapPiece>? _parse(Map<String, dynamic> map) {
    // ECharts categories / splitNumber would generate pieces that cannot be
    // equivalently reproduced in the static subset; reject them outright and
    // let renderers fall back to the series color, instead of drawing a wrong
    // set of pieces.
    if (map['categories'] is List) {
      _warn(
          'visualMap.categories is not supported; piecewise mapping skipped.');
      return null;
    }
    final rawPieces = map['pieces'];
    if (rawPieces is! List) {
      if (map['splitNumber'] != null) {
        _warn(
          'visualMap.splitNumber is not supported; piecewise mapping skipped.',
        );
      } else {
        _warn('visualMap.type is "piecewise" but pieces is missing/invalid.');
      }
      return null;
    }

    final parsed = <VisualMapPiece>[];
    for (var i = 0; i < rawPieces.length; i++) {
      final piece = _parsePiece(rawPieces[i], i);
      if (piece != null) parsed.add(piece);
    }
    if (parsed.isEmpty) {
      _warn('visualMap.pieces contains no usable piece; mapping skipped.');
      return null;
    }
    return List<VisualMapPiece>.unmodifiable(_reformPieces(parsed));
  }

  static VisualMapPiece? _parsePiece(Object? raw, int index) {
    if (raw is num || raw is String) {
      final value = VisualMap._asFiniteDouble(raw);
      if (value == null) {
        _warn('visualMap.pieces[$index] has a non-numeric value; skipped.');
        return null;
      }
      // A single-value piece has no color; ECharts uses it to carry the value semantics. Keep it here but do not color it.
      return VisualMapPiece(
        min: value,
        max: value,
        label: '',
      );
    }

    final map = VisualMap._asMap(raw);
    if (map == null) {
      _warn('visualMap.pieces[$index] is not an object; skipped.');
      return null;
    }

    final label = map['label'];
    final color = map.containsKey('color') ? parseColor(map['color']) : null;
    if (map.containsKey('color') && color == null) {
      _warn('visualMap.pieces[$index].color is invalid; piece skipped.');
      return null;
    }

    if (map.containsKey('value')) {
      final value = VisualMap._asFiniteDouble(map['value']);
      if (value == null) {
        _warn('visualMap.pieces[$index].value is non-numeric; piece skipped.');
        return null;
      }
      return VisualMapPiece(
        min: value,
        max: value,
        color: color,
        label: label is String ? label : '',
      );
    }

    // Exactly matching PiecewiseModel.pieces: gte/gt/min first, then lte/lt/max.
    double? lo;
    bool loInclusive = true;
    var loFromMin = false;
    for (final entry in const <(String, bool)>[
      ('gte', true),
      ('gt', false),
      ('min', true),
    ]) {
      final value = VisualMap._asFiniteDouble(map[entry.$1]);
      if (value != null) {
        lo = value;
        loInclusive = entry.$2;
        loFromMin = entry.$1 == 'min';
        break;
      }
    }

    double? hi;
    bool hiInclusive = true;
    var hiFromMax = false;
    for (final entry in const <(String, bool)>[
      ('lte', true),
      ('lt', false),
      ('max', true),
    ]) {
      final value = VisualMap._asFiniteDouble(map[entry.$1]);
      if (value != null) {
        hi = value;
        hiInclusive = entry.$2;
        hiFromMax = entry.$1 == 'max';
        break;
      }
    }

    // ECharts legacy semantics: only `min` given means an open lower bound, only `max` given means an open upper bound.
    if (loFromMin && hi == null) loInclusive = false;
    if (hiFromMax && lo == null) hiInclusive = false;

    if (lo != null && hi != null && lo > hi) {
      _warn(
        'visualMap.pieces[$index] lower bound $lo > upper bound $hi; '
        'piece skipped.',
      );
      return null;
    }

    return VisualMapPiece(
      min: lo,
      max: hi,
      minInclusive: loInclusive,
      maxInclusive: hiInclusive,
      color: color,
      label: label is String ? label : '',
    );
  }

  /// Ported from ECharts `util/number.ts#reformIntervals`: ascending order +
  /// clipping of overlapping intervals.
  ///
  /// On overlap, the **later** piece is clipped to the earlier piece's end
  /// and takes over its closedness; degenerate pieces fully inside an already
  /// covered interval (same value and not doubly closed) are removed. This
  /// keeps `findPieceIndex`'s "first hit in ascending order" consistent with
  /// ECharts.
  static List<VisualMapPiece> _reformPieces(List<VisualMapPiece> input) {
    final sorted = List<VisualMapPiece>.of(input)..sort(_comparePieces);
    var curr = double.negativeInfinity;
    var currClose = true;
    final result = <VisualMapPiece>[];
    for (final piece in sorted) {
      var lo = piece.min ?? double.negativeInfinity;
      var hi = piece.max ?? double.infinity;
      var loClose = piece.minInclusive;
      var hiClose = piece.maxInclusive;

      if (lo <= curr) {
        lo = curr;
        loClose = !currClose;
      }
      curr = lo;
      currClose = loClose;
      if (hi <= curr) {
        hi = curr;
        hiClose = true;
      }
      curr = hi;
      currClose = hiClose;

      if (lo == hi && !(loClose && hiClose)) {
        continue;
      }
      result.add(
        VisualMapPiece(
          min: lo == double.negativeInfinity ? null : lo,
          max: hi == double.infinity ? null : hi,
          minInclusive: loClose,
          maxInclusive: hiClose,
          color: piece.color,
          label: piece.label,
        ),
      );
    }
    return result;
  }

  /// The sort comparator for `reformIntervals` (aligned line by line with `littleThan(a, b, 0)`).
  static int _comparePieces(VisualMapPiece a, VisualMapPiece b) =>
      _littleThan(a, b, 0) ? -1 : 1;

  static bool _littleThan(VisualMapPiece a, VisualMapPiece b, int lg) {
    final aValue = lg == 0
        ? (a.min ?? double.negativeInfinity)
        : (a.max ?? double.infinity);
    final bValue = lg == 0
        ? (b.min ?? double.negativeInfinity)
        : (b.max ?? double.infinity);
    if (aValue < bValue) return true;
    if (aValue == bValue) {
      final aClose = (lg == 0 ? a.minInclusive : a.maxInclusive) ? 1 : 0;
      final bClose = (lg == 0 ? b.minInclusive : b.maxInclusive) ? 1 : 0;
      if (aClose - bClose == (lg == 0 ? 1 : -1)) return true;
      if (lg == 0) return _littleThan(a, b, 1);
    }
    return false;
  }

  static void _warn(String message) => debugWarn(
        '$message (piecewise visualMap static subset)',
        key: message,
      );
}

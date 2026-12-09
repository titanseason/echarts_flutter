import 'dart:ui' show Color;

import 'package:flutter/animation.dart' show Curve, Curves;

import '../theme/theme_model.dart' show parseColor;

/// The scope of emphasis.
enum EmphasisScope {
  /// Highlights only one data item (`series:{i}:item:{j}`).
  item,

  /// Highlights a whole series (`series:{i}`, e.g. a radar polygon).
  series,

  /// Highlights only the series' **graphic layer** (line path / area), without affecting symbols.
  graphic,
}

/// A single element's state during this hover.
enum EmphasisState {
  /// Normal state (does not participate in focus / blur).
  normal,

  /// The hit target, with emphasis styles applied.
  emphasis,

  /// Dimmed by focus / blur.
  blur,
}

/// The hover target: which series' data item is emphasized.
///
/// Only describes “what was hit”, carrying no styles; styles are decided by [EmphasisConfig] and each renderer’s
/// defaults. The target is parsed from the hit element's id:
/// - `series:{i}:item:{j}` → [EmphasisScope.item]；
/// - `series:{i}` → [EmphasisScope.series] (line path / area, radar polygons, etc.).
class EmphasisTarget {
  const EmphasisTarget._({
    required this.seriesIndex,
    required this.dataIndex,
    required this.scope,
  });

  /// Emphasizes a single data item.
  factory EmphasisTarget.item({
    required int seriesIndex,
    required int dataIndex,
  }) {
    return EmphasisTarget._(
      seriesIndex: seriesIndex,
      dataIndex: dataIndex,
      scope: EmphasisScope.item,
    );
  }

  /// Emphasizes a whole series (no specific data item).
  factory EmphasisTarget.series({required int seriesIndex}) {
    return EmphasisTarget._(
      seriesIndex: seriesIndex,
      dataIndex: null,
      scope: EmphasisScope.series,
    );
  }

  /// Emphasizes only the series' graphic layer (line path / area).
  factory EmphasisTarget.graphic({required int seriesIndex}) {
    return EmphasisTarget._(
      seriesIndex: seriesIndex,
      dataIndex: null,
      scope: EmphasisScope.graphic,
    );
  }

  /// The series' index in the option.
  final int seriesIndex;

  /// The data item’s index; `null` for [EmphasisScope.series].
  final int? dataIndex;

  /// The scope.
  final EmphasisScope scope;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is EmphasisTarget &&
        other.seriesIndex == seriesIndex &&
        other.dataIndex == dataIndex &&
        other.scope == scope;
  }

  @override
  int get hashCode => Object.hash(seriesIndex, dataIndex, scope);

  @override
  String toString() => 'EmphasisTarget(series: $seriesIndex, '
      'item: $dataIndex, scope: ${scope.name})';
}

/// A single series' emphasis / blur / animation configuration.
///
/// All fields are parsed per ECharts conventions, with illegal values **falling back item by item** instead of throwing:
/// - `emphasis.disabled` (defaults to `false`)
/// - `emphasis.focus`: `none` (default) / `self` / `series`; unknown values become `none`
/// - `emphasis.itemStyle.color / borderColor / borderWidth / opacity`
/// - `emphasis.scale`: a boolean or a positive number; numbers are used directly as the symbol scale factor
/// - `emphasis.scaleSize`: pie-only radius increment
/// - `blur.itemStyle.opacity` (defaults to `0.1`)
/// - `animation` (whether state animation is enabled; defaults to `true`)
/// - `stateAnimation.duration / easing` (series first, then the option; defaults to
///   `300ms` / `cubicOut`, aligned with ECharts 6.1's `globalDefault.stateAnimation`)
/// - `animationThreshold` (defaults to `2000`: scenes with more elements than the threshold jump straight to the final state)
class EmphasisConfig {
  /// Creates the configuration; normally parsed from an option via [EmphasisConfig.fromSeries].
  const EmphasisConfig({
    this.disabled = false,
    this.focus = focusNone,
    this.color,
    this.color0,
    this.borderColor,
    this.borderColor0,
    this.borderWidth,
    this.opacity,
    this.lineColor,
    this.lineWidth,
    this.lineOpacity,
    this.areaColor,
    this.areaOpacity,
    this.scaleRatio,
    this.scaleDisabled = false,
    this.scaleSize,
    this.blurOpacity = defaultBlurOpacity,
    this.animation = true,
    this.stateAnimationDurationMs = defaultStateAnimationDurationMs,
    this.stateAnimationCurve = defaultStateAnimationCurve,
    this.animationThreshold = defaultAnimationThreshold,
  });

  /// Legal values of `emphasis.focus`: no focus.
  static const String focusNone = 'none';

  /// Legal values of `emphasis.focus`: keeps the target data item, blurring other items in the same coordinate system / same series.
  static const String focusSelf = 'self';

  /// Legal values of `emphasis.focus`: keeps the target series, blurring other series.
  static const String focusSeries = 'series';

  /// ECharts default blur opacity.
  static const double defaultBlurOpacity = 0.1;

  /// Default duration of emphasis state transitions (ms, ECharts `stateAnimation`).
  static const double defaultStateAnimationDurationMs = 300;

  /// Default easing of emphasis state transitions (ECharts `stateAnimation.easing: 'cubicOut'`).
  static const Curve defaultStateAnimationCurve = Curves.easeOutCubic;

  /// When the scene element count exceeds this value, no per-frame animation is done; jump straight to the final state
  /// (ECharts `animationThreshold`).
  static const int defaultAnimationThreshold = 2000;

  /// Default scale-up of a pie sector's outer radius (px, `PieSeries.emphasis.scaleSize`).
  static const double defaultPieScaleSize = 5;

  /// Candlestick emphasis default border width (`CandlestickSeries.emphasis.itemStyle`).
  static const double defaultCandlestickBorderWidth = 2;

  /// Lower bound of symbol scale-up (ECharts `max(1.1, 3 / radius)`).
  static const double defaultMinScale = 1.1;

  /// Numerator of the symbol scale-up formula (ECharts `3 / radius`).
  static const double defaultScaleRadiusNumerator = 3;

  /// Whether emphasis for the whole series is disabled.
  final bool disabled;

  /// `none` / `self` / `series`.
  final String focus;

  /// Fill color override of the target element.
  final Color? color;

  /// Fill color override of candlestick down items (`emphasis.itemStyle.color0`).
  final Color? color0;

  /// Border color override of the target element.
  final Color? borderColor;

  /// Border color override of candlestick down items (`emphasis.itemStyle.borderColor0`).
  final Color? borderColor0;

  /// Border width override of the target element (`>= 0`).
  final double? borderWidth;

  /// Overall opacity override of the target element (`0..1`).
  final double? opacity;

  /// Line override for line / area paths (`emphasis.lineStyle`).
  final Color? lineColor;
  final double? lineWidth;
  final double? lineOpacity;

  /// Area fill override (`emphasis.areaStyle`, solid colors only).
  final Color? areaColor;
  final double? areaOpacity;

  /// Explicit symbol scale factor; `null` means using the ECharts default formula.
  final double? scaleRatio;

  /// True when `scale` is explicitly false / an illegal number: no scale-up at all.
  final bool scaleDisabled;

  /// Scale-up size (px); currently only consumed by pie sector radius.
  final double? scaleSize;

  /// Opacity in blur state (`0..1`, defaults to `0.1`).
  final double blurOpacity;

  /// Whether emphasis state transitions are enabled.
  final bool animation;

  /// State transition duration (ms, `stateAnimation.duration`).
  final double stateAnimationDurationMs;

  /// State transition easing (`stateAnimation.easing`).
  final Curve stateAnimationCurve;

  /// Per-frame animation element-count ceiling (`animationThreshold`; jumps straight to the final state when exceeded).
  final int animationThreshold;

  /// Parses a series' emphasis configuration.
  ///
  /// [raw] is the series option; [option] is the full option (for the `animation` /
  /// `stateAnimation` / `animationThreshold` top-level fallbacks).
  factory EmphasisConfig.fromSeries(
    Map<String, dynamic>? raw, {
    Map<String, dynamic>? option,
  }) {
    final emphasis = _asMap(raw?['emphasis']);
    final itemStyle = _asMap(emphasis?['itemStyle']);
    final lineStyle = _asMap(emphasis?['lineStyle']);
    final areaStyle = _asMap(emphasis?['areaStyle']);
    final blur = _asMap(raw?['blur']);
    final blurStyle = _asMap(blur?['itemStyle']);
    final scale = emphasis?['scale'];
    var scaleDisabled = false;
    double? scaleRatio;
    if (scale is num) {
      final value = scale.toDouble();
      if (!value.isFinite || value <= 0) {
        scaleDisabled = true;
      } else {
        scaleRatio = value;
      }
    } else if (scale == false) {
      scaleDisabled = true;
    }

    final seriesState = _asMap(raw?['stateAnimation']);
    final optionState = _asMap(option?['stateAnimation']);
    final duration = _nonNegative(seriesState?['duration']) ??
        _nonNegative(optionState?['duration']) ??
        defaultStateAnimationDurationMs;
    final easing = _curve(
      seriesState?['easing'] ?? optionState?['easing'],
    );
    final threshold = _nonNegativeInt(raw?['animationThreshold']) ??
        _nonNegativeInt(option?['animationThreshold']) ??
        defaultAnimationThreshold;

    return EmphasisConfig(
      disabled: emphasis?['disabled'] == true,
      focus: _focus(emphasis?['focus']),
      color: parseColor(itemStyle?['color']),
      color0: parseColor(itemStyle?['color0']),
      borderColor: parseColor(itemStyle?['borderColor']),
      borderColor0: parseColor(itemStyle?['borderColor0']),
      borderWidth: _nonNegative(itemStyle?['borderWidth']),
      opacity: _opacity(itemStyle?['opacity']),
      lineColor: parseColor(lineStyle?['color']),
      lineWidth: _nonNegative(lineStyle?['width']),
      lineOpacity: _opacity(lineStyle?['opacity']),
      areaColor: parseColor(areaStyle?['color']),
      areaOpacity: _opacity(areaStyle?['opacity']),
      scaleRatio: scaleRatio,
      scaleDisabled: scaleDisabled,
      scaleSize: _scaleSize(emphasis?['scaleSize']),
      blurOpacity: _opacity(blurStyle?['opacity']) ?? defaultBlurOpacity,
      animation: _animation(raw, option),
      stateAnimationDurationMs: duration,
      stateAnimationCurve: easing,
      animationThreshold: threshold,
    );
  }

  /// Whether emphasis is enabled (`disabled == false`).
  bool get enabled => !disabled;

  /// Whether emphasis scale-up is enabled for this series.
  ///
  /// [seriesDefault] is the series' default in ECharts: line / scatter /
  /// pie / radar are `true`, the rest `false`.
  bool scaleEnabled({required bool seriesDefault}) =>
      !scaleDisabled && (scaleRatio != null || seriesDefault);

  /// Symbol scale factor: an explicit positive number takes priority, otherwise `max(1.1, 3 / (height / 2))`.
  ///
  /// `radius` is half the symbol box height (ECharts `3 / (symbolSize.height / 2)`).
  double symbolScale({
    required double radius,
    required bool seriesDefault,
  }) {
    if (!scaleEnabled(seriesDefault: seriesDefault)) return 1;
    final explicit = scaleRatio;
    if (explicit != null) return explicit;
    if (!radius.isFinite || radius <= 0) return defaultMinScale;
    final factor = defaultScaleRadiusNumerator / radius;
    return factor > defaultMinScale ? factor : defaultMinScale;
  }

  /// Pie outer-radius increment; 0 when `scale: false` / an illegal number, otherwise defaults to 5.
  double pieScaleSize() {
    if (!scaleEnabled(seriesDefault: true)) return 0;
    return scaleSize ?? defaultPieScaleSize;
  }

  /// Candlestick emphasis border width: an explicit override takes priority, otherwise 2.
  double candlestickBorderWidth() =>
      borderWidth ?? defaultCandlestickBorderWidth;

  /// Fill color at progress [t]: `base → (explicit color / liftColor(base))`.
  Color fillAt(Color base, double t) =>
      Color.lerp(base, color ?? liftColor(base), _t(t))!;

  /// Opacity at progress [t]; an explicit `emphasis.itemStyle.opacity` takes priority.
  double opacityAt(double base, double t) =>
      _lerp(base, opacity ?? base, _t(t));

  /// Line color: `emphasis.lineStyle.color` takes priority, otherwise the line color is lightened.
  Color lineColorAt(Color base, double t) =>
      Color.lerp(base, lineColor ?? liftColor(base), _t(t))!;

  /// Line width: `emphasis.lineStyle.width` takes priority, otherwise the original width is kept.
  double lineWidthAt(double base, double t) =>
      _lerp(base, lineWidth ?? base, _t(t));

  /// Line opacity: `emphasis.lineStyle.opacity` takes priority.
  double lineOpacityAt(double base, double t) =>
      _lerp(base, lineOpacity ?? base, _t(t));

  /// Area color: `emphasis.areaStyle.color` takes priority, otherwise the original color is lightened.
  Color areaColorAt(Color base, double t) =>
      Color.lerp(base, areaColor ?? liftColor(base), _t(t))!;

  /// Area opacity: `emphasis.areaStyle.opacity` takes priority.
  double areaOpacityAt(double base, double t) =>
      _lerp(base, areaOpacity ?? base, _t(t));

  /// Border width at progress [t]; [emphasisDefault] is the series' emphasis default.
  double borderWidthAt(
    double base,
    double t, {
    double? emphasisDefault,
  }) =>
      _lerp(base, borderWidth ?? emphasisDefault ?? base, _t(t));

  /// Symbol scale factor at progress [t] (1 → final value).
  double symbolScaleAt({
    required double radius,
    required bool seriesDefault,
    required double t,
  }) =>
      _lerp(
          1, symbolScale(radius: radius, seriesDefault: seriesDefault), _t(t));

  /// Pie radius increment at progress [t] (0 → scaleSize).
  double pieScaleSizeAt(double t) => pieScaleSize() * _t(t);

  /// Blur opacity at progress [t]: `base → base * blurOpacity`.
  double blurOpacityAt(double base, double t) =>
      _lerp(base, base * blurOpacity, _t(t));

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is EmphasisConfig &&
        other.disabled == disabled &&
        other.focus == focus &&
        other.color == color &&
        other.color0 == color0 &&
        other.borderColor == borderColor &&
        other.borderColor0 == borderColor0 &&
        other.borderWidth == borderWidth &&
        other.opacity == opacity &&
        other.lineColor == lineColor &&
        other.lineWidth == lineWidth &&
        other.lineOpacity == lineOpacity &&
        other.areaColor == areaColor &&
        other.areaOpacity == areaOpacity &&
        other.scaleRatio == scaleRatio &&
        other.scaleDisabled == scaleDisabled &&
        other.scaleSize == scaleSize &&
        other.blurOpacity == blurOpacity &&
        other.animation == animation &&
        other.stateAnimationDurationMs == stateAnimationDurationMs &&
        other.stateAnimationCurve == stateAnimationCurve &&
        other.animationThreshold == animationThreshold;
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        disabled,
        focus,
        color,
        color0,
        borderColor,
        borderColor0,
        borderWidth,
        opacity,
        lineColor,
        lineWidth,
        lineOpacity,
        areaColor,
        areaOpacity,
        scaleRatio,
        scaleDisabled,
        scaleSize,
        blurOpacity,
        animation,
        stateAnimationDurationMs,
        stateAnimationCurve,
        animationThreshold,
      ]);

  @override
  String toString() => 'EmphasisConfig(disabled: $disabled, focus: $focus, '
      'color: $color, color0: $color0, borderColor: $borderColor, '
      'borderColor0: $borderColor0, borderWidth: $borderWidth, '
      'opacity: $opacity, line: ($lineColor, $lineWidth, $lineOpacity), '
      'area: ($areaColor, $areaOpacity), scaleRatio: $scaleRatio, '
      'scaleDisabled: $scaleDisabled, scaleSize: $scaleSize, '
      'blurOpacity: $blurOpacity, animation: $animation, '
      'stateDuration: $stateAnimationDurationMs, '
      'threshold: $animationThreshold)';
}

/// The emphasis runtime context of a series within one build.
///
/// [config] is the **current series'** own configuration (providing styles and blur opacity);
/// [focus] and animation parameters come from the **target series'** configuration (one hover can have only one
/// focus convention). When the target is empty, `ChartBuilder` passes `null` directly and renderers draw in the normal
/// state.
class EmphasisContext {
  /// Creates the context; assembled by `ChartBuilder`.
  const EmphasisContext({
    required this.target,
    required this.config,
    required this.focus,
    this.selfBlursOtherSeries = false,
    this.sameCoordinateSystemAsTarget = false,
    this.progress = 1,
  });

  /// The hover target; `null` means no emphasis.
  final EmphasisTarget? target;

  /// The current series' emphasis configuration.
  final EmphasisConfig config;

  /// The target series' focus convention.
  final String focus;

  /// With `focus: 'self'`, other series in the **same coordinate system** also blur.
  ///
  /// cartesian shares a single grid, radar shares a single radar component; pie / gauge / funnel
  /// have no coordinate system and are independent of each other (only other data items in the same series blur).
  final bool selfBlursOtherSeries;

  /// Whether the current series shares a coordinate system with the target series (cartesian / radar / none).
  final bool sameCoordinateSystemAsTarget;

  /// Transition progress `0..1`; `1` is the final state.
  final double progress;

  /// Progress clamped to `0..1`.
  double get t {
    if (!progress.isFinite) return 1;
    return progress.clamp(0.0, 1.0).toDouble();
  }

  /// The state the current series / data item should be in.
  ///
  /// - Target data item: `emphasis`;
  /// - With `focus: self`, other data items in the same series: `blur`; if the target is a cartesian series, all elements of other
  ///   cartesian series also blur (ECharts default `blurScope: coordinateSystem`);
  /// - With `focus: series`, other series: `blur`;
  /// - `none` does no blur; series-level elements with `dataIndex == null` do not participate in
  ///   `self`'s per-item blur (line paths / radar grids are only handled at series granularity).
  EmphasisState stateFor(int seriesIndex, int? dataIndex) {
    final hit = target;
    if (hit == null) return EmphasisState.normal;
    if (seriesIndex == hit.seriesIndex) {
      if (config.disabled) return EmphasisState.normal;
      if (hit.scope == EmphasisScope.item) {
        if (dataIndex == hit.dataIndex) return EmphasisState.emphasis;
        if (dataIndex == null) return EmphasisState.normal;
        return focus == EmphasisConfig.focusSelf
            ? EmphasisState.blur
            : EmphasisState.normal;
      }
      if (hit.scope == EmphasisScope.graphic) {
        // Graphic-layer target: paths / areas draw emphasis, while symbol data items stay normal.
        return dataIndex == null
            ? EmphasisState.emphasis
            : EmphasisState.normal;
      }
      return EmphasisState.emphasis;
    }
    if (focus == EmphasisConfig.focusSeries && sameCoordinateSystemAsTarget) {
      return EmphasisState.blur;
    }
    if (focus == EmphasisConfig.focusSelf && selfBlursOtherSeries) {
      return EmphasisState.blur;
    }
    return EmphasisState.normal;
  }

  /// Blur opacity at progress [t].
  double blurOpacityAt(double base) => config.blurOpacityAt(base, t);
}

/// zrender-style color lightening: each RGB channel is multiplied by `1 + amount` and truncated to `0..255`.
///
/// Corresponds to zrender's `tool/color.ts#lift(color, -0.1)` in the `.refs/echarts` dependency:
/// **Not HSL lightening**, but per-channel amplification toward white; alpha is kept as-is.
/// When alpha is 0 (fully transparent), returns the color unchanged; no gradient objects / string parsing.
Color liftColor(Color color, {double amount = 0.1}) {
  if (color.alpha == 0) return color;
  final safe = amount.isFinite ? amount.clamp(0.0, 1.0).toDouble() : 0.1;
  if (safe == 0) return color;

  int lift(int channel) {
    final value = (channel * (1 + safe)).floor();
    if (value < 0) return 0;
    if (value > 255) return 255;
    return value;
  }

  return Color.fromARGB(
    color.alpha,
    lift(color.red),
    lift(color.green),
    lift(color.blue),
  );
}

String _focus(Object? value) {
  if (value == EmphasisConfig.focusSelf ||
      value == EmphasisConfig.focusSeries ||
      value == EmphasisConfig.focusNone) {
    return value as String;
  }
  return EmphasisConfig.focusNone;
}

bool _animation(Map<String, dynamic>? raw, Map<String, dynamic>? option) {
  final series = raw?['animation'];
  if (series is bool) return series;
  final global = option?['animation'];
  if (global is bool) return global;
  return true;
}

Curve _curve(Object? value) {
  if (value is! String) return EmphasisConfig.defaultStateAnimationCurve;
  switch (value.trim()) {
    case 'linear':
      return Curves.linear;
    case 'cubicIn':
      return Curves.easeInCubic;
    case 'cubicInOut':
      return Curves.easeInOutCubic;
    case 'quadraticIn':
    case 'quadIn':
      return Curves.easeInQuad;
    case 'quadraticOut':
    case 'quadOut':
      return Curves.easeOutQuad;
    case 'quadraticInOut':
    case 'quadInOut':
      return Curves.easeInOutQuad;
    case 'cubicOut':
    default:
      return EmphasisConfig.defaultStateAnimationCurve;
  }
}

int? _nonNegativeInt(Object? value) {
  final number = _asDouble(value);
  if (number == null || !number.isFinite || number < 0) return null;
  return number.round();
}

double? _nonNegative(Object? value) {
  final number = _asDouble(value);
  if (number == null || !number.isFinite || number < 0) return null;
  return number;
}

/// `scaleSize` parsing: explicit values <= 0 / non-finite → 0 (explicitly off), non-numbers → null
/// (falling back to the pie default 5).
double? _scaleSize(Object? value) {
  if (value == null) return null;
  final number = _asDouble(value);
  if (number == null) return null;
  if (!number.isFinite || number <= 0) return 0;
  return number;
}

double? _opacity(Object? value) {
  final number = _asDouble(value);
  if (number == null || !number.isFinite) return null;
  return number.clamp(0.0, 1.0).toDouble();
}

double? _asDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim());
  return null;
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

double _lerp(double from, double to, double t) => from + (to - from) * t;

double _t(double t) {
  if (!t.isFinite) return 1;
  return t.clamp(0.0, 1.0).toDouble();
}

/// Half the symbol box height (ECharts `symbolSize.height / 2`).
double symbolRadius(double width, double height) {
  if (!height.isFinite || height <= 0) return 0;
  return height / 2;
}

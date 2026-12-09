import 'dart:ui' show Color, Gradient, Offset, Paint, PaintingStyle, Rect;

import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';

/// The shared parse result of `itemStyle.color` / `areaStyle.color`: solid color or linear gradient.
///
/// ECharts basis (`zrender/src/canvas/graphic.ts#createLinearGradient`):
/// - `x` / `y` / `x2` / `y2` are 0..1 ratios, default `x=0, y=0, x2=1, y2=0` (left to right); percentage strings parse with the same ratio semantics (subset enhancement).
/// - With `global: false` (default), coordinates are relative to the **primitive's own bounding box**: `pixel = origin + ratio * extent`; with `global: true`, numbers are canvas pixels and percentages still convert by canvas width / height.
/// - `colorStops[i].offset` is 0..1; colors follow the same rule as [parseColor] (`#rgb` / `#rrggbb` / `rgb()` / `rgba()` / common color names / already-parsed [Color]).
/// - A gradient object without `type` is treated as linear (zrender only distinguishes radial from linear).
///
/// **Unsupported** `type: 'radial'` / `'conic'` and `image` patterns: log one de-dupe debug line and fall back to the first color (same rule as ECharts `convertToColorString`), never throwing.
class FillStyle {
  const FillStyle._({required this.color, this.gradient});

  /// Solid fill.
  const FillStyle.solid(this.color) : gradient = null;

  /// The representative color: the solid color itself; for gradients, the first stop (ECharts `convertToColorString`).
  final Color color;

  /// The linear gradient parameters; `null` for solid colors or downgraded fallbacks.
  final LinearGradientSpec? gradient;

  /// Whether a shader will actually be generated.
  bool get isGradient => gradient != null;

  /// Parses one ECharts color config.
  ///
  /// [key] is used for unsupported-log de-duplication; rebuilding the same option every frame does not spam.
  /// Unparseable values (empty string / illegal color / empty `colorStops`) return `null`, and the caller falls back.
  static FillStyle? parse(Object? raw, {String key = 'fillStyle'}) {
    final solid = parseColor(raw);
    if (solid != null) return FillStyle.solid(solid);
    if (raw is! Map) return null;
    final map =
        raw is Map<String, dynamic> ? raw : Map<String, dynamic>.from(raw);

    final stops = _parseStops(map['colorStops']);
    final fallback =
        stops.isEmpty ? parseColor(map['color']) : stops.first.color;

    if (map['image'] != null) {
      debugWarn(
        'image pattern fills are not implemented; the fill falls back to '
        '${fallback == null ? 'nothing' : 'its first color'}.',
        key: '$key.imagePattern',
      );
      return fallback == null ? null : FillStyle.solid(fallback);
    }

    final type = map['type'];
    if (type is String && type != 'linear') {
      debugWarn(
        '$type gradient fills are not implemented; the fill falls back to '
        '${fallback == null ? 'nothing' : 'its first color'} (linear only).',
        key: '$key.$type',
      );
      return fallback == null ? null : FillStyle.solid(fallback);
    }
    if (stops.isEmpty) return null;
    if (stops.length == 1) return FillStyle.solid(stops.first.color);
    return FillStyle._(
      color: stops.first.color,
      gradient: LinearGradientSpec(
        stops: <double>[for (final stop in stops) stop.offset],
        colors: <Color>[for (final stop in stops) stop.color],
        x: _coord(map['x'], 0),
        y: _coord(map['y'], 0),
        x2: _coord(map['x2'], 1),
        y2: _coord(map['y2'], 0),
        global: map['global'] == true,
      ),
    );
  }

  /// Maps each color stop to a new color (for emphasis brightening / explicit overrides).
  FillStyle mapColors(Color Function(Color) transform) {
    final source = gradient;
    if (source == null) return FillStyle.solid(transform(color));
    return FillStyle._(
      color: transform(color),
      gradient: source.mapColors(transform),
    );
  }

  /// Generates the fill [Paint].
  ///
  /// [bounds] is the primitive's own bounding box (the coordinate system for non-`global` gradients); [chartRect] is only used for percentage conversion when `global: true`. Degenerate bounding boxes / coincident start and end points fall back to solid color, so Skia never receives an invalid shader.
  Paint paint(
    Rect bounds, {
    required Rect chartRect,
    Color Function(Color)? transform,
    double opacity = 1,
  }) {
    final source = gradient;
    final degenerate =
        !bounds.isFinite || bounds.width <= 0 || bounds.height <= 0;
    if (source == null || degenerate) {
      return Paint()
        ..color = _apply(color, transform, opacity)
        ..style = PaintingStyle.fill;
    }
    final start = source.startFor(bounds, chartRect);
    final end = source.endFor(bounds, chartRect);
    if (start == end) {
      return Paint()
        ..color = _apply(color, transform, opacity)
        ..style = PaintingStyle.fill;
    }
    return Paint()
      ..shader = Gradient.linear(
        start,
        end,
        <Color>[
          for (final color in source.colors) _apply(color, transform, opacity),
        ],
        source.stops,
      )
      ..style = PaintingStyle.fill;
  }

  static Color _apply(
    Color color,
    Color Function(Color)? transform,
    double opacity,
  ) {
    final mapped = transform == null ? color : transform(color);
    final alpha = opacity.clamp(0.0, 1.0).toDouble();
    return alpha >= 1 ? mapped : mapped.withOpacity(mapped.opacity * alpha);
  }

  /// A 0..1 ratio (number or percentage string); illegal values return [fallback].
  static GradientCoordinate _coord(Object? value, double fallback) {
    if (value is num && value.isFinite) {
      return GradientCoordinate(value.toDouble(), percent: false);
    }
    if (value is String) {
      final text = value.trim();
      if (text.endsWith('%')) {
        final percent = double.tryParse(
          text.substring(0, text.length - 1).trim(),
        );
        if (percent != null && percent.isFinite) {
          return GradientCoordinate(percent / 100, percent: true);
        }
      } else {
        final number = double.tryParse(text);
        if (number != null && number.isFinite) {
          return GradientCoordinate(number, percent: false);
        }
      }
    }
    return GradientCoordinate(fallback, percent: false);
  }

  static List<_GradientStop> _parseStops(Object? raw) {
    if (raw is! List) return const <_GradientStop>[];
    final indexed = <({int index, _GradientStop stop})>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) continue;
      final offset = _ratio(item['offset']);
      final color = parseColor(item['color']);
      if (offset == null || color == null) continue;
      indexed.add((
        index: i,
        stop: _GradientStop(offset.clamp(0.0, 1.0).toDouble(), color),
      ));
    }
    // canvas `addColorStop` requires monotonically increasing offsets; ECharts throws on out-of-order configs, so here fall back to a stable sort (same offset keeps declaration order, for hard-edge switching).
    indexed.sort((a, b) {
      final byOffset = a.stop.offset.compareTo(b.stop.offset);
      return byOffset != 0 ? byOffset : a.index.compareTo(b.index);
    });
    return <_GradientStop>[for (final item in indexed) item.stop];
  }

  /// Parses a 0..1 ratio; illegal values return `null`.
  static double? _ratio(Object? value) {
    if (value is num && value.isFinite) return value.toDouble();
    if (value is String) {
      final text = value.trim();
      if (text.endsWith('%')) {
        final percent = double.tryParse(
          text.substring(0, text.length - 1).trim(),
        );
        return percent == null || !percent.isFinite ? null : percent / 100;
      }
      final number = double.tryParse(text);
      return number == null || !number.isFinite ? null : number;
    }
    return null;
  }
}

/// One gradient axis coordinate: a 0..1 ratio when not global, canvas pixels when global;
/// percentage forms are handled as ratios in both modes.
class GradientCoordinate {
  const GradientCoordinate(this.value, {required this.percent});

  final double value;
  final bool percent;

  /// Parses to pixels. [origin] is the bounding box / canvas origin, [extent] is width / height.
  double resolve(
    double origin,
    double extent, {
    required bool global,
  }) {
    if (global) return percent ? value * extent : value;
    return origin + value * extent;
  }
}

/// The geometric parameters of an ECharts linear gradient (coordinates still ratios / pixels, only landing on the shader when drawn).
class LinearGradientSpec {
  const LinearGradientSpec({
    required this.stops,
    required this.colors,
    required this.x,
    required this.y,
    required this.x2,
    required this.y2,
    required this.global,
  });

  final List<double> stops;
  final List<Color> colors;
  final GradientCoordinate x;
  final GradientCoordinate y;
  final GradientCoordinate x2;
  final GradientCoordinate y2;

  /// When `true`, numeric coordinates are canvas pixels; otherwise ratios relative to the primitive's bounding box.
  final bool global;

  /// The start pixel; relative to [bounds] when `global: false`.
  Offset startFor(Rect bounds, Rect chartRect) =>
      _point(x, y, bounds, chartRect);

  /// The end pixel; relative to [bounds] when `global: false`.
  Offset endFor(Rect bounds, Rect chartRect) =>
      _point(x2, y2, bounds, chartRect);

  /// Maps colors stop by stop, keeping geometry unchanged.
  LinearGradientSpec mapColors(Color Function(Color) transform) =>
      LinearGradientSpec(
        stops: stops,
        colors: <Color>[for (final color in colors) transform(color)],
        x: x,
        y: y,
        x2: x2,
        y2: y2,
        global: global,
      );

  Offset _point(
    GradientCoordinate x,
    GradientCoordinate y,
    Rect bounds,
    Rect chartRect,
  ) {
    final rect = global ? chartRect : bounds;
    return Offset(
      x.resolve(rect.left, rect.width, global: global),
      y.resolve(rect.top, rect.height, global: global),
    );
  }
}

/// One parsed color stop (internal use).
class _GradientStop {
  const _GradientStop(this.offset, this.color);

  final double offset;
  final Color color;
}

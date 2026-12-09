import 'dart:math' as math;
import 'dart:typed_data' show Float64List;
import 'dart:ui' show Offset, Path, Rect, RRect, Radius, Size;

import '../util/lru_cache.dart';

/// ECharts built-in symbol names (8 kinds, including `none`).
///
/// Reference implementation: `.refs/echarts/src/util/symbol.ts`'s `symbolCtors`. ECharts also has
/// `square` / `line` / `empty*` variants; SP3 only implements these 8 kinds; unknown names degrade to
/// `rect` per ECharts' fallback rule, without throwing.
const List<String> kBuiltInSymbols = <String>[
  'circle',
  'rect',
  'roundRect',
  'triangle',
  'diamond',
  'pin',
  'arrow',
  'none',
];

/// Built-in symbol → [Path] geometry builders.
///
/// **Invariants**
/// - Input [center] is the data point pixel, [size] is the symbol bounding box size (`[w, h]`).
/// - "Centered" shapes (`circle` / `rect` / `roundRect` / `triangle` / `diamond`)
///   have their bounding box center strictly equal to [center]; `pin` / `arrow` match ECharts, with their anchor
///   (the pin tip, the arrow tip) landing on [center] and the rest extending to one side.
/// - `circle` takes the short side as its diameter (ECharts `r = min(w, h) / 2`), so `[20, 10]`
///   gives a circle of diameter 10, not an ellipse.
/// - `none` / non-positive sizes / non-finite sizes return an **empty path** (`getBounds().isEmpty`),
///   letting the caller skip the primitive; no exception is thrown — symbols are decoration and must not fail the whole chart.
/// - `path://<SVG path>` additionally supports custom paths: by default it fills [size] with **non-aspect-preserving cover** (x / y scaling
///   independently) and centers it; with `keepAspect: true` it falls back to aspect-preserving contain
///   (see [buildCustomPath]).
/// - Output paths use absolute pixel coordinates; the caller attaches [PathElement] directly, no transform needed.
abstract final class SymbolPath {
  const SymbolPath._();

  /// The custom path prefix (ECharts `symbol.ts`'s same-named string).
  static const String customPathPrefix = 'path://';

  /// Template cache capacity: official examples' `path://` strings are often very long, so cache by string to avoid
  /// re-parsing every frame; the capacity covers all glyphs of a single chart.
  static const int pathTemplateCacheCapacity = 64;

  /// The parsed path template cache (keyed by the full `path://...` string).
  ///
  /// Failed parses are also cached ([_PathTemplate.empty]), so malformed strings are not retried every frame.
  static final LruCache<String, _PathTemplate> _pathTemplates =
      LruCache<String, _PathTemplate>(pathTemplateCacheCapacity);

  /// The currently cached template count (for tests / debugging).
  static int get pathTemplateCacheSize => _pathTemplates.length;

  /// Clears the template cache (for tests).
  static void clearPathTemplateCache() => _pathTemplates.clear();

  /// Builds [type]'s path; unknown types degrade to `rect` (ECharts fallback).
  ///
  /// [keepAspect] only affects `path://` (whether to scale aspect-preservingly); built-in symbols ignore it.
  static Path build(
    String type, {
    required Offset center,
    required Size size,
    bool keepAspect = false,
  }) {
    final width = size.width;
    final height = size.height;
    if (!width.isFinite ||
        !height.isFinite ||
        width <= 0 ||
        height <= 0 ||
        !center.dx.isFinite ||
        !center.dy.isFinite) {
      return Path();
    }
    if (type.startsWith(customPathPrefix)) {
      return buildCustomPath(
        type,
        center: center,
        size: size,
        keepAspect: keepAspect,
      );
    }

    switch (type) {
      case 'none':
        return Path();
      case 'circle':
        // ECharts `symbolShapeMakers.circle`: the center is the box center, the radius takes half the short side.
        final radius = math.min(width, height) / 2;
        return Path()..addOval(Rect.fromCircle(center: center, radius: radius));
      case 'roundRect':
        // ECharts `r = min(w, h) / 4`; dart:ui needs clamping to within half the side length.
        final radius = math.min(width, height) / 4;
        final limit = math.min(width, height) / 2;
        return Path()
          ..addRRect(
            RRect.fromRectAndRadius(
              _box(center, width, height),
              Radius.circular(radius.clamp(0.0, limit).toDouble()),
            ),
          );
      case 'triangle':
        return _triangle(center, width, height);
      case 'diamond':
        return _diamond(center, width, height);
      case 'pin':
        return _pin(center, width, height);
      case 'arrow':
        return _arrow(center, width, height);
      case 'rect':
      default:
        return Path()..addRect(_box(center, width, height));
    }
  }

  /// A rectangle box centered on [center], width [width], height [height].
  static Rect _box(Offset center, double width, double height) =>
      Rect.fromCenter(
        center: center,
        width: width,
        height: height,
      );

  /// Builds a `path://<SVG path>` path: parse → scale → center on [center].
  ///
  /// **Scaling rule** (aligned with ECharts `createSymbol` → `makePath` → `resizePath`):
  /// `keepAspect` defaults to `false`, scaling **independently** by `sx = size.width / pathW`, `sy =
  /// size.height / pathH` (cover), with the path bounding box center aligned to
  /// [center]. ECharts `graphic.ts#makePath` only keeps the aspect ratio when `layout === 'center'`,
  /// and `keepAspect: true` matches that old rule (contain).
  ///
  /// **Fault tolerance**: parse failure / empty path / degenerate bounding box / non-finite results all return an empty
  /// [Path], never throwing. Zero-width / zero-height paths keep their original size in the degenerate direction (scale
  /// taken as 1), still aligned by bounding box center.
  static Path buildCustomPath(
    String type, {
    required Offset center,
    required Size size,
    bool keepAspect = false,
  }) {
    final template = _templateOf(type);
    final path = template.path;
    final bounds = template.bounds;
    if (path == null || bounds == null) return Path();
    final pathWidth = bounds.width;
    final pathHeight = bounds.height;
    if (!pathWidth.isFinite || !pathHeight.isFinite) return Path();
    if (pathWidth <= 0 && pathHeight <= 0) return Path();

    final double scaleX;
    final double scaleY;
    if (keepAspect) {
      final double scale;
      if (pathWidth <= 0) {
        scale = size.height / pathHeight;
      } else if (pathHeight <= 0) {
        scale = size.width / pathWidth;
      } else {
        scale = math.min(size.width / pathWidth, size.height / pathHeight);
      }
      if (!scale.isFinite || scale <= 0) return Path();
      scaleX = scale;
      scaleY = scale;
    } else {
      // ECharts `BoundingRect.calculateTransform`: scale x / y separately, mapping the path
      // bounding box exactly onto the symbol box. Degenerate axes take 1, keeping the original size and centering.
      scaleX = pathWidth > 0 ? size.width / pathWidth : 1.0;
      scaleY = pathHeight > 0 ? size.height / pathHeight : 1.0;
      if (!scaleX.isFinite || !scaleY.isFinite) return Path();
      if (scaleX <= 0 || scaleY <= 0) return Path();
    }

    final dx = center.dx - bounds.center.dx * scaleX;
    final dy = center.dy - bounds.center.dy * scaleY;
    return path.transform(Float64List.fromList(<double>[
      scaleX, 0, 0, 0, //
      0, scaleY, 0, 0, //
      0, 0, 1, 0, //
      dx, dy, 0, 1, //
    ]));
  }

  /// Takes (and caches) [type]'s parsed template.
  static _PathTemplate _templateOf(String type) {
    final cached = _pathTemplates.get(type);
    if (cached != null) return cached;
    final template = _parseTemplate(
      type.substring(customPathPrefix.length),
    );
    _pathTemplates.put(type, template);
    return template;
  }

  /// Parses an SVG path string; failure returns [_PathTemplate.empty].
  static _PathTemplate _parseTemplate(String data) {
    if (data.trim().isEmpty) return _PathTemplate.empty;
    try {
      final parser = _SvgPathParser(data);
      final path = parser.parse();
      final bounds = path.getBounds();
      // Only reject non-finite bounding boxes and **zero-area** (single-point) paths; zero-height / zero-width are degenerate but
      // legal line segments, handed to normalization to scale by the non-degenerate direction.
      if (!bounds.left.isFinite ||
          !bounds.top.isFinite ||
          !bounds.right.isFinite ||
          !bounds.bottom.isFinite) {
        return _PathTemplate.empty;
      }
      if (bounds.width <= 0 && bounds.height <= 0) {
        return _PathTemplate.empty;
      }
      return _PathTemplate(path, bounds);
    } on Object {
      // Malformed paths / illegal numbers / out-of-range tokens are all external input and must not break rendering.
      return _PathTemplate.empty;
    }
  }

  /// Triangle: apex at the top edge midpoint, base against the box bottom (ECharts `Triangle`).
  static Path _triangle(Offset center, double width, double height) {
    final halfWidth = width / 2;
    final halfHeight = height / 2;
    return Path()
      ..moveTo(center.dx, center.dy - halfHeight)
      ..lineTo(center.dx + halfWidth, center.dy + halfHeight)
      ..lineTo(center.dx - halfWidth, center.dy + halfHeight)
      ..close();
  }

  /// Diamond: four vertices against the box's four edge midpoints (ECharts `Diamond`).
  static Path _diamond(Offset center, double width, double height) {
    final halfWidth = width / 2;
    final halfHeight = height / 2;
    return Path()
      ..moveTo(center.dx, center.dy - halfHeight)
      ..lineTo(center.dx + halfWidth, center.dy)
      ..lineTo(center.dx, center.dy + halfHeight)
      ..lineTo(center.dx - halfWidth, center.dy)
      ..close();
  }

  /// The `pin` head's (round bulb) center.
  ///
  /// [tip] is the pin tip (the data point), [size] uses the same rule as [build]'s `symbolSize`.
  /// Geometry is fully consistent with [_pin]: the local 2×2 shape scales by `size / 2`,
  /// with the head center `(h' - r' - r'²/(h'-r')) * size.height / 2` from the tip
  /// (local `h' = 2`, `r' = 0.6`). 50×50 gives 28.5714px,
  /// `[50, 30]` gives 17.1429px.
  ///
  /// This is the **geometry** anchor, not the inside label anchor; for labels use
  /// [pinInsideLabelCenter] (ECharts' label formula lands slightly below the bulb center).
  static Offset pinHeadCenter({required Offset tip, required Size size}) {
    final metrics = _pinMetrics(size);
    if (metrics == null) return tip;
    return Offset(tip.dx, tip.dy - metrics.headCenterFromTip);
  }

  /// The text center of `pin` + `label.position: 'inside'`.
  ///
  /// Aligned with ECharts `Symbol.calculateTextPosition()`: a pin's inside label is not
  /// placed at the bulb center, but at `res.y = rect.y + rect.height * 0.4`, where `rect`
  /// is the symbol path's bounding box (local coordinates with the nominal symbol box's top-left corner as origin).
  ///
  /// ECharts' symbol local shape is fixed at 2×2, then scaled by
  /// `scaleX = size.width / 2`, `scaleY = size.height / 2`; a pin's local
  /// bounding box extends from the head top to the tip, height `1.742857`, so the text center sits
  /// `0.6 * 1.742857 * size.height / 2 = 0.522857 * size.height` from the tip.
  /// 50×50 gives **26.1429px**, `[50, 30]` gives **15.6857px**,
  /// `[30, 50]` likewise gives **26.1429px** by height.
  ///
  /// Degenerate / non-finite sizes return [tip].
  static Offset pinInsideLabelCenter({
    required Offset tip,
    required Size size,
  }) {
    final metrics = _pinMetrics(size);
    if (metrics == null) return tip;
    return Offset(tip.dx, tip.dy - metrics.insideLabelCenterFromTip);
  }

  /// The pin's two geometry values (both distances upward from the tip); degenerate sizes return `null`.
  ///
  /// The local (2×2) geometry scales to global by `scaleY = size.height / 2`; the x direction only affects
  /// width, not these two vertical anchors.
  static ({double headCenterFromTip, double insideLabelCenterFromTip})?
      _pinMetrics(Size size) {
    final width = size.width;
    final height = size.height;
    if (!width.isFinite || !height.isFinite || width <= 0 || height <= 0) {
      return null;
    }
    final scaleY = height / _pinLocalSize;
    final local = _pinLocalMetrics();
    if (local == null) return null;
    return (
      headCenterFromTip: local.headCenterFromTip * scaleY,
      insideLabelCenterFromTip: local.insideLabelCenterFromTip * scaleY,
    );
  }

  /// ECharts `createSymbol`'s local symbol box side length (`-1..1`, total 2).
  static const double _pinLocalSize = 2;

  /// Pin local geometry (tip at `(0, 0)`, y axis upward is negative).
  ///
  /// Aligned row by row with `.refs/echarts/src/util/symbol.ts`'s `Pin.buildPath` and
  /// `Symbol.ts#_createSymbol`: the local box is fixed 2×2, `w = 2/5*3 = 1.2`,
  /// `h = max(w, 2) = 2`, `r = 0.6`, `dy = r²/(h-r) = 0.257143`,
  /// head center `cy = -h + r + dy = -1.142857`, bounding box height `h - dy = 1.742857`.
  static ({double headCenterFromTip, double insideLabelCenterFromTip})?
      _pinLocalMetrics() {
    const localWidth = _pinLocalSize / 5 * 3;
    const localHeight = _pinLocalSize;
    const pinHeight = localHeight; // max(localWidth, localHeight) = 2
    const radius = localWidth / 2;
    if (pinHeight <= radius || radius <= 0) return null;
    const dy = radius * radius / (pinHeight - radius);
    const boundingHeight = pinHeight - dy;
    return (
      headCenterFromTip: pinHeight - radius - dy,
      // The inside text center sits at 40% of the bounding box, i.e. 60% from the tip.
      insideLabelCenterFromTip: boundingHeight * 0.6,
    );
  }

  /// Pin: a round head + two Bézier curves closing to the tip at [center].
  ///
  /// Aligned row by row with ECharts `Pin.buildPath`: first build inside the **local 2×2 box**
  /// (tip at local `(0, 0)`, `h' = max(0.6 * 2, 2)`), then scale to global by
  /// `scaleX = width / 2`, `scaleY = height / 2`. A non-square
  /// `symbolSize` scales x / y together, so the head becomes an ellipse; do not recompute the circle radius directly from global
  /// `width / height` (`[50, 30]` would give a wrong bounding box).
  static Path _pin(Offset center, double width, double height) {
    final local = _pinLocalPath();
    if (local == null) return Path();
    final scaleX = width / _pinLocalSize;
    final scaleY = height / _pinLocalSize;
    return local.transform(Float64List.fromList(<double>[
      scaleX,
      0,
      0,
      0,
      0,
      scaleY,
      0,
      0,
      0,
      0,
      1,
      0,
      center.dx,
      center.dy,
      0,
      1,
    ]));
  }

  /// The local 2×2 pin path; degenerate sizes return `null`.
  static Path? _pinLocalPath() {
    const localWidth = _pinLocalSize / 5 * 3;
    const radius = localWidth / 2;
    const pinHeight = _pinLocalSize;
    if (pinHeight <= radius || radius <= 0) return null;
    const dy = radius * radius / (pinHeight - radius);
    const headCenterY = -pinHeight + radius + dy;
    final angle = math.asin((dy / radius).clamp(-1.0, 1.0));
    final dx = math.cos(angle) * radius;
    final tangentX = math.sin(angle);
    final tangentY = math.cos(angle);
    const controlLength = radius * 0.6;
    const tipControlLength = radius * 0.7;
    const tangentYAbs = headCenterY + dy;

    final path = Path()..moveTo(-dx, tangentYAbs);
    // Head arc: ECharts uses `arc`. Here approximate with a dense enough polyline, explicitly including
    // the 180° / 270° / 360° extreme points — `dart:ui`'s `arcTo`
    // `getBounds()` takes the conic control points' bounding box (about 0.1 larger than the true arc),
    // which would shift the pin's bounding box away from ECharts' `BoundingRect` (callers depending on bbox
    // would get an inflated value); polylines give an exact bbox with no platform differences.
    final arcStart = math.pi - angle;
    final arcEnd = math.pi * 2 + angle;
    const segments = 64;
    final angles = <double>[
      arcStart,
      for (var i = 1; i < segments; i++)
        arcStart + (arcEnd - arcStart) * i / segments,
      arcEnd,
      // Extreme points the arc passes through: left / top / right.
      math.pi,
      math.pi * 3 / 2,
      math.pi * 2,
    ]..sort();
    var previous = arcStart;
    for (final value in angles) {
      if (value <= previous + 1e-12) continue;
      path.lineTo(
        radius * math.cos(value),
        headCenterY + radius * math.sin(value),
      );
      previous = value;
    }
    return path
      ..cubicTo(
        dx - tangentX * controlLength,
        tangentYAbs + tangentY * controlLength,
        0,
        -tipControlLength,
        0,
        0,
      )
      ..cubicTo(
        0,
        -tipControlLength,
        -dx + tangentX * controlLength,
        tangentYAbs + tangentY * controlLength,
        -dx,
        tangentYAbs,
      )
      ..close();
  }

  /// Arrow: apex lands on [center], base below, width `4 / 3 * width`
  /// (ECharts `Arrow` expands by `width / 3 * 2` in the local 2x2 box before scaling).
  static Path _arrow(Offset center, double width, double height) {
    final dx = width / 3 * 2;
    final tip = center;
    return Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx + dx, tip.dy + height)
      ..lineTo(tip.dx, tip.dy + height / 4 * 3)
      ..lineTo(tip.dx - dx, tip.dy + height)
      ..close();
  }
}

/// A parsed `path://` template: path geometry + original bounding box (the normalization scaling baseline).
class _PathTemplate {
  const _PathTemplate(this.path, this.bounds);

  /// The unified placeholder for parse failure / empty paths.
  static const _PathTemplate empty = _PathTemplate(null, null);

  final Path? path;
  final Rect? bounds;
}

/// The SVG path subset parser: `M/m`, `L/l`, `H/h`, `V/v`, `C/c`, `S/s`, `Q/q`,
/// `T/t`, `A/a`, `Z/z`.
///
/// Covers all commands used by ECharts' official pictorialBar / symbol examples. Arcs convert per the SVG
/// spec (`F.6.5` endpoint → center parameterization), then approximate with cubic Béziers of at most 90° per segment —
/// `dart:ui`'s [Path] has no "elliptical arc + x-axis rotation" primitive, so conversion must happen first.
///
/// **Fault tolerance**: unknown commands / missing parameters / non-finite numbers all throw [FormatException],
/// caught by [SymbolPath._parseTemplate] and degraded to an empty path.
class _SvgPathParser {
  _SvgPathParser(this.source);

  final String source;
  int _index = 0;

  final Path _path = Path();

  /// The current point.
  double _x = 0;
  double _y = 0;

  /// The current sub-path start (return here after `Z`).
  double _startX = 0;
  double _startY = 0;

  /// The previous cubic / quadratic Bézier's control point (the `S` / `T` reflection baseline).
  double? _cubicControlX;
  double? _cubicControlY;
  double? _quadControlX;
  double? _quadControlY;

  /// The previous command (used for `S` / `T` reflection checks and implicit repeated parameters).
  String? _command;

  Path parse() {
    _skipSeparators();
    if (_atEnd) return _path;
    if (!_isCommandLetter(_current)) {
      throw const FormatException('SVG path must start with a command');
    }

    while (true) {
      _skipSeparators();
      if (_atEnd) break;

      final char = _current;
      if (_isCommandLetter(char)) {
        _index += 1;
        _command = char;
        if (char == 'Z' || char == 'z') {
          _path.close();
          _x = _startX;
          _y = _startY;
          _clearControls();
          _command = null;
          continue;
        }
      } else if (_command == null) {
        throw const FormatException(
          'SVG path has a number without a command',
        );
      }

      final command = _command!;
      final relative = command == command.toLowerCase();
      switch (command.toUpperCase()) {
        case 'M':
          final first = _readPoint(relative);
          // The first pair is a moveto; later pairs implicitly become lineto (SVG spec).
          _moveTo(first.$1, first.$2);
          _command = relative ? 'l' : 'L';
          _clearControls();
        case 'L':
          final point = _readPoint(relative);
          _lineTo(point.$1, point.$2);
          _clearControls();
        case 'H':
          final x = _readNumber(relative ? _x : 0);
          _lineTo(x, _y);
          _clearControls();
        case 'V':
          final y = _readNumber(relative ? _y : 0);
          _lineTo(_x, y);
          _clearControls();
        case 'C':
          final x1 = _readNumber(relative ? _x : 0);
          final y1 = _readNumber(relative ? _y : 0);
          final x2 = _readNumber(relative ? _x : 0);
          final y2 = _readNumber(relative ? _y : 0);
          final x = _readNumber(relative ? _x : 0);
          final y = _readNumber(relative ? _y : 0);
          _cubicTo(x1, y1, x2, y2, x, y);
        case 'S':
          final reflex = _reflectCubicControl();
          final x2 = _readNumber(relative ? _x : 0);
          final y2 = _readNumber(relative ? _y : 0);
          final x = _readNumber(relative ? _x : 0);
          final y = _readNumber(relative ? _y : 0);
          _cubicTo(reflex.$1, reflex.$2, x2, y2, x, y);
        case 'Q':
          final x1 = _readNumber(relative ? _x : 0);
          final y1 = _readNumber(relative ? _y : 0);
          final x = _readNumber(relative ? _x : 0);
          final y = _readNumber(relative ? _y : 0);
          _quadTo(x1, y1, x, y);
        case 'T':
          final reflex = _reflectQuadControl();
          final x = _readNumber(relative ? _x : 0);
          final y = _readNumber(relative ? _y : 0);
          _quadTo(reflex.$1, reflex.$2, x, y);
        case 'A':
          final rx = _readNumber(0);
          final ry = _readNumber(0);
          final rotation = _readNumber(0);
          final largeArc = _readFlag();
          final sweep = _readFlag();
          final x = _readNumber(relative ? _x : 0);
          final y = _readNumber(relative ? _y : 0);
          _arcTo(
            rx,
            ry,
            rotation,
            largeArc,
            sweep,
            x,
            y,
          );
        default:
          throw FormatException('unsupported SVG path command: $command');
      }
    }
    return _path;
  }

  void _moveTo(double x, double y) {
    _path.moveTo(x, y);
    _x = x;
    _y = y;
    _startX = x;
    _startY = y;
  }

  void _lineTo(double x, double y) {
    _path.lineTo(x, y);
    _x = x;
    _y = y;
  }

  void _cubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x,
    double y,
  ) {
    _path.cubicTo(x1, y1, x2, y2, x, y);
    _cubicControlX = x2;
    _cubicControlY = y2;
    _quadControlX = null;
    _quadControlY = null;
    _x = x;
    _y = y;
  }

  void _quadTo(double x1, double y1, double x, double y) {
    _path.quadraticBezierTo(x1, y1, x, y);
    _quadControlX = x1;
    _quadControlY = y1;
    _cubicControlX = null;
    _cubicControlY = null;
    _x = x;
    _y = y;
  }

  /// `S`'s reflection control point: reflect when the previous command was a cubic Bézier, otherwise take the current point.
  (double, double) _reflectCubicControl() {
    final command = _command?.toUpperCase();
    if ((command == 'C' || command == 'S') &&
        _cubicControlX != null &&
        _cubicControlY != null) {
      return (2 * _x - _cubicControlX!, 2 * _y - _cubicControlY!);
    }
    return (_x, _y);
  }

  /// `T`'s reflection control point: reflect when the previous command was a quadratic Bézier, otherwise take the current point.
  (double, double) _reflectQuadControl() {
    final command = _command?.toUpperCase();
    if ((command == 'Q' || command == 'T') &&
        _quadControlX != null &&
        _quadControlY != null) {
      return (2 * _x - _quadControlX!, 2 * _y - _quadControlY!);
    }
    return (_x, _y);
  }

  void _clearControls() {
    _cubicControlX = null;
    _cubicControlY = null;
    _quadControlX = null;
    _quadControlY = null;
  }

  /// EOF parameters: `rx ry rotation largeArc sweep x y` (multiples relative to the current point).
  void _arcTo(
    double rx,
    double ry,
    double rotationDegrees,
    bool largeArc,
    bool sweep,
    double x,
    double y,
  ) {
    final x0 = _x;
    final y0 = _y;
    final x1 = x;
    final y1 = y;

    if (x0 == x1 && y0 == y1) return;
    if (rx == 0 || ry == 0) {
      _lineTo(x1, y1);
      _clearControls();
      return;
    }

    final radiusX = rx.abs();
    final radiusY = ry.abs();
    final phi = rotationDegrees * math.pi / 180;
    final cosPhi = math.cos(phi);
    final sinPhi = math.sin(phi);

    final dx2 = (x0 - x1) / 2;
    final dy2 = (y0 - y1) / 2;
    final x1p = cosPhi * dx2 + sinPhi * dy2;
    final y1p = -sinPhi * dx2 + cosPhi * dy2;

    // When the radius is too small to connect both endpoints, scale up proportionally per the spec (F.6.6.3).
    final lambda =
        (x1p * x1p) / (radiusX * radiusX) + (y1p * y1p) / (radiusY * radiusY);
    var rxScaled = radiusX;
    var ryScaled = radiusY;
    if (lambda > 1) {
      final factor = math.sqrt(lambda);
      rxScaled = radiusX * factor;
      ryScaled = radiusY * factor;
    }

    final numerator = rxScaled * rxScaled * ryScaled * ryScaled -
        rxScaled * rxScaled * y1p * y1p -
        ryScaled * ryScaled * x1p * x1p;
    final denominator =
        rxScaled * rxScaled * y1p * y1p + ryScaled * ryScaled * x1p * x1p;
    final sign = largeArc == sweep ? -1.0 : 1.0;
    final coefficient = denominator == 0
        ? 0.0
        : sign * math.sqrt(math.max(0.0, numerator / denominator));

    final cxp = coefficient * (rxScaled * y1p / ryScaled);
    final cyp = coefficient * (-ryScaled * x1p / rxScaled);
    final centerX = cosPhi * cxp - sinPhi * cyp + (x0 + x1) / 2;
    final centerY = sinPhi * cxp + cosPhi * cyp + (y0 + y1) / 2;

    double angleBetween(double ux, double uy, double vx, double vy) =>
        math.atan2(ux * vy - uy * vx, ux * vx + uy * vy);

    final ux = (x1p - cxp) / rxScaled;
    final uy = (y1p - cyp) / ryScaled;
    final vx = (-x1p - cxp) / rxScaled;
    final vy = (-y1p - cyp) / ryScaled;

    final startAngle = angleBetween(1, 0, ux, uy);
    var delta = angleBetween(ux, uy, vx, vy);
    if (!sweep && delta > 0) {
      delta -= 2 * math.pi;
    } else if (sweep && delta < 0) {
      delta += 2 * math.pi;
    }

    Offset pointAt(double t) => Offset(
          centerX +
              rxScaled * cosPhi * math.cos(t) -
              ryScaled * sinPhi * math.sin(t),
          centerY +
              rxScaled * sinPhi * math.cos(t) +
              ryScaled * cosPhi * math.sin(t),
        );
    Offset derivativeAt(double t) => Offset(
          -rxScaled * cosPhi * math.sin(t) - ryScaled * sinPhi * math.cos(t),
          -rxScaled * sinPhi * math.sin(t) + ryScaled * cosPhi * math.cos(t),
        );

    final segments = math.max(1, (delta.abs() / (math.pi / 2)).ceil());
    final step = delta / segments;
    // One arc segment's cubic Bézier control coefficient: 4/3 * tan(θ/4).
    final handle = 4 / 3 * math.tan(step / 4);
    var theta = startAngle;
    for (var i = 0; i < segments; i++) {
      final next = theta + step;
      final from = pointAt(theta);
      final to = pointAt(next);
      final fromDerivative = derivativeAt(theta);
      final toDerivative = derivativeAt(next);
      _path.cubicTo(
        from.dx + handle * fromDerivative.dx,
        from.dy + handle * fromDerivative.dy,
        to.dx - handle * toDerivative.dx,
        to.dy - handle * toDerivative.dy,
        to.dx,
        to.dy,
      );
      theta = next;
    }
    _x = x1;
    _y = y1;
    _clearControls();
  }

  (double, double) _readPoint(bool relative) => (
        _readNumber(relative ? _x : 0),
        _readNumber(relative ? _y : 0),
      );

  /// Reads one number; when [base] is non-0, offset by relative coordinates (lowercase `m` / `l` / `c` commands).
  ///
  /// Every component of a relative command must be based on "the current point before this command starts", so the caller
  /// fixes base before reading the whole parameter group (`_x` / `_y` stay unchanged until the parameters are read).
  double _readNumber(double base) {
    _skipSeparators();
    final start = _index;
    if (!_atEnd && (_current == '+' || _current == '-')) _index += 1;
    var digits = 0;
    while (!_atEnd && _isDigit(_current)) {
      _index += 1;
      digits += 1;
    }
    if (!_atEnd && _current == '.') {
      _index += 1;
      while (!_atEnd && _isDigit(_current)) {
        _index += 1;
        digits += 1;
      }
    }
    if (digits == 0) {
      throw FormatException(
        'expected a number at offset $start in SVG path',
      );
    }
    if (!_atEnd && (_current == 'e' || _current == 'E')) {
      _index += 1;
      if (!_atEnd && (_current == '+' || _current == '-')) _index += 1;
      var exponentDigits = 0;
      while (!_atEnd && _isDigit(_current)) {
        _index += 1;
        exponentDigits += 1;
      }
      if (exponentDigits == 0) {
        throw FormatException(
          'malformed exponent at offset $start in SVG path',
        );
      }
    }
    final value = double.tryParse(source.substring(start, _index));
    if (value == null || !value.isFinite) {
      throw FormatException('non-finite number at offset $start in SVG path');
    }
    return base + value;
  }

  /// Reads an `A` command's 0/1 flag; allows `0` / `1` with no separator before the following number
  /// (SVG allows compact forms like `a1,1 0 011,1`).
  bool _readFlag() {
    _skipSeparators();
    if (_atEnd) {
      throw const FormatException('expected an arc flag in SVG path');
    }
    final char = _current;
    if (char == '0' || char == '1') {
      _index += 1;
      return char == '1';
    }
    throw FormatException('invalid arc flag "$char" in SVG path');
  }

  bool get _atEnd => _index >= source.length;

  String get _current => source[_index];

  void _skipSeparators() {
    while (!_atEnd && _isSeparator(_current)) {
      _index += 1;
    }
  }

  static bool _isSeparator(String char) =>
      char == ',' ||
      char == ' ' ||
      char == '\n' ||
      char == '\r' ||
      char == '\t' ||
      char == '\f';

  static bool _isDigit(String char) =>
      char.codeUnitAt(0) >= 0x30 && char.codeUnitAt(0) <= 0x39;

  static bool _isCommandLetter(String char) {
    const commands = 'MmLlHhVvCcSsQqTtAaZz';
    return char.length == 1 && commands.contains(char);
  }
}

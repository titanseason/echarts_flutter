import 'dart:math' as math;
import 'dart:ui';

/// Android-style (`android.graphics.Path`) path builder.
///
/// Provides three groups of commands, all accumulated into the same [Path]:
///
/// * Absolute commands `moveTo` / `lineTo` / `quadTo` / `cubicTo`;
/// * relative commands `rMoveTo` / `rLineTo` / `rQuadTo` / `rCubicTo`, based on the current point,
///   falling back to [Offset.zero] when there is no current point (Android behavior);
/// * arcs: `arcTo` / `addArc` follow Android's "degrees, clockwise" model,
///   plus [arcToSvg] for SVG endpoint parameterization (used by ECharts path data).
///
/// Dirty-data handling: when any coordinate is non-finite (NaN / Infinity), the current subpath is marked broken,
/// and all subsequent commands are ignored until the next [moveTo] or [reset] starts over.
///
/// **Known difference (kept intentionally)**: `dart:ui`'s [Path] cannot "modify the last point",
/// so [setLastPoint] can only move this class's cursor, and **only affects subsequent relative commands**;
/// absolute commands still start from the [Path]'s own endpoint, unlike `android.graphics.Path`.
///
/// Stateful and not reentrant: one instance maps to exactly one path; do not reuse it across frames.
class PathBuilder {
  /// Degrees → radians. Android / SVG use degrees; `dart:ui`'s `Path.arcTo` uses radians.
  static const double _degToRad = math.pi / 180.0;

  final Path _path = Path();

  /// Current point. Null means "no usable current point" (nothing drawn yet, or cleared by [reset]).
  Offset? _current;

  /// Start of the current subpath; [close] returns the current point here.
  Offset _subpathStart = Offset.zero;

  /// Whether the subpath is broken (a non-finite coordinate appeared); while broken, all commands except [moveTo] / [reset] are ignored.
  bool _broken = false;

  // ---------------------------------------------------------------------------
  // Absolute commands
  // ---------------------------------------------------------------------------

  /// Moves to absolute coordinates, starting a new subpath (and clearing the broken state).
  void moveTo(double x, double y) {
    if (!_isFiniteAll([x, y])) {
      _break();
      return;
    }
    _broken = false;
    _current = Offset(x, y);
    _subpathStart = _current!;
    _path.moveTo(x, y);
  }

  /// Draws a straight line from the current point to absolute coordinates.
  void lineTo(double x, double y) {
    if (!_accept([x, y])) {
      return;
    }
    final end = Offset(x, y);
    _ensureCurrent();
    _path.lineTo(x, y);
    _current = end;
  }

  /// Quadratic Bezier curve: (x1, y1) is the control point, (x2, y2) the end point.
  void quadTo(double x1, double y1, double x2, double y2) {
    if (!_accept([x1, y1, x2, y2])) {
      return;
    }
    final end = Offset(x2, y2);
    _ensureCurrent();
    _path.quadraticBezierTo(x1, y1, x2, y2);
    _current = end;
  }

  /// Cubic Bezier curve: (x1, y1) / (x2, y2) are the control points, (x3, y3) the end point.
  void cubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) {
    if (!_accept([x1, y1, x2, y2, x3, y3])) {
      return;
    }
    final end = Offset(x3, y3);
    _ensureCurrent();
    _path.cubicTo(x1, y1, x2, y2, x3, y3);
    _current = end;
  }

  // ---------------------------------------------------------------------------
  // Relative commands (Android r* semantics: based on the current point, or the origin when there is none)
  // ---------------------------------------------------------------------------

  /// Relative move. Falls back to the origin when there is no current point.
  ///
  /// Note: this command is also ignored while the subpath is broken; only an absolute [moveTo] can recover it,
  /// this is the established "ignore everything until the next moveTo after a break" semantics.
  void rMoveTo(double dx, double dy) {
    if (_broken) {
      return;
    }
    if (!_isFiniteAll([dx, dy])) {
      _break();
      return;
    }
    final base = _current ?? Offset.zero;
    moveTo(base.dx + dx, base.dy + dy);
  }

  /// Relative line, ending at the current point + (dx, dy).
  void rLineTo(double dx, double dy) {
    if (!_accept([dx, dy])) {
      return;
    }
    final base = _current ?? Offset.zero;
    lineTo(base.dx + dx, base.dy + dy);
  }

  /// Relative quadratic curve; control point and end point are both offsets from the current point.
  void rQuadTo(double dx1, double dy1, double dx2, double dy2) {
    if (!_accept([dx1, dy1, dx2, dy2])) {
      return;
    }
    final base = _current ?? Offset.zero;
    quadTo(base.dx + dx1, base.dy + dy1, base.dx + dx2, base.dy + dy2);
  }

  /// Relative cubic curve; both control points and the end point are offsets from the current point.
  void rCubicTo(
    double dx1,
    double dy1,
    double dx2,
    double dy2,
    double dx3,
    double dy3,
  ) {
    if (!_accept([dx1, dy1, dx2, dy2, dx3, dy3])) {
      return;
    }
    final base = _current ?? Offset.zero;
    cubicTo(
      base.dx + dx1,
      base.dy + dy1,
      base.dx + dx2,
      base.dy + dy2,
      base.dx + dx3,
      base.dy + dy3,
    );
  }

  // ---------------------------------------------------------------------------
  // Arcs
  // ---------------------------------------------------------------------------

  /// Android-model arc: sweeps [sweepAngle] from [startAngle] along the boundary of [oval].
  ///
  /// Angles are in degrees, clockwise is positive (y axis points down). When [forceMoveTo] is true, no
  /// "current point → arc start" line is drawn; a new subpath starts directly.
  void arcTo(
    Rect oval,
    double startAngle,
    double sweepAngle, {
    bool forceMoveTo = false,
  }) {
    if (!_accept([
      oval.left,
      oval.top,
      oval.right,
      oval.bottom,
      startAngle,
      sweepAngle,
    ])) {
      return;
    }
    final start = _pointOnOval(oval, startAngle);
    final end = _pointOnOval(oval, startAngle + sweepAngle);
    // With no current point, the path endpoint belongs to the previous contour (e.g. a shape helper was just called),
    // so a new subpath must be forced, or dart:ui would draw a stray line from the old endpoint.
    final moveToStart = forceMoveTo || _current == null;
    _path.arcTo(
      oval,
      startAngle * _degToRad,
      sweepAngle * _degToRad,
      moveToStart,
    );
    if (moveToStart) {
      _subpathStart = start;
    }
    _current = end;
  }

  /// SVG endpoint-parameterized arc: draws from the current point to (x, y). ECharts path data takes this route.
  ///
  /// [rx] / [ry] are the ellipse radii, [rotation] is the x-axis rotation angle (degrees),
  /// [largeArc] is the large-arc-flag and [sweep] is the sweep-flag.
  /// When the radii are too small to span the endpoints, they are scaled up proportionally per SVG F.6.6.
  void arcToSvg(
    double rx,
    double ry,
    double rotation,
    bool largeArc,
    bool sweep,
    double x,
    double y,
  ) {
    if (!_accept([rx, ry, rotation, x, y])) {
      return;
    }
    _ensureCurrent();
    final start = _current!;
    final end = Offset(x, y);

    // Coincident endpoints: per SVG, the whole arc is omitted.
    if (start == end) {
      return;
    }

    rx = rx.abs();
    ry = ry.abs();

    // Zero radius: degenerates to a straight line.
    if (rx == 0 || ry == 0) {
      _path.lineTo(x, y);
      _current = end;
      return;
    }

    // F.6.5 endpoint parameterization -> center parameterization.
    final phi = rotation * _degToRad;
    final cosPhi = math.cos(phi);
    final sinPhi = math.sin(phi);

    final dx = (start.dx - end.dx) / 2.0;
    final dy = (start.dy - end.dy) / 2.0;
    final x1p = cosPhi * dx + sinPhi * dy;
    final y1p = -sinPhi * dx + cosPhi * dy;

    // F.6.6 step 3: when the radii are too small to span the endpoints, both radii are scaled up together until just enough.
    final lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
    if (lambda > 1) {
      final scale = math.sqrt(lambda);
      rx *= scale;
      ry *= scale;
    }

    _path.arcToPoint(
      end,
      radius: Radius.elliptical(rx, ry),
      // Flutter's rotation is in "degrees, clockwise", matching SVG's x-axis rotation angle;
      // the phi computed above (in radians) is only used for the F.6.5 coordinate rotation.
      rotation: rotation,
      largeArc: largeArc,
      clockwise: sweep,
    );
    _current = end;
  }

  // ---------------------------------------------------------------------------
  // Shapes
  // ---------------------------------------------------------------------------

  /// Appends a rectangle subpath and clears the current point.
  void addRect(Rect rect) {
    if (!_acceptRect(rect)) {
      return;
    }
    _path.addRect(rect);
    _current = null;
  }

  /// Appends an ellipse subpath (inscribed in [rect]) and clears the current point.
  void addOval(Rect rect) {
    if (!_acceptRect(rect)) {
      return;
    }
    _path.addOval(rect);
    _current = null;
  }

  /// Appends a rounded-rectangle subpath and clears the current point.
  void addRRect(RRect rrect) {
    if (!_accept([
      rrect.left,
      rrect.top,
      rrect.right,
      rrect.bottom,
      rrect.tlRadiusX,
      rrect.tlRadiusY,
      rrect.trRadiusX,
      rrect.trRadiusY,
      rrect.brRadiusX,
      rrect.brRadiusY,
      rrect.blRadiusX,
      rrect.blRadiusY,
    ])) {
      return;
    }
    _path.addRRect(rrect);
    _current = null;
  }

  /// Appends an open elliptical arc and clears the current point.
  void addArc(Rect oval, double startAngle, double sweepAngle) {
    if (!_accept([
      oval.left,
      oval.top,
      oval.right,
      oval.bottom,
      startAngle,
      sweepAngle,
    ])) {
      return;
    }
    _path.addArc(
      oval,
      startAngle * _degToRad,
      sweepAngle * _degToRad,
    );
    _current = null;
  }

  // ---------------------------------------------------------------------------
  // State
  // ---------------------------------------------------------------------------

  /// Only moves the cursor; produces no drawing commands.
  ///
  /// **Only affects subsequent relative commands**: `dart:ui`'s [Path] cannot modify the last point,
  /// so the [Path]'s internal endpoint stays unchanged, and subsequent **absolute** commands ([lineTo] / [arcTo] etc.)
  /// still start from the [Path]'s own endpoint. This differs from `android.graphics.Path#setLastPoint`
  /// semantics; it is a deliberately kept difference, pinned down by the
  /// `setLastPoint does not move dart:ui Path endpoint for absolute commands`
  /// test.
  void setLastPoint(double x, double y) {
    if (!_accept([x, y])) {
      return;
    }
    _current = Offset(x, y);
  }

  /// Closes the current subpath; the current point returns to the subpath start.
  void close() {
    if (_broken || _current == null) {
      return;
    }
    _path.close();
    _current = _subpathStart;
  }

  /// Clears the path and all state (current point, subpath start, broken flag).
  void reset() {
    _path.reset();
    _current = null;
    _subpathStart = Offset.zero;
    _broken = false;
  }

  /// Returns the accumulated [Path]. The builder stays usable; the returned object is the same mutable instance.
  Path build() => _path;

  // ---------------------------------------------------------------------------
  // Internal helpers
  // ---------------------------------------------------------------------------

  /// Pre-command check: ignored outright while broken; a non-finite value marks the current subpath broken.
  bool _accept(List<double> values) {
    if (_broken) {
      return false;
    }
    if (!_isFiniteAll(values)) {
      _break();
      return false;
    }
    return true;
  }

  bool _acceptRect(Rect rect) =>
      _accept([rect.left, rect.top, rect.right, rect.bottom]);

  /// Before a drawing command with no current point, implicitly starts from the origin per SVG / Android rules.
  void _ensureCurrent() {
    if (_current != null) {
      return;
    }
    _path.moveTo(0, 0);
    _current = Offset.zero;
    _subpathStart = Offset.zero;
  }

  /// Marks the current subpath broken and clears the current point; subsequent commands are ignored until the next [moveTo].
  void _break() {
    _broken = true;
    _current = null;
  }

  /// Point on the ellipse at angle [degrees] (degrees, clockwise, y axis down).
  static Offset _pointOnOval(Rect oval, double degrees) {
    final radians = degrees * _degToRad;
    return Offset(
      oval.center.dx + oval.width / 2.0 * math.cos(radians),
      oval.center.dy + oval.height / 2.0 * math.sin(radians),
    );
  }

  static bool _isFiniteAll(List<double> values) {
    for (final value in values) {
      if (!value.isFinite) {
        return false;
      }
    }
    return true;
  }
}

import 'dart:math' as math;
import 'dart:ui' show Rect;

/// dataZoom `inside` (wheel zoom / drag pan) pure math (technical design §6.4).
///
/// Shares the same percentage window with [ChartInteractionState]'s `zoomStart` / `zoomEnd` (x) and
/// `zoomYStart` / `zoomYEnd` (y): this class only converts one wheel or drag
/// into a new `start..end`, holds no state and touches no elements, so the widget layer can call it directly from pointer
/// callbacks and write the result back to state. x / y share the same math, differing only in axis length and anchor point.
///
/// **y-axis direction** (ECharts `InsideZoomView`’s `getDirectionInfo`):
/// for a non-inverse y axis, 0% is at the bottom and 100% at the top, and the anchor ratio is
/// `(bottom - pointerY) / height`; dragging downward (`dy > 0`) **increases** the window start;
/// with `inverse: true` it matches x (0% at the top, dragging down decreases the start).
///
/// **Invariants**
/// - The window always stays in `0..100`, with its span clamped to `1..100`;
/// - Wheel zoom anchors on the axis value under the pointer: that value’s relative ratio within the window is unchanged before and after zooming;
/// - When a boundary is hit, the whole window shifts instead of compressing its span (the span stays unchanged);
/// - Illegal geometry or non-finite input is returned unchanged, never producing NaN.
class DataZoomInside {
  const DataZoomInside._();

  /// Minimum window span (percent).
  ///
  /// dataZoom's inside and slider share the same convention (technical design §6.2 / §6.4).
  static const double minSpan = 1;

  /// Scales the window anchored at [pointerX].
  ///
  /// Pointer ratio `t = (pointerX - plotRect.left) / plotRect.width`, clamped to
  /// `0..1`; scale factor `factor = pow(1.1, deltaY / 100)`: scrolling down
  /// (`deltaY > 0`) enlarges the window and shrinks the view, scrolling up shrinks the window and enlarges the view.
  ///
  /// The axis value `v = start + t * (end - start)` at the pointer stays at ratio
  /// `t` in the new window after zooming; the new span is first clamped to `1..100`, and the start is shifted as a whole when it hits a boundary to keep the span.
  /// When the plot width is illegal, or the pointer / wheel delta is non-finite, the input range is returned unchanged.
  static ({double start, double end}) zoomAt({
    required double pointerX,
    required Rect plotRect,
    required double start,
    required double end,
    required double deltaY,
  }) {
    return _zoomAtFraction(
      pointer: pointerX,
      axisStart: plotRect.left,
      axisLength: plotRect.width,
      start: start,
      end: end,
      deltaY: deltaY,
      reversed: false,
    );
  }

  /// The y-axis version of [zoomAt]: scales the y window by the pointer’s vertical ratio within the plot area.
  ///
  /// With a non-inverse axis (the ECharts default), axis values increase upward: the anchor ratio is
  /// `(plotRect.bottom - pointerY) / plotRect.height`; when [inverse] is `true`,
  /// it matches x, with the anchor ratio `(pointerY - plotRect.top) / height`.
  /// Scale factor / minimum span / boundary clamping are exactly the same as x.
  static ({double start, double end}) zoomAtY({
    required double pointerY,
    required Rect plotRect,
    required double start,
    required double end,
    required double deltaY,
    bool inverse = false,
  }) {
    return _zoomAtFraction(
      pointer: pointerY,
      axisStart: plotRect.top,
      axisLength: plotRect.height,
      start: start,
      end: end,
      deltaY: deltaY,
      reversed: !inverse,
    );
  }

  static ({double start, double end}) _zoomAtFraction({
    required double pointer,
    required double axisStart,
    required double axisLength,
    required double start,
    required double end,
    required double deltaY,
    required bool reversed,
  }) {
    final range = _validRange(start, end);
    if (range == null) return (start: start, end: end);

    if (!axisLength.isFinite ||
        axisLength <= 0 ||
        !pointer.isFinite ||
        !deltaY.isFinite) {
      return range;
    }

    final rawT = (pointer - axisStart) / axisLength;
    final t = (reversed ? 1 - rawT : rawT).clamp(0.0, 1.0);
    final span = range.end - range.start;
    final factor = math.pow(1.1, deltaY / 100).toDouble();
    final newSpan = (span * factor).clamp(minSpan, 100.0).toDouble();
    final anchor = range.start + t * span;
    final newStart =
        (anchor - t * newSpan).clamp(0.0, 100.0 - newSpan).toDouble();
    return (start: newStart, end: newStart + newSpan);
  }

  /// Shifts the window by the horizontal displacement [dx].
  ///
  /// Consistent with ECharts inside, the displacement is scaled by the **current window span**:
  /// `deltaPercent = dx / plotRect.width * (end - start)`. The window edge therefore
  /// follows the pointer 1:1 (instead of moving by the full 100% axis width); dragging right (`dx > 0`) moves the window
  /// left, showing an earlier range; on overflow, the whole window is clamped back to `0..100` with its span unchanged.
  /// When the plot width is illegal or [dx] is non-finite, the input range is returned unchanged.
  static ({double start, double end}) panBy({
    required double dx,
    required Rect plotRect,
    required double start,
    required double end,
  }) {
    return _panByDelta(
      delta: dx,
      axisLength: plotRect.width,
      start: start,
      end: end,
      reversed: false,
    );
  }

  /// The y-axis version of [panBy]: shifts the y window by the vertical displacement [dy].
  ///
  /// With a non-inverse y axis, 0% is at the bottom: dragging down (`dy > 0`) moves the window up, showing a later
  /// (larger) range, with the start **increasing**; when [inverse] is `true`, it matches x (dragging down shows an earlier
  /// range and the start decreases). All other conventions match x.
  static ({double start, double end}) panByY({
    required double dy,
    required Rect plotRect,
    required double start,
    required double end,
    bool inverse = false,
  }) {
    return _panByDelta(
      delta: dy,
      axisLength: plotRect.height,
      start: start,
      end: end,
      reversed: !inverse,
    );
  }

  static ({double start, double end}) _panByDelta({
    required double delta,
    required double axisLength,
    required double start,
    required double end,
    required bool reversed,
  }) {
    final range = _validRange(start, end);
    if (range == null) return (start: start, end: end);

    if (!axisLength.isFinite || axisLength <= 0 || !delta.isFinite) {
      return range;
    }

    final span = range.end - range.start;
    final deltaPercent = delta / axisLength * span;
    final rawStart =
        reversed ? range.start + deltaPercent : range.start - deltaPercent;
    final newStart = rawStart.clamp(0.0, 100.0 - span).toDouble();
    return (start: newStart, end: newStart + span);
  }

  /// The input range must be finite values within `0..100` with `start < end`, otherwise returns `null`
  /// (the caller returns the input unchanged, keeping bad state out of the computation).
  static ({double start, double end})? _validRange(double start, double end) {
    if (!start.isFinite || !end.isFinite) return null;
    if (start < 0 || end > 100 || start >= end) return null;
    return (start: start, end: end);
  }
}

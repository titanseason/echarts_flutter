import 'dart:math' as math;
import 'dart:ui' show Color, Paint, Path, Radius, RRect, Rect;

import '../render/group_element.dart';
import '../render/path_element.dart';
import '../theme/theme_model.dart';
import 'data_zoom_target.dart';

/// dataZoom slider default height (px).
const double kDataZoomSliderHeight = 30;

/// dataZoom slider default distance from the container bottom (px).
const double kDataZoomSliderBottom = 10;

/// Handle width (px).
const double kDataZoomHandleWidth = 8;

/// Handle touch hit width (px). Visually still 8px, but the hit area expands to 24px,
/// so a finger offset of 10px can still grab it; desktop mice are unaffected.
const double kDataZoomHandleHitWidth = 24;

/// Handle touch hit height (px): track height 30 + 4px margin on each side.
const double kDataZoomHandleHitHeight = 38;

/// Minimum window width (percent); the two handles must not cross while dragging.
const double kDataZoomMinWindow = 1;

/// Track base color.
const Color kDataZoomTrackColor = Color(0xFFFFFFFF);

/// Track / handle border color.
const Color kDataZoomBorderColor = Color(0xFFCCCCCC);

/// Selected window fill color.
///
/// The technical design writes `rgba(135,175,274,0.2)`; 274 exceeds the color component limit, so 247 is taken in the same color family
/// (see Task 6 report, “known deviation”).
const Color kDataZoomWindowColor = Color.fromRGBO(135, 175, 247, 0.2);

/// Handle base color.
const Color kDataZoomHandleColor = Color(0xFFFFFFFF);

/// The slider’s geometric layout: drawing and hit testing share the same rectangles, ruling out “drawn here, hit there”.
class DataZoomLayout {
  /// Creates the layout.
  const DataZoomLayout({
    required this.trackRect,
    required this.windowRect,
    required this.startHandleRect,
    required this.endHandleRect,
  });

  /// The whole track.
  final Rect trackRect;

  /// The currently selected window (draggable as a whole, id `dataZoom:0`).
  final Rect windowRect;

  /// Left handle, 8px wide, centered on the window's left edge (id `dataZoom:handle:start`).
  final Rect startHandleRect;

  /// Right handle, 8px wide, centered on the window's right edge (id `dataZoom:handle:end`).
  final Rect endHandleRect;
}

/// The parsed slider configuration: only describes “whether to draw, how tall, how far from the bottom”.
///
/// `start` / `end` are not here: the range belongs to [ChartInteractionState],
/// initialized and updated by the widget layer; the builder only draws the window from state, avoiding option and state telling different stories.
class DataZoomSliderConfig {
  /// Creates the configuration.
  const DataZoomSliderConfig({
    this.height = kDataZoomSliderHeight,
    this.bottom = kDataZoomSliderBottom,
  });

  /// Track height (px).
  final double height;

  /// Distance from the container bottom (px).
  final double bottom;

  /// The bottom space reserved for the slider: track + bottom spacing + a 4px gap to the plot area.
  double get reserve => height + bottom + 4;
}

/// Finds the first visible slider from `option['dataZoom']`; returns `null` when there is none.
///
/// - Both `Map` and `List` forms are accepted; non-`Map` items in an array are ignored.
/// - `type` defaults to `slider` (technical design §6.1); `inside` takes no space; other unknown
///   types (including non-strings) are ignored as a whole, never misdrawn as a default slider.
/// - `show: false` is skipped, continuing to the next slider.
/// - y-only / non-0 x-axis dataZoom does not draw a horizontal slider (a horizontal track only corresponds to x axis 0;
///   a real non-0 x target fails explicitly in the builder).
/// - Illegal `height` / `bottom` values (negative / non-finite / wrong type) fall back to defaults item by item.
DataZoomSliderConfig? parseDataZoomSlider(Map<String, dynamic>? option) {
  final raw = option?['dataZoom'];
  if (raw == null) return null;
  for (final entry in dataZoomOptionEntries(raw)) {
    final type = entry['type'];
    if (type == 'inside') continue;
    if (entry['show'] == false) continue;
    if (!dataZoomTargetsX0(entry)) continue;
    return DataZoomSliderConfig(
      height: _positive(entry['height']) ?? kDataZoomSliderHeight,
      bottom: _nonNegative(entry['bottom']) ?? kDataZoomSliderBottom,
    );
  }
  return null;
}

/// Computes the slider layout; returns all-zero rectangles when the canvas has no valid size (downstream still attaches an empty group).
///
/// The track is as wide as `plotRect` (aligned with the grid left/right) and vertically hugs the bottom of `chartRect`:
/// `top = chartRect.bottom - bottom - height`.
DataZoomLayout layoutDataZoomSlider({
  required Rect plotRect,
  required Rect chartRect,
  double height = kDataZoomSliderHeight,
  double bottom = kDataZoomSliderBottom,
  double start = 0,
  double end = 100,
}) {
  if (!chartRect.width.isFinite ||
      !chartRect.height.isFinite ||
      chartRect.width <= 0 ||
      chartRect.height <= 0) {
    return const DataZoomLayout(
      trackRect: Rect.zero,
      windowRect: Rect.zero,
      startHandleRect: Rect.zero,
      endHandleRect: Rect.zero,
    );
  }

  final resolvedHeight =
      height.isFinite && height > 0 ? height : kDataZoomSliderHeight;
  final resolvedBottom =
      bottom.isFinite && bottom >= 0 ? bottom : kDataZoomSliderBottom;
  final trackLeft = plotRect.left.isFinite ? plotRect.left : chartRect.left;
  final trackWidth =
      plotRect.width.isFinite && plotRect.width > 0 ? plotRect.width : 0.0;
  final trackTop = chartRect.bottom - resolvedBottom - resolvedHeight;
  final trackRect =
      Rect.fromLTWH(trackLeft, trackTop, trackWidth, resolvedHeight);

  final range = _normalizeRange(start, end);
  final windowLeft = trackRect.left + trackWidth * range.start / 100;
  final windowRight = trackRect.left + trackWidth * range.end / 100;
  final windowRect = Rect.fromLTRB(
    windowLeft,
    trackRect.top,
    windowRight,
    trackRect.bottom,
  );

  // A 1% window is only 3.36px wide; a handle must not exceed the window width, or the two handles would cover each other
  // and would also cover the window's own hit area.
  final handleWidth = math.min(kDataZoomHandleWidth, windowRect.width);
  Rect handleAt(double centerX) => Rect.fromLTWH(
        centerX - handleWidth / 2,
        trackRect.top,
        handleWidth,
        trackRect.height,
      );

  return DataZoomLayout(
    trackRect: trackRect,
    windowRect: windowRect,
    startHandleRect: handleAt(windowRect.left),
    endHandleRect: handleAt(windowRect.right),
  );
}

/// Builds the slider element tree: an outer `dataZoom`, track / window / two handles.
///
/// Children order is draw order: track → window → handles. Hit testing is in reverse order, with handles on top,
/// so dragging a window edge prefers the handle over panning the whole window. Track id `dataZoom:0:track` is used to
/// move the window center to the click position when the track is clicked; window / handle ids are in technical design §3.1.
/// `update()` is not called before returning; the foreground root refreshes uniformly (same as legend).
GroupElement buildDataZoomSlider({
  required DataZoomLayout layout,
  ThemeModel? theme,
}) {
  final group = GroupElement(id: 'dataZoom');
  final t = theme;
  final dark = t != null && t.backgroundColor.computeLuminance() < 0.5;
  final trackColor = dark ? t.backgroundColor : kDataZoomTrackColor;
  final borderColor =
      dark ? t.axisLineColor.withOpacity(0.4) : kDataZoomBorderColor;
  final windowColor = dark
      ? (t.textStyle.color?.withOpacity(0.15) ?? kDataZoomWindowColor)
      : kDataZoomWindowColor;
  final handleColor = dark ? t.backgroundColor : kDataZoomHandleColor;
  final stroke = Paint()
    ..color = borderColor
    ..strokeWidth = 1;
  group.add(PathElement(
    id: 'dataZoom:0:track',
    path: Path()..addRect(layout.trackRect),
    fill: Paint()..color = trackColor,
    stroke: stroke,
    strokeWidth: 1,
  ));
  group.add(PathElement(
    id: 'dataZoom:0',
    path: Path()..addRect(layout.windowRect),
    fill: Paint()..color = windowColor,
  ));
  group.add(PathElement(
    id: 'dataZoom:handle:start',
    path: _handlePath(layout.startHandleRect),
    fill: Paint()..color = handleColor,
    stroke: stroke,
    strokeWidth: 1,
  ));
  group.add(PathElement(
    id: 'dataZoom:handle:end',
    path: _handlePath(layout.endHandleRect),
    fill: Paint()..color = handleColor,
    stroke: stroke,
    strokeWidth: 1,
  ));
  // The transparent hit layer sits on top: it is hard for a touch finger to land precisely on an 8px handle,
  // so a 24px-wide transparent rectangle receives events while the visual handle stays unchanged.
  group.add(_handleHitTarget(
    'dataZoom:handle:start',
    layout.startHandleRect,
  ));
  group.add(_handleHitTarget(
    'dataZoom:handle:end',
    layout.endHandleRect,
  ));
  return group;
}

/// The handle's transparent touch hit layer: expands around the visual handle to 24x38.
PathElement _handleHitTarget(String id, Rect handle) {
  final hitRect = Rect.fromCenter(
    center: handle.center,
    width: kDataZoomHandleHitWidth,
    height: kDataZoomHandleHitHeight,
  );
  return PathElement(
    id: id,
    path: Path()..addRect(hitRect),
    fill: Paint()..color = const Color(0x00000000),
  );
}

Path _handlePath(Rect rect) {
  return Path()
    ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(2)));
}

/// Drags a single handle: `dx` is converted to a percentage by track width, and the handle must not cross the other side.
///
/// Minimum window [kDataZoomMinWindow] (1%); out-of-range values are clamped to `0..100`.
({double start, double end}) dragDataZoomHandle({
  required DataZoomLayout layout,
  required bool isStart,
  required double dx,
  required double start,
  required double end,
}) {
  final range = _normalizeRange(start, end);
  final percent = _percentOf(dx, layout.trackRect.width);
  if (isStart) {
    final maxStart = range.end - kDataZoomMinWindow;
    return (
      start: (range.start + percent).clamp(0.0, maxStart),
      end: range.end,
    );
  }
  final minEnd = range.start + kDataZoomMinWindow;
  return (
    start: range.start,
    end: (range.end + percent).clamp(minEnd, 100.0),
  );
}

/// Pans the window as a whole: width unchanged, `dx` converted to a percentage then clamped to `0..100`.
({double start, double end}) dragDataZoomWindow({
  required DataZoomLayout layout,
  required double dx,
  required double start,
  required double end,
}) {
  final range = _normalizeRange(start, end);
  final width = range.end - range.start;
  final percent = _percentOf(dx, layout.trackRect.width);
  final newStart = (range.start + percent).clamp(0.0, 100.0 - width);
  return (start: newStart, end: newStart + width);
}

/// Moves the window center to [x] on the track (clicking the track); width unchanged, clamped to `0..100`.
({double start, double end}) moveDataZoomWindowTo({
  required DataZoomLayout layout,
  required double x,
  required double start,
  required double end,
}) {
  final range = _normalizeRange(start, end);
  final width = range.end - range.start;
  final trackWidth = layout.trackRect.width;
  if (!x.isFinite || !trackWidth.isFinite || trackWidth <= 0) return range;
  final center = (x - layout.trackRect.left) / trackWidth * 100;
  final newStart = (center - width / 2).clamp(0.0, 100.0 - width);
  return (start: newStart, end: newStart + width);
}

/// Positive-number parsing: negative / 0 / non-finite / non-numeric values return `null` (the caller falls back to the default).
double? _positive(Object? value) {
  if (value is! num) return null;
  final number = value.toDouble();
  return number.isFinite && number > 0 ? number : null;
}

/// Non-negative-number parsing: negative / non-finite / non-numeric values return `null` (the caller falls back to the default).
double? _nonNegative(Object? value) {
  if (value is! num) return null;
  final number = value.toDouble();
  return number.isFinite && number >= 0 ? number : null;
}

/// `dx` → percentage; an illegal / non-finite track width is treated as 0 (keeping the original range).
double _percentOf(double dx, double trackWidth) {
  if (!dx.isFinite || !trackWidth.isFinite || trackWidth <= 0) return 0;
  return dx / trackWidth * 100;
}

/// Clamps the percentage range and guarantees a minimum window of 1%; illegal (`start >= end`) values fall back to the full range.
({double start, double end}) _normalizeRange(double start, double end) {
  var s = (start.isFinite ? start : 0.0).clamp(0.0, 100.0).toDouble();
  var e = (end.isFinite ? end : 100.0).clamp(0.0, 100.0).toDouble();
  if (s >= e) return (start: 0.0, end: 100.0);
  if (e - s < kDataZoomMinWindow) {
    e = s + kDataZoomMinWindow;
    if (e > 100) {
      e = 100.0;
      s = e - kDataZoomMinWindow;
    }
  }
  return (start: s, end: e);
}

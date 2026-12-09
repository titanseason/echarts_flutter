import 'dart:collection' show UnmodifiableListView;
import 'dart:ui' show Rect;

/// Dirty-region collector: merges repeated [Rect] marks into as few repaint rectangles as possible.
///
/// Only merges geometry and never touches the Canvas; whether a repaint actually happens is
/// decided by the upper layer (`ChartScene`) from [regions] / [needsFullRepaint].
class DirtyRegion {
  /// Maximum number of regions kept after merging; beyond this it degrades to a full-frame repaint.
  static const int maxRegions = 8;

  /// Two rectangles whose gap is smaller than this value (in pixels) are also merged, avoiding an extra paint for a thin seam.
  static const double mergeGap = 4.0;

  final List<Rect> _regions = <Rect>[];

  bool _needsFullRepaint = false;

  /// Immutable view of the currently unmerged dirty rectangles (in insertion order, unsorted).
  ///
  /// Note: this returns a **view** whose contents change after each [add] / [clear];
  /// take a snapshot yourself with `List<Rect>.of(...)` if you need one.
  List<Rect> get regions => UnmodifiableListView<Rect>(_regions);

  /// Whether there is no dirty region. The list is cleared on a full-frame repaint, so this is also
  /// `true` then; check [needsFullRepaint] as well to decide “should anything be repainted”.
  bool get isEmpty => _regions.isEmpty;

  /// Set when there are too many dirty regions, meaning repaint the whole frame and stop tracking individual rectangles.
  bool get needsFullRepaint => _needsFullRepaint;

  /// Marks a dirty rectangle.
  ///
  /// - Empty rectangles (width or height `<= 0`) are ignored and create no dirty region.
  /// - When it intersects an existing dirty region, or the horizontal/vertical gaps are both smaller than [mergeGap], take the union,
  ///   and repeat until no new merge happens (one mark can chain together several existing regions).
  /// - When the merged region count exceeds [maxRegions], set [needsFullRepaint] and clear the list.
  /// - When already in full-frame repaint state, ignore it directly to avoid pointless tracking.
  void add(Rect rect) {
    if (rect.isEmpty) return;
    if (_needsFullRepaint) return;

    var merged = rect;
    var index = 0;
    // Scan repeatedly: a union may swallow a rectangle encountered later, until one full pass makes no change.
    while (index < _regions.length) {
      final other = _regions[index];
      if (_shouldMerge(merged, other)) {
        merged = merged.expandToInclude(other);
        _regions.removeAt(index);
        index = 0;
        continue;
      }
      index++;
    }
    _regions.add(merged);

    if (_regions.length > maxRegions) {
      _regions.clear();
      _needsFullRepaint = true;
    }
  }

  /// Requests a full-frame repaint: clears the collected rectangles and sets [needsFullRepaint].
  ///
  /// For scenarios where a full paint is known to be needed (e.g. size change, geometry not yet computed),
  /// so callers do not have to stuff in a meaningless rectangle just to set the flag.
  void markFullRepaint() {
    _regions.clear();
    _needsFullRepaint = true;
  }

  /// Clears the dirty regions and resets the full-frame repaint flag.
  void clear() {
    _regions.clear();
    _needsFullRepaint = false;
  }

  /// Intersecting, or gaps in both directions smaller than [mergeGap], counts as mergeable.
  ///
  /// Only axial gaps are checked (no Euclidean distance): diagonally adjacent regions with a seam stay separate;
  /// better to paint one extra block than to merge in the large blank area between them.
  static bool _shouldMerge(Rect a, Rect b) {
    if (a.overlaps(b)) return true;
    final dx = _gap(a.left, a.right, b.left, b.right);
    final dy = _gap(a.top, a.bottom, b.top, b.bottom);
    return dx < mergeGap && dy < mergeGap;
  }

  /// The gap between one-dimensional intervals `[aMin, aMax]` and `[bMin, bMax]`; 0 when they overlap.
  static double _gap(double aMin, double aMax, double bMin, double bMax) {
    final left = bMin - aMax;
    final right = aMin - bMax;
    if (left <= 0 && right <= 0) return 0;
    return left > right ? left : right;
  }
}

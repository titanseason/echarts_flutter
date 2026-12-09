import 'dart:ui' show Canvas, Image, Offset, PictureRecorder, Rect, Size;

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/rendering.dart' show Matrix4;

import '../animation/animator.dart';
import '../animation/animation_driver.dart';
import '../theme/theme_model.dart';
import 'chart_layer.dart';
import 'dirty_region.dart';
import 'element.dart';
import 'hit_index.dart';

/// Chart scene: the integration layer for three element trees + animation scheduling + dirty regions + hit testing.
///
/// Only depends on `dart:ui` and the element tree, and knows nothing about Widget / BuildContext;
/// the Widget layer (`ChartView`) feeds in the size, Canvas, and per-frame time.
///
/// Each layer's ([ChartLayer]) root node can be **any** [Element]: a leaf element
/// works just as well as a layer root directly, with no need to wrap it in a [GroupElement].
///
/// Also a [ChangeNotifier]: in-layer invalidation, layer-root swaps, and size changes all notify listeners,
/// so changes made **outside of build** (swapping a layer root in a tap callback, registering an animation) also
/// trigger an immediate repaint / frame continuation. Painting ([paintLayer]) does not notify, avoiding repaint self-triggering.
class ChartScene extends ChangeNotifier {
  ChartScene({ThemeModel theme = ThemeModel.light}) : _theme = theme;

  ThemeModel _theme;

  /// The current theme, used by upper layers to resolve colors / fonts.
  ThemeModel get theme => _theme;

  /// Switching themes: takes effect immediately, with no color interpolation (equivalent to re-running setOption when switching themes in ECharts).
  ///
  /// All three layers are marked for full-frame repaint and listeners are notified; geometry is unchanged, so no `update()` recomputation is needed.
  set theme(ThemeModel value) => setTheme(value);

  /// See [theme].
  void setTheme(ThemeModel value) {
    if (identical(_theme, value) || _theme == value) return;
    _theme = value;
    for (final region in _dirty.values) {
      region.markFullRepaint();
    }
    notifyListeners();
  }

  /// Paint order, bottom-up.
  static const List<ChartLayer> _paintOrder = <ChartLayer>[
    ChartLayer.background,
    ChartLayer.series,
    ChartLayer.foreground,
  ];

  final Map<ChartLayer, Element?> _roots = <ChartLayer, Element?>{
    for (final layer in ChartLayer.values) layer: null,
  };

  final Map<ChartLayer, DirtyRegion> _dirty = <ChartLayer, DirtyRegion>{
    for (final layer in ChartLayer.values) layer: DirtyRegion(),
  };

  /// Layers whose geometry may have changed but has not been `update()`d yet.
  ///
  /// Both hit testing and painting use container bounding boxes; recomputation is only needed when geometry really changed,
  /// otherwise hit queries over 5000 elements would degrade into a whole-tree `update()` of O(n) each time.
  final Set<ChartLayer> _geometryDirty = <ChartLayer>{};

  /// Hit index for large element sets; cleared when geometry changes and rebuilt on demand.
  final Map<ChartLayer, HitIndex?> _hitIndex = <ChartLayer, HitIndex?>{
    for (final layer in ChartLayer.values) layer: null,
  };

  final AnimationDriver _animations = AnimationDriver();

  Size _size = Size.zero;
  double _devicePixelRatio = 1.0;

  /// `true` after [dispose], used to swallow late notifications ([ChangeNotifier] notifying
  /// after dispose is a misuse).
  bool _disposed = false;

  /// The position and result of the last hit query; meaningless when [_hasHitCache] is false.
  ///
  /// The cache holds the whole tree's hit result, so any operation that may change geometry / visibility must invalidate it:
  /// element `markNeedsPaint`, [resize], layer-root swaps, [clearHitCache].
  Offset? _hitPosition;
  Element? _hitElement;
  bool _hasHitCache = false;

  /// Scene size (logical pixels), updated by [resize].
  Size get size => _size;

  /// Device pixel ratio, updated by [resize].
  double get devicePixelRatio => _devicePixelRatio;

  /// Global animation scheduler; element animations are all registered here.
  AnimationDriver get animations => _animations;

  /// Registers an animation and notifies listeners.
  ///
  /// When starting an animation outside of build, use this method instead of `animations.add`: only by notifying
  /// `ChartView` will it restart the idle Ticker; otherwise the animation will not advance.
  void addAnimation(Animator animator) {
    _animations.add(animator);
    notifyListeners();
  }

  /// Total node count across the three layers’ elements, for animation degradation decisions (see [AnimationDriver.maxAnimatedElements]).
  int get elementCount {
    var total = 0;
    for (final root in _roots.values) {
      if (root != null) total += _count(root);
    }
    return total;
  }

  /// Sets the root node of a layer; `null` clears the layer.
  ///
  /// On mounting, [Element.invalidator] is wired to this layer's dirty region, so any node's
  /// [Element.markNeedsPaint] inside the layer dirties the layer and invalidates the hit cache.
  /// The old root is detached (`invalidator` set to null); its invalidations no longer affect the layer.
  ///
  /// A node can belong to only one layer: if it was attached to another layer, it is first removed from that layer.
  void setLayerRoot(ChartLayer layer, Element? root) {
    final previous = _roots[layer];
    if (identical(previous, root)) return;

    previous?.invalidator = null;

    // A node cannot be the root of two layers at once, or the invalidators would overwrite each other and dirty regions would leak across layers.
    if (root != null) {
      for (final other in ChartLayer.values) {
        if (other == layer) continue;
        final otherRoot = _roots[other];
        if (!identical(otherRoot, root)) continue;
        otherRoot!.invalidator = null;
        _roots[other] = null;
        _dirty[other]!.markFullRepaint();
      }
    }

    if (root != null && root.parent != null) {
      // A layer root must be a tree root: detach it from its original parent so it does not appear in two trees at once.
      root.parent!.remove(root);
    }

    _roots[layer] = root;
    root?.invalidator = (element) => _onLayerInvalidated(layer, element);

    _dirty[layer]!.markFullRepaint();
    _geometryDirty.add(layer);
    _hitIndex[layer] = null;
    _clearHitCache();
    notifyListeners();
  }

  /// Reads the root node of a layer; `null` when not set.
  Element? layerRoot(ChartLayer layer) => _roots[layer];

  /// Updates the size and device pixel ratio.
  ///
  /// After a size change, the old dirty regions and hit results are no longer trustworthy, so all three layers are marked for full-frame repaint
  /// and the hit cache is cleared. `devicePixelRatio` is not strictly validated: the caller may get 0 before layout,
  /// in which case it is stored as 0 and corrected by the next [resize].
  void resize(Size size, double devicePixelRatio) {
    _size = size;
    _devicePixelRatio = devicePixelRatio;
    for (final region in _dirty.values) {
      region.markFullRepaint();
    }
    _geometryDirty.addAll(ChartLayer.values);
    for (final layer in ChartLayer.values) {
      _hitIndex[layer] = null;
    }
    _clearHitCache();
    notifyListeners();
  }

  /// The dirty region of a layer. When callers decide “is a repaint needed”, they must first check
  /// [DirtyRegion.needsFullRepaint], then [DirtyRegion.isEmpty].
  DirtyRegion dirtyOf(ChartLayer layer) => _dirty[layer]!;

  /// Hit test: foreground → series → background, returning the first element hit.
  ///
  /// When a container is hit, recursion continues downward, returning the **deepest** element,
  /// so `onElementTap` receives a concrete element (e.g. one bar) rather than a whole layer group.
  /// The coordinate systems of the argument and the return value are both layer coordinates (excluding device pixel ratio).
  ///
  /// Before traversing, [Element.update] is called on each layer root: [GroupElement] uses the union of the children’s
  /// bounding boxes as a pre-filter; before `update`, the union is `Rect.zero`, which would block all children.
  /// `update()` is idempotent by contract, so it does not matter here whether geometry just changed.
  ///
  /// Consecutive queries at the same position use the cache; [clearHitCache], [resize],
  /// layer-root swaps, and any element's [Element.markNeedsPaint] all invalidate the cache.
  Element? hitTest(Offset position) {
    if (_hasHitCache && _hitPosition == position) return _hitElement;

    Element? hit;
    for (var i = _paintOrder.length - 1; i >= 0; i--) {
      final root = _roots[_paintOrder[i]];
      if (root == null) continue;
      // A container's bounding box is only refreshed in update(); hit pre-filtering depends on it.
      _ensureGeometry(_paintOrder[i]);
      final index = _hitIndex[_paintOrder[i]];
      hit = index != null
          ? index.hitTest(position)
          : _hitInSubtree(root, position);
      if (hit != null) break;
    }

    _hitPosition = position;
    _hitElement = hit;
    _hasHitCache = true;
    return hit;
  }

  /// Paints one layer and clears that layer’s dirty region.
  ///
  /// When either side of the size is `<= 0`, return `false` directly (there is no paintable area; the dirty region is kept
  /// until the size recovers and it is painted). Otherwise return `true` even when the layer root is `null`:
  /// this means “this layer has been painted as of its current state”.
  ///
  /// Two things happen before painting:
  /// 1. Clip the canvas to the scene size, so elements beyond the bounds do not pollute neighboring layers / external pixels;
  /// 2. Call [Element.update] on the layer root (idempotent), ensuring container bounding boxes agree with child geometry.
  bool paintLayer(ChartLayer layer, Canvas canvas) {
    if (_size.width <= 0 || _size.height <= 0) return false;
    final root = _roots[layer];
    final saveCount = canvas.getSaveCount();
    canvas
      ..save()
      ..clipRect(Offset.zero & _size);
    if (root != null) {
      _ensureGeometry(layer);
      root.paint(canvas);
    }
    canvas.restoreToCount(saveCount);
    _dirty[layer]!.clear();
    return true;
  }

  /// Renders the three layers offscreen into one bitmap, in paint order.
  ///
  /// The returned image's **pixel size** is `size * devicePixelRatio` (rounded), so a
  /// crisp bitmap is available at high dpr; when either side of the scene size is `<= 0`, a [StateError] is thrown
  /// (`Picture.toImage` does not accept a 0 size, and there is no renderable content then).
  ///
  /// Like [paintLayer], it clears the dirty regions of all three layers, and paints after scaling
  /// the canvas by [devicePixelRatio], so geometry matches on-screen rendering.
  Future<Image> toImage() {
    if (_size.width <= 0 || _size.height <= 0) {
      throw StateError(
        'ChartScene.toImage() requires a non-zero size; '
        'call resize() after layout first (current: $_size)',
      );
    }
    final pixelWidth = (_size.width * _devicePixelRatio).round();
    final pixelHeight = (_size.height * _devicePixelRatio).round();
    if (pixelWidth <= 0 || pixelHeight <= 0) {
      throw StateError(
        'ChartScene.toImage() computed a zero pixel size '
        '(size: $_size, dpr: $_devicePixelRatio)',
      );
    }

    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    if (_devicePixelRatio != 1.0) {
      canvas.scale(_devicePixelRatio);
    }
    for (final layer in _paintOrder) {
      paintLayer(layer, canvas);
    }
    final picture = recorder.endRecording();
    // The native Picture can only be released after rasterization completes.
    return picture
        .toImage(pixelWidth, pixelHeight)
        .whenComplete(picture.dispose);
  }

  /// Advances one animation frame, returning whether any animations are still active (the caller uses this to request the next frame).
  ///
  /// Before advancing, [elementCount] is synced to [AnimationDriver], so the scheduler can degrade
  /// (clear animations) when the element count is over the limit.
  bool advance(double dtMs) {
    _animations.elementCount = elementCount;
    return _animations.step(dtMs);
  }

  /// Drops the hit cache; the next [hitTest] traverses the three layers again.
  void clearHitCache() => _clearHitCache();

  /// Releases the scene: detaches the three layer roots (cutting off invalidators), clears the dirty regions and hit cache,
  /// stops all animations, and invalidates the [ChangeNotifier]. After that, [hitTest] always returns `null`,
  /// and no further notifications are emitted.
  ///
  /// Does not dispose resources inside the element tree (elements themselves hold no external resources);
  /// calling it repeatedly is safe.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final layer in _paintOrder) {
      _roots[layer]?.invalidator = null;
      _roots[layer] = null;
      _dirty[layer]!.clear();
    }
    _clearHitCache();
    _animations.clear();
    super.dispose();
  }

  /// Silently drops notifications once [dispose]d, so listeners do not receive callbacks after the scene is released.
  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  /// In-layer invalidation: dirties this layer and invalidates the hit cache.
  ///
  /// The argument is the **actually invalidated element** (the `markNeedsPaint` caller); it may be any
  /// node in the subtree, not necessarily the layer root.
  ///
  /// Notifications are only emitted when “this layer changes from clean to dirty”: N invalidations within one frame produce only 1
  /// `notifyListeners()` (listeners only need to know “a repaint is needed”; the repaint range is read from the dirty region).
  /// No repeated notification while the layer is already dirty, avoiding N setStates from batched element changes within one frame.
  void _onLayerInvalidated(ChartLayer layer, Element element) {
    _clearHitCache();
    _geometryDirty.add(layer);
    final region = _dirty[layer]!;
    final wasClean = !region.needsFullRepaint && region.isEmpty;

    if (element.children.isNotEmpty) {
      // Conservative handling for containers (groups): a GroupElement's bounding box is only refreshed in update(),
      // so it may be stale now; adding/removing children or transforms may also make the old bounding box no longer cover the new pixels.
      // Better to repaint the whole layer than to miss pixels.
      region.markFullRepaint();
      _notifyIfDirtied(wasClean);
      return;
    }

    final bounds = element.boundingRect;
    if (bounds.isEmpty) {
      // The leaf has not computed geometry yet: there is no usable rectangle, so degrade to repainting the whole layer.
      region.markFullRepaint();
      _notifyIfDirtied(wasClean);
      return;
    }
    region.add(_toLayerSpace(element, bounds));
    _notifyIfDirtied(wasClean);
  }

  /// If this layer's geometry is marked stale, run one `update()` on the layer root.
  void _ensureGeometry(ChartLayer layer) {
    if (!_geometryDirty.remove(layer)) return;
    final root = _roots[layer];
    if (root == null) {
      _hitIndex[layer] = null;
      return;
    }
    root.update();
    _hitIndex[layer] =
        _count(root) > 1000 && _size.width > 0 && _size.height > 0
            ? HitIndex(root: root, size: _size)
            : null;
  }

  /// Only notifies when this invalidation really changes the layer from “clean” to “dirty”.
  ///
  /// [wasClean] is sampled before the invalidation: writes ignored by [DirtyRegion], such as empty rectangles, do not
  /// change the dirty region, so no notification should be wasted (nor should an extra frame be scheduled for it).
  void _notifyIfDirtied(bool wasClean) {
    if (!wasClean) return;
    notifyListeners();
  }

  /// Converts [rect] in [element]'s local coordinates into the **layer coordinate system**.
  ///
  /// Bounding boxes are in local coordinates and exclude transforms (see [Element.boundingRect]), while dirty regions work in
  /// layer coordinates, so each [Element.transform] along the `parent` chain is left-multiplied in turn
  /// (a layer root has no parent, so its local coordinate system is the layer coordinate system). Under rotation / shear, take the axis-aligned
  /// bounding box: better to paint one extra block than to miss pixels.
  static Rect _toLayerSpace(Element element, Rect rect) {
    var matrix = element.transform;
    var identity = matrix.isIdentity();
    var node = element.parent;
    while (node != null) {
      if (!node.transform.isIdentity()) {
        matrix = node.transform.multiplied(matrix);
        identity = false;
      }
      node = node.parent;
    }
    return identity ? rect : MatrixUtils.transformRect(matrix, rect);
  }

  void _clearHitCache() {
    _hasHitCache = false;
    _hitPosition = null;
    _hitElement = null;
  }

  /// Finds the deepest hit element in [element]'s subtree.
  ///
  /// [parentPoint] is in [element]'s parent coordinate system; [Element.hitTest] first acts as a gate for
  /// visibility / transform / clipping / geometry (the protocol is implemented by the element itself),
  /// then the same point is restored to this node’s local coordinates to continue downward.
  Element? _hitInSubtree(Element element, Offset parentPoint) {
    // A subtree that does not participate in hit testing is fully transparent: still painted, but does not block lower layers (tooltip / axisPointer).
    if (!element.hitTestEnabled) return null;
    if (!element.hitTest(parentPoint)) return null;
    final local = _toLocal(element, parentPoint);
    if (local == null) return null;
    for (var i = element.children.length - 1; i >= 0; i--) {
      final child = element.children[i];
      if (!child.visible) continue;
      final hit = _hitInSubtree(child, local);
      if (hit != null) return hit;
    }
    return element;
  }

  /// Parent-local coordinates → [element]'s local coordinates; `null` for degenerate transforms.
  static Offset? _toLocal(Element element, Offset point) {
    if (element.transform.isIdentity()) return point;
    final inverse = Matrix4.copy(element.transform);
    if (inverse.invert() == 0.0) return null;
    return MatrixUtils.transformPoint(inverse, point);
  }

  /// Counts the nodes in the subtree rooted at [element] (including itself).
  static int _count(Element element) {
    var total = 1;
    for (final child in element.children) {
      total += _count(child);
    }
    return total;
  }
}

import 'dart:collection';
import 'dart:ui' show Canvas, Offset, Rect;

import 'package:flutter/rendering.dart' show Matrix4;

/// Paint-invalidation callback. Injected by the tree root (usually the Scene); its argument is the **actually invalidated element**
/// (i.e. the node that called [Element.markNeedsPaint], not necessarily the tree root).
///
/// Receivers use it to narrow the dirty region: leaves can give a precise bounding box, while containers should be conservative
/// (a container's bounding box may be stale; see [Element.markNeedsPaint]).
typedef PaintInvalidator = void Function(Element element);

/// Element-tree base class.
///
/// Only handles tree structure and invalidation notifications, with no concrete geometry: geometry is computed by [update]
/// and read through [boundingRect]. Child coordinates live in the parent node's local coordinate system, and
/// [transform] describes the mapping from local coordinates to parent-local coordinates.
///
/// Note: `lib/src/render/` does not depend on Widget / BuildContext.
abstract class Element {
  Element({this.id});

  /// Stable identifier for debugging and diffing; may be null.
  String? id;

  /// Parent node. Maintained by [add] / [remove]; callers should not assign it manually.
  Element? parent;

  final List<Element> _children = <Element>[];
  late final UnmodifiableListView<Element> _childrenView =
      UnmodifiableListView<Element>(_children);

  /// Read-only list of children, in paint order (later means higher up).
  /// Use [add] / [remove] to modify it.
  List<Element> get children => _childrenView;

  /// Transform from local coordinates to parent-local coordinates.
  Matrix4 transform = Matrix4.identity();

  /// Opacity; `1.0` means fully opaque.
  double opacity = 1.0;

  /// Whether it participates in painting and hit testing.
  bool visible = true;

  /// Whether it participates in hit testing; when `false`, this subtree is fully transparent to hits (while still painting normally).
  ///
  /// Defaults to `true`; it is SP4's **pure-incremental** capability: the hit semantics of SP1–SP3 elements are unchanged.
  /// Typical users are purely presentational layers such as tooltip / axisPointer — they must not let a hover land
  /// on themselves, or the series below would “suddenly lose hover” when the pointer sits on top of a tooltip.
  ///
  /// Switching it at runtime triggers [markNeedsPaint], which also invalidates the scene's hit cache;
  /// switching during the configuration phase (before the element is attached to the tree) is a silent no-op.
  bool get hitTestEnabled => _hitTestEnabled;

  set hitTestEnabled(bool value) {
    if (_hitTestEnabled == value) return;
    _hitTestEnabled = value;
    markNeedsPaint();
  }

  bool _hitTestEnabled = true;

  /// Clip region in local coordinates; null means no clipping.
  Rect? clipRect;

  PaintInvalidator? _invalidator;

  /// Subtree invalidation callback. Assigning it propagates synchronously to the whole subtree,
  /// so [markNeedsPaint] on a node at any level can notify the root.
  PaintInvalidator? get invalidator => _invalidator;

  set invalidator(PaintInvalidator? value) {
    if (identical(_invalidator, value)) return;
    _invalidator = value;
    for (final child in _children) {
      child.invalidator = value;
    }
  }

  /// Appends [child] at the end: sets the parent link and propagates [invalidator] down into its subtree.
  ///
  /// If [child] is already attached under another node, it is first detached from its old parent, so the same node never appears in two trees.
  /// Calls [markNeedsPaint] at the end: adding a child changes visible pixels and the bounding box,
  /// so this layer must be repainted (a silent no-op when not attached to a tree).
  void add(Element child) {
    assert(child != this, 'an element cannot be its own child');
    if (identical(child.parent, this)) return;
    child.parent?._children.remove(child);
    _children.add(child);
    child.parent = this;
    child.invalidator = _invalidator;
    markNeedsPaint();
  }

  /// Removes the direct child [child]; clears the parent link and the invalidation callback after detaching.
  ///
  /// Calls [markNeedsPaint] at the end: the removed pixels need to be repainted over (no-op when not attached to a tree).
  void remove(Element child) {
    if (!_children.remove(child)) return;
    child.parent = null;
    child.invalidator = null;
    markNeedsPaint();
  }

  /// Marks a repaint as needed: walks up the [parent] chain to the root, calls the root's [invalidator],
  /// and passes **the element itself** (the actually invalidated node) as the argument, not the tree root.
  ///
  /// Passing the element itself lets the receiver narrow the dirty region by the actually changed node: leaves give a precise bounding box;
  /// for containers, the receiver decides (a container's bounding box is only refreshed in [update] and may be stale).
  /// Silently returns when not attached to a tree or when the root has no callback injected; never throws.
  void markNeedsPaint() {
    var root = this;
    while (root.parent != null) {
      root = root.parent!;
    }
    root._invalidator?.call(this);
  }

  /// The bounding box in local coordinates, **excluding** the [transform] of this element and its children.
  ///
  /// Semantics contract (implementations must follow it, or dirty regions will be computed wrong):
  /// - Geometry this element paints itself: give the local-coordinate rectangle directly;
  /// - Containers: give the as-is union of the children's [boundingRect], i.e. the “union of child-local rectangles without any transform”;
  /// - No [transform], [clipRect], or [opacity] is ever folded into the bounding box.
  ///
  /// Layer code (Task 9/10) must therefore apply transforms itself at layer boundaries:
  /// when a rectangle in parent coordinates is needed, convert it with the caller's `transform * boundingRect`.
  Rect get boundingRect;

  /// The local rectangle used for hit testing; defaults to [boundingRect].
  ///
  /// Leaf elements may override it to expand the tap area (e.g. legend page arrows); the paint bounding box /
  /// dirty regions still use [boundingRect]. Container hit pre-filtering must read this field rather than
  /// [boundingRect], or the expanded hot area would be excluded early at the parent layer.
  Rect get hitBounds => boundingRect;

  /// Recomputes this element’s geometry. Must be idempotent and may be called repeatedly.
  void update();

  /// Paints this element itself, without children. Must not modify state except for caches.
  void paint(Canvas canvas);

  /// Hit test. **The argument is in the parent node’s local coordinate system** (for a layer root, this is equivalent to layer coordinates).
  ///
  /// Protocol: each node first restores the point to its own local coordinates with the inverse of its [transform],
  /// then checks [clipRect] and containment against its own geometry, and passes the same point (now in its own local coordinates)
  /// to the children's [hitTest] recursively. Leaf nodes must also invert first; do not assume it has already been restored.
  bool hitTest(Offset localPoint);

  /// The interaction id at [localPoint] in this node's local coordinates.
  ///
  /// The argument is in **this element's local coordinate system**; the caller (e.g. `resolveInteractionId`) first
  /// restores it with the inverse of the “scene root → this node” transform, so implementations must not convert [transform] again.
  ///
  /// Ordinary elements return their own [id] by default; batch elements override it to return the data item id of the hit element,
  /// so different data items within the same element can also be distinguished.
  String? interactionIdAt(Offset localPoint) => id;
}

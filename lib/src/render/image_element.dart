import 'dart:ui' as ui show Image;

import 'dart:ui' show Canvas, Color, Offset, Paint, Rect;

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/rendering.dart' show Matrix4;

import 'element.dart';

/// Leaf element: draws a [ui.Image] as a whole into [destination].
///
/// [destination] is in local coordinates and also serves as the bounding box.
/// When [image] is unset, the bounding box is [Rect.zero]: nothing is drawn or hittable, which suits placeholders and later async replacement.
class ImageElement extends Element {
  ImageElement({
    super.id,
    ui.Image? image,
    Rect destination = Rect.zero,
    Paint? paint,
  })  : _image = image,
        _destination = destination,
        _paint = paint;

  ui.Image? _image;
  Rect _destination;
  Paint? _paint;

  ui.Image? get image => _image;

  set image(ui.Image? value) {
    if (identical(_image, value)) return;
    _image = value;
    markNeedsPaint();
  }

  Rect get destination => _destination;

  set destination(Rect value) {
    if (_destination == value) return;
    _destination = value;
    markNeedsPaint();
  }

  /// Optional paint used when drawing the image.
  ///
  /// The constructor parameter is named `paint`, but the property cannot share the name
  /// with [Element.paint], so it is exposed as `imagePaint` here.
  Paint? get imagePaint => _paint;

  set imagePaint(Paint? value) {
    if (identical(_paint, value)) return;
    _paint = value;
    markNeedsPaint();
  }

  /// [destination] when an image is set, [Rect.zero] otherwise.
  @override
  Rect get boundingRect => _image == null ? Rect.zero : _destination;

  /// No derived geometry; an idempotent no-op.
  @override
  void update() {}

  @override
  void paint(Canvas canvas) {
    final img = _image;
    if (!visible || opacity <= 0 || img == null) return;
    final saveCount = canvas.getSaveCount();
    canvas.save();
    if (!transform.isIdentity()) {
      canvas.transform(transform.storage);
    }
    final clip = clipRect;
    if (clip != null) {
      canvas.clipRect(clip);
    }
    if (opacity < 1.0) {
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    }
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      _destination,
      _paint ?? Paint(),
    );
    canvas.restoreToCount(saveCount);
  }

  /// The argument is in the **parent node's local coordinate system**: restore it
  /// with the inverse of this element's [transform] before testing; never a hit when no image is loaded.
  @override
  bool hitTest(Offset localPoint) {
    if (!visible || !hitTestEnabled || _image == null) return false;
    final point = _toLocal(localPoint);
    if (point == null) return false;
    final clip = clipRect;
    if (clip != null && !clip.contains(point)) return false;
    return _destination.contains(point);
  }

  /// Parent-local coordinates → this element’s local coordinates; returns null when the matrix is not invertible (degenerate transform).
  Offset? _toLocal(Offset point) {
    if (transform.isIdentity()) return point;
    final inverse = Matrix4.copy(transform);
    if (inverse.invert() == 0.0) return null;
    return MatrixUtils.transformPoint(inverse, point);
  }
}

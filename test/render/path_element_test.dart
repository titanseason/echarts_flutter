import 'dart:ui' as ui;

import 'package:echarts_flutter/src/render/image_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Record one draw into an offscreen image for pixel-level assertions.
Future<ui.Image> _renderToImage(
  void Function(Canvas canvas) draw, {
  int size = 20,
}) {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  return recorder.endRecording().toImage(size, size);
}

/// Read a `rawRgba` pixel, returning `[r, g, b, a]`.
Future<List<int>> _pixelAt(ui.Image image, int x, int y) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final bytes = data!.buffer.asUint8List();
  final start = (y * image.width + x) * 4;
  return bytes.sublist(start, start + 4);
}

void main() {
  test('path element bounds follow path', () {
    final e = PathElement(path: Path()..addRect(const Rect.fromLTWH(5, 5, 20, 10)));
    expect(e.boundingRect, const Rect.fromLTRB(5, 5, 25, 15));
  });

  test('stroke width expands bounds', () {
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
      stroke: Paint()..style = PaintingStyle.stroke,
      strokeWidth: 4,
    );
    // Matching zrender: an unfilled stroke expands by max(lineWidth, 5)
    expect(e.boundingRect, const Rect.fromLTRB(-2.5, -2.5, 12.5, 12.5));
  });

  test('hit test uses path containment', () {
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
      fill: Paint(),
    );
    expect(e.hitTest(const Offset(5, 5)), isTrue);
    expect(e.hitTest(const Offset(15, 5)), isFalse);
  });

  test('invisible element never hits', () {
    final e = PathElement(path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)))
      ..visible = false;
    expect(e.hitTest(const Offset(5, 5)), isFalse);
  });

  test('translated element hits with point given in parent space', () {
    // Inherited contract: hitTest inputs are in the parent node's local coordinates; leaves must invert them themselves.
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
      fill: Paint(),
    )..transform = Matrix4.translationValues(10, 5, 0);

    expect(e.hitTest(const Offset(15, 7)), isTrue);
    expect(e.hitTest(const Offset(5, 2)), isFalse);
    // Still inside the parent-coordinate bounding box, but outside the primitive after falling back to its own local coordinates.
    expect(e.hitTest(const Offset(15, -8)), isFalse);
  });

  test('stroke-only line is hittable within zrender threshold', () {
    final e = PathElement(
      path: Path()
        ..moveTo(0, 0)
        ..lineTo(10, 0),
      stroke: Paint()..style = PaintingStyle.stroke,
      strokeWidth: 1,
    );
    // Without fill, tolerance relaxes to 5px (radius 2.5px)
    expect(e.hitTest(const Offset(5, 2)), isTrue);
    expect(e.hitTest(const Offset(5, 6)), isFalse);
  });

  test('filled shape hits interior even when stroked', () {
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
      fill: Paint(),
      stroke: Paint()..style = PaintingStyle.stroke,
      strokeWidth: 1,
    );
    expect(e.hitTest(const Offset(5, 5)), isTrue);
    // Still hittable within 1.5px of the stroke's outer edge
    expect(e.hitTest(const Offset(10.4, 5)), isTrue);
    expect(e.hitTest(const Offset(12, 5)), isFalse);
  });

  test('replacing path marks needs paint', () {
    var notified = 0;
    final e = PathElement(path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)));
    e.invalidator = (_) => notified++;

    e.path = Path()..addRect(const Rect.fromLTWH(0, 0, 20, 20));

    expect(notified, 1);
    expect(e.boundingRect, const Rect.fromLTRB(0, 0, 20, 20));
  });

  test('fill paints the path', () async {
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
      fill: Paint()..color = const Color(0xFFFF0000),
    );
    final image = await _renderToImage(e.paint);
    final pixel = await _pixelAt(image, 5, 5);
    expect(pixel[0], greaterThan(200));
    expect(pixel[3], greaterThan(200));
  });

  test('caller paint with width but default style still renders an outline', () async {
    // Common mistake: setting only color and width and forgetting style. Paint() defaults to fill,
    // so returning it as-is would fill the shape instead of stroking it.
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(2, 2, 10, 10)),
      stroke: Paint()
        ..color = const Color(0xFFFF0000)
        ..strokeWidth = 3,
      // The element width stays at the default 1, where width == source.strokeWidth,
      // Only by including style in the decision can the need to swap copies be found.
    );

    final image = await _renderToImage(e.paint);
    // The stroke covers ±1.5px around the path boundary; the center is necessarily left empty.
    expect((await _pixelAt(image, 7, 7))[3], 0);
    // The border (left edge x=2) must be colored.
    expect((await _pixelAt(image, 2, 7))[3], greaterThan(0));
    // The caller's paint is not overwritten.
    expect(e.stroke!.style, PaintingStyle.fill);
    expect(e.stroke!.strokeWidth, 3);
  });

  test('stroke width from element is honored when paint has none', () async {
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(2, 2, 10, 10)),
      stroke: Paint()..color = const Color(0xFF0000FF),
      strokeWidth: 4,
    );
    final image = await _renderToImage(e.paint);
    // The stroke expands 2px to each side, so x=1 should be colored.
    final pixel = await _pixelAt(image, 1, 7);
    expect(pixel[3], greaterThan(0));
    // Primitive state is not polluted by drawing.
    expect(e.stroke!.strokeWidth, 0);
    expect(e.stroke!.style, PaintingStyle.fill);
  });

  test('in-place stroke paint mutation is reflected on next paint', () async {
    final stroke = Paint()..color = const Color(0xFFFF0000);
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(2, 2, 10, 10)),
      stroke: stroke,
      strokeWidth: 2,
    );

    final first = await _renderToImage(e.paint);
    final firstPixel = await _pixelAt(first, 2, 7);
    expect(firstPixel[0], greaterThan(200));
    expect(firstPixel[2], lessThan(50));

    // The same Paint instance's color is rewritten in place — no reassignment, no setter triggered.
    stroke.color = const Color(0xFF0000FF);

    final second = await _renderToImage(e.paint);
    final secondPixel = await _pixelAt(second, 2, 7);
    expect(secondPixel[2], greaterThan(200));
    expect(secondPixel[0], lessThan(50));
  });

  test('element stroke width change is reflected on next paint', () async {
    final stroke = Paint()..color = const Color(0xFF00FF00);
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(2, 2, 10, 10)),
      stroke: stroke,
      strokeWidth: 2,
    );
    // At width 2, x=1 is outside the stroke (the stroke covers edge pixels 1.0..3.0; x=0 is safer).
    expect((await _pixelAt(await _renderToImage(e.paint), 0, 7))[3], 0);

    e.strokeWidth = 8;
    // At width 8 the stroke covers -2..6, so x=0 should be colored.
    expect((await _pixelAt(await _renderToImage(e.paint), 0, 7))[3], greaterThan(0));
  });

  test('bounds honor the wider stroke paint width', () async {
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(5, 5, 10, 10)),
      stroke: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = const Color(0xFF00FF00),
    );

    expect(e.boundingRect, const Rect.fromLTRB(2.5, 2.5, 17.5, 17.5));

    // Bounding-box convention matches drawing: the stroke really reaches 2.5px outside the path boundary.
    final image = await _renderToImage(e.paint);
    expect((await _pixelAt(image, 3, 10))[3], greaterThan(0));

    // After thickening the paint in place, the bounding box follows immediately; no reassignment needed.
    e.stroke!.strokeWidth = 8;
    expect(e.boundingRect, const Rect.fromLTRB(1, 1, 19, 19));
  });

  test('opacity zero paints nothing', () async {
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
      fill: Paint()..color = const Color(0xFFFF0000),
    )..opacity = 0;
    final image = await _renderToImage(e.paint);
    final pixel = await _pixelAt(image, 5, 5);
    expect(pixel[3], 0);
  });

  test('invisible element paints nothing', () async {
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
      fill: Paint()..color = const Color(0xFFFF0000),
    )..visible = false;
    final image = await _renderToImage(e.paint);
    final pixel = await _pixelAt(image, 5, 5);
    expect(pixel[3], 0);
  });

  test('leaf paint applies its own transform', () async {
    final e = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
      fill: Paint()..color = const Color(0xFFFF0000),
    )..transform = Matrix4.translationValues(10, 0, 0);

    final image = await _renderToImage(e.paint);
    expect((await _pixelAt(image, 15, 5))[3], greaterThan(200));
    expect((await _pixelAt(image, 5, 5))[3], 0);
  });

  test('image element without image is empty', () {
    final e = ImageElement();
    expect(e.boundingRect, Rect.zero);
    expect(e.hitTest(Offset.zero), isFalse);
  });

  test('image element bounds and hit test follow destination', () {
    final e = ImageElement(destination: const Rect.fromLTWH(2, 3, 8, 8));
    // With no image the bounding box is empty, even when destination is non-zero.
    expect(e.boundingRect, Rect.zero);
    expect(e.hitTest(const Offset(5, 5)), isFalse);
  });

  test('image element paints image into destination', () async {
    final source = await _renderToImage(
      (canvas) => canvas.drawRect(
        const Rect.fromLTWH(0, 0, 4, 4),
        Paint()..color = const Color(0xFF00FF00),
      ),
      size: 4,
    );
    final e = ImageElement(
      image: source,
      destination: const Rect.fromLTWH(0, 0, 10, 10),
    );

    expect(e.boundingRect, const Rect.fromLTWH(0, 0, 10, 10));
    expect(e.hitTest(const Offset(5, 5)), isTrue);
    expect(e.hitTest(const Offset(15, 5)), isFalse);

    final image = await _renderToImage(e.paint);
    final pixel = await _pixelAt(image, 5, 5);
    expect(pixel[1], greaterThan(200));
    expect(pixel[3], greaterThan(200));
  });

  test('image element paints nothing when invisible', () async {
    final source = await _renderToImage(
      (canvas) => canvas.drawRect(
        const Rect.fromLTWH(0, 0, 4, 4),
        Paint()..color = const Color(0xFF00FF00),
      ),
      size: 4,
    );
    final e = ImageElement(
      image: source,
      destination: const Rect.fromLTWH(0, 0, 10, 10),
    )..visible = false;

    final image = await _renderToImage(e.paint);
    expect((await _pixelAt(image, 5, 5))[3], 0);
  });
}

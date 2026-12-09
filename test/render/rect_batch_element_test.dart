import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/rect_batch_element.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2×2 grid, cells 10×10, origin at the top-left; `cellToDataIndex` is row-major.
RectBatchElement _grid({
  Int32List? cellToDataIndex,
  Int32List? colors,
  Int32List? strokeColors,
  Float32List? strokeWidths,
  int seriesIndex = 0,
}) {
  return RectBatchElement(
    rects: Float32List.fromList(<double>[
      0, 0, 10, 10, //
      10, 0, 10, 10, //
      0, 10, 10, 10, //
      10, 10, 10, 10, //
    ]),
    colors: colors ??
        Int32List.fromList(<int>[
          0xFFFF0000,
          0xFF00FF00,
          0xFF0000FF,
          0xFFFFFF00,
        ]),
    columns: 2,
    rows: 2,
    origin: Offset.zero,
    cellWidth: 10,
    cellHeight: 10,
    seriesIndex: seriesIndex,
    cellToDataIndex:
        cellToDataIndex ?? Int32List.fromList(<int>[0, 1, 2, 3]),
    strokeColors: strokeColors,
    strokeWidths: strokeWidths,
  );
}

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
  test('grid centers map to row-major data indices', () {
    final e = _grid();

    expect(e.dataIndexAt(const Offset(5, 5)), 0);
    expect(e.dataIndexAt(const Offset(15, 5)), 1);
    expect(e.dataIndexAt(const Offset(5, 15)), 2);
    expect(e.dataIndexAt(const Offset(15, 15)), 3);

    expect(e.interactionIdAt(const Offset(5, 5)), 'series:0:item:0');
    expect(e.interactionIdAt(const Offset(15, 5)), 'series:0:item:1');
    expect(e.interactionIdAt(const Offset(5, 15)), 'series:0:item:2');
    expect(e.interactionIdAt(const Offset(15, 15)), 'series:0:item:3');
  });

  test('empty cells (-1) never hit', () {
    final e = _grid(
      cellToDataIndex: Int32List.fromList(<int>[0, -1, 2, 3]),
    );

    expect(e.dataIndexAt(const Offset(15, 5)), isNull);
    expect(e.hitTest(const Offset(15, 5)), isFalse);
    expect(e.interactionIdAt(const Offset(15, 5)), isNull);
    expect(e.hitTest(const Offset(5, 5)), isTrue);
  });

  test('bounding rect is the union of all rects', () {
    final e = _grid();
    expect(e.boundingRect, const Rect.fromLTRB(0, 0, 20, 20));
  });

  test('stroke widths expand bounds by half the widest stroke', () {
    final e = _grid(
      strokeColors: Int32List.fromList(<int>[0xFF000000, 0, 0, 0]),
      strokeWidths: Float32List.fromList(<double>[2, 4, 0, 0]),
    );
    expect(e.boundingRect, const Rect.fromLTRB(-2, -2, 22, 22));
  });

  test('clip rect excludes points outside it', () {
    final e = _grid()..clipRect = const Rect.fromLTRB(0, 0, 10, 20);

    expect(e.hitTest(const Offset(5, 5)), isTrue);
    expect(e.hitTest(const Offset(15, 5)), isFalse);
  });

  test('transform is inverted for hit tests but not for interactionIdAt', () {
    final e = _grid()..transform = Matrix4.translationValues(100, 200, 0);

    // Inputs are in parent coordinates, landing inside the grid starting at (100, 200).
    expect(e.hitTest(const Offset(105, 205)), isTrue);
    expect(e.hitTest(const Offset(5, 5)), isFalse);
    // interactionIdAt receives its own local coordinates.
    expect(e.interactionIdAt(const Offset(5, 5)), 'series:0:item:0');
  });

  test('paints every cell with its own color', () async {
    final e = _grid();
    final image = await _renderToImage(e.paint);

    expect(await _pixelAt(image, 5, 5), <int>[255, 0, 0, 255]);
    expect(await _pixelAt(image, 15, 5), <int>[0, 255, 0, 255]);
    expect(await _pixelAt(image, 5, 15), <int>[0, 0, 255, 255]);
    expect(await _pixelAt(image, 15, 15), <int>[255, 255, 0, 255]);
  });

  test('per-cell stroke paints over the fill', () async {
    final e = _grid(
      strokeColors: Int32List.fromList(<int>[0xFF0000FF, 0, 0, 0]),
      strokeWidths: Float32List.fromList(<double>[4, 0, 0, 0]),
    );
    final image = await _renderToImage(e.paint);

    // The stroke covers 2px inside the first boundary; the center is still the fill color.
    expect(await _pixelAt(image, 1, 5), <int>[0, 0, 255, 255]);
    expect(await _pixelAt(image, 5, 5), <int>[255, 0, 0, 255]);
  });

  test('opacity is applied to the whole batch and does not affect hits',
      () async {
    final e = _grid()..opacity = 0.5;
    final image = await _renderToImage(e.paint);

    final pixel = await _pixelAt(image, 5, 5);
    expect(pixel[3], inInclusiveRange(127, 129));
    expect(e.hitTest(const Offset(5, 5)), isTrue);
  });

  test('element interactionIdAt defaults to id', () {
    final withId = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
      id: 'legend:0',
    );
    expect(withId.interactionIdAt(Offset.zero), 'legend:0');

    final withoutId = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
    );
    expect(withoutId.interactionIdAt(Offset.zero), isNull);
  });
}

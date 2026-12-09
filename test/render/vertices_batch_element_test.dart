import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:echarts_flutter/src/render/rect_batch_element.dart';
import 'package:echarts_flutter/src/render/vertices_batch_element.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2×2 grid, cells 10×10, origin at the top-left; `cellToDataIndex` is row-major.
const List<int> _colors = <int>[
  0xFFFF0000,
  0xFF00FF00,
  0xFF0000FF,
  0xFFFFFF00,
];

/// Per-cell rectangle version (baseline).
RectBatchElement _rectGrid() {
  return RectBatchElement(
    rects: Float32List.fromList(<double>[
      0, 0, 10, 10, //
      10, 0, 10, 10, //
      0, 10, 10, 10, //
      10, 10, 10, 10, //
    ]),
    colors: Int32List.fromList(_colors),
    columns: 2,
    rows: 2,
    origin: Offset.zero,
    cellWidth: 10,
    cellHeight: 10,
    seriesIndex: 0,
    cellToDataIndex: Int32List.fromList(<int>[0, 1, 2, 3]),
  );
}

/// Vertex version: 2 triangles per cell, 6 vertices of the same color.
VerticesBatchElement _verticesGrid({
  double cellSize = 10,
  Int32List? cellToDataIndex,
}) {
  final positions = Float32List(4 * 12);
  final vertexColors = Int32List(4 * 6);
  for (var i = 0; i < 4; i++) {
    final cx = (i % 2) * cellSize;
    final cy = (i ~/ 2) * cellSize;
    final x0 = cx;
    final y0 = cy;
    final x1 = cx + cellSize;
    final y1 = cy + cellSize;
    final base = i * 12;
    positions[base] = x0;
    positions[base + 1] = y0;
    positions[base + 2] = x1;
    positions[base + 3] = y0;
    positions[base + 4] = x1;
    positions[base + 5] = y1;
    positions[base + 6] = x0;
    positions[base + 7] = y0;
    positions[base + 8] = x1;
    positions[base + 9] = y1;
    positions[base + 10] = x0;
    positions[base + 11] = y1;
    final colorBase = i * 6;
    for (var k = 0; k < 6; k++) {
      vertexColors[colorBase + k] = _colors[i];
    }
  }
  return VerticesBatchElement(
    positions: positions,
    vertexColors: vertexColors,
    colors: Int32List.fromList(_colors),
    columns: 2,
    rows: 2,
    origin: Offset.zero,
    cellWidth: cellSize,
    cellHeight: cellSize,
    seriesIndex: 0,
    cellToDataIndex:
        cellToDataIndex ?? Int32List.fromList(<int>[0, 1, 2, 3]),
    bounds: Rect.fromLTWH(0, 0, cellSize * 2, cellSize * 2),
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
  test('grid hit mapping matches RectBatchElement', () {
    final rect = _rectGrid();
    final vertices = _verticesGrid();

    for (final point in <Offset>[
      const Offset(5, 5),
      const Offset(15, 5),
      const Offset(5, 15),
      const Offset(15, 15),
      const Offset(25, 5),
      const Offset(-1, 5),
    ]) {
      expect(vertices.dataIndexAt(point), rect.dataIndexAt(point));
      expect(vertices.hitTest(point), rect.hitTest(point));
      expect(vertices.interactionIdAt(point), rect.interactionIdAt(point));
    }
  });

  test('empty cells (-1) never hit', () {
    final e = _verticesGrid(
      cellToDataIndex: Int32List.fromList(<int>[0, -1, 2, 3]),
    );
    expect(e.dataIndexAt(const Offset(15, 5)), isNull);
    expect(e.hitTest(const Offset(15, 5)), isFalse);
    expect(e.interactionIdAt(const Offset(15, 5)), isNull);
    expect(e.hitTest(const Offset(5, 5)), isTrue);
  });

  test('clip rect and transform follow the batch contract', () {
    final e = _verticesGrid()..clipRect = const Rect.fromLTRB(0, 0, 10, 20);
    expect(e.hitTest(const Offset(5, 5)), isTrue);
    expect(e.hitTest(const Offset(15, 5)), isFalse);

    e.clipRect = null;
    e.transform = Matrix4.translationValues(100, 200, 0);
    expect(e.hitTest(const Offset(105, 205)), isTrue);
    expect(e.hitTest(const Offset(5, 5)), isFalse);
    expect(e.interactionIdAt(const Offset(5, 5)), 'series:0:item:0');
  });

  test('non-finite points never throw and never hit', () {
    final e = _verticesGrid();
    expect(e.dataIndexAt(const Offset(double.infinity, 5)), isNull);
    expect(e.dataIndexAt(const Offset(5, double.negativeInfinity)), isNull);
    expect(e.dataIndexAt(const Offset(double.nan, 5)), isNull);
    expect(e.hitTest(const Offset(double.infinity, 5)), isFalse);
  });

  test('paints every cell with its own solid color', () async {
    final image = await _renderToImage(_verticesGrid().paint);

    expect(await _pixelAt(image, 5, 5), <int>[255, 0, 0, 255]);
    expect(await _pixelAt(image, 15, 5), <int>[0, 255, 0, 255]);
    expect(await _pixelAt(image, 5, 15), <int>[0, 0, 255, 255]);
    expect(await _pixelAt(image, 15, 15), <int>[255, 255, 0, 255]);
  });

  test('baked alpha is honored per cell', () async {
    // 0x80 alpha red: the pixel should be semi-transparent red pressed on a white background (alpha read directly here).
    final positions = Float32List(12);
    final vertexColors = Int32List(6);
    for (var k = 0; k < 6; k++) {
      vertexColors[k] = 0x80FF0000;
    }
    const cell = 10.0;
    positions
      ..[0] = 0
      ..[1] = 0
      ..[2] = cell
      ..[3] = 0
      ..[4] = cell
      ..[5] = cell
      ..[6] = 0
      ..[7] = 0
      ..[8] = cell
      ..[9] = cell
      ..[10] = 0
      ..[11] = cell;
    final e = VerticesBatchElement(
      positions: positions,
      vertexColors: vertexColors,
      colors: Int32List.fromList(<int>[0x80FF0000]),
      columns: 1,
      rows: 1,
      origin: Offset.zero,
      cellWidth: cell,
      cellHeight: cell,
      seriesIndex: 0,
      cellToDataIndex: Int32List.fromList(<int>[0]),
      bounds: const Rect.fromLTWH(0, 0, cell, cell),
    );
    final image = await _renderToImage(e.paint, size: 10);
    // rawRgba is premultiplied alpha: a semi-transparent red's R channel is also only about 128.
    final pixel = await _pixelAt(image, 5, 5);
    expect(pixel[0], inInclusiveRange(126, 130));
    expect(pixel[3], inInclusiveRange(126, 130));
  });

  test('opacity is applied to the whole batch and does not affect hits', () async {
    final e = _verticesGrid()..opacity = 0.5;
    final image = await _renderToImage(e.paint);

    final pixel = await _pixelAt(image, 5, 5);
    expect(pixel[3], inInclusiveRange(126, 130));
    expect(e.hitTest(const Offset(5, 5)), isTrue);
  });

  test('fractional cells share edges without gaps or seams', () async {
    // 3×3 cells of 6.67px (simulating real band widths); adjacent edges must fit exactly.
    const cell = 20 / 3;
    const rows = 3;
    final positions = Float32List(rows * 3 * 12);
    final vertexColors = Int32List(rows * 3 * 6);
    const colors = <int>[0xFFFF0000, 0xFF00FF00, 0xFF0000FF];
    for (var i = 0; i < rows * 3; i++) {
      final cx = (i % 3) * cell;
      final cy = (i ~/ 3) * cell;
      final base = i * 12;
      positions[base] = cx;
      positions[base + 1] = cy;
      positions[base + 2] = cx + cell;
      positions[base + 3] = cy;
      positions[base + 4] = cx + cell;
      positions[base + 5] = cy + cell;
      positions[base + 6] = cx;
      positions[base + 7] = cy;
      positions[base + 8] = cx + cell;
      positions[base + 9] = cy + cell;
      positions[base + 10] = cx;
      positions[base + 11] = cy + cell;
      final colorBase = i * 6;
      for (var k = 0; k < 6; k++) {
        vertexColors[colorBase + k] = colors[i % 3];
      }
    }
    final e = VerticesBatchElement(
      positions: positions,
      vertexColors: vertexColors,
      colors: Int32List.fromList(<int>[
        for (var i = 0; i < rows * 3; i++) colors[i % 3],
      ]),
      columns: 3,
      rows: rows,
      origin: Offset.zero,
      cellWidth: cell,
      cellHeight: cell,
      seriesIndex: 0,
      cellToDataIndex: Int32List.fromList(<int>[
        for (var i = 0; i < rows * 3; i++) i,
      ]),
      bounds: const Rect.fromLTWH(0, 0, 20, 20),
    );
    final image = await _renderToImage(e.paint);
    // Pixels on both sides of column boundaries (about 6.67 / 13.33) must both be a solid color of one of the two adjacent cells,
    // with no background-color (transparent) gaps.
    for (var y = 0; y < 20; y++) {
      for (final x in <int>[6, 7, 13, 14]) {
        final pixel = await _pixelAt(image, x, y);
        expect(pixel[3], 255, reason: 'seam at ($x, $y): $pixel');
      }
    }
  });
}

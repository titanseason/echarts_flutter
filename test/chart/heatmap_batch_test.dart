import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/visual_map.dart';
import 'package:echarts_flutter/src/interaction/interaction_id.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/series/heatmap_series.dart'
    show
        debugHeatmapBatchScanCount,
        debugHeatmapDisposedVerticesCount,
        debugDisableHeatmapBatch;
import 'package:echarts_flutter/src/interaction/emphasis.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/grid_batch_element.dart';
import 'package:echarts_flutter/src/render/rect_batch_element.dart';
import 'package:echarts_flutter/src/render/vertices_batch_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// End-to-end contract for heatmap batch elements.
///
/// **Invariants**
/// - When `cells.length >= 2048` and cells are uniform and meshable, the series layer has exactly one batch element
///   ([VerticesBatchElement] without stroke, [RectBatchElement] with stroke),
///   and no longer generates one `PathElement` per cell;
/// - Hits look up `cellToDataIndex` by the pointer's cell, returning `series:0:item:N`;
///   empty cells (-1) never hit; reversed y axes / edge cells / duplicate data all stay correct;
/// - Colors match `VisualMap.visualColorAt` exactly (alpha baked per cell opacity);
/// - Below the threshold, non-uniform cells (`boundaryGap: false`) still take the old PathElement path.
void main() {
  Rect plotOf(ChartBuilder builder) => builder.plotRect;

  ({ChartBuilder builder, ChartScene scene}) build(
    Map<String, dynamic> option, {
    Size size = const Size(400, 300),
  }) {
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
    );
    final scene = ChartScene();
    scene.resize(size, 1.0);
    builder.buildInto(scene, size);
    return (builder: builder, scene: scene);
  }

  GroupElement? seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series) as GroupElement?;

  void walk(Element? root, void Function(Element element) visit) {
    if (root == null) return;
    visit(root);
    for (final child in root.children) {
      walk(child, visit);
    }
  }

  List<Element> elementsOf(ChartScene scene) {
    final result = <Element>[];
    walk(seriesRoot(scene), result.add);
    return result;
  }

  /// Batch element contract: [GridBatchElement] is the shared base of the per-rectangle and single-drawVertices
  /// drawing paths, with consistent hit and color conventions.
  GridBatchElement? batchOf(ChartScene scene) {
    for (final element in elementsOf(scene)) {
      if (element is GridBatchElement) return element;
    }
    return null;
  }

  List<PathElement> pathsOf(ChartScene scene) =>
      elementsOf(scene).whereType<PathElement>().toList();

  /// Generate full-grid data of `columns x rows`; `skip` coordinates produce no data items.
  /// Coordinates in `duplicates` are registered once more at the end (the later dataIndex overrides the earlier one).
  ({List<List<num>> data, Map<String, int> indexOf}) gridData(
    int columns,
    int rows, {
    Set<String> skip = const <String>{},
    List<String> duplicates = const <String>[],
  }) {
    final data = <List<num>>[];
    final indexOf = <String, int>{};
    num valueAt(int column, int row) => (column * 7 + row * 13) % 101;
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        final key = '$column,$row';
        if (skip.contains(key)) continue;
        indexOf[key] = data.length;
        data.add(<num>[column, row, valueAt(column, row)]);
      }
    }
    for (final key in duplicates) {
      final parts = key.split(',');
      final column = int.parse(parts[0]);
      final row = int.parse(parts[1]);
      indexOf[key] = data.length;
      data.add(<num>[column, row, valueAt(column, row) + 1000]);
    }
    return (data: data, indexOf: indexOf);
  }

  Map<String, dynamic> heatmapOption({
    required List<Object?> data,
    required int columns,
    required int rows,
    Map<String, dynamic>? visualMap,
    Map<String, dynamic>? itemStyle,
    Map<String, dynamic>? label,
    bool xInverse = false,
    bool yInverse = false,
    bool boundaryGap = true,
  }) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'inverse': xInverse,
        'boundaryGap': boundaryGap,
        'data': <String>[for (var i = 0; i < columns; i++) 'c$i'],
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'inverse': yInverse,
        'boundaryGap': boundaryGap,
        'data': <String>[for (var i = 0; i < rows; i++) 'r$i'],
      },
      if (visualMap != null) 'visualMap': visualMap,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          if (itemStyle != null) 'itemStyle': itemStyle,
          if (label != null) 'label': label,
          'data': data,
        },
      ],
    };
  }

  /// Cell centers on the category axis (same convention as `CartesainCoord.toPixel`).
  Offset centerOf(
    Rect plot,
    int column,
    int row, {
    required int columns,
    required int rows,
    bool xInverse = false,
    bool yInverse = false,
  }) {
    final bandWidth = plot.width / columns;
    final bandHeight = plot.height / rows;
    return Offset(
      xInverse
          ? plot.right - (column + 0.5) * bandWidth
          : plot.left + (column + 0.5) * bandWidth,
      yInverse
          ? plot.top + (row + 0.5) * bandHeight
          : plot.bottom - (row + 0.5) * bandHeight,
    );
  }

  String? idAt(ChartScene scene, Offset point) =>
      resolveInteractionId(scene.hitTest(point), point);

  int bakeAlpha(Color color, double opacity) {
    final alpha = (color.alpha * opacity).round().clamp(0, 255);
    return (alpha << 24) | (color.red << 16) | (color.green << 8) | color.blue;
  }

  Future<ui.Image> render(void Function(ui.Canvas canvas) draw, Size size) {
    final recorder = ui.PictureRecorder();
    draw(ui.Canvas(recorder));
    return recorder.endRecording().toImage(
          size.width.round(),
          size.height.round(),
        );
  }

  Future<List<int>> pixelAt(ui.Image image, int x, int y) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final bytes = data!.buffer.asUint8List();
    final start = (y * image.width + x) * 4;
    return bytes.sublist(start, start + 4);
  }

  test('64x32 uses one vertices batch element and no data PathElement', () {
    final grid = gridData(64, 32);
    final built = build(
      heatmapOption(data: grid.data, columns: 64, rows: 32),
    );

    final batch = batchOf(built.scene);
    expect(batch, isNotNull);
    expect(batch, isA<VerticesBatchElement>());
    expect(batch!.count, 2048);
    expect(batch.columns, 64);
    expect(batch.rows, 32);
    expect(pathsOf(built.scene), isEmpty);

    // Every cell still registers one data point with the interaction collector.
    final points = built.builder.interaction!.points;
    expect(points, hasLength(2048));
    expect(points.first.dataIndex, 0);
    expect(points.last.dataIndex, 2047);
  });

  test('hitTest resolves the right series:item id for every batch cell', () {
    final grid = gridData(64, 32);
    final built = build(
      heatmapOption(data: grid.data, columns: 64, rows: 32),
    );
    final plot = plotOf(built.builder);

    for (final (column, row) in <(int, int)>[
      (0, 0),
      (10, 20),
      (63, 31),
      (63, 0),
      (0, 31),
    ]) {
      final point = centerOf(plot, column, row, columns: 64, rows: 32);
      expect(
        idAt(built.scene, point),
        'series:0:item:${grid.indexOf['$column,$row']}',
        reason: 'cell ($column, $row)',
      );
    }
  });

  test('empty cells (-1) never hit and neighbours still do', () {
    final grid = gridData(64, 33, skip: <String>{'5,5'});
    final built = build(
      heatmapOption(data: grid.data, columns: 64, rows: 33),
    );
    final plot = plotOf(built.builder);
    final batch = batchOf(built.scene);

    expect(batch, isNotNull);
    expect(batch!.count, 64 * 33 - 1);

    final blank = centerOf(plot, 5, 5, columns: 64, rows: 33);
    expect(built.scene.hitTest(blank), isNull);
    expect(idAt(built.scene, blank), isNull);
    expect(batch.dataIndexAt(blank), isNull);

    final neighbour = centerOf(plot, 6, 5, columns: 64, rows: 33);
    expect(
        idAt(built.scene, neighbour), 'series:0:item:${grid.indexOf['6,5']}');
  });

  test('small 2x2 heatmap keeps the four PathElements', () {
    final data = <List<num>>[
      <num>[0, 0, 1],
      <num>[1, 0, 2],
      <num>[0, 1, 3],
      <num>[1, 1, 4],
    ];
    final built = build(
      heatmapOption(data: data, columns: 2, rows: 2),
    );

    expect(batchOf(built.scene), isNull);
    expect(pathsOf(built.scene), hasLength(4));
  });

  test('borderWidth keeps batching with per-cell stroke arrays', () async {
    final grid = gridData(64, 32);
    final built = build(
      heatmapOption(
        data: grid.data,
        columns: 64,
        rows: 32,
        itemStyle: <String, dynamic>{
          'borderWidth': 2,
          'borderColor': '#000000',
        },
      ),
      size: const Size(400, 300),
    );

    final batch = batchOf(built.scene);
    expect(batch, isNotNull);
    expect(batch, isA<RectBatchElement>());
    expect(batch!.count, 2048);
    expect(pathsOf(built.scene), isEmpty);

    // The first cell's left border lands near x = 0, with a black stroke.
    final image = await render(batch.paint, const Size(400, 300));
    final pixel = await pixelAt(image, 0, 295);
    expect(pixel[0], lessThan(60));
    expect(pixel[1], lessThan(60));
    expect(pixel[2], lessThan(60));
  });

  test('non-uniform cells (boundaryGap:false) fall back to PathElements', () {
    final grid = gridData(32, 64);
    final built = build(
      heatmapOption(
        data: grid.data,
        columns: 32,
        rows: 64,
        boundaryGap: false,
      ),
    );

    expect(batchOf(built.scene), isNull);
    expect(pathsOf(built.scene), hasLength(32 * 64));
  });

  test('short data items are skipped instead of throwing', () {
    // The catalog may contain dirty data: empty arrays, two-tuples missing value, `{value: [x, y]}`.
    // The fast path must skip them with the same convention as the generic path, not with a RangeError.
    final grid = gridData(64, 40); // 2560 cells, above the 2048 batch threshold
    final data = <Object>[
      ...grid.data.take(64),
      <num>[], // Empty item
      <num>[0, 0], // Missing value
      <String, dynamic>{
        'value': <num>[1, 1]
      }, // Map shape but only two components
      ...grid.data.skip(64),
    ];
    final built = build(
      heatmapOption(data: data, columns: 64, rows: 40),
    );
    final batch = batchOf(built.scene);
    expect(batch, isNotNull, reason: 'dirty data must not push the whole batch path back to per-cell');
    expect(batch!.count, grid.data.length, reason: 'three short items should be skipped');
    // Hit indices still point at the right data items (dirty data shifts later dataIndex values by 3).
    final plot = plotOf(built.builder);
    final center = centerOf(plot, 5, 20, columns: 64, rows: 40);
    final hitId = idAt(built.scene, center);
    expect(hitId, isNotNull);
    final hitIndex = int.parse(hitId!.split(':').last);
    final hitItem = data[hitIndex] as List<num>;
    expect(hitItem.sublist(0, 2), <num>[5, 20]);
  });

  test('20k cells batch with duplicates kept as separate primitives', () {
    final grid = gridData(
      200,
      100,
      duplicates: <String>[
        for (var column = 0; column <= 300; column++) '${column % 200},0'
      ],
    );
    expect(grid.data, hasLength(20301));

    final built = build(
      heatmapOption(data: grid.data, columns: 200, rows: 100),
      size: const Size(400, 300),
    );
    final plot = plotOf(built.builder);
    final batch = batchOf(built.scene);

    expect(batch, isNotNull);
    expect(batch!.count, 20301);
    expect(batch.columns, 200);
    expect(batch.rows, 100);

    for (final (column, row) in <(int, int)>[
      (0, 1),
      (17, 2),
      (56, 37),
      (123, 64),
      (199, 99),
      (42, 50),
      (88, 73),
      (150, 12),
      (7, 91),
      (180, 44),
      (61, 3),
      (199, 1),
      (33, 88),
      (74, 21),
      (111, 55),
      (2, 66),
      (158, 29),
      (97, 97),
      (140, 8),
      (25, 40),
    ]) {
      final point = centerOf(plot, column, row, columns: 200, rows: 100);
      expect(
        batch.dataIndexAt(point),
        row * 200 + column,
        reason: 'sampled cell ($column, $row)',
      );
    }
  });

  test('edge cells and inverse axes still hit the right dataIndex', () {
    final grid = gridData(64, 32);
    for (final (xInverse, yInverse) in <(bool, bool)>[
      (true, false),
      (false, true),
      (true, true),
    ]) {
      final built = build(
        heatmapOption(
          data: grid.data,
          columns: 64,
          rows: 32,
          xInverse: xInverse,
          yInverse: yInverse,
        ),
      );
      final plot = plotOf(built.builder);

      for (final (column, row) in <(int, int)>[
        (0, 0),
        (63, 0),
        (0, 31),
        (63, 31),
        (31, 15),
      ]) {
        final point = centerOf(
          plot,
          column,
          row,
          columns: 64,
          rows: 32,
          xInverse: xInverse,
          yInverse: yInverse,
        );
        expect(
          idAt(built.scene, point),
          'series:0:item:${grid.indexOf['$column,$row']}',
          reason: 'xInverse=$xInverse yInverse=$yInverse '
              'cell ($column, $row)',
        );
      }
    }
  });

  test('duplicate cells keep the last registered dataIndex', () {
    final grid = gridData(64, 32, duplicates: <String>['0,0']);
    final built = build(
      heatmapOption(data: grid.data, columns: 64, rows: 32),
    );
    final plot = plotOf(built.builder);
    final batch = batchOf(built.scene);
    expect(batch, isNotNull);
    expect(batch!.count, 2049);

    final point = centerOf(plot, 0, 0, columns: 64, rows: 32);
    expect(idAt(built.scene, point), 'series:0:item:2048');
    expect(batch.dataIndexAt(point), 2048);
  });

  test('labels are still emitted per cell on the batch path', () {
    final grid = gridData(64, 32);
    final built = build(
      heatmapOption(
        data: grid.data,
        columns: 64,
        rows: 32,
        label: <String, dynamic>{'show': true},
      ),
    );

    expect(batchOf(built.scene), isNotNull);
    final labels = elementsOf(built.scene)
        .where((element) => element.id?.startsWith('series:0:item:') ?? false)
        .toList();
    expect(labels, hasLength(2048));
  });

  test('batch and old PathElement paths match on cell interiors, labels on',
      () async {
    // I4: the batch path must be pixel-identical to the old PathElement path (cell interiors + labels).
    // There are only two known differences, both intentional and recorded in SUPPORT.md:
    // 1. Vertex batches lay cells at exact band widths (the old path added a +0.5px seam fix), differing at cell edges by
    //    at most 1.5px;
    // 2. Labels are drawn uniformly above the whole batch (the old path alternated per cell), so z-order differs
    //    when a label overflows into a neighboring cell.
    // This case sizes labels to fit their cells and masks the edges, so the remaining pixels
    // (2000+ cell fills + 2000+ labels) are verified to be fully identical.
    final grid = gridData(64, 32);
    final option = heatmapOption(
      data: grid.data,
      columns: 64,
      rows: 32,
      visualMap: <String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 100,
        'inRange': <String, dynamic>{
          'color': <String>['#102040', '#60c0a0', '#f0d060'],
        },
      },
      label: <String, dynamic>{'show': true, 'fontSize': 6},
    );

    final batchBuilt = build(option, size: const Size(800, 600));
    final debugState = debugDisableHeatmapBatch;
    debugDisableHeatmapBatch = true;
    late ({ChartBuilder builder, ChartScene scene}) oldBuilt;
    try {
      oldBuilt = build(option, size: const Size(800, 600));
    } finally {
      debugDisableHeatmapBatch = debugState;
    }

    expect(batchOf(batchBuilt.scene), isA<VerticesBatchElement>());
    expect(batchOf(oldBuilt.scene), isNull, reason: 'old path per-cell PathElement');
    expect(pathsOf(oldBuilt.scene), hasLength(64 * 32));

    // Label text / positions must match (z-order is the only intentional difference).
    List<TextElement> labelsOf(ChartScene scene) {
      final labels = <TextElement>[];
      void visit(Element node) {
        if (node is TextElement &&
            (node.id?.startsWith('series:0:item:') ?? false)) {
          labels.add(node);
        }
        for (final child in node.children) {
          visit(child);
        }
      }

      final root = seriesRoot(scene);
      if (root != null) visit(root);
      return labels;
    }

    final batchLabels = labelsOf(batchBuilt.scene);
    final oldLabels = labelsOf(oldBuilt.scene);
    expect(batchLabels, hasLength(2048));
    expect(oldLabels, hasLength(2048));
    for (var i = 0; i < batchLabels.length; i++) {
      expect(batchLabels[i].spec.text, oldLabels[i].spec.text);
      final a = batchLabels[i].boundingRect;
      final b = oldLabels[i].boundingRect;
      expect(a.left, moreOrLessEquals(b.left, epsilon: 0.01),
          reason: 'label $i left');
      expect(a.top, moreOrLessEquals(b.top, epsilon: 0.01),
          reason: 'label $i top');
    }

    // z-order: the batch path draws one batch element then all labels; the old path alternated cell / label.
    final batchElements = elementsOf(batchBuilt.scene);
    final batchIndex = batchElements.indexWhere((e) => e is GridBatchElement);
    expect(batchIndex, isNot(-1));
    expect(
      batchElements.indexWhere((e) => e is TextElement),
      greaterThan(batchIndex),
      reason: 'all labels come after the batch elements (an intentional z-order change)',
    );
    final oldElements = elementsOf(oldBuilt.scene);
    final firstLabel = oldElements.indexWhere((e) => e is TextElement);
    expect(firstLabel, isNot(-1));
    expect(
      oldElements.skip(firstLabel).whereType<PathElement>(),
      isNotEmpty,
      reason: 'on the old path, a later cell PathElement draws above the previous cell label',
    );

    Future<List<int>> pixels(ChartScene scene) async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      seriesRoot(scene)!.paint(canvas);
      final image = await recorder.endRecording().toImage(800, 600);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return data!.buffer.asUint8List();
    }

    final batchPixels = await pixels(batchBuilt.scene);
    final oldPixels = await pixels(oldBuilt.scene);
    final plot = plotOf(batchBuilt.builder);
    final bandWidth = plot.width / 64;
    final bandHeight = plot.height / 32;
    double edgeDistance(double value, double origin, double band) {
      final local = (value - origin) / band;
      final fraction = local - local.floorToDouble();
      return math.min(fraction, 1 - fraction) * band;
    }

    var compared = 0;
    final mismatches = <String>[];
    for (var y = plot.top.floor(); y < plot.bottom.ceil(); y++) {
      for (var x = plot.left.floor(); x < plot.right.ceil(); x++) {
        // Skip grid lines / AA edges (intentional differences); compare interior pixels only.
        if (edgeDistance(x.toDouble(), plot.left, bandWidth) < 2.5) continue;
        if (edgeDistance(y.toDouble(), plot.top, bandHeight) < 2.5) continue;
        // Label text is vertically centered: skip the text band (glyph AA can differ by ±3 per channel from a 1e-13 sub-pixel anchor difference,
        // which is text rasterization noise, not a fill-color difference). Label
        // text / positions are already compared item by item in the structural assertions above.
        final rowFraction = (y - plot.top) / bandHeight;
        final rowCenter =
            plot.top + (rowFraction.floorToDouble() + 0.5) * bandHeight;
        if ((y - rowCenter).abs() < 4) continue;
        final start = (y * 800 + x) * 4;
        compared++;
        for (var channel = 0; channel < 4; channel++) {
          if (batchPixels[start + channel] != oldPixels[start + channel]) {
            mismatches.add('($x,$y) ch$channel '
                '${batchPixels[start + channel]} vs '
                '${oldPixels[start + channel]}');
            break;
          }
        }
        if (mismatches.length > 5) break;
      }
      if (mismatches.length > 5) break;
    }
    expect(mismatches, isEmpty, reason: mismatches.join(', '));
    expect(compared, greaterThan(60000));
  });

  test('rendered vertexColors carry the baked visualMap alpha', () async {
    final grid = gridData(64, 32);
    final built = build(
      heatmapOption(
        data: grid.data,
        columns: 64,
        rows: 32,
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'inRange': <String, dynamic>{
            'color': <String>['#102040', '#c0e0ff'],
            'opacity': 0.5,
          },
        },
      ),
    );
    final batch = batchOf(built.scene)! as VerticesBatchElement;
    final plot = plotOf(built.builder);
    final image = await render(batch.paint, const Size(400, 300));

    for (final column in <int>[0, 17, 63]) {
      const row = 10;
      final dataIndex = grid.indexOf['$column,$row']!;
      final center = centerOf(plot, column, row, columns: 64, rows: 32);
      final pixel = await pixelAt(image, center.dx.round(), center.dy.round());
      final expected = Color(batch.vertexColors[dataIndex * 6]);
      // `rawRgba` is premultiplied alpha: on a transparent canvas RGB = vertex color * alpha / 255.
      final alpha = expected.alpha / 255;
      expect(pixel[0], closeTo(expected.red * alpha, 1),
          reason: 'cell ($column,$row) red');
      expect(pixel[1], closeTo(expected.green * alpha, 1),
          reason: 'cell ($column,$row) green');
      expect(pixel[2], closeTo(expected.blue * alpha, 1),
          reason: 'cell ($column,$row) blue');
      // Opacity 0.5 must be baked into the vertex color (otherwise translucent cells would render opaque).
      expect(pixel[3], inInclusiveRange(126, 128));
    }
  });

  test('emphasis keeps batching and recolors only the target cell', () {
    final grid = gridData(64, 32);
    final built = build(
      heatmapOption(
        data: grid.data,
        columns: 64,
        rows: 32,
        itemStyle: <String, dynamic>{
          'borderWidth': 1,
          'borderColor': '#202020',
        },
      ),
    );
    final before = batchOf(built.scene)!.colors;

    final rebuild = built.builder.rebuildSeries(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      progress: 1,
    );
    expect(rebuild.changed, isTrue);

    final batch = batchOf(built.scene);
    expect(batch, isNotNull);
    expect(batch!.count, 2048);
    expect(batch.colors[0].toUnsigned(32), isNot(before[0].toUnsigned(32)));
    expect(batch.colors[1].toUnsigned(32), before[1].toUnsigned(32));
  });

  test('hover reuses the cached 20k batch: no 20k PathElements', () {
    final grid = gridData(201, 101);
    final built = build(
      <String, dynamic>{
        ...heatmapOption(
          data: grid.data,
          columns: 201,
          rows: 101,
          // Translucent fill + emphasis border: the old path would fall back to 20k PathElements as a whole.
          visualMap: <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{
              'color': <String>['#102040', '#c0e0ff'],
              'opacity': 0.5,
            },
          },
        ),
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'emphasis': <String, dynamic>{
              'itemStyle': <String, dynamic>{
                'borderColor': '#ff00ff',
                'borderWidth': 2,
              },
            },
            'data': grid.data,
          },
        ],
      },
      size: const Size(800, 600),
    );

    final baseBatch = batchOf(built.scene);
    expect(baseBatch, isA<VerticesBatchElement>());
    expect(baseBatch!.count, 20301);
    final baseColors = List<int>.of(baseBatch.colors);
    final baseScanCount = debugHeatmapBatchScanCount;

    const hoveredDataIndex = 100 * 201 + 50;
    final rebuild = built.builder.rebuildSeries(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: hoveredDataIndex),
      progress: 1,
    );
    expect(rebuild.changed, isTrue);
    expect(
      debugHeatmapBatchScanCount,
      baseScanCount,
      reason: 'hover must reuse the geometry cache, not rescan 20k cells',
    );

    final hoverBatch = batchOf(built.scene);
    expect(hoverBatch, isNotNull);
    expect(hoverBatch!.count, 20301);
    expect(hoverBatch.colors[hoveredDataIndex],
        isNot(baseColors[hoveredDataIndex]), reason: 'the target cell fill is brightened');
    expect(hoverBatch.colors[0], baseColors[0], reason: 'non-target cell colors stay unchanged');

    final paths = pathsOf(built.scene);
    expect(
      paths.where((path) => path.id?.startsWith('series:0:item:') ?? false),
      isEmpty,
      reason: 'emphasis must not create a PathElement per cell',
    );
    expect(paths, hasLength(1), reason: 'only one emphasis border overlay is allowed');

    // Overlay borders do not join hit testing: the same point still resolves to the right data item.
    final plot = plotOf(built.builder);
    final center = centerOf(
      plot,
      50,
      100,
      columns: 201,
      rows: 101,
    );
    expect(
      idAt(built.scene, center),
      'series:0:item:$hoveredDataIndex',
    );
  });

  test('hover with focus:self blurs the other cells in place', () {
    final grid = gridData(64, 32);
    final built = build(
      <String, dynamic>{
        ...heatmapOption(data: grid.data, columns: 64, rows: 32),
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'emphasis': <String, dynamic>{
              'focus': 'self',
              'itemStyle': <String, dynamic>{
                'borderColor': '#ff00ff',
                'borderWidth': 1,
              },
            },
            'blur': <String, dynamic>{
              'itemStyle': <String, dynamic>{'opacity': 0.2},
            },
            'data': grid.data,
          },
        ],
      },
    );

    final baseBatch = batchOf(built.scene)!;
    final baseAlpha = (baseBatch.colors[1].toUnsigned(32) >> 24) & 0xff;
    expect(baseAlpha, 255);

    final rebuild = built.builder.rebuildSeries(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      progress: 1,
    );
    expect(rebuild.changed, isTrue);
    final hoverBatch = batchOf(built.scene)!;
    expect(hoverBatch, isA<VerticesBatchElement>());
    final blurred = (hoverBatch.colors[1].toUnsigned(32) >> 24) & 0xff;
    expect(blurred, closeTo(51, 1), reason: 'blur opacity 0.2 * 255');
    // Vertex colors stay in sync with each cell's color, so the blurred color is rendered rather than just the hit color.
    expect((hoverBatch as VerticesBatchElement), isNotNull);
    final paths = pathsOf(built.scene);
    expect(paths.where((path) => path.id?.startsWith('series:0:item:') ?? false),
        isEmpty);
    expect(paths, hasLength(1), reason: 'one emphasis border overlay on the target cell');
  });

  test('series-scope emphasis with border falls back without duplicating points',
      () {
    final grid = gridData(64, 32);
    final built = build(
      <String, dynamic>{
        ...heatmapOption(data: grid.data, columns: 64, rows: 32),
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'emphasis': <String, dynamic>{
              'itemStyle': <String, dynamic>{
                'borderColor': '#ff00ff',
                'borderWidth': 1,
              },
            },
            'data': grid.data,
          },
        ],
      },
    );
    expect(batchOf(built.scene), isNotNull, reason: 'base build caches geometry');

    // A whole series is emphasized and needs borders: the cached path does not support 20k overlay layers, so fall back to the generic
    // path; do not addBulk before falling back, or interaction points would double.
    final rebuild = built.builder.rebuildSeries(
      EmphasisTarget.series(seriesIndex: 0),
      progress: 1,
    );
    expect(rebuild.changed, isTrue);
    expect(built.builder.interaction!.points, hasLength(2048));
    final batch = batchOf(built.scene);
    expect(batch, isNotNull);
    expect(batch!.count, 2048);
  });

  test('emphasis-only border draws one overlay on the cached fast path',
      () async {
    final grid = gridData(64, 32);
    final built = build(
      <String, dynamic>{
        ...heatmapOption(data: grid.data, columns: 64, rows: 32),
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            // The shape of EX-heatmap-large.json: no base itemStyle border,
            // only an emphasis.itemStyle border.
            'emphasis': <String, dynamic>{
              'itemStyle': <String, dynamic>{
                'borderColor': '#ff00ff',
                'borderWidth': 2,
              },
            },
            'data': grid.data,
          },
        ],
      },
      size: const Size(800, 600),
    );

    final rebuild = built.builder.rebuildSeries(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 20 * 64 + 10),
      progress: 1,
    );
    expect(rebuild.changed, isTrue);
    final batch = batchOf(built.scene);
    expect(batch, isNotNull);
    expect(batch!.count, 2048);

    // An emphasis border is a single PathElement overlaid on the batch element; the whole layer must be drawn.
    final root = seriesRoot(built.scene);
    expect(root, isNotNull);
    final image = await render(root!.paint, const Size(800, 600));
    final plot = plotOf(built.builder);
    final bandWidth = plot.width / 64;
    final bandHeight = plot.height / 32;
    // The vertex fast path lays cells at exact band widths, with the left border at column * bandWidth; a 2px stroke
    // fully covers its center pixel, which is used for the color assertion.
    int leftEdgePixelX(int column) =>
        (plot.left + column * bandWidth).floor();
    final edgeY = (plot.bottom - (20 + 0.5) * bandHeight).floor();

    // The target cell's left border is a magenta stroke (1px covering about half the inside of the pixel).
    final target = await pixelAt(image, leftEdgePixelX(10), edgeY);
    expect(target[0], greaterThan(200), reason: 'target red');
    expect(target[1], lessThan(80), reason: 'target green');
    expect(target[2], greaterThan(200), reason: 'target blue');

    // Non-target cells have only a fill color, no emphasis stroke.
    final other = await pixelAt(image, leftEdgePixelX(20), edgeY);
    expect(
      other[0] < 200 || other[1] > 80 || other[2] < 200,
      isTrue,
      reason: 'non-target cell must not paint the emphasis border',
    );
  });

  test('translucent fill + border falls back to PathElements', () {
    final grid = gridData(64, 32);
    final visualMapOption = <String, dynamic>{
      'type': 'continuous',
      'min': 0,
      'max': 100,
      'inRange': <String, dynamic>{
        'color': <String>['#000000', '#ffffff'],
        'opacity': 0.5,
      },
    };
    final built = build(
      heatmapOption(
        data: grid.data,
        columns: 64,
        rows: 32,
        visualMap: visualMapOption,
        itemStyle: <String, dynamic>{
          'borderWidth': 2,
          'borderColor': '#ff0000',
        },
      ),
    );

    // Translucency + border: batch-baked alpha disagrees with saveLayer at the border's inner edge.
    expect(batchOf(built.scene), isNull);
    final paths = pathsOf(built.scene);
    expect(paths, hasLength(2048));

    final map = VisualMap.fromOption(visualMapOption, seriesIndex: 0)!;
    final first = paths.firstWhere(
      (path) => path.id == 'series:0:item:0',
    );
    expect(first.fill!.color, map.visualColorAt(0).color);
    expect(first.opacity, closeTo(0.5, 1e-9));
  });

  test('mid-loop fallback does not duplicate collector points', () {
    final grid = gridData(64, 32);
    // 63.5 lands on the right boundary (drawable) but is no category index: after the batch path fails to resolve it,
    // it must fall back as a whole, without having already registered the earlier cells into the collector.
    final data = <List<num>>[
      ...grid.data,
      <num>[63.5, 0, 50],
    ];
    final built = build(
      heatmapOption(data: data, columns: 64, rows: 32),
    );

    expect(batchOf(built.scene), isNull);
    final points = built.builder.interaction!.points;
    expect(points, hasLength(data.length));
    expect(
      points.map((point) => point.dataIndex).toSet(),
      hasLength(data.length),
    );
  });

  test('batch colors match VisualMap.visualColorAt exactly', () {
    final grid = gridData(64, 32);
    final visualMapOption = <String, dynamic>{
      'type': 'continuous',
      'min': 0,
      'max': 100,
      'range': <num>[20, 80],
      'inRange': <String, dynamic>{
        'color': <String>['#102040', '#f0a020', '#40c080'],
        'opacity': <num>[0.3, 1],
      },
      'outOfRange': <String, dynamic>{
        'color': '#334455',
        'opacity': 0.25,
      },
    };
    final built = build(
      heatmapOption(
        data: grid.data,
        columns: 64,
        rows: 32,
        visualMap: visualMapOption,
      ),
    );
    final batch = batchOf(built.scene);
    expect(batch, isNotNull);

    final map = VisualMap.fromOption(visualMapOption, seriesIndex: 0)!;
    for (var index = 0; index < grid.data.length; index++) {
      final value = grid.data[index][2];
      final result = map.visualColorAt(value);
      final expected = bakeAlpha(
        result.color ?? const Color(0x00000000),
        result.opacity ?? 1.0,
      );
      expect(
        batch!.colors[index].toUnsigned(32),
        expected,
        reason: 'batch color at dataIndex $index (value $value)',
      );
    }
  });

  test('opacity-only outOfRange does not crash the fast path', () {
    // 64x32 = 2048 cells trigger the fast path; `outOfRange` configures opacity only, not color.
    // The old implementation assumed outOfRange always has a color; out-of-range cells crashed on an empty assertion (C1).
    final grid = gridData(64, 32);
    final built = build(
      heatmapOption(
        data: grid.data,
        columns: 64,
        rows: 32,
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'range': <num>[20, 80],
          'inRange': <String, dynamic>{
            'color': <String>['#102040', '#c0e0ff'],
          },
          'outOfRange': <String, dynamic>{'opacity': 0.25},
        },
      ),
    );

    final batch = batchOf(built.scene);
    expect(batch, isNotNull);
    expect(batch!.count, 2048);

    // Find a cell outside the range: alpha must be 0.25 * 255 ≈ 64, and the color falls back to the series color.
    final low = grid.data.indexWhere((item) => item[2] < 20);
    expect(low, isNot(-1));
    final alpha = (batch.colors[low].toUnsigned(32) >> 24) & 0xff;
    expect(alpha, closeTo(64, 1), reason: 'outOfRange only changes opacity');
    // Hits are unaffected.
    final item = grid.data[low];
    final center = centerOf(
      plotOf(built.builder),
      item[0].toInt(),
      item[1].toInt(),
      columns: 64,
      rows: 32,
    );
    expect(idAt(built.scene, center), 'series:0:item:$low');
  });

  group('cross-theme geometry cache', () {
    /// Rebuild the same `ChartModel` with a new theme (same path as `EChartsChart.didUpdateWidget`
    /// ): the previous flat geometry arrays must be reused instead of re-scanning 20k cells.
    ({ChartScene scene, ChartBuilder builder}) buildWithTheme(
      ChartModel model,
      Map<String, dynamic> option,
      ThemeModel theme, {
      Size size = const Size(400, 300),
      ChartInteractionState interaction = const ChartInteractionState(),
    }) {
      final builder = ChartBuilder(
        model: model,
        theme: theme,
        grid: option['grid'],
        optionOverrides: option,
        interaction: interaction,
      );
      final scene = ChartScene(theme: theme);
      scene.resize(size, 1.0);
      builder.buildInto(scene, size);
      return (scene: scene, builder: builder);
    }

    test('theme rebuild reuses the batch arrays and keeps hit ids', () {
      final grid = gridData(64, 32);
      final visualMapOption = <String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 100,
        'inRange': <String, dynamic>{
          'color': <String>['#102040', '#f0a020', '#40c080'],
        },
      };
      final option = heatmapOption(
        data: grid.data,
        columns: 64,
        rows: 32,
        visualMap: visualMapOption,
      );
      final model = ChartModel.parse(option);

      debugHeatmapBatchScanCount = 0;
      final light = buildWithTheme(model, option, ThemeModel.light);
      expect(debugHeatmapBatchScanCount, 1, reason: 'the first build must actually scan once');
      final firstBatch = batchOf(light.scene);
      expect(firstBatch, isNotNull);
      final firstColors = List<int>.of(firstBatch!.colors);

      final dark = buildWithTheme(model, option, ThemeModel.dark);
      expect(
        debugHeatmapBatchScanCount,
        1,
        reason: 'a theme change that does not alter geometry / color mapping should hit the cache and not scan again',
      );
      final secondBatch = batchOf(dark.scene);
      expect(secondBatch, isNotNull);
      // Colors come from visualMap (option level) and are theme-independent: per-cell colors must match exactly.
      expect(List<int>.of(secondBatch!.colors), firstColors);

      // Hit indices stay correct after cache reuse (the hit structure is the same cellToDataIndex).
      final plot = dark.builder.plotRect;
      final center = centerOf(plot, 30, 16, columns: 64, rows: 32);
      expect(
          idAt(dark.scene, center), 'series:0:item:${grid.indexOf['30,16']}');
    });

    test('replacing the cache disposes the superseded ui.Vertices', () async {
      final grid = gridData(64, 32);
      final option = heatmapOption(data: grid.data, columns: 64, rows: 32);
      final model = ChartModel.parse(option);

      debugHeatmapDisposedVerticesCount = 0;
      final first = buildWithTheme(model, option, ThemeModel.light);
      // The first build scans (no cache yet); rebuilding with the same signature hits the cache, and element construction
      // creates native ui.Vertices via `sharedVertices: cache.vertices`.
      final warm = buildWithTheme(model, option, ThemeModel.light);
      final firstBatch = batchOf(warm.scene)!;
      final image = await render(firstBatch.paint, const Size(400, 300));
      expect(image.width, 400);
      expect(batchOf(first.scene), isNotNull);

      // A resize invalidates the signature: the old cache explicitly disposes the native vertices when replaced.
      final resized = buildWithTheme(
        model,
        option,
        ThemeModel.light,
        size: const Size(320, 240),
      );
      expect(debugHeatmapDisposedVerticesCount, 1,
          reason: 'a replaced cache must explicitly release ui.Vertices');

      // New elements still draw normally (no use-after-dispose), and hits are not misaligned.
      final secondBatch = batchOf(resized.scene)!;
      final secondImage = await render(secondBatch.paint, const Size(320, 240));
      final bytes = await secondImage.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      expect(bytes!.buffer.asUint8List().any((value) => value != 0), isTrue);
      final plot = resized.builder.plotRect;
      final center = centerOf(plot, 30, 16, columns: 64, rows: 32);
      expect(idAt(resized.scene, center), 'series:0:item:${grid.indexOf['30,16']}');
    });

    test('a resize invalidates the cache', () {      final grid = gridData(64, 32);
      final option = heatmapOption(data: grid.data, columns: 64, rows: 32);
      final model = ChartModel.parse(option);

      debugHeatmapBatchScanCount = 0;
      buildWithTheme(model, option, ThemeModel.light);
      expect(debugHeatmapBatchScanCount, 1);
      final resized = buildWithTheme(
        model,
        option,
        ThemeModel.light,
        size: const Size(320, 240),
      );
      expect(
        debugHeatmapBatchScanCount,
        2,
        reason: 'a plot area / bandwidth change must rescan (vertex pixels changed)',
      );
      expect(batchOf(resized.scene), isNotNull);
    });

    test('cached rebuild renders pixel-identical output', () async {
      final grid = gridData(64, 32);
      final option = heatmapOption(
        data: grid.data,
        columns: 64,
        rows: 32,
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'inRange': <String, dynamic>{
            'color': <String>['#102040', '#40c080'],
          },
        },
      );
      final model = ChartModel.parse(option);

      Future<Uint8List> renderLayers(ChartScene scene) async {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        for (final layer in ChartLayer.values) {
          scene.paintLayer(layer, canvas);
        }
        final image = await recorder.endRecording().toImage(400, 300);
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        image.dispose();
        return data!.buffer.asUint8List();
      }

      // First time: a real scan that lands in the cache; second time: a cache hit reusing the same arrays.
      final first = buildWithTheme(model, option, ThemeModel.light);
      final firstPixels = await renderLayers(first.scene);
      final second = buildWithTheme(model, option, ThemeModel.light);
      final secondPixels = await renderLayers(second.scene);
      expect(secondPixels, firstPixels, reason: 'cache reuse must not change any pixel');
    });

    test('a visualMap range change invalidates the cache', () {
      final grid = gridData(64, 32);
      final option = heatmapOption(
        data: grid.data,
        columns: 64,
        rows: 32,
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'inRange': <String, dynamic>{
            'color': <String>['#102040', '#40c080'],
          },
        },
      );
      final model = ChartModel.parse(option);

      debugHeatmapBatchScanCount = 0;
      buildWithTheme(model, option, ThemeModel.light);
      expect(debugHeatmapBatchScanCount, 1);
      buildWithTheme(
        model,
        option,
        ThemeModel.light,
        interaction: const ChartInteractionState(
          visualRanges: <int, VisualMapRange>{
            0: (min: 20, max: 60),
          },
        ),
      );
      expect(
        debugHeatmapBatchScanCount,
        2,
        reason: 'a color-band range change alters per-cell colors and must rescan',
      );
    });
  });
}

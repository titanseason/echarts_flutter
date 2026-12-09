import 'dart:typed_data';

import 'package:echarts_flutter/src/chart/chart_model.dart' show SeriesModel;
import 'package:echarts_flutter/src/interaction/interaction_model.dart';
import 'package:flutter/painting.dart' show Color, Offset, Rect;
import 'package:flutter_test/flutter_test.dart';

/// Batch-registered points must be exactly equivalent to point-by-point registration: order, values, colors, hit indices.
BulkPoints _bulk({
  int count = 4,
  int seriesIndex = 0,
  String seriesType = 'heatmap',
  String seriesName = 'Gaussian',
  bool withNames = false,
  int dataIndexOffset = 0,
}) {
  final indices = Int32List(count);
  final pixels = Float32List(count * 2);
  final colors = Int32List(count);
  final values = Float64List(count);
  for (var i = 0; i < count; i++) {
    indices[i] = dataIndexOffset + i;
    pixels[i * 2] = 10.0 + i;
    pixels[i * 2 + 1] = 20.0 + i * 2;
    colors[i] = 0xFF000000 | (i * 0x010203);
    values[i] = i * 0.25;
  }
  return BulkPoints(
    seriesIndex: seriesIndex,
    seriesType: seriesType,
    seriesName: seriesName,
    dataIndices: indices,
    pixels: pixels,
    colors: colors,
    values: values,
    dataNames:
        withNames ? <String>[for (var i = 0; i < count; i++) 'n$i'] : null,
  );
}

void main() {
  test('addBulk materializes in registration order with exact values', () {
    final collector = InteractionCollector()
      ..add(const SeriesPoint(
        seriesIndex: 0,
        dataIndex: 99,
        seriesType: 'heatmap',
        seriesName: 'first',
        dataName: '',
        value: -1,
        pixel: Offset(1, 2),
        color: Color(0xFF112233),
      ))
      ..addBulk(_bulk(count: 4, withNames: true));

    expect(collector.length, 5);
    final points = collector.points;
    expect(points, hasLength(5));
    expect(points.first.dataIndex, 99);

    for (var i = 0; i < 4; i++) {
      final point = points[i + 1];
      expect(point.seriesIndex, 0);
      expect(point.seriesType, 'heatmap');
      expect(point.seriesName, 'Gaussian');
      expect(point.dataIndex, i);
      expect(point.dataName, 'n$i');
      expect(point.value, closeTo(i * 0.25, 1e-12));
      expect(point.pixel, Offset(10.0 + i, 20.0 + i * 2));
      expect(point.color, Color(0xFF000000 | (i * 0x010203)));
    }
  });

  test('bulk points materialize lazily and match pointAt', () {
    final bulk = _bulk(count: 3);
    final collector = InteractionCollector()..addBulk(bulk);
    // No SeriesPoint is built before points are read.
    expect(collector.length, 3);
    expect(bulk.pointAt(2).dataIndex, 2);
    expect(() => bulk.pointAt(3), throwsRangeError);
    expect(collector.points, hasLength(3));
  });

  test('InteractionModel.fromCollector defers the item index for big sets', () {
    final bulk = _bulk(count: 5000);
    final collector = InteractionCollector()..addBulk(bulk);
    final model = InteractionModel.fromCollector(
      collector: collector,
      cartesian: null,
      plotRect: Rect.zero,
      chartRect: Rect.zero,
      series: const <SeriesModel>[],
    );
    // Large point sets build no index at construction time and do not materialize SeriesPoints at construction time either.
    expect(model.hasItemIndex, isFalse);
    expect(model.points, hasLength(5000));
    expect(model.itemAt(0, 4999)?.pixel, const Offset(5009, 10018));
  });

  test('add / addBulk / add interleaving keeps registration order', () {
    // With mixed registration (e.g. multiple series: a small series point-by-point, a large one in batch, then another small one),
    // the materialized order must match the call order — tooltip hits at the same position are "first registered wins".
    SeriesPoint point(int dataIndex) => SeriesPoint(
          seriesIndex: 0,
          dataIndex: dataIndex,
          seriesType: 'heatmap',
          seriesName: 's',
          dataName: '',
          value: dataIndex,
          pixel: Offset(dataIndex.toDouble(), dataIndex.toDouble()),
          color: const Color(0xFF112233),
        );

    final collector = InteractionCollector()
      ..add(point(0))
      ..addBulk(_bulk(count: 2, dataIndexOffset: 100))
      ..add(point(2))
      ..addBulk(_bulk(count: 2, dataIndexOffset: 200))
      ..add(point(3));

    expect(collector.length, 7);
    final indices = collector.points.map((p) => p.dataIndex).toList();
    expect(indices, <int>[0, 100, 101, 2, 200, 201, 3]);

    // Registering after materialization must also keep order (the cache must be invalidated).
    collector.add(point(4));
    expect(collector.length, 8);
    expect(collector.points.last.dataIndex, 4);
    expect(
      collector.points.map((p) => p.dataIndex).toList(),
      <int>[0, 100, 101, 2, 200, 201, 3, 4],
    );
  });

  test('InteractionModel.fromCollector builds the index eagerly for small sets',
      () {
    final collector = InteractionCollector()..addBulk(_bulk(count: 3));
    final model = InteractionModel.fromCollector(
      collector: collector,
      cartesian: null,
      plotRect: Rect.zero,
      chartRect: Rect.zero,
      series: const <SeriesModel>[],
    );
    expect(model.hasItemIndex, isTrue);
    expect(model.itemAt(0, 1)?.dataName, '');
    expect(model.itemAt(0, 42), isNull);
  });
}

import 'dart:typed_data' show Float32List, Int32List;

import 'package:echarts_flutter/src/interaction/interaction_id.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/rect_batch_element.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

PathElement _leaf({String? id}) => PathElement(
      id: id,
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
      fill: Paint(),
    );

/// 2×1 grid: cell 0 -> dataIndex 3, cell 1 -> dataIndex 7.
RectBatchElement _batch({int seriesIndex = 2}) => RectBatchElement(
      rects: Float32List.fromList(<double>[
        0, 0, 10, 10, //
        10, 0, 10, 10,
      ]),
      colors: Int32List.fromList(<int>[0xFF0000FF, 0xFFFF0000]),
      columns: 2,
      rows: 1,
      origin: Offset.zero,
      cellWidth: 10,
      cellHeight: 10,
      seriesIndex: seriesIndex,
      cellToDataIndex: Int32List.fromList(<int>[3, 7]),
    );

void main() {
  group('nearestInteractionId', () {
    test('null element → null', () {
      expect(nearestInteractionId(null), isNull);
    });

    test('uses the element own id first', () {
      final leaf = _leaf(id: 'series:0:item:1');
      final group = GroupElement(id: 'legend:0')..add(leaf);

      expect(leaf.parent, same(group));
      expect(nearestInteractionId(leaf), 'series:0:item:1');
    });

    test('falls back to the nearest ancestor id', () {
      final group = GroupElement(id: 'legend:0');
      final leaf = _leaf();
      group.add(leaf);

      expect(nearestInteractionId(leaf), 'legend:0');
    });

    test('skips empty ids on the way up', () {
      final grand = GroupElement(id: 'legend:0');
      final parent = GroupElement(id: '');
      final leaf = _leaf();
      grand.add(parent);
      parent.add(leaf);

      expect(nearestInteractionId(leaf), 'legend:0');
    });

    test('no id anywhere → null', () {
      final parent = GroupElement();
      final leaf = _leaf();
      parent.add(leaf);

      expect(nearestInteractionId(leaf), isNull);
    });
  });

  group('resolveInteractionId', () {
    test('null element → null', () {
      expect(resolveInteractionId(null, Offset.zero), isNull);
    });

    test('plain element keeps its own id regardless of position', () {
      final leaf = _leaf(id: 'series:0:item:1');
      expect(resolveInteractionId(leaf, const Offset(5, 5)),
          'series:0:item:1');
      expect(resolveInteractionId(leaf, const Offset(500, 500)),
          'series:0:item:1');
    });

    test('resolves batch item id through nested group transforms', () {
      // Three GroupElement layers: (10, 20) / (5, 5) / identity, with bulk primitives in the inner layer.
      final outer = GroupElement()
        ..transform = Matrix4.translationValues(10, 20, 0);
      final middle = GroupElement()
        ..transform = Matrix4.translationValues(5, 5, 0);
      final inner = GroupElement();
      final batch = _batch();
      outer.add(middle);
      middle.add(inner);
      inner.add(batch);

      // Cell centers are at bulk-primitive local coordinates (5, 5) / (15, 5), plus a (15, 25) translation.
      expect(
        resolveInteractionId(batch, const Offset(20, 30)),
        'series:2:item:3',
      );
      expect(
        resolveInteractionId(batch, const Offset(30, 30)),
        'series:2:item:7',
      );
      // Outside the grid: bulk primitives have no hit, and the parent chain has no id either.
      expect(resolveInteractionId(batch, const Offset(200, 200)), isNull);
    });

    test('inverts scale when accumulating ancestor transforms', () {
      final outer = GroupElement()
        ..transform = Matrix4.translationValues(10, 20, 0);
      final middle = GroupElement()..transform = Matrix4.diagonal3Values(2, 2, 1);
      final batch = _batch();
      outer.add(middle);
      middle.add(batch);

      // Local (5, 5) -> scale (10, 10) -> translate (20, 30).
      expect(
        resolveInteractionId(batch, const Offset(20, 30)),
        'series:2:item:3',
      );
    });

    test('falls back to ancestor ids and skips empty ones', () {
      final outer = GroupElement(id: 'heatmap:0');
      final middle = GroupElement(id: '')..transform = Matrix4.translationValues(5, 5, 0);
      final batch = _batch();
      outer.add(middle);
      middle.add(batch);

      expect(
        resolveInteractionId(batch, const Offset(10, 10)),
        'series:2:item:3',
      );
      expect(resolveInteractionId(batch, const Offset(200, 200)), 'heatmap:0');
    });

    test('an empty id at the hit element falls back to ancestors', () {
      final group = GroupElement(id: 'legend:0');
      final leaf = _leaf(id: '');
      group.add(leaf);

      expect(resolveInteractionId(leaf, const Offset(5, 5)), 'legend:0');
    });

    test('near-singular inverse never throws, falls back to ancestors', () {
      // A 1e-300 scale: the inverse matrix is not invertible in double, or it blows scene points up to Infinity.
      // No path may let floor() / grid back-computation throw; ancestor ids must still resolve.
      final outer = GroupElement(id: 'heatmap:0');
      final batch = _batch()
        ..transform = Matrix4.diagonal3Values(1e-300, 1e-300, 1);
      outer.add(batch);

      expect(
        resolveInteractionId(batch, const Offset(1e20, 1e20)),
        'heatmap:0',
      );
      expect(
        resolveInteractionId(batch, const Offset(double.infinity, 0)),
        'heatmap:0',
      );
    });
  });

  group('interaction id formatting', () {
    test('seriesItemId', () {
      expect(seriesItemId(0, 0), 'series:0:item:0');
      expect(seriesItemId(2, 15), 'series:2:item:15');
    });

    test('seriesId', () {
      expect(seriesId(0), 'series:0');
      expect(seriesId(7), 'series:7');
    });
  });
}

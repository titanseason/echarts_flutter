import 'package:echarts_flutter/src/coord/category_scale.dart';
import 'package:flutter_test/flutter_test.dart';

/// Comparison cases against ECharts `OrdinalScale`.
///
/// Reference: `.refs/echarts/src/scale/Ordinal.ts`,
/// `.refs/echarts/src/scale/helper.ts#ordinalScaleCreateTicks`.
///
/// Note: `boundaryGap` is not in the scale layer; the coordinate layer (Task 6) handles it,
/// so here `normalize(i) = i / (count - 1)`, with ticks landing at the `[0, 1]` ends.
void main() {
  test('normalizes indices to 0..1', () {
    final s = CategoryScale(data: ['a', 'b', 'c']);
    expect(s.normalize(0), 0);
    expect(s.normalize(1), 0.5);
    expect(s.normalize(2), 1);
  });

  test('single category sits at center', () {
    final s = CategoryScale(data: ['only']);
    expect(s.normalize(0), 0.5);
  });

  test('ticks carry category labels', () {
    final s = CategoryScale(data: ['Mon', 'Tue']);
    expect(s.ticks().map((t) => t.label), ['Mon', 'Tue']);
  });

  test('empty data yields empty ticks', () {
    final s = CategoryScale(data: const []);
    expect(s.ticks(), isEmpty);
    expect(s.count, 0);
  });

  test('valueAt and invert round trip', () {
    final s = CategoryScale(data: ['a', 'b', 'c', 'd']);
    expect(s.count, 4);
    expect(s.valueAt(0), 'a');
    expect(s.valueAt(3), 'd');
    expect(s.valueAt(4), isNull);
    for (var i = 0; i < s.count; i++) {
      expect(s.invert(s.normalize(i)), i);
    }
    // null is also a valid category (ECharts keeps the placeholder).
    final withNull = CategoryScale(data: [null, 'x']);
    expect(withNull.count, 2);
    expect(withNull.valueAt(0), isNull);
    expect(withNull.ticks().map((t) => t.label), ['', 'x']);
  });
}

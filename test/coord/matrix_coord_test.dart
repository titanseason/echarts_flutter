import 'dart:ui' show Offset, Rect;

import 'package:echarts_flutter/src/coord/matrix_coord.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

/// `matrix` coordinate parsing / tree expansion / layout / label lookup contract.
///
/// **Where the expected values come from**: an `800 x 520` canvas + `matrix-simple` insets. x is a
/// `A(A1, A2, A3(A31, A32))` tree (4 leaves / 3 levels); y is `U / V` (2 leaves /
/// 1 level); `left/right` default to 10%, `top/bottom` are explicitly 150.
///
/// - Full width = 800 - 80 - 80 = 640, split equally by `4 columns + 1 y header layer`:
///   column width 128;
/// - Full height = 520 - 150 - 150 = 220, split equally by `2 rows + 3 x header layers`:
///   row height 44;
/// - Data area `(208, 282) - (720, 370)`.
void main() {
  MatrixModel simpleModel() => MatrixModel.parse(<String, dynamic>{
        'x': <String, dynamic>{
          'data': <Object?>[
            <String, dynamic>{
              'value': 'A',
              'children': <Object?>[
                'A1',
                'A2',
                <String, dynamic>{
                  'value': 'A3',
                  'children': <Object?>['A31', 'A32'],
                },
              ],
            },
          ],
        },
        'y': <String, dynamic>{
          'data': <Object?>['U', 'V'],
        },
        'top': 150,
        'bottom': 150,
      })!;

  MatrixCoord simpleCoord() => MatrixCoord.layout(
        model: simpleModel(),
        chartRect: const Rect.fromLTWH(0, 0, 800, 520),
      )!;

  group('parse / tree expansion', () {
    test('expands a tree to contiguous leaves with spans and levels', () {
      final model = simpleModel();
      final x = model.x;
      expect(x.leafCount, 4);
      expect(x.levelCount, 3);
      expect(x.leaves.map((cell) => cell.value), <String>[
        'A1',
        'A2',
        'A31',
        'A32',
      ]);
      final a = x.cellFor('A')!;
      expect(a.firstLeaf, 0);
      expect(a.span, 4);
      expect(a.level, 0);
      expect(a.isLeaf, isFalse);
      final a3 = x.cellFor('A3')!;
      expect(a3.firstLeaf, 2);
      expect(a3.span, 2);
      expect(a3.level, 1);
      final a32 = x.cellFor('A32')!;
      expect(a32.firstLeaf, 3);
      expect(a32.span, 1);
      expect(a32.level, 2);
      expect(a32.isLeaf, isTrue);
    });

    test('flat data is a single level and accepts {value} objects', () {
      final model = MatrixModel.parse(<String, dynamic>{
        'x': <String, dynamic>{
          'data': <Object?>[
            <String, dynamic>{'value': 'X1'},
            <String, dynamic>{'value': 'X2'},
          ],
        },
        'y': <String, dynamic>{
          'data': <Object?>['Y1'],
        },
      })!;
      expect(model.x.levelCount, 1);
      expect(model.x.leafCount, 2);
      expect(model.x.cells.map((cell) => cell.value), <String>['X1', 'X2']);
      expect(model.y.leafCount, 1);
      expect(model.y.cells.single.isLeaf, isTrue);
    });

    test('empty children make the node itself a leaf', () {
      final model = MatrixModel.parse(<String, dynamic>{
        'x': <String, dynamic>{
          'data': <Object?>[
            <String, dynamic>{'value': 'A', 'children': <Object?>[]},
          ],
        },
        'y': <String, dynamic>{
          'data': <Object?>['U'],
        },
      })!;
      final a = model.x.cellFor('A')!;
      expect(a.isLeaf, isTrue);
      expect(a.span, 1);
      expect(model.x.levelCount, 1);
    });

    test('numeric ordinals follow ECharts leaves-first ordering', () {
      final x = simpleModel().x;
      // Leaves take 0..3 by firstLeaf first; non-leaves follow from deep to shallow: A=4, A3=5.
      expect(x.cellFor(0)!.value, 'A1');
      expect(x.cellFor(1)!.value, 'A2');
      expect(x.cellFor(2)!.value, 'A31');
      expect(x.cellFor(3)!.value, 'A32');
      expect(x.cellFor(4)!.value, 'A');
      expect(x.cellFor(5)!.value, 'A3');
      expect(x.cellFor(6), isNull);
      expect(x.cellFor(-1), isNull);
      // Non-finite numbers must not enter `round()` (it throws UnsupportedError).
      expect(x.cellFor(double.nan), isNull);
      expect(x.cellFor(double.infinity), isNull);
    });

    test('text lookup never parses numeric strings as ordinals', () {
      final x = simpleModel().x;
      expect(x.cellFor('0'), isNull);
      expect(x.cellFor(''), isNull);
      expect(x.cellFor(null), isNull);
    });

    test('duplicate labels resolve to the first occurrence', () {
      final model = MatrixModel.parse(<String, dynamic>{
        'x': <String, dynamic>{
          'data': <Object?>['A', 'A'],
        },
        'y': <String, dynamic>{
          'data': <Object?>['U'],
        },
      })!;
      expect(model.x.leafCount, 2);
      expect(model.x.cellFor('A')!.firstLeaf, 0);
      expect(model.x.cellFor(1)!.firstLeaf, 1);
    });
  });

  group('layout', () {
    test('reserves a header band per tree level and equal body cells', () {
      final coord = simpleCoord();
      expect(coord.rect, const Rect.fromLTRB(80, 150, 720, 370));
      expect(coord.bodyRect, const Rect.fromLTRB(208, 282, 720, 370));
      expect(coord.cellWidth, 128);
      expect(coord.cellHeight, 44);
      expect(coord.columnCount, 4);
      expect(coord.rowCount, 2);
      expect(coord.xHeaderLevels, 3);
      expect(coord.yHeaderLevels, 1);
    });

    test('leaf header bands stretch down to the body edge', () {
      final coord = simpleCoord();
      final a1 = coord.x.cellFor('A1')!;
      expect(
        coord.xHeaderRect(a1),
        const Rect.fromLTRB(208, 194, 336, 282),
      );
      final a31 = coord.x.cellFor('A31')!;
      expect(
        coord.xHeaderRect(a31),
        const Rect.fromLTRB(464, 238, 592, 282),
      );
    });

    test('non-leaf header cells occupy a single level row', () {
      final coord = simpleCoord();
      final a = coord.x.cellFor('A')!;
      expect(coord.xHeaderRect(a), const Rect.fromLTRB(208, 150, 720, 194));
      final a3 = coord.x.cellFor('A3')!;
      expect(coord.xHeaderRect(a3), const Rect.fromLTRB(464, 194, 720, 238));
    });

    test('y header cells: leaves take the whole header width', () {
      final coord = simpleCoord();
      final u = coord.y.cellFor('U')!;
      expect(coord.yHeaderRect(u), const Rect.fromLTRB(80, 282, 208, 326));
      final v = coord.y.cellFor('V')!;
      expect(coord.yHeaderRect(v), const Rect.fromLTRB(80, 326, 208, 370));
    });

    test('leaf cell rects and centers are hand-computable', () {
      final coord = simpleCoord();
      expect(
        coord.cellRect('A1', 'U'),
        const Rect.fromLTRB(208, 282, 336, 326),
      );
      expect(coord.pointOf('A1', 'U'), const Offset(272, 304));
      expect(
        coord.cellRectAt(3, 1),
        const Rect.fromLTRB(592, 326, 720, 370),
      );
    });

    test('non-leaf label spans all descendant leaves', () {
      final coord = simpleCoord();
      // A3 covers both A31 / A32 columns; V is still one row.
      expect(
        coord.cellRect('A3', 'V'),
        const Rect.fromLTRB(464, 326, 720, 370),
      );
      expect(coord.pointOf('A3', 'V'), const Offset(592, 348));
      // A covers all four columns.
      expect(
        coord.xSpanRect(coord.x.cellFor('A')!),
        const Rect.fromLTRB(208, 282, 720, 370),
      );
    });

    test('unknown labels and out-of-range ordinals return null', () {
      final coord = simpleCoord();
      expect(coord.cellRect('nope', 'U'), isNull);
      expect(coord.cellRect(99, 'U'), isNull);
      expect(coord.pointOf('A1', 'V2'), isNull);
      expect(coord.cellRectAt(4, 0), isNull);
      expect(coord.cellRectAt(0, 2), isNull);
    });

    test('percent insets and explicit width / height', () {
      final model = MatrixModel.parse(<String, dynamic>{
        'x': <String, dynamic>{
          'data': <Object?>['A'],
        },
        'y': <String, dynamic>{
          'data': <Object?>['U'],
        },
        'left': '10%',
        'top': 20,
        'right': 40,
        'bottom': '50%',
        'width': 200,
      })!;
      final coord = MatrixCoord.layout(
        model: model,
        chartRect: const Rect.fromLTWH(0, 0, 400, 300),
      )!;
      // width given explicitly -> right is ignored; height not given -> 300 - 20 - 150 = 130.
      expect(coord.rect, const Rect.fromLTRB(40, 20, 240, 150));
    });

    test('explicit height overrides the bottom inset', () {
      final model = MatrixModel.parse(<String, dynamic>{
        'x': <String, dynamic>{
          'data': <Object?>['A'],
        },
        'y': <String, dynamic>{
          'data': <Object?>['U'],
        },
        'left': 10,
        'top': 10,
        'right': 10,
        'bottom': 40,
        'height': 100,
      })!;
      final coord = MatrixCoord.layout(
        model: model,
        chartRect: const Rect.fromLTWH(0, 0, 400, 300),
      )!;
      expect(coord.rect, const Rect.fromLTRB(10, 10, 390, 110));
    });

    test('unsupported inset keywords warn and fall back to 10%', () {
      final messages = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) messages.add(message);
        originalDebugPrint(message, wrapWidth: wrapWidth);
      };
      addTearDown(() => debugPrint = originalDebugPrint);

      final model = MatrixModel.parse(<String, dynamic>{
        'x': <String, dynamic>{
          'data': <Object?>['A'],
        },
        'y': <String, dynamic>{
          'data': <Object?>['U'],
        },
        // ECharts supports the 'center' keyword; this subset only implements px / percentages.
        'left': 'center',
      })!;
      final coord = MatrixCoord.layout(
        model: model,
        chartRect: const Rect.fromLTWH(0, 0, 400, 300),
      )!;
      expect(coord.rect.left, 40); // 10% of 400
      expect(
        messages.any(
          (message) =>
              message.contains('matrix.left "center"') &&
              message.contains('not supported'),
        ),
        isTrue,
      );
    });

    test('empty dimension data yields no coordinate', () {
      final model = MatrixModel.parse(<String, dynamic>{
        'x': <String, dynamic>{
          'data': <Object?>[],
        },
        'y': <String, dynamic>{
          'data': <Object?>['U'],
        },
      })!;
      expect(model.x.leafCount, 0);
      expect(
        MatrixCoord.layout(
          model: model,
          chartRect: const Rect.fromLTWH(0, 0, 400, 300),
        ),
        isNull,
      );
    });

    test('hidden headers collapse to zero and the body fills the rect', () {
      final model = MatrixModel.parse(<String, dynamic>{
        'x': <String, dynamic>{
          'data': <Object?>['A1', 'A2'],
          'show': false,
        },
        'y': <String, dynamic>{
          'data': <Object?>['U'],
          'show': false,
        },
        'left': 0,
        'top': 0,
        'right': 0,
        'bottom': 0,
      })!;
      final coord = MatrixCoord.layout(
        model: model,
        chartRect: const Rect.fromLTWH(0, 0, 400, 300),
      )!;
      expect(coord.rect, const Rect.fromLTRB(0, 0, 400, 300));
      expect(coord.bodyRect, const Rect.fromLTRB(0, 0, 400, 300));
      expect(coord.cellWidth, 200);
      expect(coord.cellHeight, 300);
      expect(coord.xHeaderRect(coord.x.cellFor('A1')!), isNull);
      expect(coord.yHeaderRect(coord.y.cellFor('U')!), isNull);
      expect(coord.cellRect('A2', 'U'), const Rect.fromLTRB(200, 0, 400, 300));
    });

    test('degenerate canvas returns null', () {
      final model = simpleModel();
      expect(
        MatrixCoord.layout(model: model, chartRect: Rect.zero),
        isNull,
      );
    });

    test('multiple matrix components are rejected', () {
      expect(
        () => MatrixModel.parse(<Object?>[
          <String, dynamic>{'x': <String, dynamic>{}},
          <String, dynamic>{'x': <String, dynamic>{}},
        ]),
        throwsUnsupportedError,
      );
    });
  });
}

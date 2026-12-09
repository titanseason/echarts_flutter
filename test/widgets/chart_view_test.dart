import 'dart:ui' show Canvas, PictureRecorder;

import 'package:echarts_flutter/src/animation/animator.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart';
import 'package:echarts_flutter/src/render/painter.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/widgets/chart_view.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

PathElement _rect(double left, double top, double width, double height) =>
    PathElement(
      path: Path()..addRect(Rect.fromLTWH(left, top, width, height)),
      fill: Paint(),
    );

/// All three layers' dirty regions cleared, simulating the clean state of "the previous frame just finished drawing".
void _clearDirty(ChartScene scene) {
  for (final layer in ChartLayer.values) {
    scene.dirtyOf(layer).clear();
  }
}

void main() {
  group('ChartPainter', () {
    test('only the dirty layer is repainted, other layers stay clean', () {
      final scene = ChartScene()..resize(const Size(100, 100), 1);
      final oldSeries = ChartPainter(scene: scene, layer: ChartLayer.series);
      final oldForeground =
          ChartPainter(scene: scene, layer: ChartLayer.foreground);
      _clearDirty(scene);

      // Only the tooltip layer (foreground) moves: the series layer must not be repainted along with it.
      scene.setLayerRoot(ChartLayer.foreground, _rect(0, 0, 10, 10));

      expect(
        ChartPainter(scene: scene, layer: ChartLayer.foreground)
            .shouldRepaint(oldForeground),
        isTrue,
      );
      expect(
        ChartPainter(scene: scene, layer: ChartLayer.series)
            .shouldRepaint(oldSeries),
        isFalse,
      );
    });

    test('after drawing the dirty region is cleared and the painter no longer requests a repaint', () {
      final scene = ChartScene()..resize(const Size(100, 100), 1);
      final root = _rect(0, 0, 10, 10);
      scene.setLayerRoot(ChartLayer.series, root);
      _clearDirty(scene);
      final old = ChartPainter(scene: scene, layer: ChartLayer.series);

      root.markNeedsPaint();
      expect(
        ChartPainter(scene: scene, layer: ChartLayer.series).shouldRepaint(old),
        isTrue,
      );

      final recorder = PictureRecorder();
      expect(scene.paintLayer(ChartLayer.series, Canvas(recorder)), isTrue);
      expect(
        ChartPainter(scene: scene, layer: ChartLayer.series).shouldRepaint(old),
        isFalse,
      );
      recorder.endRecording().dispose();
    });

    test('a changed scene also requests a repaint', () {
      final old = ChartPainter(scene: ChartScene(), layer: ChartLayer.series);
      final other = ChartScene();
      _clearDirty(other);
      expect(
        ChartPainter(scene: other, layer: ChartLayer.series).shouldRepaint(old),
        isTrue,
      );
    });

    test('different layers also request a repaint', () {
      final scene = ChartScene();
      _clearDirty(scene);
      final old = ChartPainter(scene: scene, layer: ChartLayer.series);
      expect(
        ChartPainter(scene: scene, layer: ChartLayer.foreground)
            .shouldRepaint(old),
        isTrue,
      );
    });
  });

  testWidgets('renders one CustomPaint per layer', (tester) async {
    final scene = ChartScene();
    await tester.pumpWidget(MaterialApp(home: ChartView(scene: scene)));

    final customPaints = tester
        .widgetList<CustomPaint>(
          find.byWidgetPredicate(
            (widget) => widget is CustomPaint && widget.painter is ChartPainter,
          ),
        )
        .toList();
    expect(customPaints.length, 3);
    expect(
      customPaints
          .map((paint) => (paint.painter! as ChartPainter).layer)
          .toList(),
      <ChartLayer>[
        ChartLayer.background,
        ChartLayer.series,
        ChartLayer.foreground,
      ],
    );
    // Each layer has its own independent raster cache boundary, so animation does not pull other layers along.
    expect(
      find.descendant(
        of: find.byType(ChartView),
        matching: find.byType(RepaintBoundary),
      ),
      findsNWidgets(3),
    );
  });

  testWidgets('resize propagates to scene', (tester) async {
    final scene = ChartScene();
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 300, height: 200, child: ChartView(scene: scene)),
        ),
      ),
    );
    await tester.pump();
    expect(scene.size, const Size(300, 200));
  });

  testWidgets('tap dispatches hit element', (tester) async {
    final scene = ChartScene();
    Element? tapped;
    scene.setLayerRoot(
      ChartLayer.series,
      PathElement(
        path: Path()..addRect(const Rect.fromLTWH(0, 0, 50, 50)),
        fill: Paint(),
      ),
    );
    await tester.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 100,
          height: 100,
          child: ChartView(scene: scene, onElementTap: (e) => tapped = e),
        ),
      ),
    ));
    await tester.pump();
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    expect(tapped, isNotNull);
  });

  testWidgets('tap dispatches element and local position to onElementTapAt',
      (tester) async {
    final scene = ChartScene();
    final root = PathElement(
      id: 'series:0:item:0',
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 50, 50)),
      fill: Paint(),
    );
    scene.setLayerRoot(ChartLayer.series, root);
    Element? legacy;
    Element? at;
    Offset? position;
    await tester.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 100,
          height: 100,
          child: ChartView(
            scene: scene,
            onElementTap: (e) => legacy = e,
            onElementTapAt: (e, p) {
              at = e;
              position = p;
            },
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();

    expect(at, same(root));
    expect(position, const Offset(10, 10));
    // Old callbacks stay compatible: both fire when passed together.
    expect(legacy, same(root));
  });

  testWidgets('scene mutation outside build repaints without a rebuild',
      (tester) async {
    final scene = ChartScene();
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 100, height: 100, child: ChartView(scene: scene)),
        ),
      ),
    );
    await tester.pump();
    // After the first frame the dirty region is clean; a non-empty dirty region can only come from later scene changes.
    expect(scene.dirtyOf(ChartLayer.foreground).needsFullRepaint, isFalse);
    expect(scene.dirtyOf(ChartLayer.foreground).isEmpty, isTrue);

    // The Widget is not rebuilt; the scene is changed outside build (equivalent to swapping the layer root inside a tap callback).
    scene.setLayerRoot(ChartLayer.foreground, _rect(0, 0, 10, 10));
    expect(scene.dirtyOf(ChartLayer.foreground).needsFullRepaint, isTrue);

    await tester.pump();
    // Already repainted -> paintLayer cleared the dirty region.
    expect(scene.dirtyOf(ChartLayer.foreground).needsFullRepaint, isFalse);
    expect(scene.dirtyOf(ChartLayer.foreground).isEmpty, isTrue);
  });

  testWidgets('animation added outside build restarts the ticker',
      (tester) async {
    final scene = ChartScene();
    final root = _rect(0, 0, 10, 10);
    scene.setLayerRoot(ChartLayer.series, root);
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 100, height: 100, child: ChartView(scene: scene)),
        ),
      ),
    );
    await tester.pump();
    expect(scene.animations.isIdle, isTrue);

    var applied = 0;
    scene.addAnimation(Animator(
      durationMs: 100,
      tweens: const [],
      onApply: () {
        applied++;
        root.markNeedsPaint();
      },
    ));

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 50));
    expect(applied, greaterThan(0));

    await tester.pump(const Duration(milliseconds: 100));
    expect(scene.animations.isIdle, isTrue);
  });
}

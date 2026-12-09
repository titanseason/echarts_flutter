import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/widgets/chart_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// A 100×100 chart whose series layer is a group with id `legend:0`, containing a 50×50 square.
ChartScene _sceneWithLegendItem() {
  final scene = ChartScene();
  final group = GroupElement(id: 'legend:0');
  group.add(
    PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 50, 50)),
      fill: Paint(),
    ),
  );
  scene.setLayerRoot(ChartLayer.series, group);
  return scene;
}

Future<void> _pumpChart(
  WidgetTester tester,
  ChartScene scene, {
  ValueChanged<ChartPointerEvent>? onHover,
  ValueChanged<ChartPointerEvent>? onDown,
  ValueChanged<ChartPointerEvent>? onMove,
  ValueChanged<ChartPointerEvent>? onUp,
  void Function(ChartPointerEvent event, Offset delta)? onSignal,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 100,
          height: 100,
          child: ChartView(
            scene: scene,
            onPointerHover: onHover,
            onPointerDown: onDown,
            onPointerMove: onMove,
            onPointerUp: onUp,
            onPointerSignal: onSignal,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// Mouse hover uses a test gesture: hover outside the chart first, so enter events do not leak into assertions.
Future<TestGesture> _mouseOutside(WidgetTester tester) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: const Offset(400, 400));
  addTearDown(gesture.removePointer);
  await tester.pump();
  return gesture;
}

void main() {
  testWidgets('hover over a child reports the nearest ancestor interaction id',
      (tester) async {
    final scene = _sceneWithLegendItem();
    final hovered = <ChartPointerEvent>[];
    await _pumpChart(tester, scene, onHover: hovered.add);

    final mouse = await _mouseOutside(tester);
    await mouse.moveTo(const Offset(10, 10));
    await tester.pump();

    expect(hovered, isNotEmpty);
    final event = hovered.last;
    expect(event.localPosition, const Offset(10, 10));
    expect(event.element, isA<PathElement>());
    expect(event.interactionId, 'legend:0');
  });

  testWidgets('hover over blank reports null element and id', (tester) async {
    final scene = _sceneWithLegendItem();
    final hovered = <ChartPointerEvent>[];
    await _pumpChart(tester, scene, onHover: hovered.add);

    final mouse = await _mouseOutside(tester);
    await mouse.moveTo(const Offset(80, 80));
    await tester.pump();

    expect(hovered, isNotEmpty);
    final event = hovered.last;
    expect(event.localPosition, const Offset(80, 80));
    expect(event.element, isNull);
    expect(event.interactionId, isNull);
  });

  testWidgets('local position is chart-local when the chart is offset',
      (tester) async {
    final scene = _sceneWithLegendItem();
    final hovered = <ChartPointerEvent>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SizedBox(
              width: 100,
              height: 100,
              child: ChartView(scene: scene, onPointerHover: hovered.add),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final mouse = await _mouseOutside(tester);
    // The chart origin is at (20, 20): global (30, 30) should map back to chart-local (10, 10).
    await mouse.moveTo(const Offset(30, 30));
    await tester.pump();

    expect(hovered.last.localPosition, const Offset(10, 10));
    expect(hovered.last.interactionId, 'legend:0');
  });

  testWidgets('mouse exit reports null element with the last hover position',
      (tester) async {
    final scene = _sceneWithLegendItem();
    final hovered = <ChartPointerEvent>[];
    await _pumpChart(tester, scene, onHover: hovered.add);

    final mouse = await _mouseOutside(tester);
    await mouse.moveTo(const Offset(10, 10));
    await tester.pump();
    expect(hovered.last.interactionId, 'legend:0');

    await mouse.moveTo(const Offset(400, 400));
    await tester.pump();

    final event = hovered.last;
    expect(event.element, isNull);
    expect(event.interactionId, isNull);
    expect(event.localPosition, const Offset(10, 10));
    expect(event.isExit, isTrue);
  });

  testWidgets('down / move / up deliver local positions and hit element',
      (tester) async {
    final scene = _sceneWithLegendItem();
    final down = <ChartPointerEvent>[];
    final move = <ChartPointerEvent>[];
    final up = <ChartPointerEvent>[];
    await _pumpChart(
      tester,
      scene,
      onDown: down.add,
      onMove: move.add,
      onUp: up.add,
    );

    final gesture = await tester.startGesture(const Offset(10, 10));
    await tester.pump();
    await gesture.moveTo(const Offset(20, 20));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(down.single.localPosition, const Offset(10, 10));
    expect(down.single.interactionId, 'legend:0');
    expect(move.single.localPosition, const Offset(20, 20));
    expect(move.single.element, isA<PathElement>());
    expect(up.single.localPosition, const Offset(20, 20));
    expect(up.single.interactionId, 'legend:0');
  });

  testWidgets('wheel signal delivers scroll delta', (tester) async {
    final scene = _sceneWithLegendItem();
    final signals = <(ChartPointerEvent, Offset)>[];
    await _pumpChart(tester, scene, onSignal: (event, delta) {
      signals.add((event, delta));
    });

    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(10, 10),
        scrollDelta: Offset(0, 40),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();

    expect(signals, hasLength(1));
    final (event, delta) = signals.single;
    expect(delta, const Offset(0, 40));
    expect(event.localPosition, const Offset(10, 10));
    expect(event.interactionId, 'legend:0');
  });

  testWidgets('non-scroll pointer signals are ignored', (tester) async {
    final scene = _sceneWithLegendItem();
    final signals = <(ChartPointerEvent, Offset)>[];
    await _pumpChart(tester, scene, onSignal: (event, delta) {
      signals.add((event, delta));
    });

    await tester.sendEventToBinding(
      const PointerScaleEvent(
        position: Offset(10, 10),
        scale: 2.0,
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();

    expect(signals, isEmpty);
  });
}

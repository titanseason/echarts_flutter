@Tags(<String>['golden'])
library;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// SP1 render kernel geometry baseline.
///
/// Deliberately draws only two solid shapes and no text: the golden only locks the single
/// "primitive tree -> Canvas" pipeline's geometry and colors, without bringing test-font rendering differences into the baseline.
void main() {
  testWidgets('geometry golden', (tester) async {
    final scene = ChartScene();
    scene.setLayerRoot(
      ChartLayer.series,
      GroupElement()
        ..add(PathElement(
          path: Path()..addRect(const Rect.fromLTWH(10, 10, 40, 20)),
          fill: Paint()..color = const Color(0xFF5470C6),
        ))
        ..add(PathElement(
          path: Path()..addOval(const Rect.fromLTWH(60, 10, 40, 20)),
          fill: Paint()..color = const Color(0xFF91CC75),
        )),
    );
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: 120,
          height: 60,
          child: RepaintBoundary(
            key: const ValueKey('golden'),
            child: ChartView(scene: scene),
          ),
        ),
      ),
    ));
    await expectLater(
      find.byKey(const ValueKey('golden')),
      matchesGoldenFile('goldens/geometry.png'),
    );
    scene.dispose();
  });
}

import 'dart:io';
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element, Tween, ColorTween;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';

/// One-off visual check: render all 9 series kinds into one 3×3 image, outputting build/visual_check.png.
void main() {
  final fontFile = File(
    Platform.environment['VISUAL_CHECK_FONT'] ??
        '/System/Library/Fonts/Supplemental/Arial.ttf',
  );

  if (!fontFile.existsSync()) {
    // CI's macOS runner does not guarantee Arial; skip when fonts are missing instead of reddening the whole suite.
    test(
      'render nine series into one image',
      () {},
      skip: 'Arial.ttf not found at ${fontFile.path}; '
          'set VISUAL_CHECK_FONT to a bundled TTF to run this check',
    );
    return;
  }

  setUpAll(() async {
    final loader = FontLoader('Arial')
      ..addFont(Future<ByteData>.value(
        ByteData.sublistView(fontFile.readAsBytesSync()),
      ));
    await loader.load();
  });

  test('render nine series into one image', () async {
    const options = <String, Map<String, dynamic>>{
      'line': {
        'xAxis': {'type': 'category', 'data': ['Mon', 'Tue', 'Wed', 'Thu']},
        'yAxis': {'type': 'value'},
        'series': [
          {'type': 'line', 'name': 'A', 'smooth': true, 'areaStyle': {}, 'data': [120, 200, 150, 80]},
          {'type': 'line', 'name': 'B', 'stack': 't', 'data': [60, 90, 70, 40]},
        ],
      },
      'bar': {
        'xAxis': {'type': 'category', 'data': ['Mon', 'Tue', 'Wed', 'Thu']},
        'yAxis': {'type': 'value'},
        'series': [
          {'type': 'bar', 'name': 'A', 'data': [120, 200, 150, 80]},
          {'type': 'bar', 'name': 'B', 'data': [60, 90, 70, 40]},
        ],
      },
      'pie': {
        'series': [
          {
            'type': 'pie',
            'radius': ['35%', '65%'],
            'data': [
              {'value': 40, 'name': 'A'},
              {'value': 30, 'name': 'B'},
              {'value': 20, 'name': 'C'},
              {'value': 10, 'name': 'D'},
            ],
          },
        ],
      },
      'scatter': {
        'xAxis': {'type': 'value'},
        'yAxis': {'type': 'value'},
        'series': [
          {'type': 'scatter', 'symbolSize': 14, 'data': [[10, 20], [30, 50], [60, 30], [80, 70]]},
        ],
      },
      'heatmap': {
        'xAxis': {'type': 'category', 'data': ['a', 'b', 'c']},
        'yAxis': {'type': 'category', 'data': ['x', 'y']},
        'visualMap': {'min': 0, 'max': 10, 'inRange': {'color': ['#e0f3f8', '#4575b4']}},
        'series': [
          {
            'type': 'heatmap',
            'data': [[0, 0, 2], [1, 0, 9], [2, 0, 5], [0, 1, 7], [1, 1, 4], [2, 1, 8]],
          },
        ],
      },
      'candlestick': {
        'xAxis': {'type': 'category', 'data': ['a', 'b', 'c', 'd']},
        'yAxis': {'type': 'value'},
        'series': [
          {
            'type': 'candlestick',
            'data': [[20, 34, 10, 38], [40, 35, 30, 50], [35, 30, 25, 40], [30, 45, 28, 48]],
          },
        ],
      },
      'radar': {
        'radar': {
          'indicator': [
            {'name': 'A', 'max': 10},
            {'name': 'B', 'max': 10},
            {'name': 'C', 'max': 10},
            {'name': 'D', 'max': 10},
            {'name': 'E', 'max': 10},
          ],
        },
        'series': [
          {'type': 'radar', 'data': [{'value': [8, 6, 9, 5, 7]}]},
        ],
      },
      'gauge': {
        'series': [
          {'type': 'gauge', 'data': [{'value': 72, 'name': 'CPU'}]},
        ],
      },
      'funnel': {
        'series': [
          {
            'type': 'funnel',
            'data': [
              {'value': 60, 'name': 'A'},
              {'value': 40, 'name': 'B'},
              {'value': 20, 'name': 'C'},
            ],
          },
        ],
      },
    };

    const cell = Size(400, 300);
    const titleStrip = 22.0;
    const cellWithTitle = Size(400, 300 + titleStrip);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Offset.zero & const Size(1200, 966),
      Paint()..color = const Color(0xFFFFFFFF),
    );

    var index = 0;
    for (final entry in options.entries) {
      final scene = ChartScene();
      final builder = ChartBuilder(
        model: ChartModel.parse(entry.value),
        theme: ThemeModel.fromMap({
          'textStyle': {
            'fontFamily': 'Arial',
            'color': '#333333',
            'fontSize': 12,
          },
        }),
        measurer: TextMeasurer(),
        optionOverrides: entry.value,
        grid: entry.value['grid'],
      );
      builder.buildInto(scene, cell);
      scene.resize(cell, 1);

      canvas.save();
      canvas.translate((index % 3) * 400, (index ~/ 3) * (300 + titleStrip));
      canvas.clipRect(Offset.zero & cellWithTitle);
      for (final layer in ChartLayer.values) {
        scene.paintLayer(layer, canvas);
      }
      final title = TextPainter(
        text: TextSpan(
          text: entry.key,
          style: const TextStyle(
            fontFamily: 'Arial',
            fontSize: 13,
            color: Color(0xFF333333),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      title.paint(canvas, const Offset(8, 304));
      canvas.restore();
      index++;
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(1200, 966);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory('build').createSync(recursive: true);
    File('build/visual_check.png')
        .writeAsBytesSync(data!.buffer.asUint8List());
  });
}

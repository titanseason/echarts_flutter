import 'dart:typed_data' show Endian;
import 'dart:ui'
    show
        BlendMode,
        Canvas,
        Color,
        ImageByteFormat,
        Offset,
        PictureRecorder,
        Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/rich_text_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// P0: cartesian data geometry is clipped to plotRect, but labels / marks must not be clipped by the series root.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<T> collect<T extends Element>(Element? root) {
    final result = <T>[];
    if (root == null) return result;
    if (root is T) result.add(root);
    for (final child in root.children) {
      result.addAll(collect<T>(child));
    }
    return result;
  }

  test(
      'bar label above plotRect.top is painted, not clipped by the series root',
      () async {
    const size = Size(320, 240);
    final option = <String, dynamic>{
      'animation': false,
      'grid': <String, dynamic>{
        'left': 40,
        'right': 20,
        'top': 70,
        'bottom': 40,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['A', 'B'],
      },
      'yAxis': <String, dynamic>{'type': 'value', 'max': 100},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[100, 20],
          'label': <String, dynamic>{
            'show': true,
            'position': 'top',
            'formatter': 'PEAK',
            // An empty rich also takes the rich path, so block background / padding can be verified.
            'rich': <String, dynamic>{},
            'backgroundColor': '#ff0000',
            'padding': <num>[4, 6],
          },
        },
      ],
    };

    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
    );
    final scene = ChartScene();
    builder.buildInto(scene, size);
    scene.resize(size, 1);

    final labels = collect<RichTextElement>(
      scene.layerRoot(ChartLayer.series),
    );
    expect(labels, hasLength(2));

    final target = labels.firstWhere(
      (label) => label.offset.dy < builder.plotRect.top,
    );
    expect(target.offset.dy, lessThan(builder.plotRect.top));
    expect(target.boundingRect.top, lessThan(builder.plotRect.top));

    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(const Color(0xFFFFFFFF), BlendMode.src);
    expect(scene.paintLayer(ChartLayer.series, canvas), isTrue);
    final image = await recorder.endRecording().toImage(
          size.width.round(),
          size.height.round(),
        );
    final data = await image.toByteData(format: ImageByteFormat.rawRgba);
    image.dispose();

    final point = target.boundingRect.topLeft + const Offset(2, 2);
    final index =
        (point.dy.round() * size.width.round() + point.dx.round()) * 4;
    final abgr = data!.getUint32(index, Endian.little);
    final red = abgr & 0xFF;
    final green = (abgr >> 8) & 0xFF;
    final blue = (abgr >> 16) & 0xFF;

    expect(point.dy, lessThan(builder.plotRect.top));
    expect(red, greaterThan(200));
    expect(green, lessThan(80));
    expect(blue, lessThan(80));
  });
}

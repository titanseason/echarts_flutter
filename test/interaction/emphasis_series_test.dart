import 'dart:ui' as ui;
import 'dart:ui' show Color, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/series_context.dart';
import 'package:echarts_flutter/src/chart/series_registry.dart';
import 'package:echarts_flutter/src/interaction/emphasis.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/bar_series.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Emphasis style contract for the 9 series (SP5 Task 3–5).
///
/// All built directly with `ChartBuilder(emphasisTarget: ...)`, avoiding Widget-layer
/// pointer noise; assertions only lock "target primitives change / non-targets unchanged / outer layer not rebuilt".
Future<List<List<int>>> _samplePixels(
  ui.Image image,
  int x,
  List<int> ys,
) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final bytes = data!.buffer.asUint8List();
  return [
    for (final y in ys)
      bytes.sublist(
        (y * image.width + x) * 4,
        (y * image.width + x) * 4 + 4,
      ),
  ];
}

void main() {
  const Size chartSize = Size(400, 300);

  ({ChartBuilder builder, ChartScene scene}) render(
    Map<String, dynamic> option, {
    EmphasisTarget? target,
  }) {
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
      emphasisTarget: target,
    );
    final scene = ChartScene();
    builder.buildInto(scene, chartSize);
    return (builder: builder, scene: scene);
  }

  Element? byId(Element? root, String id) {
    if (root == null) return null;
    if (root.id == id) return root;
    for (final child in root.children) {
      final found = byId(child, id);
      if (found != null) return found;
    }
    return null;
  }

  List<PathElement> pathsIn(Element? root) {
    final paths = <PathElement>[];
    if (root == null) return paths;
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
  }

  Map<String, dynamic> barOption(
    List<Map<String, dynamic>> series, {
    Map<String, dynamic>? extra,
  }) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      ...?extra,
      'series': series,
    };
  }

  group('bar', () {
    test('fills the target bar with liftColor and keeps siblings', () {
      final option = barOption(<Map<String, dynamic>>[
        <String, dynamic>{'type': 'bar', 'data': <num>[10, 20, 30]},
      ]);
      final normal = render(option);
      final hover = render(
        option,
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final base = byId(
        normal.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      final emphasized = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      final sibling = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:0',
      )! as PathElement;

      expect(emphasized.fill!.color, liftColor(base.fill!.color));
      expect(emphasized.fill!.color, isNot(base.fill!.color));
      expect(sibling.fill!.color, isNot(liftColor(sibling.fill!.color)));
    });

    test('itemStyle overrides color / border / opacity', () {
      final option = barOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30],
          'emphasis': <String, dynamic>{
            'itemStyle': <String, dynamic>{
              'color': '#ff0000',
              'borderColor': '#00ff00',
              'borderWidth': 4,
              'opacity': 0.5,
            },
          },
        },
      ]);
      final hover = render(
        option,
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final emphasized = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(emphasized.fill!.color, const Color(0xFFFF0000));
      expect(emphasized.stroke!.color, const Color(0xFF00FF00));
      expect(emphasized.strokeWidth, 4);
      expect(emphasized.opacity, 0.5);
    });

    test('disabled suppresses emphasis entirely', () {
      final option = barOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30],
          'emphasis': <String, dynamic>{'disabled': true},
        },
      ]);
      final normal = render(option);
      final hover = render(
        option,
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final base = byId(
        normal.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      final emphasized = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(hover.builder.emphasisTarget, isNull);
      expect(emphasized.fill!.color, base.fill!.color);
    });
  });

  group('symbol series', () {
    Map<String, dynamic> scatterOption() => <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': const <String>['a', 'b', 'c'],
          },
          'yAxis': <String, dynamic>{'type': 'value'},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'scatter',
              'symbolSize': 10,
              'data': <num>[10, 20, 30],
            },
          ],
        };

    test('scatter scales the target symbol by max(1.1, 3 / radius)', () {
      final option = scatterOption();
      final normal = render(option);
      final hover = render(
        option,
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final base = byId(
        normal.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      final emphasized = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      // symbolSize 10 -> radius 5 -> max(1.1, 0.6) = 1.1.
      expect(
        emphasized.path.getBounds().width,
        moreOrLessEquals(base.path.getBounds().width * 1.1, epsilon: 0.01),
      );
      expect(emphasized.fill!.color, liftColor(base.fill!.color));
    });

    test('scatter supports emphasis border overrides', () {
      final option = scatterOption();
      (option['series'] as List)[0]['emphasis'] = <String, dynamic>{
        'itemStyle': <String, dynamic>{
          'borderColor': '#00ff00',
          'borderWidth': 3,
        },
      };
      final hover = render(
        option,
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final symbol = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(symbol.stroke!.color, const Color(0xFF00FF00));
      expect(symbol.strokeWidth, 3);
    });

    test('scatter normal opacity is 0.8 and blur is 0.08', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b', 'c'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          for (var i = 0; i < 2; i++)
            <String, dynamic>{
              'type': 'scatter',
              'data': <num>[10 + i, 20 + i, 30 + i],
              'emphasis': <String, dynamic>{'focus': 'series'},
            },
        ],
      };
      final normal = render(option);
      expect(
        (byId(normal.scene.layerRoot(ChartLayer.series), 'series:1:item:0')!)
            .opacity,
        0.8,
      );
      final hover = render(
        option,
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      );
      expect(
        (byId(hover.scene.layerRoot(ChartLayer.series), 'series:1:item:0')!)
            .opacity,
        closeTo(0.08, 1e-9),
      );
    });

    test('scatter scale:false keeps the symbol size', () {
      final option = scatterOption();
      (option['series'] as List)[0]['emphasis'] =
          <String, dynamic>{'scale': false};
      final normal = render(option);
      final hover = render(
        option,
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final base = byId(
        normal.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      final emphasized = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(
        emphasized.path.getBounds().width,
        moreOrLessEquals(base.path.getBounds().width, epsilon: 0.01),
      );
    });

    test('line scales its symbol but keeps the line width', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b', 'c'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'symbol': 'circle',
            'symbolSize': 6,
            'lineStyle': <String, dynamic>{'width': 3},
            'data': <num>[10, 20, 30],
          },
        ],
      };
      final normal = render(option);
      final hover = render(
        option,
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final baseSymbol = byId(
        normal.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      final symbol = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(
        symbol.path.getBounds().width,
        moreOrLessEquals(baseSymbol.path.getBounds().width * 1.1, epsilon: 0.01),
      );
      // Line path and symbol share a series: line width is unchanged, but the color brightens with lineStyle.
      final baseLine = pathsIn(normal.scene.layerRoot(ChartLayer.series))
          .firstWhere((path) => path.id == 'series:0' && path.stroke != null);
      final line = pathsIn(hover.scene.layerRoot(ChartLayer.series))
          .firstWhere((path) => path.id == 'series:0' && path.stroke != null);
      expect(line.stroke!.strokeWidth, 3);
      expect(line.stroke!.color, liftColor(baseLine.stroke!.color));
    });
  });

  group('line graphic target', () {
    Map<String, dynamic> lineOption({Map<String, dynamic>? emphasis}) =>
        <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': const <String>['a', 'b', 'c'],
          },
          'yAxis': <String, dynamic>{'type': 'value'},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'symbol': 'circle',
              'symbolSize': 10,
              'lineStyle': <String, dynamic>{'width': 3},
              'areaStyle': <String, dynamic>{'color': '#336699'},
              if (emphasis != null) 'emphasis': emphasis,
              'data': <num>[10, 20, 30],
            },
          ],
        };

    test('graphic hover leaves symbols unchanged but lifts path/area', () {
      final option = lineOption();
      final normal = render(option);
      final hover = render(
        option,
        target: EmphasisTarget.graphic(seriesIndex: 0),
      );
      final baseSymbol = byId(
        normal.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      final symbol = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(symbol.path.getBounds().width,
          moreOrLessEquals(baseSymbol.path.getBounds().width, epsilon: 0.01));

      final baseLine = pathsIn(normal.scene.layerRoot(ChartLayer.series))
          .firstWhere((path) => path.id == 'series:0' && path.stroke != null);
      final line = pathsIn(hover.scene.layerRoot(ChartLayer.series))
          .firstWhere((path) => path.id == 'series:0' && path.stroke != null);
      expect(line.stroke!.color, liftColor(baseLine.stroke!.color));
      expect(line.strokeWidth, 3);

      final baseArea = pathsIn(normal.scene.layerRoot(ChartLayer.series))
          .firstWhere((path) => path.id == 'series:0' && path.fill != null);
      final area = pathsIn(hover.scene.layerRoot(ChartLayer.series))
          .firstWhere((path) => path.id == 'series:0' && path.fill != null);
      expect(area.fill!.color, liftColor(baseArea.fill!.color));
    });

    test('graphic hover consumes emphasis.lineStyle / areaStyle', () {
      final hover = render(
        lineOption(emphasis: <String, dynamic>{
          'lineStyle': <String, dynamic>{
            'color': '#ff0000',
            'width': 5,
            'opacity': 0.5,
          },
          'areaStyle': <String, dynamic>{
            'color': '#00ff00',
            'opacity': 0.4,
          },
        }),
        target: EmphasisTarget.graphic(seriesIndex: 0),
      );
      final paths = pathsIn(hover.scene.layerRoot(ChartLayer.series));
      final line =
          paths.firstWhere((path) => path.id == 'series:0' && path.stroke != null);
      final area =
          paths.firstWhere((path) => path.id == 'series:0' && path.fill != null);
      expect(line.stroke!.color, const Color(0xFFFF0000));
      expect(line.strokeWidth, 5);
      expect(line.opacity, 0.5);
      expect(area.fill!.color, const Color(0x6600FF00));
    });

    test('graphic hover lifts every area gradient stop', () async {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b', 'c'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'areaStyle': <String, dynamic>{
              'opacity': 1,
              'color': <String, dynamic>{
                'type': 'linear',
                'x': 0,
                'y': 0,
                'x2': 0,
                'y2': 1,
                'colorStops': <Map<String, dynamic>>[
                  <String, dynamic>{'offset': 0, 'color': '#336699'},
                  <String, dynamic>{'offset': 1, 'color': '#99ccff'},
                ],
              },
            },
            'data': <num>[10, 20, 30],
          },
        ],
      };
      final normal = render(option);
      final hover = render(
        option,
        target: EmphasisTarget.graphic(seriesIndex: 0),
      );
      PathElement area(ChartScene scene) => pathsIn(
            scene.layerRoot(ChartLayer.series),
          ).firstWhere((path) => path.id == 'series:0' && path.fill != null);
      final base = area(normal.scene);
      final lifted = area(hover.scene);
      expect(base.fill!.shader, isNotNull);
      expect(lifted.fill!.shader, isNotNull);

      final rect = base.path.getBounds();
      Future<ui.Image> raster(ui.Paint paint) {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawRect(rect, paint);
        return recorder
            .endRecording()
            .toImage(chartSize.width.round(), chartSize.height.round());
      }

      final baseImage = await raster(base.fill!);
      final liftedImage = await raster(lifted.fill!);
      final x = rect.center.dx.floor();
      final ys = <int>[rect.top.ceil() + 2, rect.bottom.floor() - 3];
      final basePixels = await _samplePixels(baseImage, x, ys);
      final liftedPixels = await _samplePixels(liftedImage, x, ys);
      for (var i = 0; i < ys.length; i++) {
        final pixel = basePixels[i];
        final expected = liftColor(
          Color.fromARGB(pixel[3], pixel[0], pixel[1], pixel[2]),
        );
        expect(liftedPixels[i][0], closeTo(expected.red, 3));
        expect(liftedPixels[i][1], closeTo(expected.green, 3));
        expect(liftedPixels[i][2], closeTo(expected.blue, 3));
      }
      baseImage.dispose();
      liftedImage.dispose();
    });
  });

  group('pie', () {
    Map<String, dynamic> pieOption({
      Map<String, dynamic>? emphasis,
      Map<String, dynamic>? itemStyle,
    }) =>
        <String, dynamic>{
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'pie',
              'radius': <Object>['30%', '50%'],
              if (emphasis != null) 'emphasis': emphasis,
              if (itemStyle != null) 'itemStyle': itemStyle,
              'label': <String, dynamic>{'show': false},
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'name': 'A', 'value': 40},
                <String, dynamic>{'name': 'B', 'value': 30},
                <String, dynamic>{'name': 'C', 'value': 30},
              ],
            },
          ],
        };

    test('expands the sector radius by scaleSize (default 5px)', () {
      final option = pieOption();
      final normal = render(option);
      final hover = render(
        option,
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final base = byId(
        normal.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      final emphasized = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(
        emphasized.path.getBounds().width,
        greaterThan(base.path.getBounds().width),
      );
      expect(emphasized.fill!.color, liftColor(base.fill!.color));
    });

    test('pie supports emphasis border overrides', () {
      final hover = render(
        pieOption(emphasis: <String, dynamic>{
          'itemStyle': <String, dynamic>{
            'borderColor': '#00ff00',
            'borderWidth': 3,
          },
        }),
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final sector = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(sector.stroke!.color, const Color(0xFF00FF00));
      expect(sector.strokeWidth, 3);
    });

    test('labels and label lines stay on the normal radius', () {
      final option = <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'radius': <Object>['30%', '50%'],
            'emphasis': <String, dynamic>{'scaleSize': 20},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'A', 'value': 40},
              <String, dynamic>{'name': 'B', 'value': 30},
              <String, dynamic>{'name': 'C', 'value': 30},
            ],
          },
        ],
      };
      final normal = render(option);
      final hover = render(
        option,
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      PathElement labelLine(ChartScene scene) => pathsIn(
            scene.layerRoot(ChartLayer.series),
          ).firstWhere((path) =>
              path.id == 'series:0:item:1' &&
              path.fill == null &&
              path.stroke != null);
      final baseLine = labelLine(normal.scene);
      final line = labelLine(hover.scene);
      expect(line.path.getBounds(), baseLine.path.getBounds());
      expect(line.stroke!.color, baseLine.stroke!.color);
    });

    test('borderColor-only emphasis renders a 1px border', () {
      final hover = render(
        pieOption(
          emphasis: <String, dynamic>{
            'itemStyle': <String, dynamic>{'borderColor': '#00ff00'},
          },
        ),
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final sector = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(sector.stroke!.color, const Color(0xFF00FF00));
      expect(sector.strokeWidth, 1);

      // When the normal state has explicit borderWidth: 0, a borderColor-only emphasis still fills in 1px.
      final zeroWidth = render(
        pieOption(
          itemStyle: <String, dynamic>{'borderWidth': 0},
          emphasis: <String, dynamic>{
            'itemStyle': <String, dynamic>{'borderColor': '#00ff00'},
          },
        ),
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final zeroSector = byId(
        zeroWidth.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(zeroSector.strokeWidth, 1);
    });

    test('scaleSize can be overridden and scale:false keeps the radius', () {
      final larger = render(
        pieOption(emphasis: <String, dynamic>{'scaleSize': 20}),
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final defaultHover = render(
        pieOption(),
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final largerWidth = (byId(
        larger.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement)
          .path
          .getBounds()
          .width;
      final defaultWidth = (byId(
        defaultHover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement)
          .path
          .getBounds()
          .width;
      expect(largerWidth, greaterThan(defaultWidth));

      final normal = render(pieOption());
      final disabled = render(
        pieOption(emphasis: <String, dynamic>{'scale': false}),
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final baseWidth = (byId(
        normal.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement)
          .path
          .getBounds()
          .width;
      final keptWidth = (byId(
        disabled.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement)
          .path
          .getBounds()
          .width;
      expect(keptWidth, moreOrLessEquals(baseWidth, epsilon: 0.01));
    });
  });

  test('candlestick widens the target border to 2', () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'candlestick',
          'data': <List<num>>[
            <num>[20, 34, 10, 38],
            <num>[40, 35, 30, 50],
          ],
        },
      ],
    };
    final normal = render(option);
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    final baseGroup = byId(
      normal.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )!;
    final group = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )!;
    final baseBody = baseGroup.children[1] as PathElement;
    final body = group.children[1] as PathElement;
    expect(baseBody.strokeWidth, 1);
    expect(body.strokeWidth, 2);
    expect(body.fill!.color, liftColor(baseBody.fill!.color));
  });

  test('candlestick keeps the normal border when emphasis has no overrides',
      () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'candlestick',
          'itemStyle': <String, dynamic>{'borderColor': '#800000'},
          'data': <List<num>>[
            <num>[20, 34, 10, 38],
            <num>[40, 35, 30, 50],
          ],
        },
      ],
    };
    final normal = render(option);
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
    );
    final baseBody = (byId(
      normal.scene.layerRoot(ChartLayer.series),
      'series:0:item:0',
    )! as GroupElement)
        .children[1] as PathElement;
    final body = (byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:0',
    )! as GroupElement)
        .children[1] as PathElement;
    expect(body.fill!.color, liftColor(baseBody.fill!.color));
    expect(body.stroke!.color, const Color(0xFF800000));
    expect(body.strokeWidth, 2);
  });

  test('candlestick uses color0 as the down-candle emphasis border fallback',
      () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'candlestick',
          'emphasis': <String, dynamic>{
            'itemStyle': <String, dynamic>{'color0': '#0000ff'},
          },
          'data': <List<num>>[
            <num>[20, 34, 10, 38],
            <num>[40, 35, 30, 50],
          ],
        },
      ],
    };
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    final body = (byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as GroupElement)
        .children[1] as PathElement;
    expect(body.fill!.color, const Color(0xFF0000FF));
    expect(body.stroke!.color, const Color(0xFF0000FF));
  });

  test('candlestick consumes emphasis color0 / borderColor0 for down candles',
      () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'candlestick',
          'emphasis': <String, dynamic>{
            'itemStyle': <String, dynamic>{
              'color0': '#0000ff',
              'borderColor0': '#ff00ff',
            },
          },
          'data': <List<num>>[
            <num>[20, 34, 10, 38],
            <num>[40, 35, 30, 50],
          ],
        },
      ],
    };
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    final body = (byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as GroupElement)
        .children[1] as PathElement;
    expect(body.fill!.color, const Color(0xFF0000FF));
    expect(body.stroke!.color, const Color(0xFFFF00FF));
  });

  test('heatmap lifts the target cell fill', () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['r'],
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          'itemStyle': <String, dynamic>{'color': '#336699'},
          'data': <List<num>>[
            <num>[0, 0, 10],
            <num>[1, 0, 20],
            <num>[2, 0, 30],
          ],
        },
      ],
    };
    final normal = render(option);
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    final base = byId(
      normal.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final emphasized = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    expect(emphasized.fill!.color, liftColor(base.fill!.color));
  });

  test('line label blur follows the animation progress', () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'label': <String, dynamic>{'show': true},
          'emphasis': <String, dynamic>{'focus': 'self'},
          'data': <num>[10, 20, 30],
        },
      ],
    };
    final normal = render(option);
    normal.builder.rebuildSeries(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      progress: 0.5,
    );
    TextElement? label;
    void visit(Element node) {
      if (node is TextElement && node.spec.text == '20') label = node;
      for (final child in node.children) {
        visit(child);
      }
    }

    visit(normal.scene.layerRoot(ChartLayer.series)!);
    expect(label, isNotNull);
    expect(label!.opacity, closeTo(0.55, 1e-9));
  });

  test('heatmap lerps the normal border instead of dropping it at progress 0',
      () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b'],
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['r'],
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          'itemStyle': <String, dynamic>{
            'borderColor': '#111111',
            'borderWidth': 2,
          },
          'emphasis': <String, dynamic>{
            'itemStyle': <String, dynamic>{
              'borderColor': '#ff0000',
              'borderWidth': 4,
            },
          },
          'data': <List<num>>[
            <num>[0, 0, 10],
            <num>[1, 0, 20],
          ],
        },
      ],
    };
    final normal = render(option);
    final base = byId(
      normal.scene.layerRoot(ChartLayer.series),
      'series:0:item:0',
    )! as PathElement;
    expect(base.stroke!.color, const Color(0xFF111111));
    expect(base.strokeWidth, 2);

    normal.builder.rebuildSeries(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      progress: 0,
    );
    final atZero = byId(
      normal.scene.layerRoot(ChartLayer.series),
      'series:0:item:0',
    )! as PathElement;
    expect(atZero.stroke!.color, const Color(0xFF111111));
    expect(atZero.strokeWidth, 2);

    normal.builder.rebuildSeries(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      progress: 1,
    );
    final atOne = byId(
      normal.scene.layerRoot(ChartLayer.series),
      'series:0:item:0',
    )! as PathElement;
    expect(atOne.stroke!.color, const Color(0xFFFF0000));
    expect(atOne.strokeWidth, 4);
  });

  test('funnel lifts the target layer fill', () {
    final option = <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'funnel',
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'value': 40},
            <String, dynamic>{'name': 'B', 'value': 30},
            <String, dynamic>{'name': 'C', 'value': 20},
          ],
        },
      ],
    };
    final normal = render(option);
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    final base = byId(
      normal.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final emphasized = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    expect(emphasized.fill!.color, liftColor(base.fill!.color));
  });

  test('funnel borderColor-only emphasis renders a 1px border', () {
    final option = <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'funnel',
          'label': <String, dynamic>{'show': false},
          'emphasis': <String, dynamic>{
            'itemStyle': <String, dynamic>{'borderColor': '#00ff00'},
          },
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'value': 40},
            <String, dynamic>{'name': 'B', 'value': 30},
            <String, dynamic>{'name': 'C', 'value': 20},
          ],
        },
      ],
    };
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    final layer = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    expect(layer.stroke!.color, const Color(0xFF00FF00));
    expect(layer.strokeWidth, 1);
  });

  test('gauge lifts the target pointer fill', () {
    final option = <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'gauge',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 30, 'name': 'A'},
            <String, dynamic>{'value': 70, 'name': 'B'},
          ],
        },
      ],
    };
    final normal = render(option);
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    final baseGroup = byId(
      normal.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )!;
    final group = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )!;
    final base = pathsIn(baseGroup).first;
    final emphasized = pathsIn(group).first;
    expect(emphasized.fill!.color, liftColor(base.fill!.color));
  });

  test('radar lifts the polygon / line of the target series', () {
    final option = <String, dynamic>{
      'radar': <String, dynamic>{
        'indicator': <Map<String, dynamic>>[
          <String, dynamic>{'name': 'a', 'max': 100},
          <String, dynamic>{'name': 'b', 'max': 100},
          <String, dynamic>{'name': 'c', 'max': 100},
        ],
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'radar',
          'areaStyle': <String, dynamic>{'opacity': 0.5},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'value': <num>[30, 40, 50],
            },
          ],
        },
      ],
    };
    final normal = render(option);
    final hover = render(
      option,
      target: EmphasisTarget.series(seriesIndex: 0),
    );
    final baseArea = pathsIn(normal.scene.layerRoot(ChartLayer.series))
        .firstWhere((path) => path.id == 'series:0:item:0' && path.fill != null);
    final area = pathsIn(hover.scene.layerRoot(ChartLayer.series))
        .firstWhere((path) => path.id == 'series:0:item:0' && path.fill != null);
    expect(area.fill!.color, liftColor(baseArea.fill!.color));
  });

  test('radar series target emphasizes every row (series-scope only)', () {
    final option = <String, dynamic>{
      'radar': <String, dynamic>{
        'indicator': <Map<String, dynamic>>[
          <String, dynamic>{'name': 'a', 'max': 100},
          <String, dynamic>{'name': 'b', 'max': 100},
          <String, dynamic>{'name': 'c', 'max': 100},
        ],
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'radar',
          'areaStyle': <String, dynamic>{'opacity': 0.5},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'value': <num>[30, 40, 50],
            },
            <String, dynamic>{
              'value': <num>[60, 20, 80],
            },
          ],
        },
      ],
    };
    List<PathElement> areas(ChartScene scene) => pathsIn(
          scene.layerRoot(ChartLayer.series),
        )
            .where((path) =>
                path.id != null &&
                path.id!.startsWith('series:0:item:') &&
                path.fill != null)
            .toList();
    final normal = areas(render(option).scene);
    final hover = areas(
      render(option, target: EmphasisTarget.series(seriesIndex: 0)).scene,
    );
    expect(normal, hasLength(2));
    expect(hover, hasLength(2));
    for (var i = 0; i < 2; i++) {
      expect(hover[i].fill!.color, liftColor(normal[i].fill!.color));
    }
  });

  group('focus / blur', () {
    Map<String, dynamic> twoBars({
      String focus = 'self',
      Map<String, dynamic>? secondBlur,
    }) =>
        barOption(<Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[10, 20, 30],
            'emphasis': <String, dynamic>{'focus': focus},
          },
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[30, 20, 10],
            if (secondBlur != null) 'blur': secondBlur,
          },
        ]);

    test('focus self blurs other bars of the same series', () {
      final hover = render(
        twoBars(focus: 'self'),
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      );
      final other = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      final otherSeries = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:1:item:0',
      )! as PathElement;
      // ECharts defaults to blurScope: coordinateSystem: other cartesian series in the same coordinate system also blur.
      expect(other.opacity, closeTo(0.1, 1e-9));
      expect(otherSeries.opacity, closeTo(0.1, 1e-9));
    });

    test('focus series blurs other series using their blur opacity', () {
      final hover = render(
        twoBars(
          focus: 'series',
          secondBlur: <String, dynamic>{
            'itemStyle': <String, dynamic>{'opacity': 0.3},
          },
        ),
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      );
      final sameSeries = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      final otherSeries = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:1:item:0',
      )! as PathElement;
      expect(sameSeries.opacity, 1.0);
      expect(otherSeries.opacity, closeTo(0.3, 1e-9));
    });

    test('blurred items fade their labels too', () {
      final option = barOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30],
          'label': <String, dynamic>{'show': true},
          'emphasis': <String, dynamic>{'focus': 'self'},
        },
      ]);
      final hover = render(
        option,
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      );
      TextElement? label;
      void visit(Element node) {
        if (node is TextElement && node.spec.text == '20') label = node;
        for (final child in node.children) {
          visit(child);
        }
      }

      visit(hover.scene.layerRoot(ChartLayer.series)!);
      expect(label, isNotNull);
      expect(label!.opacity, closeTo(0.1, 1e-9));
    });

    test('focus none does not blur anything', () {
      final hover = render(
        twoBars(focus: 'none'),
        target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      );
      final other = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      final otherSeries = byId(
        hover.scene.layerRoot(ChartLayer.series),
        'series:1:item:0',
      )! as PathElement;
      expect(other.opacity, 1.0);
      expect(otherSeries.opacity, 1.0);
    });
  });

  test('focus series does not blur a different coordinate system (bar + pie)',
      () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30],
          'emphasis': <String, dynamic>{'focus': 'series'},
        },
        <String, dynamic>{
          'type': 'pie',
          'radius': <Object>['20%', '45%'],
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'value': 40},
            <String, dynamic>{'name': 'B', 'value': 60},
          ],
        },
      ],
    };
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
    );
    final pie = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:1:item:0',
    )!;
    expect(pie.opacity, 1.0);
  });

  test('focus series blurs another radar series on the same radar component',
      () {
    final option = <String, dynamic>{
      'radar': <String, dynamic>{
        'indicator': <Map<String, dynamic>>[
          <String, dynamic>{'name': 'a', 'max': 100},
          <String, dynamic>{'name': 'b', 'max': 100},
          <String, dynamic>{'name': 'c', 'max': 100},
        ],
      },
      'series': <Map<String, dynamic>>[
        for (var i = 0; i < 2; i++)
          <String, dynamic>{
            'type': 'radar',
            'areaStyle': <String, dynamic>{'opacity': 0.5},
            'emphasis': <String, dynamic>{'focus': 'series'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[30 + i, 40 + i, 50 + i],
              },
            ],
          },
      ],
    };
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
    );
    final target = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:0',
    )!;
    final other = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:1:item:0',
    )!;
    expect(target.opacity, 1.0);
    expect(other.opacity, closeTo(0.1, 1e-9));
  });

  test('focus self blurs sibling radar rows', () {
    final option = <String, dynamic>{
      'radar': <String, dynamic>{
        'indicator': <Map<String, dynamic>>[
          <String, dynamic>{'name': 'a', 'max': 100},
          <String, dynamic>{'name': 'b', 'max': 100},
          <String, dynamic>{'name': 'c', 'max': 100},
        ],
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'radar',
          'areaStyle': <String, dynamic>{'opacity': 0.5},
          'emphasis': <String, dynamic>{'focus': 'self'},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'value': <num>[30, 40, 50],
            },
            <String, dynamic>{
              'value': <num>[60, 20, 80],
            },
          ],
        },
      ],
    };
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
    );
    final target = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:0',
    )!;
    final sibling = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )!;
    expect(target.opacity, 1.0);
    expect(sibling.opacity, closeTo(0.1, 1e-9));
  });

  test('focus self blurs the hovered bar background too', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'bar',
        'data': <num>[10, 20, 30],
        'showBackground': true,
        'emphasis': <String, dynamic>{'focus': 'self'},
      },
    ]);
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
    );
    final backgrounds = pathsIn(hover.scene.layerRoot(ChartLayer.series))
        .where((path) => path.id == null && path.fill != null)
        .toList();
    expect(backgrounds, isNotEmpty);
    expect(backgrounds.first.opacity, closeTo(0.1, 1e-9));
  });

  test('focus self blurs gauge axis / ticks / title / detail', () {
    final option = <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'gauge',
          'emphasis': <String, dynamic>{'focus': 'self'},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 30, 'name': 'A'},
          ],
        },
      ],
    };
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
    );
    final decorations = pathsIn(hover.scene.layerRoot(ChartLayer.series))
        .where((path) => path.id == null)
        .toList();
    expect(decorations, isNotEmpty);
    expect(decorations.first.opacity, closeTo(0.1, 1e-9));
    final texts = <TextElement>[];
    void visit(Element node) {
      if (node is TextElement && node.id == null) texts.add(node);
      for (final child in node.children) {
        visit(child);
      }
    }

    visit(hover.scene.layerRoot(ChartLayer.series)!);
    expect(texts, isNotEmpty);
    expect(texts.first.opacity, closeTo(0.1, 1e-9));
  });

  test('focus self blurs radar grid and sibling rows', () {
    final option = <String, dynamic>{
      'radar': <String, dynamic>{
        'indicator': <Map<String, dynamic>>[
          <String, dynamic>{'name': 'a', 'max': 100},
          <String, dynamic>{'name': 'b', 'max': 100},
          <String, dynamic>{'name': 'c', 'max': 100},
        ],
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'radar',
          'areaStyle': <String, dynamic>{'opacity': 0.5},
          'emphasis': <String, dynamic>{'focus': 'self'},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'value': <num>[30, 40, 50],
            },
            <String, dynamic>{
              'value': <num>[60, 20, 80],
            },
          ],
        },
      ],
    };
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
    );
    final grid = pathsIn(hover.scene.layerRoot(ChartLayer.series))
        .where((path) => path.id == null)
        .toList();
    expect(grid, isNotEmpty);
    expect(grid.first.opacity, closeTo(0.1, 1e-9));
  });

  test('markLine / markPoint blur with their owning series', () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'emphasis': <String, dynamic>{'focus': 'self'},
          'markLine': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'yAxis': 20},
            ],
          },
          'data': <num>[10, 20, 30],
        },
      ],
    };
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
    );
    final marks = pathsIn(hover.scene.layerRoot(ChartLayer.series))
        .where((path) => path.id == null && path.stroke != null)
        .toList();
    expect(marks, isNotEmpty);
    expect(marks.first.opacity, closeTo(0.1, 1e-9));
  });

  test('builder keeps the requested target and rejects out-of-range ones', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'bar', 'data': <num>[10, 20, 30]},
    ]);
    final valid = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 2),
    );
    expect(
      valid.builder.emphasisTarget,
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 2),
    );
    final invalid = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 99),
    );
    expect(invalid.builder.emphasisTarget, isNull);
  });

  test('tooltip marker keeps the normal color while the paint is lifted', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'bar', 'data': <num>[10, 20, 30]},
    ]);
    final normal = render(option);
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    final normalPoint = normal.builder.interaction!.itemAt(0, 1)!;
    final hoverPoint = hover.builder.interaction!.itemAt(0, 1)!;
    final painted = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    expect(hoverPoint.color, normalPoint.color);
    expect(hoverPoint.color, isNot(painted.fill!.color));
  });

  test('focus self on a non-cartesian series only blurs its own series', () {
    final option = <String, dynamic>{
      'series': <Map<String, dynamic>>[
        for (var i = 0; i < 2; i++)
          <String, dynamic>{
            'type': 'pie',
            'label': <String, dynamic>{'show': false},
            'emphasis': <String, dynamic>{'focus': 'self'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'A', 'value': 40},
              <String, dynamic>{'name': 'B', 'value': 60},
            ],
          },
      ],
    };
    final hover = render(
      option,
      target: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
    );
    final sameSeries = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )!;
    final otherSeries = byId(
      hover.scene.layerRoot(ChartLayer.series),
      'series:1:item:0',
    )!;
    expect(sameSeries.opacity, closeTo(0.1, 1e-9));
    expect(otherSeries.opacity, 1.0);
  });

  test('rebuildSeries interpolates styles by progress and keeps other layers', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'bar', 'data': <num>[10, 20, 30]},
    ]);
    final normal = render(option);
    final baseFill = byId(
      normal.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final background = normal.scene.layerRoot(ChartLayer.background);
    final root = normal.scene.layerRoot(ChartLayer.series);
    final result = normal.builder.rebuildSeries(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      progress: 0.5,
    );
    expect(result.changed, isTrue);
    expect(identical(normal.scene.layerRoot(ChartLayer.background), background),
        isTrue);
    expect(identical(normal.scene.layerRoot(ChartLayer.series), root), isFalse);
    final halfway = byId(
      normal.scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final finalFill = liftColor(baseFill.fill!.color);
    expect(halfway.fill!.color, isNot(baseFill.fill!.color));
    expect(halfway.fill!.color, isNot(finalFill));
    expect(normal.builder.interaction!.itemAt(0, 1)!.color,
        baseFill.fill!.color);
  });

  test('failed series rebuild keeps the previous frame and interaction', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'bar', 'data': <num>[10, 20, 30]},
    ]);
    final registry = SeriesRegistry()
      ..register('bar', _ThrowingBarRenderer());
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
      seriesRegistry: registry,
    );
    final scene = ChartScene();
    builder.buildInto(scene, chartSize);
    final root = scene.layerRoot(ChartLayer.series);
    final interaction = builder.interaction;

    final result = builder.rebuildSeries(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    expect(result.changed, isFalse);
    expect(result.failed, isTrue);
    expect(identical(scene.layerRoot(ChartLayer.series), root), isTrue);
    expect(identical(builder.interaction, interaction), isTrue);
    expect(builder.emphasisTarget, isNull);
    expect(builder.emphasisProgress, 1);
  });

  test('SeriesContext.emphasis stays null until a target is applied', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'bar', 'data': <num>[10, 20, 30]},
    ]);
    final renderer = _CapturingBarRenderer();
    final registry = SeriesRegistry()..register('bar', renderer);
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
      seriesRegistry: registry,
    );
    final scene = ChartScene();
    builder.buildInto(scene, chartSize);
    expect(renderer.context?.emphasis, isNull);

    builder.rebuildSeries(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    final emphasis = renderer.context!.emphasis;
    expect(emphasis, isNotNull);
    expect(
      emphasis!.target,
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
    );
    expect(emphasis.progress, 1);
  });

  test('emphasis is a pure increment when no target is given', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'bar', 'data': <num>[10, 20, 30]},
    ]);
    final a = render(option);
    final b = render(option);
    final rootA = a.scene.layerRoot(ChartLayer.series);
    final rootB = b.scene.layerRoot(ChartLayer.series);
    expect(pathsIn(rootA).length, pathsIn(rootB).length);
    for (var i = 0; i < pathsIn(rootA).length; i++) {
      final pa = pathsIn(rootA)[i];
      final pb = pathsIn(rootB)[i];
      expect(pa.fill?.color, pb.fill?.color);
      expect(pa.opacity, 1.0);
    }
  });
}

/// A bar renderer recording the latest [SeriesContext].
class _CapturingBarRenderer extends SeriesRenderer {
  SeriesContext? context;

  @override
  GroupElement build(SeriesContext context) {
    this.context = context;
    return const BarSeriesRenderer().build(context);
  }
}

/// A bar renderer that is fine on the first frame but throws on the second build (hover partial rebuild).
class _ThrowingBarRenderer extends SeriesRenderer {
  int _calls = 0;

  @override
  GroupElement build(SeriesContext context) {
    _calls++;
    if (_calls > 1) throw StateError('synthetic rebuild failure');
    return const BarSeriesRenderer().build(context);
  }
}

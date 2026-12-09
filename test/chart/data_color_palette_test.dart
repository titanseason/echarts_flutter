import 'dart:ui' show Color;

import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/data_color_palette.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// ECharts-convention contract for the shared palette resolver.
///
/// **Invariants**
/// - Global series scope: explicitly colored series take no slot; same-named series reuse the same color / slot;
///   a line's `lineStyle.color` does not block taking a slot (ECharts `visualStyleAccessPath`
///   is itemStyle).
/// - Per-item scope: grouped by `type + colorBy`; same-named data items are reused; explicit item colors /
///   visualMap hits take no slot.
void main() {
  DataColorPalette paletteFor(Map<String, dynamic> option) {
    final model = ChartModel.parse(option);
    return DataColorPalette(
      series: model.series,
      palette: ThemeModel.light.colorPalette,
      option: option,
      visualMapFallbackColors: ThemeModel.light.gradientColor,
    );
  }

  Map<String, dynamic> cartesian(List<Map<String, dynamic>> series) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': series,
    };
  }

  final palette = ThemeModel.light.colorPalette;

  test('explicit itemStyle color does not consume a series slot', () {
    final colors = paletteFor(cartesian(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'name': 'A',
        'itemStyle': <String, dynamic>{'color': '#ff0000'},
        'data': <num>[1, 2, 3],
      },
      <String, dynamic>{
        'type': 'line',
        'name': 'B',
        'data': <num>[3, 2, 1],
      },
    ]));
    expect(colors.colorForSeries(0), const Color(0xFFFF0000));
    // Explicit colors take no slot, so B still starts from palette[0].
    expect(colors.paletteSlotForSeries(1), 0);
    expect(colors.colorForSeries(1), palette[0]);
  });

  test('gradient itemStyle.color is explicit and keeps the gradient fill', () {
    final colors = paletteFor(cartesian(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'bar',
        'name': 'Gradient',
        'itemStyle': <String, dynamic>{
          'color': <String, dynamic>{
            'type': 'linear',
            'x': 0,
            'y': 0,
            'x2': 0,
            'y2': 1,
            'colorStops': <Map<String, dynamic>>[
              <String, dynamic>{'offset': 0, 'color': '#14c8d4'},
              <String, dynamic>{'offset': 1, 'color': '#43eec6'},
            ],
          },
        },
        'data': <num>[1, 2, 3],
      },
      <String, dynamic>{
        'type': 'bar',
        'name': 'Palette',
        'data': <num>[3, 2, 1],
      },
    ]));
    // ECharts `seriesStyleTask` only truthiness-checks `itemStyle.color`: a gradient object
    // is also an explicit color and does not advance the palette slot; the representative color is the first stop.
    expect(colors.colorForSeries(0), const Color(0xFF14C8D4));
    expect(colors.paletteSlotForSeries(1), 0);
    expect(colors.colorForSeries(1), palette[0]);
    final fill = colors.fillForSeries(0);
    expect(fill, isNotNull);
    expect(fill!.isGradient, isTrue);
    expect(fill.gradient!.colors, const <Color>[
      Color(0xFF14C8D4),
      Color(0xFF43EEC6),
    ]);
    expect(fill.gradient!.stops, const <double>[0, 1]);
    // Solid-color series have no gradient.
    expect(colors.fillForSeries(1), isNull);
  });

  test('line lineStyle.color still consumes a slot (ECharts itemStyle fill)', () {
    final colors = paletteFor(cartesian(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'name': 'A',
        'lineStyle': <String, dynamic>{'color': '#ff0000'},
        'data': <num>[1, 2, 3],
      },
      <String, dynamic>{
        'type': 'line',
        'name': 'B',
        'data': <num>[3, 2, 1],
      },
    ]));
    expect(colors.colorForSeries(0), const Color(0xFFFF0000));
    expect(colors.paletteSlotForSeries(1), 1);
    expect(colors.colorForSeries(1), palette[1]);
  });

  test('same series name reuses the first assigned color', () {
    final colors = paletteFor(cartesian(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'name': 'D',
        'data': <num>[1, 2, 3],
      },
      <String, dynamic>{
        'type': 'line',
        'name': 'D',
        'data': <num>[3, 2, 1],
      },
    ]));
    expect(colors.colorForSeries(0), palette[0]);
    expect(colors.colorForSeries(1), palette[0]);
    expect(colors.paletteSlotForSeries(1), 0);
  });

  test('same data item name shares one color across pie series', () {
    final colors = paletteFor(<String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pie',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'Shared', 'value': 1},
            <String, dynamic>{'name': 'A', 'value': 1},
          ],
        },
        <String, dynamic>{
          'type': 'pie',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'Shared', 'value': 1},
            <String, dynamic>{'name': 'B', 'value': 1},
          ],
        },
      ],
    });
    expect(colors.colorForData(0, 0), palette[0]);
    expect(colors.colorForData(0, 1), palette[1]);
    // The second pie's "shared" slice reuses palette[0]; B takes the next slot, palette[2].
    expect(colors.colorForData(1, 0), palette[0]);
    expect(colors.colorForData(1, 1), palette[2]);
  });

  test('explicit data item color does not consume a data slot', () {
    final colors = paletteFor(<String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pie',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'A',
              'value': 1,
              'itemStyle': <String, dynamic>{'color': '#ff0000'},
            },
            <String, dynamic>{'name': 'B', 'value': 1},
          ],
        },
        <String, dynamic>{
          'type': 'pie',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'C', 'value': 1},
          ],
        },
      ],
    });
    expect(colors.colorForData(0, 0), const Color(0xFFFF0000));
    expect(colors.colorForData(0, 1), palette[0]);
    expect(colors.colorForData(1, 0), palette[1]);
  });

  test('colorBy series uses one color for every data item', () {
    final colors = paletteFor(<String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pie',
          'colorBy': 'series',
          'name': 'S',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'value': 1},
            <String, dynamic>{'name': 'B', 'value': 1},
          ],
        },
      ],
    });
    expect(colors.colorForData(0, 0), palette[0]);
    expect(colors.colorForData(0, 1), palette[0]);
    expect(colors.colorForSeries(0), palette[0]);
  });

  test('visualMap colored data items do not consume a data slot', () {
    final colors = paletteFor(<String, dynamic>{
      'visualMap': <String, dynamic>{
        'min': 0,
        'max': 100,
        'dimension': 0,
        'inRange': <String, dynamic>{
          'color': <String>['#00ff00', '#ff0000'],
        },
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'funnel',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'value': 10},
            <String, dynamic>{'name': 'B', 'value': 50},
          ],
        },
      ],
    });
    // Both data items are visualMap hits (dimension 0 = scalar value) and take no slot.
    // Flutter `Color.lerp` and zrender `stringify` differ by ±1 in rounding.
    void near(Color actual, int r, int g, int b) {
      expect(actual.red, closeTo(r, 1));
      expect(actual.green, closeTo(g, 1));
      expect(actual.blue, closeTo(b, 1));
    }

    near(colors.colorForData(0, 0), 26, 230, 0);
    near(colors.colorForData(0, 1), 128, 128, 0);
  });

  group('boxplot legend stroke color', () {
    List<Map<String, dynamic>> boxSeriesData() => <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'boxplot',
            'name': 'Box',
            'data': <List<num>>[
              <num>[20, 40, 50, 60, 80],
            ],
          },
        ];

    test('series itemStyle.borderColor wins over the palette', () {
      final colors = paletteFor(cartesian(<Map<String, dynamic>>[
        <String, dynamic>{
          ...boxSeriesData().single,
          'itemStyle': <String, dynamic>{
            'color': '#ffffff',
            'borderColor': '#ff8800',
          },
        },
      ]));
      // ECharts `visualDrawType: 'stroke'`: legend color = borderColor; an explicit stroke color
      // takes no slot, so later series still start from palette[0].
      expect(colors.colorForSeries(0), const Color(0xFFFF8800));
      expect(colors.paletteSlotForSeries(0), 0);
    });

    test('data-level borderColor is ignored by the legend (palette kept)', () {
      final colors = paletteFor(cartesian(<Map<String, dynamic>>[
        <String, dynamic>{
          ...boxSeriesData().single,
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'value': <num>[20, 40, 50, 60, 80],
              'itemStyle': <String, dynamic>{'borderColor': '#123456'},
            },
          ],
        },
      ]));
      // ECharts `LegendView` only reads a series' `itemVisualStyle.stroke`;
      // an item's borderColor only affects the box stroke, not legend colors.
      expect(colors.colorForSeries(0), palette[0]);
      // Item stroke colors do not affect global slots: a boxplot still consumes one slot.
      expect(colors.paletteSlotForSeries(0), 0);
    });

    test('without borderColor the palette stroke is kept', () {
      final colors = paletteFor(cartesian(boxSeriesData()));
      expect(colors.colorForSeries(0), palette[0]);
    });

    test('itemStyle.color alone does not color the legend (fill is white)', () {
      final colors = paletteFor(cartesian(<Map<String, dynamic>>[
        <String, dynamic>{
          ...boxSeriesData().single,
          'itemStyle': <String, dynamic>{'color': '#ff0000'},
        },
      ]));
      // Setting only fill (red) does not change the stroke convention: the legend still uses the palette stroke color.
      expect(colors.colorForSeries(0), palette[0]);
    });
  });
}

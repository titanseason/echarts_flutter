import 'dart:ui' show Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Series root-level draw order contract (ECharts `allocateZ` + zrender `Storage`).
///
/// **Invariants**
/// - Draw order = `(zlevel, z, z2, declaration order)` ascending: larger `z` / `z2` are drawn later.
/// - Default `z`: `line` 3, other series 2; default `zlevel` 0.
/// - Default `z2`: bar / pictorialBar / heatmap 1; pie / funnel / parallel /
///   line 10; boxplot / scatter / radar / candlestick 100; gauge / chord 2;
///   themeRiver and others 0.
/// - Explicit `series.z` / `series.z2` win over type defaults.
/// - With equal `zlevel` / `z` / `z2`, declaration order is kept; `zlevel` always wins over `z`.
/// - `z` / `z2` / `zlevel` only accept finite numbers; NaN / Infinity fall back to defaults.
/// - Reordering only affects add order: palette / SeriesPoint data indices / stack accumulation still follow
///   declaration order, so drawn colors and stack vertices are unchanged.
void main() {
  ChartBuilder builderFor(Map<String, dynamic> option) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
      interaction: const ChartInteractionState(),
    );
  }

  Map<String, dynamic> barOption(List<Map<String, dynamic>> series) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': series,
    };
  }

  GroupElement seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series)! as GroupElement;

  List<String?> orderOf(ChartScene scene) => <String?>[
        for (final child in seriesRoot(scene).children) child.id,
      ];

  Element groupById(ChartScene scene, int seriesIndex) =>
      seriesRoot(scene).children.firstWhere(
            (child) => child.id == 'series-root:$seriesIndex',
          );

  List<PathElement> pathsIn(Element root) {
    final paths = <PathElement>[];
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
  }

  test('explicit z reorders series: larger z is painted last (on top)', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'bar',
        'z': 5,
        'data': <num>[1, 2, 3]
      },
      <String, dynamic>{
        'type': 'bar',
        'data': <num>[3, 2, 1]
      },
    ]);
    final scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(400, 300));

    // series1 defaults to z=2 and is drawn first; series0 has explicit z=5 and is drawn later.
    expect(orderOf(scene), <String>['series-root:1', 'series-root:0']);
  });

  test('zlevel takes precedence over z', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'bar',
        'zlevel': 1,
        'z': 0,
        'data': <num>[1, 2, 3],
      },
      <String, dynamic>{
        'type': 'bar',
        'zlevel': 0,
        'z': 100,
        'data': <num>[3, 2, 1],
      },
    ]);
    final scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(400, 300));

    // series1 at zlevel 0 is entirely below series0 at zlevel 1; z is not compared across levels.
    expect(orderOf(scene), <String>['series-root:1', 'series-root:0']);
  });

  test('equal z keeps declaration order', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'bar',
        'data': <num>[1, 2, 3]
      },
      <String, dynamic>{
        'type': 'bar',
        'z': 2,
        'data': <num>[3, 2, 1]
      },
      <String, dynamic>{
        'type': 'bar',
        'data': <num>[2, 1, 3]
      },
    ]);
    final scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(400, 300));

    expect(orderOf(scene),
        <String>['series-root:0', 'series-root:1', 'series-root:2']);
  });

  test('line default z=3 paints above bar z=2 regardless of declaration', () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3]
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[3, 2, 1]
        },
      ],
    };
    final scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(400, 300));

    // Declaration order is line -> bar, but bar with z=2 is drawn first and line with z=3 later (on top).
    expect(orderOf(scene), <String>['series-root:1', 'series-root:0']);
  });

  test('pie z2=10 paints above bar z2=1 in both declaration orders', () {
    Map<String, dynamic> pie() => <String, dynamic>{
          'type': 'pie',
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'a', 'value': 1},
          ],
        };
    Map<String, dynamic> bar() => <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
        };

    final barFirst = ChartScene();
    builderFor(barOption(<Map<String, dynamic>>[bar(), pie()]))
        .buildInto(barFirst, const Size(400, 300));
    expect(orderOf(barFirst), <String>['series-root:0', 'series-root:1']);

    final pieFirst = ChartScene();
    builderFor(barOption(<Map<String, dynamic>>[pie(), bar()]))
        .buildInto(pieFirst, const Size(400, 300));
    // Within the same z=2, pie's z2=10 > bar's z2=1, so the pie is drawn later.
    expect(orderOf(pieFirst), <String>['series-root:1', 'series-root:0']);
  });

  test('scatter z2=100 paints above bar z2=1 in both declaration orders', () {
    Map<String, dynamic> scatter() => <String, dynamic>{
          'type': 'scatter',
          'data': <List<num>>[
            <num>[0, 1],
            <num>[1, 2],
          ],
        };
    Map<String, dynamic> bar() => <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
        };

    final barFirst = ChartScene();
    builderFor(barOption(<Map<String, dynamic>>[bar(), scatter()]))
        .buildInto(barFirst, const Size(400, 300));
    expect(orderOf(barFirst), <String>['series-root:0', 'series-root:1']);

    final scatterFirst = ChartScene();
    builderFor(barOption(<Map<String, dynamic>>[scatter(), bar()]))
        .buildInto(scatterFirst, const Size(400, 300));
    expect(orderOf(scatterFirst), <String>['series-root:1', 'series-root:0']);
  });

  test('boxplot z2=100 paints above bar z2=1 in both declaration orders', () {
    Map<String, dynamic> boxplot() => <String, dynamic>{
          'type': 'boxplot',
          'data': <Object?>[
            <num>[20, 40, 50, 60, 80],
          ],
        };
    Map<String, dynamic> bar() => <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
        };

    final barFirst = ChartScene();
    builderFor(barOption(<Map<String, dynamic>>[bar(), boxplot()]))
        .buildInto(barFirst, const Size(400, 300));
    expect(orderOf(barFirst), <String>['series-root:0', 'series-root:1']);

    final boxFirst = ChartScene();
    builderFor(barOption(<Map<String, dynamic>>[boxplot(), bar()]))
        .buildInto(boxFirst, const Size(400, 300));
    // Same z=2: boxplot's z2=100 > bar's z2=1, so the box is drawn later (covering the bar).
    expect(orderOf(boxFirst), <String>['series-root:1', 'series-root:0']);
  });

  test('default z2 matches ECharts boxplot / chord element z2', () {
    expect(ChartBuilder.defaultSeriesZ2('boxplot'), 100);
    expect(ChartBuilder.defaultSeriesZ2('chord'), 2);
  });

  test('explicit z can still reverse line above bar', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <num>[1, 2, 3]
      },
      <String, dynamic>{
        'type': 'bar',
        'z': 5,
        'data': <num>[3, 2, 1]
      },
    ]);
    final scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(400, 300));

    // line defaults to z=3 and is drawn first; bar has explicit z=5 and is drawn later.
    expect(orderOf(scene), <String>['series-root:0', 'series-root:1']);
  });

  test('explicit z2 overrides the type default within the same z', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'pie',
        'label': <String, dynamic>{'show': false},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'name': 'a', 'value': 1},
        ],
      },
      <String, dynamic>{
        'type': 'bar',
        'z2': 100,
        'data': <num>[1, 2, 3]
      },
    ]);
    final scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(400, 300));

    // pie z2=10 < bar's explicit z2=100: the bar is drawn later, on top of the pie.
    expect(orderOf(scene), <String>['series-root:0', 'series-root:1']);
  });

  test('non-finite z / zlevel fall back to defaults', () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'bar',
        'z': double.nan,
        'zlevel': double.infinity,
        'data': <num>[1, 2, 3],
      },
      <String, dynamic>{
        'type': 'bar',
        'data': <num>[3, 2, 1]
      },
    ]);
    final scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(400, 300));

    // Both fall back to (zlevel 0, z 2), in declaration order.
    expect(orderOf(scene), <String>['series-root:0', 'series-root:1']);
  });

  test(
      'stack accumulation and palette stay on declaration indices after reorder',
      () {
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'bar',
        'stack': 's',
        'z': 10,
        'data': <num>[10, 10, 10],
      },
      <String, dynamic>{
        'type': 'bar',
        'stack': 's',
        'data': <num>[5, 5, 5],
      },
    ]);
    final scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(400, 300));

    // series0 with z=10 is drawn above series1, but the stack baseline still accumulates in declaration order.
    expect(orderOf(scene), <String>['series-root:1', 'series-root:0']);

    final lower = pathsIn(groupById(scene, 0));
    final upper = pathsIn(groupById(scene, 1));
    expect(lower, hasLength(3));
    expect(upper, hasLength(3));

    final palette = ThemeModel.light.colorPalette;
    for (final path in lower) {
      expect(path.fill!.color, palette[0]);
    }
    for (final path in upper) {
      expect(path.fill!.color, palette[1]);
    }
    // series1's bar bottom = series0's bar top (same category, same x position).
    for (var i = 0; i < 3; i++) {
      final lowerRect = lower[i].path.getBounds();
      final upperRect = upper[i].path.getBounds();
      expect(upperRect.left, closeTo(lowerRect.left, 0.01));
      expect(upperRect.width, closeTo(lowerRect.width, 0.01));
      expect(upperRect.bottom, closeTo(lowerRect.top, 0.01));
    }
  });

  test('multiple pies keep declaration order (same default z/z2)', () {
    // Same-type pies share defaults z=2 / z2=10 and are still drawn in declaration order.
    final scene = ChartScene();
    builderFor(<String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pie',
          'data': <Object?>[
            <String, dynamic>{'name': 'a', 'value': 1},
          ],
        },
        <String, dynamic>{
          'type': 'pie',
          'data': <Object?>[
            <String, dynamic>{'name': 'b', 'value': 2},
          ],
        },
      ],
    }).buildInto(scene, const Size(400, 300));

    expect(orderOf(scene), <String>['series-root:0', 'series-root:1']);
  });

  test('color is not derived from paint order', () {
    // Reverse check: raising the first-declared series to the top layer still colors it by seriesIndex.
    final option = barOption(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'bar',
        'z': 9,
        'data': <num>[1, 2, 3]
      },
      <String, dynamic>{
        'type': 'bar',
        'data': <num>[3, 2, 1]
      },
    ]);
    final scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(400, 300));

    final palette = ThemeModel.light.colorPalette;
    final top = pathsIn(groupById(scene, 0));
    expect(top.first.fill!.color, palette[0]);
    expect(top.first.fill!.color, isNot(palette[1]));
  });
}

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:echarts_flutter_example/chart_support.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// SP6-B3: the option subsets of the official polar examples must be fully consumable by the example's trial-run entry point.
///
/// Covers the core configs of five official examples:
/// - `line-polar` / `line-polar2`: dual value axes + `[radius, angle]`;
/// - `bar-polar-stack`: radius axis category + angle axis value + stacking;
/// - `bar-polar-stack-radial`: angle axis category + radius axis value + stacking;
/// - `scatter-polar-punchCard`: dual category axes + `[radius, angle, value]`.
void main() {
  void expectSupported(String name, Map<String, dynamic> option) {
    expect(
      chartUnsupportedReason(option),
      isNull,
      reason: '$name should be recognized as supported by SP6-B3',
    );
    final ChartScene scene = ChartScene();
    try {
      final ChartModel model = ChartModel.parse(option);
      ChartBuilder(
        model: model,
        theme: ThemeModel.light,
        optionOverrides: option,
        grid: option['grid'],
      ).buildInto(scene, const Size(400, 300));
      expect(scene.layerRoot(ChartLayer.series), isNotNull, reason: name);
    } finally {
      scene.dispose();
    }
  }

  test('official polar line examples build', () {
    final List<List<num>> data = <List<num>>[
      for (var i = 0; i <= 100; i++)
        <num>[
          5 * (1 + 0.5 * (i / 100)),
          i / 100 * 360,
        ],
    ];
    expectSupported('line-polar', <String, dynamic>{
      'polar': <String, dynamic>{},
      'tooltip': <String, dynamic>{
        'trigger': 'axis',
        'axisPointer': <String, dynamic>{'type': 'cross'},
      },
      'angleAxis': <String, dynamic>{'type': 'value', 'startAngle': 0},
      'radiusAxis': <String, dynamic>{},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'coordinateSystem': 'polar',
          'name': 'line',
          'type': 'line',
          'data': data,
        },
      ],
    });

    expectSupported('line-polar2', <String, dynamic>{
      'polar': <String, dynamic>{
        'center': <String>['50%', '54%'],
      },
      'angleAxis': <String, dynamic>{'type': 'value', 'startAngle': 0},
      'radiusAxis': <String, dynamic>{'min': 0},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'coordinateSystem': 'polar',
          'name': 'line',
          'type': 'line',
          'showSymbol': false,
          'data': <List<num>>[
            <num>[0, 0],
            <num>[0.5, 90],
            <num>[0, 180],
            <num>[-0.5, 270],
            <num>[0, 360],
          ],
        },
      ],
    });
  });

  test('official polar bar stack examples build', () {
    expectSupported('bar-polar-stack', <String, dynamic>{
      'angleAxis': <String, dynamic>{},
      'radiusAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['Mon', 'Tue', 'Wed', 'Thu'],
        'z': 10,
      },
      'polar': <String, dynamic>{},
      'legend': <String, dynamic>{
        'show': true,
        'data': <String>['A', 'B', 'C'],
      },
      'series': <Map<String, dynamic>>[
        for (final entry in <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'A',
            'data': <num>[1, 2, 3, 4]
          },
          <String, dynamic>{
            'name': 'B',
            'data': <num>[2, 4, 6, 8]
          },
          <String, dynamic>{
            'name': 'C',
            'data': <num>[1, 2, 3, 4]
          },
        ])
          <String, dynamic>{
            'type': 'bar',
            'coordinateSystem': 'polar',
            'stack': 'a',
            ...entry,
          },
      ],
    });

    expectSupported('bar-polar-stack-radial', <String, dynamic>{
      'angleAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
      },
      'radiusAxis': <String, dynamic>{},
      'polar': <String, dynamic>{},
      'legend': <String, dynamic>{
        'show': true,
        'data': <String>['A', 'B', 'C'],
      },
      'series': <Map<String, dynamic>>[
        for (final entry in <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'A',
            'data': <num>[1, 2, 3, 4, 3, 5, 1],
          },
          <String, dynamic>{
            'name': 'B',
            'data': <num>[2, 4, 6, 1, 3, 2, 1],
          },
          <String, dynamic>{
            'name': 'C',
            'data': <num>[1, 2, 3, 4, 1, 2, 5],
          },
        ])
          <String, dynamic>{
            'type': 'bar',
            'coordinateSystem': 'polar',
            'stack': 'a',
            ...entry,
          },
      ],
    });
  });

  test('scatter punch card on two category axes builds', () {
    expectSupported('scatter-polar-punchCard', <String, dynamic>{
      'polar': <String, dynamic>{},
      'angleAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['12a', '1a', '2a', '3a'],
        'boundaryGap': false,
        'splitLine': <String, dynamic>{'show': true},
        'axisLine': <String, dynamic>{'show': false},
      },
      'radiusAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['Saturday', 'Friday', 'Thursday'],
        'axisLine': <String, dynamic>{'show': false},
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'Punch Card',
          'type': 'scatter',
          'coordinateSystem': 'polar',
          // The official example uses a function; this subset doesn't run callbacks and falls back to the default symbol size.
          'symbolSize': (Object? value) => 10,
          'data': <List<num>>[
            <num>[0, 0, 5],
            <num>[1, 1, 2],
            <num>[2, 3, 7],
          ],
        },
      ],
    });
  });
}

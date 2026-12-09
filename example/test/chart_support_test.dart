import 'dart:convert';
import 'dart:io';

import 'package:echarts_flutter_example/chart_support.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('calendar visualMap only reports a gap when the controller is visible',
      () {
    final Map<String, dynamic> hidden = <String, dynamic>{
      'calendar': <String, dynamic>{},
      'visualMap': <String, dynamic>{'show': false, 'type': 'continuous'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'heatmap', 'data': <dynamic>[]},
      ],
    };
    expect(optionRenderGaps(hidden), isEmpty);

    final Map<String, dynamic> visible = <String, dynamic>{
      ...hidden,
      'visualMap': <String, dynamic>{'type': 'continuous'},
    };
    expect(
      optionRenderGaps(visible),
      contains('calendar 连续型 visualMap 控制器未绘制（颜色映射生效）'),
    );

    // The piecewise form (official calendar-heatmap) is a horizontal legend and is implemented; only the click-to-filter gap remains.
    final Map<String, dynamic> piecewise = <String, dynamic>{
      ...hidden,
      'visualMap': <String, dynamic>{
        'type': 'piecewise',
        'min': 0,
        'max': 1000,
        'orient': 'horizontal',
      },
    };
    expect(
      optionRenderGaps(piecewise),
      <String>['分段 visualMap 点击筛选未实现（图例仅展示，点击不改变图表）'],
    );
  });

  test('dataZoom y initial / interaction window is wired; only none category mode and y slider keep gaps', () {
    Map<String, dynamic> option(
      List<Map<String, dynamic>> dataZoom, {
      String yType = 'value',
    }) =>
        <String, dynamic>{
          'xAxis': <String, dynamic>{'type': 'value'},
          'yAxis': <String, dynamic>{'type': yType},
          'dataZoom': dataZoom,
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'data': <num>[1, 2]
            },
          ],
        };

    // x / y startValue/endValue are all wired up; no gap should be reported anymore.
    expect(
      optionRenderGaps(option(<Map<String, dynamic>>[
        <String, dynamic>{'type': 'inside', 'startValue': 0, 'endValue': 1},
      ])),
      isEmpty,
    );
    expect(
      optionRenderGaps(option(<Map<String, dynamic>>[
        <String, dynamic>{'type': 'inside', 'yAxisIndex': 0, 'startValue': 0},
      ])),
      isEmpty,
    );
    // Percentage start/end y entries also participate in the initial window.
    expect(
      optionRenderGaps(option(<Map<String, dynamic>>[
        <String, dynamic>{'type': 'inside', 'yAxisIndex': 0, 'start': 10},
      ])),
      isEmpty,
    );
    // The category y-axis window is implemented under the default filter; no gap is reported anymore.
    expect(
      optionRenderGaps(option(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'inside',
            'yAxisIndex': 0,
            'start': 10,
            'end': 20,
          },
        ],
        yType: 'category',
      )),
      isEmpty,
    );
    // filterMode:'none' ("only change the axis window, do not drop data") is not implemented and must be disclosed as-is.
    expect(
      optionRenderGaps(option(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'inside',
            'yAxisIndex': 0,
            'filterMode': 'none',
            'start': 10,
            'end': 20,
          },
        ],
        yType: 'category',
      )),
      contains("dataZoom y 轴类目窗口 filterMode:'none'/'empty' 未实现（保持原样）"),
    );
    // A visible y-only slider draws no vertical track; must be disclosed.
    expect(
      optionRenderGaps(option(<Map<String, dynamic>>[
        <String, dynamic>{'type': 'slider', 'yAxisIndex': 0},
      ])),
      contains('dataZoom y 轴 slider 未实现（只绘制 x 轴水平轨道）'),
    );
    // An x + y slider only draws a horizontal track and dragging only updates x; must be disclosed.
    expect(
      optionRenderGaps(option(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'slider',
          'xAxisIndex': 0,
          'yAxisIndex': 0,
        },
      ])),
      contains('dataZoom slider 的 y 轴目标未实现（拖动只更新 x 轴）'),
    );
  });

  test('Continuous visualMap color-mapping gaps cover pie / polar line, excluding bar/scatter/heatmap', () {
    final Map<String, dynamic> bar = <String, dynamic>{
      'visualMap': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'continuous',
          'dimension': 0,
          'inRange': <String, dynamic>{
            'color': <String>['#65B581', '#FFCE34', '#FD665F'],
          },
        },
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'bar'},
      ],
    };
    // bar has consumed continuous visualMap (cartesian / polar).
    expect(
      optionRenderGaps(bar),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );

    // pie has not implemented continuous visualMap yet; cartesian line has consumed it (x / y gradients + symbols).
    final Map<String, dynamic> pie = <String, dynamic>{
      ...bar,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'pie'},
      ],
    };
    expect(
      optionRenderGaps(pie),
      contains('series 连续 visualMap 颜色映射未实现（按调色板着色）'),
    );
    final Map<String, dynamic> line = <String, dynamic>{
      ...bar,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'line'},
      ],
    };
    expect(
      optionRenderGaps(line),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );
    // Continuous mapping for polar lines is explicitly skipped; still disclosed.
    final Map<String, dynamic> polarLine = <String, dynamic>{
      ...bar,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'line', 'coordinateSystem': 'polar'},
      ],
    };
    expect(
      optionRenderGaps(polarLine),
      contains('series 连续 visualMap 颜色映射未实现（按调色板着色）'),
    );

    // radar has consumed continuous visualMap per data item (radar_color.dart).
    final Map<String, dynamic> radar = <String, dynamic>{
      ...bar,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'radar'},
      ],
    };
    expect(
      optionRenderGaps(radar),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );

    // gauge / funnel / boxplot / candlestick take on continuous colors in this round; no gap is reported anymore.
    for (final String type in <String>[
      'gauge',
      'funnel',
      'boxplot',
      'candlestick',
    ]) {
      final Map<String, dynamic> option = <String, dynamic>{
        ...bar,
        'series': <Map<String, dynamic>>[
          <String, dynamic>{'type': type},
        ],
      };
      expect(
        optionRenderGaps(option),
        isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
        reason: type,
      );
    }

    // Cartesian / matrix scatter has consumed continuous visualMap (colors + symbolSize).
    for (final Object? coordinateSystem in <Object?>[
      null,
      'cartesian2d',
      'matrix',
    ]) {
      final Map<String, dynamic> option = <String, dynamic>{
        ...bar,
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            if (coordinateSystem != null) 'coordinateSystem': coordinateSystem,
          },
        ],
      };
      expect(
        optionRenderGaps(option),
        isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
        reason: '$coordinateSystem',
      );
    }

    // calendar / polar scatter still use series colors; still disclosed.
    for (final String coordinateSystem in <String>['calendar', 'polar']) {
      final Map<String, dynamic> option = <String, dynamic>{
        ...bar,
        if (coordinateSystem == 'calendar') 'calendar': <String, dynamic>{},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'coordinateSystem': coordinateSystem,
          },
        ],
      };
      expect(
        optionRenderGaps(option),
        contains('series 连续 visualMap 颜色映射未实现（按调色板着色）'),
        reason: coordinateSystem,
      );
    }

    final Map<String, dynamic> heatmap = <String, dynamic>{
      ...bar,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'heatmap'},
      ],
    };
    expect(
      optionRenderGaps(heatmap),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );

    // parallel has implemented per-row visualMap coloring.
    final Map<String, dynamic> parallel = <String, dynamic>{
      ...bar,
      'parallel': <String, dynamic>{},
      'parallelAxis': <Map<String, dynamic>>[
        <String, dynamic>{'dim': 0},
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'parallel'},
      ],
    };
    expect(
      optionRenderGaps(parallel),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );
  });

  test('pieces-only piecewise is not reported as continuous visualMap', () {
    Map<String, dynamic> option(Map<String, dynamic> visualMap) =>
        <String, dynamic>{
          'visualMap': visualMap,
          'series': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'line'},
          ],
        };

    // line-sections form: type is omitted, piecewise is expressed with pieces only.
    final piecesOnly = option(<String, dynamic>{
      'dimension': 0,
      'pieces': <Map<String, dynamic>>[
        <String, dynamic>{'lte': 6, 'color': 'green'},
        <String, dynamic>{'gt': 6, 'color': 'red'},
      ],
    });
    expect(
      optionRenderGaps(piecesOnly),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );
    expect(
      optionRenderGaps(piecesOnly),
      contains('分段 visualMap 点击筛选未实现（图例仅展示，点击不改变图表）'),
    );
    expect(
      optionRenderGaps(piecesOnly),
      isNot(contains('分段 visualMap 控制器未绘制')),
    );

    // An explicit piecewise has no "控制器未绘制" gap either (C already implements the static legend).
    final explicit = option(<String, dynamic>{
      'type': 'piecewise',
      'pieces': <Map<String, dynamic>>[
        <String, dynamic>{'lte': 6, 'color': 'green'},
      ],
    });
    expect(
      optionRenderGaps(explicit),
      isNot(contains('分段 visualMap 控制器未绘制')),
    );

    // heatmap has implemented splitNumber bucketing + legend; the splitNumber gap should no longer be reported,
    // but click-to-filter is still a real gap.
    final splitNumberHeatmap = <String, dynamic>{
      'visualMap': <String, dynamic>{
        'type': 'piecewise',
        'min': 0,
        'max': 1,
        'splitNumber': 8,
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'heatmap'},
      ],
    };
    expect(
      optionRenderGaps(splitNumberHeatmap),
      isNot(contains('分段 visualMap.splitNumber 未实现（颜色不按数值分档）')),
    );
    expect(
      optionRenderGaps(splitNumberHeatmap),
      contains('分段 visualMap 点击筛选未实现（图例仅展示，点击不改变图表）'),
    );

    // Official LINE-19 / line-sections: type omitted, pieces only split on dimension 0.
    final lineSections = jsonDecode(
      File('assets/options/LINE-19.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(
      optionRenderGaps(lineSections),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );
  });

  test('symbolSize / colorLightness gaps skip consuming scatter', () {
    final Map<String, dynamic> option = <String, dynamic>{
      'visualMap': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'continuous',
          'inRange': <String, dynamic>{
            'symbolSize': <int>[10, 70],
            'colorLightness': <double>[0.2, 0.8],
          },
        },
      ],
    };
    final scatter = <String, dynamic>{
      ...option,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'scatter'},
        <String, dynamic>{'type': 'scatter', 'coordinateSystem': 'matrix'},
      ],
    };
    expect(optionRenderGaps(scatter), isEmpty);

    final bar = <String, dynamic>{
      ...option,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'bar'},
      ],
    };
    expect(
      optionRenderGaps(bar),
      contains('visualMap.inRange.symbolSize 未实现（气泡尺寸不随值变化）'),
    );
    expect(
      optionRenderGaps(bar),
      contains('visualMap.inRange.colorLightness 未实现'),
    );
  });

  test('Continuous visualMap targets by seriesIndex/seriesId without false positives on other series', () {
    final Map<String, dynamic> series = <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'bar', 'id': 'bars'},
        <String, dynamic>{'type': 'heatmap', 'id': 'grid'},
      ],
    };
    final Map<String, dynamic> byIndex = <String, dynamic>{
      ...series,
      'visualMap': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'continuous', 'seriesIndex': 1},
      ],
    };
    expect(
      optionRenderGaps(byIndex),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );

    final Map<String, dynamic> byId = <String, dynamic>{
      ...series,
      'visualMap': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'continuous', 'seriesId': 'grid'},
      ],
    };
    expect(
      optionRenderGaps(byId),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );

    final Map<String, dynamic> targetingBar = <String, dynamic>{
      ...series,
      'visualMap': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'continuous', 'seriesId': 'bars'},
      ],
    };
    // bar has consumed continuous visualMap; no gap is reported anymore.
    expect(
      optionRenderGaps(targetingBar),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );

    // Cartesian line has consumed continuous visualMap; no longer disclosed when targeted at line.
    final Map<String, dynamic> targetingLine = <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'line', 'id': 'lines'},
        <String, dynamic>{'type': 'heatmap', 'id': 'grid'},
      ],
      'visualMap': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'continuous', 'seriesId': 'lines'},
      ],
    };
    expect(
      optionRenderGaps(targetingLine),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );
  });

  test('pie label.rich width constraint no longer discloses a truncation gap', () {
    Map<String, dynamic> pie(Map<String, dynamic> label) {
      return <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'pie', 'label': label},
        ],
      };
    }

    final Map<String, dynamic> rich = <String, dynamic>{
      'fontSize': 10,
    };
    for (final Map<String, dynamic> label in <Map<String, dynamic>>[
      <String, dynamic>{
        'alignTo': 'edge',
        'rich': rich,
      },
      <String, dynamic>{
        'overflow': 'truncate',
        'rich': rich,
      },
      <String, dynamic>{
        'edgeDistance': 10,
        'rich': rich,
      },
      <String, dynamic>{
        'bleedMargin': 5,
        'rich': rich,
      },
    ]) {
      expect(
        optionRenderGaps(pie(label)),
        isNot(contains('pie label.rich 宽度截断未实现（富文本保留全文，仅纯文本截断）')),
        reason: '$label',
      );
    }
  });

  test('rich width truncation no longer discloses a gap for non-pie series', () {
    Map<String, dynamic> bar(Map<String, dynamic> label) {
      return <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'bar', 'label': label},
        ],
      };
    }

    expect(
      optionRenderGaps(bar(<String, dynamic>{
        'width': 40,
        'overflow': 'truncate',
        'rich': <String, dynamic>{
          'a': <String, dynamic>{'fontSize': 10}
        },
      })),
      isNot(contains('label.rich 宽度截断未实现（富文本保留全文，仅纯文本截断）')),
    );
  });

  test('visualMap family fixtures only keep the known piecewise click-filter gap', () {
    const List<String> piecewiseIds = <String>[
      'EX-heatmap-large-piecewise',
      'EX-calendar-heatmap',
    ];
    for (final String id in piecewiseIds) {
      final option = jsonDecode(
        File('assets/options/$id.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(
        optionRenderGaps(option),
        <String>['分段 visualMap 点击筛选未实现（图例仅展示，点击不改变图表）'],
        reason: id,
      );
    }
    final parallel = jsonDecode(
      File('assets/options/PARALLEL-02.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(optionRenderGaps(parallel), isEmpty);
  });

  test('material series gaps are reported', () {
    final List<Map<String, dynamic>> options = <Map<String, dynamic>>[
      <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'pie', 'endAngle': 360},
        ],
      },
      <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'data': <dynamic>[
              <String, dynamic>{'value': 1, 'label': <String, dynamic>{}},
            ],
          },
        ],
      },
      <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'label': <String, dynamic>{'alignTo': 'edge', 'edgeDistance': 10},
            'labelLine': <String, dynamic>{'maxSurfaceAngle': 80},
          },
        ],
      },
      <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'endLabel': <String, dynamic>{'show': true},
          },
        ],
      },
      <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'colorBy': 'data',
          },
        ],
      },
      <String, dynamic>{
        'visualMap': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'continuous',
            'inRange': <String, dynamic>{
              'symbolSize': <int>[10, 70]
            }
          },
        ],
      },
      <String, dynamic>{
        'xAxis': <Map<String, dynamic>>[
          <String, dynamic>{'breaks': <dynamic>[]},
        ],
      },
      <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'gauge',
            'progress': <String, dynamic>{'show': true},
          },
        ],
      },
      <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'itemStyle': <String, dynamic>{
              'color': <String, dynamic>{'type': 'linear'},
            },
          },
        ],
      },
      <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'label': <String, dynamic>{
              'rotate': 90,
              'position': 'insideBottom',
              'rich': <String, dynamic>{
                'a': <String, dynamic>{'width': 10},
              },
            },
          },
        ],
      },
    ];
    final List<String> gaps = options.expand(optionRenderGaps).toSet().toList();
    expect(gaps, contains('pie endAngle 未实现（startAngle 生效，半圆按整圆绘制）'));
    expect(gaps, contains('pie 数据项级 label/rich 未实现'));
    expect(gaps, contains('scatter colorBy:data 未实现（按系列色）'));
    expect(gaps, contains('visualMap.inRange.symbolSize 未实现（气泡尺寸不随值变化）'));
    expect(gaps, contains('axis.breaks / breakArea 未实现（轴连续）'));
    expect(
      gaps,
      isNot(contains('gauge progress 未实现（只画当前值，不画进度弧）')),
    );
    expect(gaps, contains('itemStyle.color 渐变未实现（回退纯色）'));
    expect(gaps, isNot(contains('标签旋转（label.rotate）未实现')));
    expect(gaps, isNot(contains('label.position:insideBottom 未实现（按顶部）')));
    expect(gaps, contains('rich width/height 固定段盒未实现'));
    expect(
      gaps,
      contains('pie labelLine.maxSurfaceAngle 未实现（显式忽略，引导线保持直线两段）'),
    );
    expect(gaps, isNot(contains('pie label.alignTo:edge 未实现')));
    expect(gaps, isNot(contains('pie 标签避让/边距未实现')));

    final List<String> extra = <Map<String, dynamic>>[
      <String, dynamic>{
        'radar': <Map<String, dynamic>>[
          <String, dynamic>{},
          <String, dynamic>{
            'axisLabel': <String, dynamic>{'show': true}
          },
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'radarIndex': 1,
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'Beijing',
                'value': <int>[1, 2],
                'label': <String, dynamic>{},
              },
            ],
          },
        ],
      },
      <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'gauge',
            'pointer': <String, dynamic>{'show': false},
          },
        ],
      },
      <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'scatter', 'symbolRotate': 45},
        ],
      },
      <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'gauge',
            'pointer': <String, dynamic>{'icon': 'image://a.png'},
            'progress': <String, dynamic>{
              'show': true,
              'roundCap': true,
              'itemStyle': <String, dynamic>{
                'color': <String, dynamic>{
                  'type': 'radial',
                  'colorStops': <Map<String, dynamic>>[
                    <String, dynamic>{'offset': 0, 'color': '#fff'},
                  ],
                },
              },
            },
            'axisLine': <String, dynamic>{
              'roundCap': true,
              'lineStyle': <String, dynamic>{
                'color': <String, dynamic>{'type': 'linear'},
              },
            },
            'anchor': <String, dynamic>{
              'show': true,
              'icon': 'image://b.png',
            },
            'detail': <String, dynamic>{'valueAnimation': true},
            'title': <String, dynamic>{'formatter': '{name}'},
          },
        ],
      },
    ].expand(optionRenderGaps).toSet().toList();
    expect(extra, isNot(contains('多 radar 组件未实现（只绘制 radar[0]）')));
    expect(extra, isNot(contains('series.radarIndex != 0 未实现（绘制到 radar[0]）')));
    expect(extra, contains('radar.axisLabel 显式开启未实现（缺省关闭，开启也不绘制）'));
    expect(extra, contains('radar 数据项级 label 未实现'));
    expect(extra, contains('symbolRotate 未实现（symbol 方向固定）'));
    // pointer.show / pointer geometry / anchor / default splitNumber are implemented.
    expect(extra, isNot(contains('gauge pointer.show:false 未实现（仍绘制指针）')));
    expect(extra, isNot(contains('gauge 缺省 splitNumber=5（ECharts 10，主刻度减半）')));
    expect(extra, contains('gauge pointer.icon:image:// 未实现（回退缺省指针几何）'));
    expect(extra, contains('gauge anchor.icon:image:// 未实现（锚点跳过）'));
    // H10 is wired up: roundCap / rich / rotate / tick auto colors are no longer disclosed.
    expect(extra, isNot(contains('gauge progress.roundCap 未实现（进度弧平头）')));
    expect(extra, isNot(contains('gauge axisLine.roundCap 未实现（轴线平头）')));
    expect(extra, isNot(contains('gauge detail.rich 未实现（富文本按字面量）')));
    expect(extra, isNot(contains('gauge axisLabel.rotate:tangential 未实现')));
    expect(extra, isNot(contains("gauge 刻度 color:'auto' 未实现（用主题色）")));
    // Remaining real gaps: non-linear progress gradients, axisLine gradient objects, valueAnimation.
    expect(extra, contains('gauge progress 渐变仅支持线性（radial/conic/image 回退首色）'));
    expect(extra, contains('gauge axisLine 渐变对象未实现（用主题色）'));
    expect(extra, contains('gauge detail.valueAnimation 未实现（数值直出）'));
    expect(extra, contains('gauge title.formatter 未实现（按数据项名称）'));

    // Radar data-item-level legends: click-to-hide and single-select only grey out.
    final Map<String, dynamic> radarLegend = <String, dynamic>{
      'legend': <String, dynamic>{
        'data': <String>['Beijing'],
        'selectedMode': 'single',
      },
      'radar': <Map<String, dynamic>>[
        <String, dynamic>{},
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'radar',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'Beijing',
              'value': <int>[1]
            },
          ],
        },
      ],
    };
    expect(
      optionRenderGaps(radarLegend),
      contains('radar 数据项图例点击隐藏未实现（点击只改灰显）'),
    );
    expect(
      optionRenderGaps(radarLegend),
      contains("legend.selectedMode:'single' 数据项级单选只灰显（不隐藏其它数据项）"),
    );
  });

  test('piecewise splitNumber / radar / parallel disclose real gaps', () {
    Map<String, dynamic> piecewise(
      Map<String, dynamic> visualMap,
      List<Map<String, dynamic>> series,
    ) =>
        <String, dynamic>{
          'visualMap': visualMap,
          'series': series,
        };

    // Without pieces, line / scatter have no splitNumber bucketing (heatmap does).
    for (final String type in <String>['line', 'scatter']) {
      final option = piecewise(
        <String, dynamic>{
          'type': 'piecewise',
          'min': 0,
          'max': 10,
          'splitNumber': 5,
        },
        <Map<String, dynamic>>[
          <String, dynamic>{'type': type},
        ],
      );
      expect(
        optionRenderGaps(option),
        contains('line/scatter 分段 visualMap.splitNumber 未实现（按系列色）'),
        reason: type,
      );
    }

    // heatmap has implemented splitNumber bucketing; this gap is not reported.
    expect(
      optionRenderGaps(piecewise(
        <String, dynamic>{
          'type': 'piecewise',
          'min': 0,
          'max': 10,
          'splitNumber': 5,
        },
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'data': <List<num>>[
              <num>[0, 0, 1],
            ],
          },
        ],
      )),
      isNot(contains('line/scatter 分段 visualMap.splitNumber 未实现（按系列色）')),
    );

    // Explicit-pieces line segments are implemented: no false splitNumber gap, and not counted as continuous.
    final piecesOnly = piecewise(
      <String, dynamic>{
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'lte': 6, 'color': 'green'},
          <String, dynamic>{'gt': 6, 'color': 'red'},
        ],
      },
      <Map<String, dynamic>>[
        <String, dynamic>{'type': 'line'},
      ],
    );
    expect(
      optionRenderGaps(piecesOnly),
      isNot(contains('line/scatter 分段 visualMap.splitNumber 未实现（按系列色）')),
    );
    expect(
      optionRenderGaps(piecesOnly),
      isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
    );

    // Continuous visualMap is not a piecewise gap for line.
    expect(
      optionRenderGaps(piecewise(
        <String, dynamic>{'type': 'continuous', 'min': 0, 'max': 10},
        <Map<String, dynamic>>[
          <String, dynamic>{'type': 'line'},
        ],
      )),
      isNot(contains('line/scatter 分段 visualMap.splitNumber 未实现（按系列色）')),
    );

    // radar / parallel don't consume piecewise visualMaps (explicit pieces included).
    for (final String type in <String>['radar', 'parallel']) {
      final option = piecewise(
        <String, dynamic>{
          'type': 'piecewise',
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 6, 'color': 'green'},
          ],
        },
        <Map<String, dynamic>>[
          <String, dynamic>{'type': type},
        ],
      );
      expect(
        optionRenderGaps(option),
        contains('radar/parallel 分段 visualMap 未实现（按系列色）'),
        reason: type,
      );
    }

    // bar / pie piecewise colors are not implemented (consistent with the capability table).
    for (final String type in <String>['bar', 'pie']) {
      final option = piecewise(
        <String, dynamic>{
          'type': 'piecewise',
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 6, 'color': 'green'},
          ],
        },
        <Map<String, dynamic>>[
          <String, dynamic>{'type': type},
        ],
      );
      expect(
        optionRenderGaps(option),
        contains('bar/pie 分段 visualMap 未实现（按系列色）'),
        reason: type,
      );
    }

    // seriesId / seriesIndex targeting: when piecewise only applies to a heatmap, it is not falsely reported against radar.
    expect(
      optionRenderGaps(<String, dynamic>{
        'visualMap': <String, dynamic>{
          'type': 'piecewise',
          'seriesIndex': 0,
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 6, 'color': 'green'},
          ],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'heatmap'},
          <String, dynamic>{'type': 'radar'},
        ],
      }),
      isNot(contains('radar/parallel 分段 visualMap 未实现（按系列色）')),
    );
  });

  test('scatter continuous consumption whitelists cartesian2d / matrix only',
      () {
    Map<String, dynamic> chart(Object? coordinateSystem) => <String, dynamic>{
          'visualMap': <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 10,
            'inRange': <String, dynamic>{
              'color': <String>['#000000', '#ffffff'],
            },
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'scatter',
              if (coordinateSystem != null)
                'coordinateSystem': coordinateSystem,
            },
          ],
        };

    for (final Object? system in <Object?>[null, 'cartesian2d', 'matrix']) {
      expect(
        optionRenderGaps(chart(system)),
        isNot(contains('series 连续 visualMap 颜色映射未实现（按调色板着色）')),
        reason: '$system',
      );
    }

    // geo / singleAxis have no visualMap consumers: must be disclosed, cannot count as consumed.
    for (final String system in <String>['geo', 'singleAxis']) {
      expect(
        optionRenderGaps(chart(system)),
        contains('series 连续 visualMap 颜色映射未实现（按调色板着色）'),
        reason: system,
      );
    }
  });

  test('H11 axisTick / splitLine interval and log minInterval stay disclosed',
      () {
    final Map<String, dynamic> categoryAxis = <String, dynamic>{
      'type': 'category',
      'data': <String>['a', 'b', 'c'],
      'axisTick': <String, dynamic>{'interval': 1},
      'splitLine': <String, dynamic>{'interval': 1},
    };
    final Map<String, dynamic> categoryOption = <String, dynamic>{
      'xAxis': categoryAxis,
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3],
        },
      ],
    };
    final List<String> categoryGaps = optionRenderGaps(categoryOption);
    expect(
      categoryGaps,
      contains(
        'axisTick.interval 未实现（显式 interval 被忽略，刻度跟随 axisLabel.interval）',
      ),
    );
    expect(
      categoryGaps,
      contains(
        'splitLine.interval 未实现（显式 interval 被忽略，网格线跟随 axisLabel.interval）',
      ),
    );

    // Non-category axes don't consume axisTick.interval / splitLine.interval (same rule as ECharts),
    // so no false gap should be produced.
    final Map<String, dynamic> valueOption = <String, dynamic>{
      ...categoryOption,
      'xAxis': <String, dynamic>{
        'type': 'value',
        'axisTick': <String, dynamic>{'interval': 1},
        'splitLine': <String, dynamic>{'interval': 1},
      },
    };
    expect(optionRenderGaps(valueOption), isEmpty);

    final Map<String, dynamic> logOption = <String, dynamic>{
      'xAxis': <String, dynamic>{'type': 'value'},
      'yAxis': <String, dynamic>{
        'type': 'log',
        'minInterval': 1,
        'maxInterval': 100,
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 10, 100],
        },
      ],
    };
    expect(
      optionRenderGaps(logOption),
      contains('log 轴 minInterval/maxInterval 未实现（按 splitNumber 自动刻度）'),
    );
    final Map<String, dynamic> timeOption = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'time',
        'minInterval': 3600000,
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <List<Object?>>[
            <Object?>['2026-01-01', 1],
            <Object?>['2026-01-02', 2],
          ],
        },
      ],
    };
    expect(
      optionRenderGaps(timeOption),
      contains('time 轴 minInterval/maxInterval 未实现（按 splitNumber 自动刻度）'),
    );

    // axisLabel.rich is still not implemented; function formatters only keep the {value} string template.
    final Map<String, dynamic> richOption = <String, dynamic>{
      ...valueOption,
      'xAxis': <String, dynamic>{
        'type': 'value',
        'axisLabel': <String, dynamic>{
          'rich': <String, dynamic>{
            'a': <String, dynamic>{'color': '#f00'},
          },
          'formatter': (Object? value) => '$value',
        },
      },
    };
    final List<String> richGaps = optionRenderGaps(richOption);
    expect(richGaps, contains('axisLabel.rich 未实现（富文本/图标按纯文本）'));
    expect(
      richGaps,
      contains('axisLabel.formatter 函数形式未实现（按数值直出）'),
    );
  });

  test('H12 multiple visualMaps: scatter wired, radar still discloses', () {
    Map<String, dynamic> option(List<Map<String, dynamic>> series) =>
        <String, dynamic>{
          'visualMap': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'continuous', 'min': 0, 'max': 10},
            <String, dynamic>{'type': 'continuous', 'min': 0, 'max': 10},
          ],
          'series': series,
        };

    const String multiConsumptionGap =
        'visualMap 多 map 消费未实现（非 bar / scatter / heatmap 只消费第一条）';

    // bar / scatter / heatmap already draw each controller + each range + multi-channel stacking:
    // the multi-map consumption gap is no longer reported (both of AQI's control bars are drawn).
    expect(
      optionRenderGaps(option(<Map<String, dynamic>>[
        <String, dynamic>{'type': 'scatter'},
      ])),
      isNot(contains(multiConsumptionGap)),
    );

    // A single map must not be falsely reported.
    final Map<String, dynamic> single = option(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'scatter'},
    ]);
    single['visualMap'] = <Map<String, dynamic>>[
      <String, dynamic>{'type': 'continuous', 'min': 0, 'max': 10},
    ];
    expect(optionRenderGaps(single), isNot(contains(multiConsumptionGap)));

    // line still only consumes the first continuous map (show:false doesn't affect consumption).
    final Map<String, dynamic> line = option(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'line'},
    ]);
    line['visualMap'] = <Map<String, dynamic>>[
      <String, dynamic>{'type': 'continuous', 'min': 0, 'max': 10},
      <String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 10,
        'show': false,
      },
    ];
    expect(optionRenderGaps(line), contains(multiConsumptionGap));

    // When all are show:false (e.g. the official line-gradient two-grid case), no controllers are drawn,
    // so the consumption gap is no longer mixed into "multi-grid cannot build".
    final Map<String, dynamic> hiddenLine = option(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'line'},
    ]);
    hiddenLine['visualMap'] = <Map<String, dynamic>>[
      <String, dynamic>{'type': 'continuous', 'show': false},
      <String, dynamic>{'type': 'continuous', 'show': false},
    ];
    expect(optionRenderGaps(hiddenLine), isNot(contains(multiConsumptionGap)));

    // radar / parallel only consume the first continuous map: both the consumption-range gap and the dedicated wording are kept.
    final List<String> radarGaps = optionRenderGaps(<String, dynamic>{
      ...option(<Map<String, dynamic>>[
        <String, dynamic>{'type': 'radar'},
      ]),
      'radar': <Map<String, dynamic>>{},
    });
    expect(radarGaps, contains(multiConsumptionGap));
    expect(
      radarGaps,
      contains('radar/parallel 多 visualMap 只消费第一条（其余忽略）'),
    );

    // The box auto-avoidance gap is only disclosed when none of the controllers has a configured position.
    final Map<String, dynamic> positioned = option(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'scatter'},
    ]);
    positioned['visualMap'] = <Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 10,
        'left': 'right',
        'top': '10%',
      },
      <String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 10,
        'left': 'right',
        'bottom': '5%',
      },
    ];
    expect(
      optionRenderGaps(positioned),
      isNot(contains('visualMap 多控制器布局未实现精确 box 自动避让（缺省位置可能重叠）')),
    );
    expect(
      optionRenderGaps(option(<Map<String, dynamic>>[
        <String, dynamic>{'type': 'scatter'},
      ])),
      contains('visualMap 多控制器布局未实现精确 box 自动避让（缺省位置可能重叠）'),
    );
  });

  test('calendar nameMap locale fallback is disclosed', () {
    Map<String, dynamic> calendar(String? nameMap) => <String, dynamic>{
          'calendar': <String, dynamic>{
            'dayLabel': <String, dynamic>{'nameMap': nameMap},
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'heatmap'},
          ],
        };
    const String gap = 'calendar nameMap 非 en/cn/zh* 回退英文（显式数组 / Locale 不受影响）';
    // In the implementation, `cn` / `zh*` use the Chinese language pack and `en*` use English; neither is a degradation.
    expect(optionRenderGaps(calendar('zh')), isNot(contains(gap)));
    expect(optionRenderGaps(calendar('zh-CN')), isNot(contains(gap)));
    expect(optionRenderGaps(calendar('zh-Hans')), isNot(contains(gap)));
    expect(optionRenderGaps(calendar('en')), isNot(contains(gap)));
    expect(optionRenderGaps(calendar('en-US')), isNot(contains(gap)));
    expect(optionRenderGaps(calendar('cn')), isNot(contains(gap)));
    expect(optionRenderGaps(calendar('fr')), contains(gap));
    expect(
      optionRenderGaps(<String, dynamic>{
        'calendar': <String, dynamic>{
          'dayLabel': <String, dynamic>{
            'nameMap': <String>['日', '一', '二', '三', '四', '五', '六'],
          },
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'heatmap'},
        ],
      }),
      isNot(contains(gap)),
    );
  });

  test('linear gradient fills are consumed by bar / pictorialBar only', () {
    Map<String, dynamic> chart(
      String type, {
      String? gradientType,
      bool stops = true,
    }) =>
        <String, dynamic>{
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': type,
              'itemStyle': <String, dynamic>{
                'color': <String, dynamic>{
                  if (gradientType != null) 'type': gradientType,
                  if (stops)
                    'colorStops': <Map<String, dynamic>>[
                      <String, dynamic>{'offset': 0, 'color': '#14c8d4'},
                      <String, dynamic>{'offset': 1, 'color': '#43eec6'},
                    ],
                },
              },
            },
          ],
        };

    for (final String type in <String>['bar', 'pictorialBar']) {
      expect(
        optionRenderGaps(chart(type)),
        isNot(contains('itemStyle.color 渐变未实现（回退纯色）')),
        reason: type,
      );
    }
    expect(
      optionRenderGaps(chart('line')),
      contains('itemStyle.color 渐变未实现（回退纯色）'),
    );
    expect(
      optionRenderGaps(chart('pictorialBar', gradientType: 'radial')),
      contains('itemStyle.color 仅支持线性渐变（radial/conic/pattern 回退首色）'),
    );
    // A linear object with empty colorStops also falls back to a solid color in the renderer; still disclosed.
    expect(
      optionRenderGaps(chart('bar', stops: false)),
      contains('itemStyle.color 渐变未实现（回退纯色）'),
    );
  });
}

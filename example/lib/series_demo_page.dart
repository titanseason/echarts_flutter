import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;

import 'app_theme.dart';

/// Series examples page: one minimal runnable option for each of the 14 series plus the matrix coordinate system.
///
/// Unlike `case_page.dart`, this doesn't read fixtures — the options are written directly in code,
/// making it easy to compare "what an option looks like" with "what it draws". Coverage: multi-series lines +
/// stacking, dual-series bars, pie, scatter (dual value axes), heatmap + visualMap,
/// candlestick, radar polygons, gauge, funnel, boxplot + outliers, pictorialBar, themeRiver,
/// parallel coordinates, chord diagram, matrix-coordinate heatmap.
///
/// Every entry renders directly on [EChartsChart]: the examples are the real usage of the public entry point,
/// with no example-only adapter layer.
class SeriesDemoPage extends StatelessWidget {
  const SeriesDemoPage({super.key});

  static const List<SeriesDemo> demos = <SeriesDemo>[
    SeriesDemo(
      title: '折线图 · 双系列 + 堆叠',
      summary: '两条 line 共享 stack="total"，第二条从第一条的顶部起画；'
          '面积填充到堆叠基线。',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 44,
          'right': 16,
          'top': 24,
          'bottom': 30
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['周一', '周二', '周三', '周四', '周五', '周六', '周日'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '邮件',
            'type': 'line',
            'stack': 'total',
            'smooth': true,
            'areaStyle': <String, dynamic>{},
            'data': <num>[120, 132, 101, 134, 90, 230, 210],
          },
          <String, dynamic>{
            'name': '联盟广告',
            'type': 'line',
            'stack': 'total',
            'smooth': true,
            'areaStyle': <String, dynamic>{},
            'data': <num>[220, 182, 191, 234, 290, 330, 310],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '柱状图 · 双系列',
      summary: '同一类目下的两根柱子并排，类目带宽按系列数均分。',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 44,
          'right': 16,
          'top': 24,
          'bottom': 30
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['一季度', '二季度', '三季度', '四季度'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '2025',
            'type': 'bar',
            'data': <num>[320, 302, 341, 374],
          },
          <String, dynamic>{
            'name': '2026',
            'type': 'bar',
            'data': <num>[120, 132, 101, 134],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '饼图',
      summary: '以整块画布为基准的圆形布局，标签沿引导线放到扇区外侧。',
      option: <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '访问来源',
            'type': 'pie',
            'radius': '62%',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 1048, 'name': '搜索引擎'},
              <String, dynamic>{'value': 735, 'name': '直接访问'},
              <String, dynamic>{'value': 580, 'name': '邮件营销'},
              <String, dynamic>{'value': 484, 'name': '联盟广告'},
              <String, dynamic>{'value': 300, 'name': '视频广告'},
            ],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '散点图 · 双数值轴',
      summary: 'x / y 都是 value 轴，数据为 [x, y] 对，按数值坐标定位。',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 48,
          'right': 16,
          'top': 24,
          'bottom': 32
        },
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '样本',
            'type': 'scatter',
            'symbolSize': 10,
            'data': <List<num>>[
              <num>[10.0, 8.04],
              <num>[8.0, 6.95],
              <num>[13.0, 7.58],
              <num>[9.0, 8.81],
              <num>[11.0, 8.33],
              <num>[14.0, 9.96],
              <num>[6.0, 7.24],
              <num>[4.0, 4.26],
              <num>[12.0, 10.84],
              <num>[7.0, 4.82],
              <num>[5.0, 5.68],
            ],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '热力图 · 连续 visualMap',
      summary: '双类目轴 + [x, y, value] 三元组，颜色由顶层 visualMap '
          '在两端色之间线性插值。',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 52,
          'right': 16,
          'top': 16,
          'bottom': 56
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['周一', '周二', '周三', '周四', '周五', '周六', '周日'],
        },
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['0 点', '6 点', '12 点', '18 点'],
        },
        'visualMap': <String, dynamic>{
          'min': 0,
          'max': 100,
          'inRange': <String, dynamic>{
            'color': <String>['#e0f3f8', '#4575b4'],
          },
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '访问量',
            'type': 'heatmap',
            'data': <List<num>>[
              <num>[0, 0, 10], <num>[0, 1, 30], <num>[0, 2, 55], <num>[0, 3, 40],
              <num>[1, 0, 20], <num>[1, 1, 45], <num>[1, 2, 78], <num>[1, 3, 60],
              <num>[2, 0, 15], <num>[2, 1, 50], <num>[2, 2, 88], <num>[2, 3, 70],
              <num>[3, 0, 25], <num>[3, 1, 42], <num>[3, 2, 65], <num>[3, 3, 52],
              <num>[4, 0, 30], <num>[4, 1, 60], <num>[4, 2, 95], <num>[4, 3, 80],
              <num>[5, 0, 45], <num>[5, 1, 72], <num>[5, 2, 100], <num>[5, 3, 90],
              <num>[6, 0, 35], <num>[6, 1, 68], <num>[6, 2, 92], <num>[6, 3, 85],
            ],
          },
        ],
      },
    ),
    SeriesDemo(
      title: 'K 线 · 涨跌配色',
      summary: '数据项为 [open, close, low, high]，影线从 low 画到 high，'
          '实体按涨跌取色。',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 48,
          'right': 16,
          'top': 20,
          'bottom': 30
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>[
            '1/3', '1/4', '1/5', '1/6', '1/7', '1/8', '1/9', '1/10',
          ],
        },
        'yAxis': <String, dynamic>{'type': 'value', 'scale': true},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '股价',
            'type': 'candlestick',
            'barWidth': '60%',
            'itemStyle': <String, dynamic>{
              'color': '#eb5454',
              'color0': '#47b262',
              'borderWidth': 1,
            },
            'data': <List<num>>[
              <num>[23.5, 25.1, 22.8, 25.6],
              <num>[25.1, 24.4, 23.9, 25.8],
              <num>[24.4, 26.2, 24.1, 26.7],
              <num>[26.2, 25.6, 25.0, 26.9],
              <num>[25.6, 27.3, 25.2, 27.8],
              <num>[27.3, 28.1, 26.9, 28.6],
              <num>[28.1, 27.2, 26.8, 28.4],
              <num>[27.2, 29.0, 27.0, 29.5],
            ],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '雷达图 · 多指标对比',
      summary: '顶层 radar.indicator 定义维度与上限，每个数据项一个闭合多边形，'
          'areaStyle 填充。',
      option: <String, dynamic>{
        'radar': <String, dynamic>{
          'radius': '62%',
          'indicator': <Map<String, dynamic>>[
            <String, dynamic>{'name': '销售额', 'max': 100},
            <String, dynamic>{'name': '管理', 'max': 100},
            <String, dynamic>{'name': '信息技术', 'max': 100},
            <String, dynamic>{'name': '客服', 'max': 100},
            <String, dynamic>{'name': '研发', 'max': 100},
            <String, dynamic>{'name': '市场', 'max': 100},
          ],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '预算 vs 实际',
            'type': 'radar',
            'symbol': 'circle',
            'symbolSize': 6,
            'areaStyle': <String, dynamic>{},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': '预算',
                'value': <num>[80, 70, 90, 60, 85, 75],
              },
              <String, dynamic>{
                'name': '实际',
                'value': <num>[70, 85, 80, 92, 76, 68],
              },
            ],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '仪表盘 · 单指针',
      summary: '缺省 225° → -45° 的弧带，指针角度按 value 在 [min, max] 上映射。',
      option: <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '完成率',
            'type': 'gauge',
            'min': 0,
            'max': 100,
            'splitNumber': 5,
            'detail': <String, dynamic>{
              'formatter': '{value}%',
              'fontSize': 24,
            },
            'title': <String, dynamic>{'fontSize': 14},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 72, 'name': '完成率'},
            ],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '漏斗图 · 转化',
      summary: '按值降序排列，层宽线性映射到 [minSize, maxSize]，标签画在层中心。',
      option: <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '转化漏斗',
            'type': 'funnel',
            'left': 60,
            'right': 60,
            'top': 24,
            'bottom': 20,
            'gap': 2,
            'minSize': '20%',
            'maxSize': '100%',
            'label': <String, dynamic>{'formatter': '{b} {c}'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 100, 'name': '曝光'},
              <String, dynamic>{'value': 76, 'name': '点击'},
              <String, dynamic>{'value': 48, 'name': '加购'},
              <String, dynamic>{'value': 26, 'name': '下单'},
              <String, dynamic>{'value': 12, 'name': '支付'},
            ],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '箱线图 · 五数概括 + 异常点',
      summary: '箱体跨 Q1..Q3，中位线横跨箱宽，须从 low 连到 high；'
          '异常点由一条 scatter 叠加在类目轴上。',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 44,
          'right': 16,
          'top': 24,
          'bottom': 30
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['周一', '周二', '周三'],
        },
        'yAxis': <String, dynamic>{'type': 'value', 'scale': true},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '耗时分布',
            'type': 'boxplot',
            'itemStyle': <String, dynamic>{
              'color': '#e8f4ff',
              'borderColor': '#2f6fba',
            },
            'data': <List<num>>[
              <num>[120, 260, 380, 460, 600],
              <num>[150, 300, 420, 520, 680],
              <num>[100, 240, 350, 430, 560],
            ],
          },
          <String, dynamic>{
            'name': '异常点',
            'type': 'scatter',
            'symbolSize': 8,
            'data': <List<num>>[
              <num>[0, 660],
              <num>[1, 120],
              <num>[2, 610],
            ],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '象形柱 · 重复图形',
      summary: '按类目带宽排布三根柱，symbolRepeat 用 12×4 的矩形沿柱长'
          '铺满整段数值。',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 44,
          'right': 16,
          'top': 24,
          'bottom': 30
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['一月', '二月', '三月'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '订单',
            'type': 'pictorialBar',
            'symbol': 'rect',
            'symbolRepeat': true,
            'symbolSize': <num>[12, 4],
            'itemStyle': <String, dynamic>{'color': '#5a8fd6'},
            'data': <num>[120, 200, 160],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '主题河流 · 时间单轴',
      summary: '单条 themeRiver 按 [日期, 数值, 类目] 三元组分组，'
          '层内沿时间轴堆叠并围绕中线对称展开。',
      option: <String, dynamic>{
        'singleAxis': <String, dynamic>{
          'type': 'time',
          'left': 48,
          'right': 24,
          'top': 32,
          'bottom': 32,
        },
        'legend': <String, dynamic>{
          'top': 4,
          'data': <String>['线上', '线下', '合作伙伴'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '流量来源',
            'type': 'themeRiver',
            'label': <String, dynamic>{'show': false},
            'data': <List<Object>>[
              <Object>['2026-01-01', 12, '线上'],
              <Object>['2026-01-01', 8, '线下'],
              <Object>['2026-01-01', 4, '合作伙伴'],
              <Object>['2026-02-01', 18, '线上'],
              <Object>['2026-02-01', 10, '线下'],
              <Object>['2026-02-01', 6, '合作伙伴'],
              <Object>['2026-03-01', 15, '线上'],
              <Object>['2026-03-01', 14, '线下'],
              <Object>['2026-03-01', 9, '合作伙伴'],
              <Object>['2026-04-01', 22, '线上'],
              <Object>['2026-04-01', 11, '线下'],
              <Object>['2026-04-01', 7, '合作伙伴'],
            ],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '平行坐标 · 三轴两行',
      summary: 'parallelAxis 按 dim 绑定数据分量，两条数据行各自穿过'
          '价格 / 重量 / 评分三根平行轴。',
      option: <String, dynamic>{
        'parallel': <String, dynamic>{
          'left': 56,
          'right': 56,
          'top': 40,
          'bottom': 32,
        },
        'parallelAxis': <Map<String, dynamic>>[
          <String, dynamic>{'dim': 0, 'name': '价格', 'min': 0, 'max': 100},
          <String, dynamic>{'dim': 1, 'name': '重量', 'min': 0, 'max': 100},
          <String, dynamic>{'dim': 2, 'name': '评分', 'min': 0, 'max': 100},
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '机型',
            'type': 'parallel',
            'lineStyle': <String, dynamic>{'width': 2},
            'data': <List<num>>[
              <num>[80, 30, 92],
              <num>[45, 78, 58],
            ],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '和弦图 · 三节点',
      summary: '三个环形节点按 link 值分配角度，两条弦带连接节点，'
          '标签沿环外侧排布。',
      option: <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '流向',
            'type': 'chord',
            'radius': <String>['55%', '70%'],
            'label': <String, dynamic>{'show': true},
            'data': <Object>['A', 'B', 'C'],
            'links': <Map<String, dynamic>>[
              <String, dynamic>{'source': 'A', 'target': 'B', 'value': 3},
              <String, dynamic>{'source': 'B', 'target': 'C', 'value': 2},
            ],
          },
        ],
      },
    ),
    SeriesDemo(
      title: '矩阵坐标系 · 2×2 热力图',
      summary: 'matrix.x / y 各两个表头格子，heatmap 用 '
          'coordinateSystem="matrix" 按标签三元组落到对应单元格。',
      option: <String, dynamic>{
        'matrix': <String, dynamic>{
          'x': <String, dynamic>{
            'data': <String>['A', 'B'],
          },
          'y': <String, dynamic>{
            'data': <String>['X', 'Y'],
          },
          'top': 40,
          'bottom': 40,
        },
        'visualMap': <String, dynamic>{
          'min': 0,
          'max': 40,
          'inRange': <String, dynamic>{
            'color': <String>['#e0f3f8', '#4575b4'],
          },
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '相关度',
            'type': 'heatmap',
            'coordinateSystem': 'matrix',
            'label': <String, dynamic>{'show': true},
            'data': <List<Object>>[
              <Object>['A', 'X', 10],
              <Object>['A', 'Y', 40],
              <Object>['B', 'X', 25],
              <Object>['B', 'Y', 5],
            ],
          },
        ],
      },
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('系列示例'),
        actions: const <Widget>[ThemeModeButton()],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Text(
              'EChartsChart 支持的 14 种 series + matrix 坐标，option 均写在代码里',
              style: theme.textTheme.bodySmall,
            ),
          ),
          for (final SeriesDemo demo in demos) _DemoCard(demo: demo),
        ],
      ),
    );
  }
}

/// One example entry: title + one-sentence description + a directly runnable option.
class SeriesDemo {
  const SeriesDemo({
    required this.title,
    required this.summary,
    required this.option,
  });

  final String title;
  final String summary;
  final Map<String, dynamic> option;
}

class _DemoCard extends StatelessWidget {
  const _DemoCard({required this.demo});

  final SeriesDemo demo;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(demo.title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(demo.summary, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          SizedBox(
            height: 240,
            child: EChartsChart(
              option: demo.option,
              theme: chartThemeOf(context),
              locale:
                  Localizations.maybeLocaleOf(context) ?? const Locale('en'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              'series: ${_seriesTypes(demo.option)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _seriesTypes(Map<String, dynamic> option) {
    final Object? series = option['series'];
    if (series is! List) return '-';
    return <String>[
      for (final Object? item in series)
        if (item is Map && item['type'] is String) '${item['type']}',
    ].join(', ');
  }
}

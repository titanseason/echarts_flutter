import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;

import 'app_theme.dart';

/// Interaction examples page: one minimal runnable option for each of the four SP4 components plus SP5 emphasis / scroll legend.
///
/// Same card style as `series_demo_page.dart`; the difference is that every option here carries an interaction
/// component rendered directly on [EChartsChart] — hovering, clicking the legend, dragging the slider / handle
/// is the real usage of the public entry point, with no example-only adapter layer.
class InteractionDemoPage extends StatelessWidget {
  const InteractionDemoPage({super.key});

  static final List<InteractionDemo> demos = <InteractionDemo>[
    const InteractionDemo(
      title: 'tooltip · 柱状图悬停',
      summary: '两根柱子共享类目轴；悬停任一柱子显示系列名、类目与数值。'
          '触屏设备点击柱子同样弹出提示。',
      hint: '鼠标悬停 / 点击柱子',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 44,
          'right': 16,
          'top': 24,
          'bottom': 32,
        },
        'tooltip': <String, dynamic>{},
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['一季度', '二季度', '三季度', '四季度'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '线上',
            'type': 'bar',
            'data': <num>[320, 302, 341, 374],
          },
          <String, dynamic>{
            'name': '线下',
            'type': 'bar',
            'data': <num>[120, 132, 101, 134],
          },
        ],
      },
    ),
    const InteractionDemo(
      title: 'legend · 点击切换系列',
      summary: '三条折线顶部居中排列；点击图例项隐藏 / 恢复对应系列，'
          '隐藏后 y 轴范围会按可见系列重新计算。',
      hint: '点击图例切换',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 40,
          'right': 16,
          'top': 24,
          'bottom': 32,
        },
        'legend': <String, dynamic>{},
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['1 月', '2 月', '3 月', '4 月', '5 月', '6 月'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'Web',
            'type': 'line',
            'smooth': true,
            'data': <num>[120, 180, 140, 220, 260, 240],
          },
          <String, dynamic>{
            'name': 'App',
            'type': 'line',
            'smooth': true,
            'data': <num>[80, 110, 160, 150, 190, 210],
          },
          <String, dynamic>{
            'name': 'Mini',
            'type': 'line',
            'smooth': true,
            'data': <num>[40, 60, 70, 90, 120, 110],
          },
        ],
      },
    ),
    const InteractionDemo(
      title: 'emphasis · 悬停高亮与聚焦',
      summary: '悬停任一柱子：当前项提亮，focus:series 只保留同一坐标系内的'
          '该系列，其余系列淡出；移出后恢复。',
      hint: '鼠标悬停柱子 / 触屏点按',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 44,
          'right': 16,
          'top': 24,
          'bottom': 40,
        },
        'tooltip': <String, dynamic>{},
        'legend': <String, dynamic>{},
        'emphasis': <String, dynamic>{
          'focus': 'series',
          'itemStyle': <String, dynamic>{
            'borderColor': '#1A1A1A',
            'borderWidth': 1,
          },
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['一季度', '二季度', '三季度', '四季度'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '线上',
            'type': 'bar',
            'data': <num>[320, 302, 341, 374],
          },
          <String, dynamic>{
            'name': '线下',
            'type': 'bar',
            'data': <num>[120, 132, 101, 134],
          },
          <String, dynamic>{
            'name': '合作',
            'type': 'bar',
            'data': <num>[60, 72, 71, 84],
          },
        ],
      },
    ),
    InteractionDemo(
      title: 'legend scroll · 分页图例',
      summary: '10 条系列在窄画布上放不下时，图例切换为 scroll：'
          '页码 + 左右箭头翻页，点击当前页图例项仍可切换显隐。',
      hint: '点击图例箭头翻页 / 点击图例项切换',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 44,
          'right': 16,
          'top': 24,
          'bottom': 56,
        },
        'legend': <String, dynamic>{'type': 'scroll'},
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['1 月', '2 月', '3 月', '4 月'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          for (var i = 1; i <= 10; i++)
            <String, dynamic>{
              'name': '系列 $i',
              'type': 'line',
              'smooth': true,
              'symbol': 'circle',
              'symbolSize': 4,
              'data': <num>[i * 10, i * 12 + 8, i * 9 + 20, i * 13],
            },
        ],
      },
    ),
    InteractionDemo(
      title: 'dataZoom · 30 点折线缩放',
      summary: 'inside 负责滚轮缩放与拖拽平移，slider 提供可拖窗口；'
          '两者共享同一区间，只作用于 x 轴。',
      hint: '滚轮缩放 / 拖滑块',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 44,
          'right': 16,
          'top': 24,
          'bottom': 32,
        },
        'tooltip': <String, dynamic>{'trigger': 'axis'},
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>[
            for (var i = 0; i < 30; i++) 'D${i + 1}',
          ],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'dataZoom': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'inside'},
          <String, dynamic>{'type': 'slider'},
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '访问量',
            'type': 'line',
            'smooth': true,
            'symbol': 'none',
            'data': <num>[
              for (var i = 0; i < 30; i++) 40 + (i * 37) % 120,
            ],
          },
        ],
      },
    ),
    InteractionDemo(
      title: 'visualMap · 热力图值域',
      summary: '5×5 热力图按 0–100 映射到两端色；拖色带上的两个手柄收窄值域，'
          '范围外的格子夹到端点色。',
      hint: '拖色带手柄调值域',
      option: <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 64,
          'right': 20,
          'top': 24,
          'bottom': 44,
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['A', 'B', 'C', 'D', 'E'],
        },
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['r1', 'r2', 'r3', 'r4', 'r5'],
        },
        'visualMap': <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'calculable': true,
          'itemWidth': 20,
          'itemHeight': 140,
          'inRange': <String, dynamic>{
            'color': <String>['#e0f3f8', '#4575b4'],
          },
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': '热度',
            'type': 'heatmap',
            'data': <List<num>>[
              for (var y = 0; y < 5; y++)
                for (var x = 0; x < 5; x++) <num>[x, y, (x + y * 3) * 8],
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
        title: const Text('交互示例'),
        actions: const <Widget>[ThemeModeButton()],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Text(
              'SP4 的 tooltip / legend / dataZoom / visualMap + SP5 的 emphasis / scroll legend，option 均写在代码里',
              style: theme.textTheme.bodySmall,
            ),
          ),
          for (final InteractionDemo demo in demos) _DemoCard(demo: demo),
        ],
      ),
    );
  }
}

/// One interaction example entry: title + one-sentence description + runnable option + operation hint.
class InteractionDemo {
  const InteractionDemo({
    required this.title,
    required this.summary,
    required this.hint,
    required this.option,
  });

  final String title;
  final String summary;
  final String hint;
  final Map<String, dynamic> option;
}

class _DemoCard extends StatelessWidget {
  const _DemoCard({required this.demo});

  final InteractionDemo demo;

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
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.touch_app_outlined,
                  size: 16,
                  color: theme.colorScheme.outline,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    demo.hint,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

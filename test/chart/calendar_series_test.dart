import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color, Locale, Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/calendar_component.dart';
import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/coord/calendar_date.dart';
import 'package:echarts_flutter/src/interaction/data_zoom_model.dart';
import 'package:echarts_flutter/src/interaction/tooltip_content.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Series rendering contract for `coordinateSystem: 'calendar'` (SP6-B4).
///
/// **Invariants**
/// - heatmap `[date, value]` / scatter `[date, value]` (extra components allowed) both map to
///   calendar cell centers; dates outside the range draw no elements.
/// - Continuous / piecewise visualMap both color by value (calendar dimension 1 = value).
/// - The item tooltip's body row is named by date, with the data value as its value.
/// - Calendar charts draw no cartesian axes; the background layer holds only calendar cells / labels.
void main() {
  const Size chartSize = Size(400, 300);

  Map<String, dynamic> calendarOption({
    List<Map<String, dynamic>>? series,
    Map<String, dynamic>? visualMap,
    Map<String, dynamic>? calendar,
    List<Map<String, dynamic>>? calendars,
  }) {
    return <String, dynamic>{
      'calendar': calendars ??
          (calendar ??
              <String, dynamic>{
                'range': <String>['2017-01-01', '2017-01-31'],
                'cellSize': 20,
                'left': 0,
                'top': 0,
              }),
      if (visualMap != null) 'visualMap': visualMap,
      'series': series ??
          <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'heatmap',
              'coordinateSystem': 'calendar',
              'data': <List<Object>>[
                <Object>['2017-01-01', 10],
                <Object>['2017-01-02', 50],
              ],
            },
          ],
    };
  }

  ({ChartBuilder builder, ChartScene scene}) build(
    Map<String, dynamic> option, {
    Size size = chartSize,
    ThemeModel theme = ThemeModel.light,
    Locale locale = const Locale('en'),
  }) {
    final scene = ChartScene();
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: theme,
      grid: option['grid'],
      optionOverrides: option,
      locale: locale,
    );
    builder.buildInto(scene, size);
    return (builder: builder, scene: scene);
  }

  GroupElement? background(ChartScene scene) =>
      scene.layerRoot(ChartLayer.background) as GroupElement?;

  GroupElement? seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series) as GroupElement?;

  List<Element> descendants(Element? root) {
    if (root == null) return const <Element>[];
    final result = <Element>[root];
    for (final child in root.children) {
      result.addAll(descendants(child));
    }
    return result;
  }

  List<PathElement> pathsIn(Element? root) =>
      descendants(root).whereType<PathElement>().toList();

  List<TextElement> textsIn(Element? root) =>
      descendants(root).whereType<TextElement>().toList();

  List<PathElement> heatmapCells(ChartScene scene) =>
      pathsIn(seriesRoot(scene)).where((path) => path.fill != null).toList();

  group('calendar heatmap', () {
    test('maps [date, value] to cell rectangles at date centers', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2017-01-01', 10],
              <Object>['2017-01-02', 50],
              <Object>['2017-01-31', 100],
            ],
          },
        ],
      );
      final built = build(option);
      final cells = heatmapCells(built.scene);
      expect(built.builder.calendar, isNotNull);
      expect(
        built.builder.calendar!.rect,
        const Rect.fromLTWH(0, 0, 100, 140),
      );
      expect(cells, hasLength(3));
      expect(
        <Offset>[for (final cell in cells) cell.path.getBounds().center],
        const <Offset>[
          Offset(10, 10),
          Offset(10, 30),
          Offset(90, 50),
        ],
      );
      for (final cell in cells) {
        // Default calendar itemStyle.borderWidth = 1: the fill is inset by
        // 0.5px on each side so the 1px grid line stays visible.
        expect(cell.path.getBounds().size, const Size(19, 19));
      }
    });

    test('cell fill inset follows calendar itemStyle.borderWidth', () {
      for (final (borderWidth, expected) in <(num, double)>[
        (0, 20),
        (1, 19),
        (2, 18),
      ]) {
        final option = calendarOption(
          calendar: <String, dynamic>{
            'range': <String>['2017-01-01', '2017-01-31'],
            'cellSize': 20,
            'left': 0,
            'top': 0,
            'itemStyle': <String, dynamic>{'borderWidth': borderWidth},
          },
        );
        final cells = heatmapCells(build(option).scene);
        expect(cells, hasLength(2));
        expect(
          cells.first.path.getBounds().size,
          Size(expected, expected),
          reason: 'borderWidth = $borderWidth',
        );
        expect(cells.first.path.getBounds().center, const Offset(10, 10));
      }
    });

    test('continuous visualMap colors by value and clamps endpoints', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2017-01-01', 0],
              <Object>['2017-01-02', 50],
              <Object>['2017-01-03', 100],
              <Object>['2017-01-04', -50],
              <Object>['2017-01-05', 150],
            ],
          },
        ],
        visualMap: <String, dynamic>{
          'min': 0,
          'max': 100,
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#ffffff'],
          },
        },
      );
      final cells = heatmapCells(build(option).scene);
      expect(
        <Color>[for (final cell in cells) cell.fill!.color],
        const <Color>[
          Color(0xFF000000),
          Color(0xFF7F7F7F),
          Color(0xFFFFFFFF),
          Color(0xFF000000),
          Color(0xFFFFFFFF),
        ],
      );
    });

    test('continuous visualMap opacity intervals reach calendar cells', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2017-01-01', 0],
              <Object>['2017-01-02', 50],
              <Object>['2017-01-03', 100],
            ],
          },
        ],
        visualMap: <String, dynamic>{
          'min': 0,
          'max': 100,
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#ffffff'],
            'opacity': const <num>[0.25, 1],
          },
        },
      );
      final cells = heatmapCells(build(option).scene);
      expect(cells, hasLength(3));
      expect(cells[0].opacity, closeTo(0.25, 1e-9));
      expect(cells[1].opacity, closeTo(0.625, 1e-9));
      expect(cells[2].opacity, closeTo(1.0, 1e-9));
    });

    test('continuous visualMap without inRange uses the gradientColor ramp',
        () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2017-01-01', 0],
              <Object>['2017-01-02', 50],
              <Object>['2017-01-03', 100],
            ],
          },
        ],
        visualMap: <String, dynamic>{
          'min': 0,
          'max': 100,
        },
      );
      final cells = heatmapCells(build(option).scene);
      const low = Color(0xFFD4DCF7);
      const high = Color(0xFF5070DD);
      expect(
        <Color>[for (final cell in cells) cell.fill!.color],
        <Color>[low, Color.lerp(low, high, 0.5)!, high],
      );
    });

    test('the generic visualMap controller is not mounted for calendar', () {
      final option = calendarOption(
        visualMap: <String, dynamic>{
          'show': true,
          'min': 0,
          'max': 100,
          'orient': 'horizontal',
          'left': 'center',
          'top': 8,
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#ffffff'],
          },
        },
      );
      final built = build(option);
      expect(built.builder.visualMapLayout, isNull);
      // The controller is not drawn, but the color mapping still applies.
      final cells = heatmapCells(built.scene);
      expect(cells, hasLength(2));
      // Default data 10 / 50, min 0 max 100 -> 10% / 50% black-white interpolation.
      expect(cells.first.fill!.color, const Color(0xFF191919));
      expect(cells.last.fill!.color, const Color(0xFF7F7F7F));
    });

    test('piecewise visualMap colors by piece', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'itemStyle': <String, dynamic>{'color': '#ff0000'},
            'data': <List<Object>>[
              <Object>['2017-01-01', 10],
              <Object>['2017-01-02', 75],
            ],
          },
        ],
        visualMap: <String, dynamic>{
          'type': 'piecewise',
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'min': 0, 'max': 49, 'color': 'green'},
            <String, dynamic>{'gt': 49, 'max': 100, 'color': 'red'},
          ],
        },
      );
      final cells = heatmapCells(build(option).scene);
      expect(
        <Color>[for (final cell in cells) cell.fill!.color],
        const <Color>[Color(0xFF008000), Color(0xFFFF0000)],
      );
    });

    test('piecewise splitNumber creates equal buckets over the data extent',
        () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2017-01-01', 0],
              <Object>['2017-01-02', 30],
              <Object>['2017-01-03', 90],
              <Object>['2017-01-04', 100],
            ],
          },
        ],
        visualMap: <String, dynamic>{
          'type': 'piecewise',
          'min': 0,
          'max': 100,
          'splitNumber': 5,
        },
      );
      final cells = heatmapCells(build(option).scene);
      const low = Color(0xFFD4DCF7);
      const high = Color(0xFF5070DD);
      expect(cells, hasLength(4));
      expect(cells[0].fill!.color, low);
      expect(cells[1].fill!.color, const Color(0xFFB3C1F1));
      expect(cells[3].fill!.color, high);
    });

    test('splitNumber boundaries stay in the lower bucket', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2017-01-01', 20],
              <Object>['2017-01-02', 40],
              <Object>['2017-01-03', 60],
              <Object>['2017-01-04', 80],
            ],
          },
        ],
        visualMap: <String, dynamic>{
          'type': 'piecewise',
          'min': 0,
          'max': 100,
          'splitNumber': 5,
        },
      );
      final cells = heatmapCells(build(option).scene);
      const low = Color(0xFFD4DCF7);
      // [0,20] (20,40] (40,60] (60,80] (80,100]: boundary values stay low.
      expect(
        <Color>[for (final cell in cells) cell.fill!.color],
        const <Color>[
          low,
          Color(0xFFB3C1F1),
          Color(0xFF92A6EA),
          Color(0xFF718BE4),
        ],
      );
    });

    test('a single-object series is accepted like ECharts', () {
      // The official calendar-simple / calendar-heatmap `series` is an object, not an array.
      final option = <String, dynamic>{
        'visualMap': <String, dynamic>{
          'show': false,
          'min': 0,
          'max': 10000,
        },
        'calendar': <String, dynamic>{
          'range': <String>['2017-01-01', '2017-01-31'],
          'cellSize': 20,
          'left': 0,
          'top': 0,
        },
        'series': <String, dynamic>{
          'type': 'heatmap',
          'coordinateSystem': 'calendar',
          'data': <List<Object>>[
            <Object>['2017-01-01', 10],
          ],
        },
      };
      final cells = heatmapCells(build(option).scene);
      expect(cells, hasLength(1));
    });

    test('dates outside the range are skipped instead of clamped', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2016-12-31', 10],
              <Object>['2017-01-01', 20],
              <Object>['2017-02-01', 30],
            ],
          },
        ],
      );
      final cells = heatmapCells(build(option).scene);
      expect(cells, hasLength(1));
      expect(cells.single.path.getBounds().center, const Offset(10, 10));
    });

    test('dataZoom keeps the calendar and leaves its data untouched', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2017-01-01', 10],
              <Object>['2017-01-02', 50],
              <Object>['2017-01-31', 100],
            ],
          },
        ],
      );
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(model, start: 30, end: 70);
      expect(zoomed.calendar, same(model.calendar));
      expect(zoomed.series.single.data, hasLength(3));
      expect(zoomed.series.single.isCalendar, isTrue);
    });

    test('item tooltip shows the date as the row name and the value', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'steps',
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2017-01-02', 50],
            ],
          },
        ],
      );
      final built = build(option);
      final interaction = built.builder.interaction!;
      final point = interaction.points.single;
      final content = buildItemTooltip(
        model: interaction,
        point: point,
        option: option,
      );
      expect(content, isNotNull);
      expect(content!.title, 'steps');
      expect(content.rows.single.name, '2017-01-02');
      expect(content.rows.single.value, '50');
    });
  });

  group('calendar scatter', () {
    test('maps [date, value, extra] to symbol centers', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'coordinateSystem': 'calendar',
            'symbolSize': 8,
            'data': <List<Object>>[
              <Object>['2017-01-01', 10],
              <Object>['2017-01-02', 20, 'extra'],
            ],
          },
        ],
      );
      final symbols = pathsIn(seriesRoot(build(option).scene));
      expect(symbols, hasLength(2));
      expect(
        <Offset>[for (final symbol in symbols) symbol.path.getBounds().center],
        const <Offset>[Offset(10, 10), Offset(10, 30)],
      );
    });

    test('piecewise visualMap colors symbols by value', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2017-01-01', 10],
              <Object>['2017-01-02', 90],
            ],
          },
        ],
        visualMap: <String, dynamic>{
          'type': 'piecewise',
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'min': 0, 'max': 50, 'color': 'green'},
            <String, dynamic>{'gt': 50, 'max': 100, 'color': 'red'},
          ],
        },
      );
      final symbols = pathsIn(seriesRoot(build(option).scene));
      expect(
        <Color>[for (final symbol in symbols) symbol.fill!.color],
        const <Color>[Color(0xFF008000), Color(0xFFFF0000)],
      );
    });

    test('symbolSize callback falls back to the default 10px symbol', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'coordinateSystem': 'calendar',
            'symbolSize': (Object? value) => 30,
            'data': <List<Object>>[
              <Object>['2017-01-01', 10],
            ],
          },
        ],
      );
      final symbols = pathsIn(seriesRoot(build(option).scene));
      expect(symbols, hasLength(1));
      expect(symbols.single.path.getBounds().size, const Size(10, 10));
    });

    test('out-of-range dates and non-finite values are skipped', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2017-01-01', 10],
              <Object>['2018-01-01', 20],
              <Object>['2017-01-02', double.nan],
              <Object>['not-a-date', 30],
            ],
          },
        ],
      );
      expect(pathsIn(seriesRoot(build(option).scene)), hasLength(1));
    });
  });

  group('calendar background', () {
    test('renders day cells, day / month / year labels and no cartesian axis',
        () {
      final scene = build(calendarOption()).scene;
      final root = background(scene)!;
      final ids = <String?>[for (final node in descendants(root)) node.id];
      expect(ids.where((id) => id != null && id.startsWith('axis')), isEmpty);

      final dayCells = pathsIn(root)
          .where(
              (path) => path.id != null && path.id!.startsWith('calendar-day'))
          .toList();
      expect(dayCells, hasLength(31));

      final texts = <String>[for (final text in textsIn(root)) text.spec.text];
      expect(
        texts,
        containsAll(<String>[
          'Sun',
          'Mon',
          'Tue',
          'Wed',
          'Thu',
          'Jan',
          '2017',
        ]),
      );
      // 7 weekday labels + 1 month label + 1 year label.
      expect(texts, hasLength(9));
    });

    test('day / month labels follow ChartBuilder.locale', () {
      final option = calendarOption(
        calendar: <String, dynamic>{
          'range': <String>['2017-01-01', '2017-01-31'],
          'cellSize': 20,
          'left': 0,
          'top': 0,
        },
        series: <Map<String, dynamic>>[],
      );
      final zhTexts = <String>[
        for (final text in textsIn(background(
          build(option, locale: const Locale('zh')).scene,
        )))
          text.spec.text,
      ];
      expect(zhTexts, containsAll(<String>['日', '一', '二', '1月', '2017']));
      expect(zhTexts, isNot(contains('Sun')));
      expect(zhTexts, isNot(contains('Jan')));

      final enTexts = <String>[
        for (final text in textsIn(background(build(option).scene)))
          text.spec.text,
      ];
      expect(enTexts, containsAll(<String>['Sun', 'Jan', '2017']));
      expect(enTexts, isNot(contains('日')));
    });

    test('explicit nameMap wins over ChartBuilder.locale', () {
      final option = calendarOption(
        calendar: <String, dynamic>{
          'range': <String>['2017-01-01', '2017-01-31'],
          'cellSize': 20,
          'left': 0,
          'top': 0,
          'dayLabel': <String, dynamic>{'nameMap': 'cn'},
          'monthLabel': <String, dynamic>{'nameMap': 'cn'},
        },
        series: <Map<String, dynamic>>[],
      );
      final texts = <String>[
        for (final text in textsIn(background(
          build(option, locale: const Locale('en')).scene,
        )))
          text.spec.text,
      ];
      expect(texts, containsAll(<String>['日', '一', '1月']));
      expect(texts, isNot(contains('Sun')));
    });

    test('month labels are centered on firstDay-aligned spans', () {
      final built = build(
        calendarOption(
          calendar: <String, dynamic>{
            'range': '2017',
            'cellSize': 20,
            'left': 0,
            'top': 0,
          },
          series: <Map<String, dynamic>>[],
        ),
        size: const Size(1100, 300),
      );
      final months = textsIn(background(built.scene))
          .where((text) => text.id == 'calendar-monthLabel')
          .toList();
      expect(months, hasLength(12));
      expect(
        <double>[for (final text in months) text.boundingRect.center.dx],
        const <double>[
          50, // Jan: weeks 0..5
          130, // Feb: weeks 4..9
          210, // Mar: weeks 8..13
          300, // Apr: weeks 12..18
          390, // May: weeks 17..22
          470, // Jun: weeks 21..26
          560, // Jul: weeks 25..31
          650, // Aug: weeks 30..35
          730, // Sep: weeks 34..39
          830, // Oct: weeks 39..44
          910, // Nov: weeks 43..48
          1000, // Dec: weeks 47..53
        ],
      );
    });

    test('month separators are stepped per week, not full-height lines', () {
      final built = build(
        calendarOption(
          calendar: <String, dynamic>{
            'range': <String>['2017-01-01', '2017-01-31'],
            'cellSize': 20,
            'left': 0,
            'top': 0,
          },
          series: <Map<String, dynamic>>[],
        ),
      );
      final coord = built.builder.calendar!;
      final points =
          calendarMonthLinePoints(coord, const CalendarDateInfo(2017, 2, 1));

      expect(points, hasLength(14));
      // 2017-02-01 is a Wednesday in week 4. ECharts emits points by weekday
      // slot, so the next week's Sunday..Tuesday come first, then the term
      // week's Wednesday..Saturday: the corner is a right angle at row 3.
      expect(points[0], const Offset(100, 0)); // Sun top-left, next week
      expect(points[5], const Offset(100, 60)); // Tue bottom-left
      expect(points[6], const Offset(80, 60)); // Wed top-left, term week
      expect(points[7], const Offset(80, 80)); // Wed bottom-left
      expect(points[13], const Offset(80, 140)); // Sat bottom-left
      expect(points[5].dy, points[6].dy); // horizontal step, no diagonal
      expect(points.first.dx, isNot(points.last.dx));
    });

    test('year label rotates counter-clockwise and uses neutral50', () {
      final scene = build(
        calendarOption(series: <Map<String, dynamic>>[]),
      ).scene;
      final year = textsIn(background(scene))
          .firstWhere((text) => text.id == 'calendar-yearLabel');
      final storage = year.transform.storage;
      expect(storage[1], closeTo(-1, 1e-9));
      expect(storage[4], closeTo(1, 1e-9));
      expect(year.spec.style.color, const Color(0xFF86878C));
    });

    test('light theme uses light calendar neutral tokens', () {
      final scene = build(
        calendarOption(series: <Map<String, dynamic>>[]),
      ).scene;
      final root = background(scene)!;
      final dayCell =
          pathsIn(root).firstWhere((path) => path.id == 'calendar-day');
      expect(dayCell.stroke!.color, const Color(0xFFE8EBF0));
      final year =
          textsIn(root).firstWhere((text) => text.id == 'calendar-yearLabel');
      expect(year.spec.style.color, const Color(0xFF86878C));
    });

    test('dark theme uses dark calendar neutral tokens', () {
      final scene = build(
        calendarOption(series: <Map<String, dynamic>>[]),
        theme: ThemeModel.dark,
      ).scene;
      final root = background(scene)!;
      final dayCell =
          pathsIn(root).firstWhere((path) => path.id == 'calendar-day');
      expect(dayCell.stroke!.color, const Color(0xFF3A3E44));
      final year =
          textsIn(root).firstWhere((text) => text.id == 'calendar-yearLabel');
      expect(year.spec.style.color, const Color(0xFFCBCBCE));
    });

    test('day / month / year labels can be hidden independently', () {
      final scene = build(
        calendarOption(
          calendar: <String, dynamic>{
            'range': <String>['2017-01-01', '2017-01-31'],
            'cellSize': 20,
            'left': 0,
            'top': 0,
            'dayLabel': <String, dynamic>{'show': false},
            'monthLabel': <String, dynamic>{'show': false},
            'yearLabel': <String, dynamic>{'show': false},
          },
        ),
      ).scene;
      final texts = textsIn(background(scene));
      expect(texts, isEmpty);
    });

    test('a multi-year range labels the year span', () {
      final scene = build(
        calendarOption(
          calendar: <String, dynamic>{
            'range': <String>['2016-12-01', '2017-01-31'],
            'cellSize': 20,
            'left': 0,
            'top': 0,
          },
        ),
      ).scene;
      final texts = <String>[
        for (final text in textsIn(background(scene))) text.spec.text,
      ];
      expect(texts, contains('2016-2017'));
    });

    test('vertical orientation moves labels to the top and right', () {
      final scene = build(
        calendarOption(
          calendar: <String, dynamic>{
            'range': <String>['2017-01-01', '2017-01-31'],
            'orient': 'vertical',
            'cellSize': 20,
            'left': 50,
            'top': 50,
          },
        ),
      ).scene;
      final root = background(scene)!;
      final texts = textsIn(root);
      final dayTexts = texts
          .where((text) => const <String>[
                'Sun',
                'Mon',
                'Tue',
                'Wed',
                'Thu',
                'Fri',
                'Sat',
              ].contains(text.spec.text))
          .toList();
      expect(dayTexts, isNotEmpty);
      for (final text in dayTexts) {
        expect(text.boundingRect.bottom, lessThanOrEqualTo(50));
      }
      final month = texts.firstWhere((text) => text.spec.text == 'Jan');
      // On a vertical calendar the month labels are on the left (default behavior of position: start).
      expect(month.boundingRect.right, lessThanOrEqualTo(50));
    });
  });

  group('calendar scope failures', () {
    test('multiple calendars are rejected at parse time', () {
      final option = calendarOption(
        calendars: <Map<String, dynamic>>[
          <String, dynamic>{'range': '2017'},
          <String, dynamic>{'range': '2016'},
        ],
        series: <Map<String, dynamic>>[],
      );
      expect(
        () => ChartModel.parse(option),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('calendar series with dataset are rejected explicitly', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <List<Object>>[
            <Object>['2017-01-01', 10],
            <Object>['2017-01-02', 20],
          ],
        },
        'calendar': <String, dynamic>{
          'range': <String>['2017-01-01', '2017-01-31'],
          'cellSize': 20,
          'left': 0,
          'top': 0,
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
          },
        ],
      };
      expect(
        () => ChartModel.parse(option),
        throwsA(
          isA<UnsupportedError>().having(
            (error) => error.message,
            'message',
            contains('calendar series cannot consume dataset'),
          ),
        ),
      );
    });

    test('calendarIndex other than 0 is rejected', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'calendarIndex': 1,
            'data': <List<Object>>[],
          },
        ],
      );
      expect(
        () => ChartModel.parse(option),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('calendar coordinateSystem only supports heatmap and scatter', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'coordinateSystem': 'calendar',
            'data': <num>[1, 2],
          },
        ],
      );
      expect(
        () => ChartModel.parse(option),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('mixing calendar and cartesian series is rejected by the builder', () {
      final option = calendarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[
              <Object>['2017-01-01', 10],
            ],
          },
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[1, 2],
          },
        ],
      );
      expect(
        () => build(option),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('calendar series without a calendar component is rejected', () {
      final option = <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'coordinateSystem': 'calendar',
            'data': <List<Object>>[],
          },
        ],
      };
      expect(
        () => ChartModel.parse(option),
        throwsA(isA<UnsupportedError>()),
      );
    });
  });
  test('CALENDAR-01 symbolSize:0 keeps interaction points', () {
    final raw =
        File('example/assets/options/CALENDAR-01.json').readAsStringSync();
    final option = jsonDecode(raw) as Map<String, dynamic>;
    final result = build(option, size: const Size(800, 520));

    final scatterPoints = result.builder.interaction!.points
        .where((point) => point.seriesType == 'scatter')
        .length;
    expect(scatterPoints, greaterThanOrEqualTo(62));
  });

  test('EX-calendar-heatmap labels follow locale (no injected nameMap)', () {
    final raw = File('example/assets/options/EX-calendar-heatmap.json')
        .readAsStringSync();
    final option = jsonDecode(raw) as Map<String, dynamic>;
    final calendarRaw = option['calendar'];
    final calendar = (calendarRaw is List ? calendarRaw.single : calendarRaw)
        as Map<String, dynamic>;
    expect(
      (calendar['dayLabel'] as Map<String, dynamic>?)?['nameMap'],
      isNull,
    );

    final en = build(option, size: const Size(800, 520));
    final enTexts = <String>[
      for (final text in textsIn(background(en.scene))) text.spec.text,
    ];
    expect(enTexts, contains('Jan'));
    expect(enTexts, contains('Sun'));
    expect(enTexts, isNot(contains('1月')));

    final zh = build(
      option,
      size: const Size(800, 520),
      locale: const Locale('zh'),
    );
    final zhTexts = <String>[
      for (final text in textsIn(background(zh.scene))) text.spec.text,
    ];
    expect(zhTexts, contains('1月'));
    expect(zhTexts, contains('日'));
    expect(zhTexts, isNot(contains('Jan')));
    // 12 months + 7 weekdays.
    expect(zhTexts.where((text) => text.endsWith('月')), hasLength(12));
  });
}

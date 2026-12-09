import 'dart:ui' show Color, Locale, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/series_context.dart';
import 'package:echarts_flutter/src/chart/series_registry.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/coord/time_scale.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/line_series.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:echarts_flutter/src/theme/theme_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

/// `ChartBuilder` skeleton contract (SP3 Task 2): layout + axes only, no series drawn.
///
/// **Invariants**
/// - Default grid is left 48 / right 16 / top 20 / bottom 32; `grid` accepts numbers and percentage strings.
/// - Axis ranges come from `ChartModel.xExtents/yExtents`; explicit `min` / `max` win.
/// - Axis geometry hangs on `ChartLayer.background`; the series layer stays empty without a renderer.
/// - SP6-A1 multi-axis ranges: multiple axes on one grid work; multiple grids / out-of-range axis indices fail explicitly.
/// - splitLine takes the ECharts default per axis type (value / log have it, category / time do not).
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    Object? grid,
    Map<String, dynamic>? optionOverrides,
    SeriesRegistry? registry,
    TextMeasurer? measurer,
    ChartInteractionState? interaction,
    Locale locale = const Locale('en'),
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      measurer: measurer ?? TextMeasurer(),
      grid: grid ?? option['grid'],
      optionOverrides: optionOverrides ?? option,
      seriesRegistry: registry,
      interaction: interaction ?? const ChartInteractionState(),
      locale: locale,
    );
  }

  /// Filter splitLines in the background layer by geometry direction: vertical lines have width 0, horizontal lines height 0.
  Iterable<PathElement> splitLines(ChartScene scene, {required bool vertical}) {
    final root = scene.layerRoot(ChartLayer.background)! as GroupElement;
    return root.children.whereType<PathElement>().where((p) {
      if (p.id != 'splitLine') return false;
      final bounds = p.path.getBounds();
      return vertical ? bounds.width == 0 : bounds.height == 0;
    });
  }

  Map<String, dynamic> lineOption() => <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[1, 5, 3],
          },
        ],
      };

  group('layout', () {
    test('default grid insets produce the expected plotRect', () {
      final builder = builderFor(lineOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.plotRect.left, 60);
      expect(builder.plotRect.top, 65);
      expect(builder.plotRect.right, 400 - 40);
      expect(builder.plotRect.bottom, 300 - 80);
      expect(builder.plotRect.width, 400 - 60 - 40);
      expect(builder.plotRect.height, 300 - 65 - 80);
    });

    test('grid accepts numbers and percentage strings', () {
      final builder = builderFor(
        lineOption(),
        grid: <String, dynamic>{
          'left': '10%',
          'right': '5%',
          'top': 10,
          'bottom': '20%',
        },
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.plotRect.left, 40);
      expect(builder.plotRect.top, 10);
      expect(builder.plotRect.right, 380);
      expect(builder.plotRect.bottom, 240);
    });

    test('unparsable grid values fall back to defaults', () {
      final builder = builderFor(
        lineOption(),
        grid: <String, dynamic>{
          'left': 'abc',
          'right': null,
          'top': <Object>[1],
        },
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.plotRect, const Rect.fromLTRB(60, 65, 360, 220));
    });

    test('grid.top: center with explicit height centers vertically', () {
      // ECharts `util/layout.ts#getLayoutRect`: when top='center' and height is known,
      // top = (containerHeight - height) / 2; bottom is derived back from the side length.
      final builder = builderFor(
        lineOption(),
        grid: <String, dynamic>{
          'top': 'center',
          'height': 230,
        },
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 520));

      expect(builder.plotRect.top, 145);
      expect(builder.plotRect.bottom, 145 + 230);
      expect(builder.plotRect.height, 230);
    });

    test('grid.middle is accepted as a vertical center alias', () {
      final builder = builderFor(
        lineOption(),
        grid: <String, dynamic>{
          'top': 'middle',
          'height': 100,
        },
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.plotRect.top, 100);
      expect(builder.plotRect.bottom, 200);
    });

    test('grid.left: center / right align horizontally when width is known',
        () {
      Rect plotFor(String keyword) {
        final builder = builderFor(
          lineOption(),
          grid: <String, dynamic>{
            'left': keyword,
            'width': 200,
          },
        );
        final scene = ChartScene();
        builder.buildInto(scene, const Size(400, 300));
        return builder.plotRect;
      }

      expect(plotFor('center').left, 100);
      expect(plotFor('right').left, 200);
      expect(plotFor('left').left, 0);
      for (final rect in <Rect>[
        plotFor('center'),
        plotFor('right'),
        plotFor('left'),
      ]) {
        expect(rect.width, 200);
      }
    });

    test('grid.right: center / right align when only a keyword is given', () {
      // When `width` is known and left is defaulted, the right keyword takes part in positioning (ECharts'
      // `positionInfo.left || positionInfo.right` switch).
      Rect plotFor(String keyword) {
        final builder = builderFor(
          lineOption(),
          grid: <String, dynamic>{
            'width': 200,
            'right': keyword,
          },
        );
        final scene = ChartScene();
        builder.buildInto(scene, const Size(400, 300));
        return builder.plotRect;
      }

      expect(plotFor('right').right, 400);
      expect(plotFor('center').right, 300);
      expect(plotFor('left').right, 200);
    });

    test('keyword without a determinable size falls back to old defaults', () {
      // Without width / height, `center` cannot position, so it falls back edge by edge to the old default
      // (left 15% / top 65 / right 10% / bottom 80).
      final builder = builderFor(
        lineOption(),
        grid: <String, dynamic>{
          'left': 'center',
          'top': 'middle',
          'right': 'center',
          'bottom': 'middle',
        },
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.plotRect, const Rect.fromLTRB(60, 65, 360, 220));
    });

    test('multi-grid array throws UnsupportedError', () {
      // SP6-A1 only does multiple axes on one grid; `grid: [{...}, {...}]` is multi-grid,
      // which must fail explicitly instead of silently drawing against the first / default grid.
      final builder = builderFor(
        lineOption(),
        grid: <Object?>[
          <String, dynamic>{'left': 10},
          <String, dynamic>{'left': 20},
        ],
      );

      expect(
        () => builder.buildInto(ChartScene(), const Size(400, 300)),
        throwsA(
          isA<UnsupportedError>().having(
            (error) => error.message ?? '',
            'message',
            contains('multi-grid'),
          ),
        ),
      );
    });

    test('non-finite chart size yields an empty plotRect', () {
      final builder = builderFor(lineOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(double.nan, 300));

      expect(builder.plotRect, Rect.zero);
      // Coordinates and layer mounting still complete, so downstream code never gets null coordinates.
      expect(builder.cartesian, isNotNull);
      expect(scene.layerRoot(ChartLayer.background), isNotNull);
    });

    test('oversized insets collapse to a non-negative rect', () {
      final builder = builderFor(
        lineOption(),
        grid: <String, dynamic>{'left': 500, 'right': 500, 'top': 400},
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.plotRect.width, 0);
      expect(builder.plotRect.height, 0);
      expect(builder.plotRect.left, lessThanOrEqualTo(400));
      expect(builder.plotRect.top, lessThanOrEqualTo(300));
    });

    test('zero-size container yields an empty plotRect', () {
      final builder = builderFor(lineOption());
      final scene = ChartScene();
      builder.buildInto(scene, Size.zero);

      expect(builder.plotRect.isEmpty, isTrue);
    });
  });

  group('axes', () {
    test('background layer holds axis geometry and cartesian is built', () {
      final builder = builderFor(lineOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final background = scene.layerRoot(ChartLayer.background);
      expect(background, isA<GroupElement>());
      expect((background! as GroupElement).children, isNotEmpty);

      final cartesian = builder.cartesian;
      expect(cartesian, isNotNull);
      expect(cartesian!.plotRect, builder.plotRect);
      expect(cartesian.xAxis, builder.model.xAxes.first);
      expect(cartesian.yAxis, builder.model.yAxes.first);
    });

    test('extents feed the scales; y includes the zero baseline', () {
      final builder = builderFor(lineOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final cartesian = builder.cartesian!;
      // A value axis includes 0 by default (ECharts scale: false).
      expect(cartesian.yToPixel(0), builder.plotRect.bottom);
      expect(cartesian.yToPixel(5), builder.plotRect.top);
      // Category axis: the first category lands on the first band center.
      expect(
        cartesian.xToPixel(0),
        builder.plotRect.left + cartesian.xBandWidth! / 2,
      );
    });

    test('explicit axis min/max wins over data extent', () {
      final option = lineOption();
      // `min: -50` differs from both the data and the 0 baseline: if the explicit min were ignored, the minimum would be 0.
      option['yAxis'] = <String, dynamic>{
        'type': 'value',
        'min': -50,
        'max': 100,
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final cartesian = builder.cartesian!;
      expect(cartesian.yScale.min, -50);
      expect(cartesian.yScale.max, 100);
      expect(cartesian.yToPixel(100), builder.plotRect.top);
      expect(cartesian.yToPixel(-50), builder.plotRect.bottom);
    });

    test('time x axis builds a time scale and draws no vertical gridlines', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'time'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<num>>[
              <num>[1609459200000, 10],
              <num>[1609545600000, 20],
            ],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.cartesian!.xScale, isA<TimeScale>());
      // time axes, like category, draw no splitLine by default; the value y axis still draws horizontal lines.
      expect(splitLines(scene, vertical: true), isEmpty);
      expect(splitLines(scene, vertical: false), isNotEmpty);
    });

    test('time axis month labels follow ChartBuilder.locale', () {
      final min = DateTime.utc(2025, 11, 15).millisecondsSinceEpoch.toDouble();
      final max = DateTime.utc(2026, 2, 15).millisecondsSinceEpoch.toDouble();
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'time',
          'splitNumber': 3,
          'min': min,
          'max': max,
          'useUTC': true,
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<num>>[
              <num>[min, 1],
              <num>[max, 2],
            ],
          },
        ],
      };

      Set<String> axisLabels(Locale locale) {
        final builder = builderFor(option, locale: locale);
        final scene = ChartScene();
        builder.buildInto(scene, const Size(400, 300));
        final labels = <String>{};
        void visit(Element node) {
          if (node.id == 'axisLabel' && node is TextElement) {
            labels.add(node.spec.text);
          }
          for (final child in node.children) {
            visit(child);
          }
        }

        final root = scene.layerRoot(ChartLayer.background);
        if (root != null) visit(root);
        return labels;
      }

      expect(
          axisLabels(const Locale('en')),
          containsAll(<String>[
            'Dec',
            'Jan',
            'Feb',
          ]));
      expect(
          axisLabels(const Locale('zh')),
          containsAll(<String>[
            '12月',
            '1月',
            '2月',
          ]));
      expect(axisLabels(const Locale('zh')), isNot(contains('Dec')));
    });

    test('category x draws no vertical splitLine but value y does', () {
      // ECharts defaults: category / time axes have splitLine.show = false,
      // value / log axes = true. With a shared switch both axes would draw together, so this cuts by direction.
      final builder = builderFor(lineOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(splitLines(scene, vertical: true), isEmpty);
      expect(splitLines(scene, vertical: false), isNotEmpty);
    });

    test('empty series still builds axes', () {
      final builder = builderFor(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{'type': 'value'},
      });
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.cartesian, isNotNull);
      expect(scene.layerRoot(ChartLayer.background), isNotNull);
    });
  });

  group('SP6-A1 multi-axis scope', () {
    test('two x axes build one coord per axis instead of throwing', () {
      final option = lineOption();
      option['xAxis'] = <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        <String, dynamic>{
          'type': 'category',
          'data': <String>['A', 'B', 'C'],
        },
      ];
      option['series'] = <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 5, 3]
        },
        <String, dynamic>{
          'type': 'line',
          'xAxisIndex': 1,
          'data': <num>[3, 1, 5],
        },
      ];
      final builder = builderFor(option);

      builder.buildInto(ChartScene(), const Size(400, 300));

      expect(builder.model.xAxes, hasLength(2));
      expect(builder.cartesianFor(0)!.xAxis, builder.model.xAxes[0]);
      expect(builder.cartesianFor(1)!.xAxis, builder.model.xAxes[1]);
    });

    test('two y axes build independent coords instead of throwing', () {
      final option = lineOption();
      option['yAxis'] = <Map<String, dynamic>>[
        <String, dynamic>{'type': 'value'},
        <String, dynamic>{'type': 'value', 'position': 'right'},
      ];
      option['series'] = <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 5, 3]
        },
        <String, dynamic>{
          'type': 'line',
          'yAxisIndex': 1,
          'data': <num>[100, 300, 200],
        },
      ];
      final builder = builderFor(option);

      builder.buildInto(ChartScene(), const Size(400, 300));

      expect(builder.cartesianFor(0)!.yScale.max, 5);
      expect(builder.cartesianFor(1)!.yScale.max, 300);
    });

    test('cartesian series non-zero index throws when the axis is missing', () {
      final option = lineOption();
      option['series'] = <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'yAxisIndex': 1,
          'data': <num>[1, 5, 3],
        },
      ];
      final builder = builderFor(option);

      expect(
        () => builder.buildInto(ChartScene(), const Size(400, 300)),
        throwsArgumentError,
      );
    });

    test('non-cartesian series may keep a non-zero index', () {
      // pie does not consume cartesian coordinates, so axis indices are meaningless: multi-axis validation must not block it.
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'yAxisIndex': 1,
            'data': <num>[1]
          },
        ],
      };
      final scene = ChartScene();
      builderFor(option).buildInto(scene, const Size(400, 300));

      expect(scene.layerRoot(ChartLayer.background), isNotNull);
    });
  });

  group('theme overrides', () {
    test('optionOverrides is forwarded to resolveTheme', () {
      final renderer = _CapturingRenderer();
      final registry = SeriesRegistry()..register('line', renderer);
      final option = lineOption();
      // optionOverrides is passed separately from option, verifying that the "whole option" is actually forwarded.
      final overrides = <String, dynamic>{'backgroundColor': '#123456'};
      final builder = builderFor(
        option,
        optionOverrides: overrides,
        registry: registry,
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(renderer.resolved, isNotNull);
      expect(renderer.resolved!.backgroundColor, const Color(0xFF123456));
    });

    test('series raw option wins over the global option override', () {
      final renderer = _CapturingRenderer();
      final registry = SeriesRegistry()..register('line', renderer);
      final option = lineOption();
      (option['series'] as List).first['backgroundColor'] = '#00aa00';
      final builder = builderFor(
        option,
        optionOverrides: <String, dynamic>{'backgroundColor': '#123456'},
        registry: registry,
      );
      builder.buildInto(ChartScene(), const Size(400, 300));

      expect(renderer.resolved!.backgroundColor, const Color(0xFF00AA00));
    });
  });

  group('series dispatch', () {
    test('series layer stays empty with an explicitly empty registry', () {
      // The default registry already has `line` (Task 3); here an explicitly empty table verifies "unregistered -> skipped".
      final builder = builderFor(lineOption(), registry: SeriesRegistry());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.model.series, isNotEmpty);
      expect(scene.layerRoot(ChartLayer.series), isNull);
      // The foreground layer always mounts the component root + an empty overlay, regardless of whether the series succeeded.
      final foreground = scene.layerRoot(ChartLayer.foreground);
      expect(foreground, isA<GroupElement>());
      expect(foreground!.id, 'interaction-foreground');
      expect(builder.overlay!.children, isEmpty);
    });

    test('default registry draws line series', () {
      final builder = builderFor(lineOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.seriesRegistry.resolve('line'), isA<LineSeriesRenderer>());
      final root = scene.layerRoot(ChartLayer.series)! as GroupElement;
      // Series layer root -> one group per series -> data subgroup -> path elements.
      final paths = root.children
          .whereType<GroupElement>()
          .expand((group) => group.children)
          .whereType<GroupElement>()
          .expand((group) => group.children)
          .whereType<PathElement>();
      expect(paths, isNotEmpty);
    });

    test('rebuilding replaces the background root', () {
      final builder = builderFor(lineOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final first = scene.layerRoot(ChartLayer.background);

      builder.buildInto(scene, const Size(500, 400));
      final second = scene.layerRoot(ChartLayer.background);

      expect(second, isNotNull);
      expect(identical(first, second), isFalse);
      expect(builder.plotRect.right, 500 - 50);
      expect(builder.plotRect.bottom, 400 - 80);
    });

    test('rebuilding resets the foreground layer to an empty overlay', () {
      // The foreground layer gets a fixed root from ChartBuilder: rebuilding must swap in a new root, and the old root's
      // tooltip / component elements must not linger across sizes.
      final builder = builderFor(lineOption());
      final scene = ChartScene();
      final stale = GroupElement()..add(GroupElement());
      scene.setLayerRoot(ChartLayer.foreground, stale);

      builder.buildInto(scene, const Size(400, 300));

      final root = scene.layerRoot(ChartLayer.foreground);
      expect(root, isNotNull);
      expect(identical(root, stale), isFalse);
      expect(root!.id, 'interaction-foreground');
      expect(builder.overlay!.children, isEmpty);
    });
  });

  group('axis label thinning', () {
    test('dense category x labels do not overlap at Android width', () {
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 44,
          'right': 16,
          'top': 24,
          'bottom': 32,
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>[for (var i = 0; i < 30; i++) 'D${i + 1}'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[for (var i = 0; i < 30; i++) 40 + (i * 37) % 120],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(328, 240));

      final labels = <TextElement>[];
      void walk(Element element) {
        if (element is TextElement &&
            element.id == 'axisLabel' &&
            element.offset.dy > builder.plotRect.bottom) {
          labels.add(element);
        }
        for (final child in element.children) {
          walk(child);
        }
      }

      walk(scene.layerRoot(ChartLayer.background)!);
      expect(labels.length, lessThan(30));
      for (var i = 1; i < labels.length; i++) {
        final previous = labels[i - 1].boundingRect;
        final current = labels[i].boundingRect;
        expect(
          current.left,
          greaterThanOrEqualTo(previous.right - 0.01),
          reason:
              'labels ${labels[i - 1].spec.text}/${labels[i].spec.text} overlap',
        );
      }
    });

    test('zoomed category labels are thinned again after filtering', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>[for (var i = 0; i < 30; i++) 'D${i + 1}'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[for (var i = 0; i < 30; i++) i],
          },
        ],
      };
      final builder = builderFor(
        option,
        interaction: const ChartInteractionState(
          zoomStart: 30,
          zoomEnd: 80,
        ),
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(328, 240));

      final labels = <TextElement>[];
      void walk(Element element) {
        if (element is TextElement &&
            element.id == 'axisLabel' &&
            element.offset.dy > builder.plotRect.bottom) {
          labels.add(element);
        }
        for (final child in element.children) {
          walk(child);
        }
      }

      walk(scene.layerRoot(ChartLayer.background)!);
      expect(labels.length, lessThan(15));
      for (var i = 1; i < labels.length; i++) {
        expect(
          labels[i].boundingRect.left,
          greaterThanOrEqualTo(labels[i - 1].boundingRect.right - 0.01),
        );
      }
    });
  });

  group('auto axis extent', () {
    test('line-simple data 150..260 expands the y axis to 0..300', () {
      // ECharts line-simple: the auto value axis expands data endpoints outward to an interval
      // multiple, instead of sticking 260 right at the top of the chart. Regression: the top 260 crowds 250.
      final builder = builderFor(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[150, 230, 224, 218, 135, 147, 260],
          },
        ],
      });
      builder.buildInto(ChartScene(), const Size(400, 300));

      final yScale = builder.cartesian!.yScale;
      expect(yScale.min, 0);
      expect(yScale.max, 300);
      expect(
        yScale.ticks().map((tick) => tick.value),
        <num>[0, 50, 100, 150, 200, 250, 300],
      );
    });

    test('an explicit max stays fixed', () {
      final builder = builderFor(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b']
        },
        'yAxis': <String, dynamic>{'type': 'value', 'max': 260},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[150, 260]
          },
        ],
      });
      builder.buildInto(ChartScene(), const Size(400, 300));

      expect(builder.cartesian!.yScale.max, 260);
    });

    test('bar and candlestick value axes expand too', () {
      final bar = builderFor(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b']
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[120, 230]
          },
        ],
      });
      bar.buildInto(ChartScene(), const Size(400, 300));
      expect(bar.cartesian!.yScale.max, 250);
      expect(
        bar.cartesian!.yScale.ticks().map((tick) => tick.value),
        <num>[0, 50, 100, 150, 200, 250],
      );

      final candle = builderFor(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b']
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'candlestick',
            'data': <List<num>>[
              <num>[20, 34, 10, 38],
              <num>[40, 35, 30, 260],
            ],
          },
        ],
      });
      candle.buildInto(ChartScene(), const Size(400, 300));
      expect(candle.cartesian!.yScale.max, 300);
      expect(
        candle.cartesian!.yScale.ticks().map((tick) => tick.value),
        <num>[0, 50, 100, 150, 200, 250, 300],
      );
    });
  });
}

/// A fake renderer recording `SeriesContext.resolved`, used to verify theme-override forwarding.
class _CapturingRenderer extends SeriesRenderer {
  ResolvedTheme? resolved;

  @override
  GroupElement build(SeriesContext context) {
    resolved = context.resolved;
    return GroupElement();
  }
}

import 'package:flutter/animation.dart' show Curves;
import 'dart:ui' show Offset, Path, Rect;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/widgets.dart' show BuildContext, SizedBox, Widget;
import 'package:flutter_test/flutter_test.dart';

/// Compile-time + runtime lock on the public export surface.
///
/// Symbols are referenced only through `package:echarts_flutter/echarts_flutter.dart`: any
/// export deleted / renamed by mistake fails this file's compilation. Semantic changes are covered by golden, benchmark,
/// and per-module unit tests; this only locks the "surface" and a few entries added during review.
void main() {
  test('exports the frozen SP1 surface', () {
    // Type literals: abstract classes can also be referenced as Types.
    final types = <Type>[
      Element,
      PaintInvalidator,
      GroupElement,
      PathElement,
      TextElement,
      ImageElement,
      ChartLayer,
      DirtyRegion,
      ChartScene,
      ChartView,
      ChartEvent,
      PathBuilder,
      TextSpec,
      TextMeasurer,
      RichTextElement,
      RichTextSpec,
      RichTextSpan,
      RichTextLayout,
      RichTextLineLayout,
      RichTextTokenLayout,
      RichTextMeasurer,
      ThemeModel,
      ResolvedTheme,
      Tween,
      DoubleTween,
      ColorTween,
      PathTween,
      Animator,
      AnimationDriver,
      // Incremental alias for same-name conflicts with `package:flutter/material.dart`.
      ChartElement,
      ChartTween,
      // SP5 emphasis public surface.
      EmphasisConfig,
      EmphasisContext,
      EmphasisScope,
      EmphasisState,
      EmphasisTarget,
    ];
    expect(types.length, greaterThanOrEqualTo(24));
    expect(kEchartsSubsetVersion, '1.0');

    // Top-level functions and named constructors must be reachable.
    expect(resolveTheme, isA<ResolvedTheme Function()>());
    expect(parseColor('#5470C6'), isNotNull);
    expect(ThemeModel.fromMap(const <String, dynamic>{}), ThemeModel.light);
    expect(liftColor(parseColor('#000000')!), parseColor('#000000'));
  });

  test('ChartScene is a ChangeNotifier and exposes addAnimation', () {
    final scene = ChartScene();
    addTearDown(scene.dispose);

    expect(scene, isA<ChangeNotifier>());
    var notified = 0;
    scene.addListener(() => notified++);

    // Added during review: registering an animation outside build must trigger a notification, or the Ticker will not restart.
    final void Function(Animator) register = scene.addAnimation;
    register(Animator(durationMs: 1, tweens: const <Tween>[], onApply: () {}));
    expect(scene.animations.activeCount, 1);
    expect(notified, 1);
  });

  test('DirtyRegion exposes markFullRepaint', () {
    final region = DirtyRegion()
      ..add(const Rect.fromLTWH(0, 0, 10, 10))
      ..markFullRepaint();
    expect(region.needsFullRepaint, isTrue);
    expect(region.isEmpty, isTrue);
  });

  test('conflict aliases are usable as Element and Tween', () {
    final ChartElement element =
        PathElement(path: Path()..addRect(const Rect.fromLTWH(0, 0, 1, 1)));
    expect(element, isA<Element>());
    expect(element.boundingRect, const Rect.fromLTWH(0, 0, 1, 1));

    const ChartTween<double> tween = DoubleTween(0, 10);
    expect(tween.lerp(0.5), 5);
    final List<Tween> asList = <ChartTween<double>>[tween];
    expect(asList.single, same(tween));
  });

  test('animation defaults are exported', () {
    expect(kDefaultAnimationDurationMs, 1000);
    expect(kDefaultAnimationDurationUpdateMs, 500);
    expect(kDefaultAnimationEasing, Curves.easeInOutCubic);
    expect(kDefaultAnimationEasingUpdate, Curves.easeInOutCubic);
  });

  /// Compile-time lock on the SP2 coordinate system export surface: type literals can be referenced, named constructors can be called.
  test('exports the frozen SP2 coordinate surface', () {
    final types = <Type>[
      Scale,
      Tick,
      LinearScale,
      CategoryScale,
      TimeScale,
      LogScale,
      AxisModel,
      AxisType,
      CartesainCoord,
      CartesianCoord,
      AxisGeometryBuilder,
      AxisLabelLayout,
      AxisLabelPlacement,
      AxisDirection,
      PolarCoord,
      RadarCoord,
    ];
    expect(types.length, 16);

    // All four scales can be constructed through public entry points and produce ticks.
    final scales = <Scale>[
      LinearScale(min: 0, max: 100),
      CategoryScale(data: const <String>['a', 'b']),
      TimeScale(min: 0, max: 86400000),
      LogScale(min: 1, max: 1000),
    ];
    expect(scales.every((scale) => scale.ticks().isNotEmpty), isTrue);

    // The typical cartesian coordinates + axis geometry + label layout chain.
    final coord = CartesainCoord(
      plotRect: const Rect.fromLTWH(0, 0, 100, 100),
      xAxis: const AxisModel(type: AxisType.category, data: <String>['a', 'b']),
      yAxis: const AxisModel(type: AxisType.value, min: 0, max: 10),
      xMin: 0,
      xMax: 1,
      yMin: 0,
      yMax: 10,
    );
    // Category axis boundaryGap is on by default: the first category centers at half a band width.
    expect(coord.toPixel(0, 0), const Offset(25, 100));
    // Spelling aliases and scalar converters / band width / boundary ticks belong to the same incremental export surface.
    final CartesianCoord aliased = coord;
    expect(aliased.xToPixel(0), 25);
    expect(coord.yToPixel(0), 100);
    expect(coord.xBandWidth, closeTo(50, 1e-9));
    expect(coord.xTickCoords(), <double>[0, 50, 100]);

    final group = AxisGeometryBuilder(
      coord: coord,
      theme: ThemeModel.light,
      yAxisOnRight: true,
    ).build(showSplitLine: true, showSplitArea: false);
    expect(group.children, isNotEmpty);

    final placements = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: ThemeModel.light.textStyle,
    ).layout(
      ticks: coord.xScale.ticks(),
      axisLength: 100,
      unitSpan: 100,
      direction: AxisDirection.up,
    );
    expect(placements, hasLength(2));

    // Polar / radar coordinates: angles in degrees, radii as ratios.
    expect(
      PolarCoord(
        center: const Offset(0, 0),
        radius: 10,
        angleScale: LinearScale(min: 0, max: 360),
        radiusScale: LinearScale(min: 0, max: 1),
      ).toPixel(0, 1),
      const Offset(10, 0),
    );
    expect(
      RadarCoord(
        center: const Offset(0, 0),
        radius: 10,
        indicatorCount: 4,
      ).toPixel(0, 1).dx,
      closeTo(0, 1e-9),
    );
  });

  test('exports the SP6-B4 calendar surface', () {
    final types = <Type>[
      CalendarCoord,
      CalendarModel,
      CalendarOrient,
      CalendarDateInfo,
      CalendarMonthSpan,
      CalendarLabel,
      CalendarLayout,
      CalendarInset,
      CalendarLength,
    ];
    expect(types, hasLength(9));

    expect(tryParseCalendarDate('2017-1-2')!.formatted, '2017-01-02');
    final CalendarModel model = CalendarModel.parse(<String, dynamic>{
      'range': '2017-01-01',
      'cellSize': 20,
      'left': 0,
      'top': 0,
    });
    expect(model.orient, CalendarOrient.horizontal);
    final CalendarCoord coord = CalendarCoord.layout(
      model: model,
      chartRect: const Rect.fromLTWH(0, 0, 400, 300),
    );
    expect(coord.toPixel('2017-01-01'), const Offset(10, 10));
    expect(coord.monthSpans.single.firstDay.formatted, '2017-01-01');
  });

  test('exports the SP3 assembly + series surface', () {
    // The Widget that draws a chart from a one-line option, and the assembly-layer types it depends on.
    final types = <Type>[
      EChartsChart,
      ChartModel,
      SeriesModel,
      SeriesRegistry,
      ChartBuilder,
      SeriesRenderer,
      SeriesContext,
      UnsupportedSeriesException,
      LineSeriesRenderer,
      BarSeriesRenderer,
      PieSeriesRenderer,
      ScatterSeriesRenderer,
      HeatmapSeriesRenderer,
      CandlestickSeriesRenderer,
      RadarSeriesRenderer,
      GaugeSeriesRenderer,
      FunnelSeriesRenderer,
      BoxplotSeriesRenderer,
      PictorialBarSeriesRenderer,
      SymbolPath,
      VisualMap,
    ];
    expect(types, hasLength(21));
    expect(kSupportedSeriesTypes, contains('line'));
    expect(kSupportedSeriesTypes, contains('pictorialBar'));

    // Shared series helpers: the built-in symbol list and continuous visualMap parsing are both on public entry points.
    expect(kBuiltInSymbols, containsAll(<String>['circle', 'pin', 'none']));
    expect(
      VisualMap.fromOption(<String, dynamic>{
        'min': 0,
        'max': 100,
        'inRange': <String, dynamic>{
          'color': <String>['#e0f3f8', '#4575b4'],
        },
      })?.colorAt(100),
      isNotNull,
    );

    // All fourteen series kinds must be resolvable by the default assembly table.
    final SeriesRegistry registry = ChartBuilder.defaultSeriesRegistry();
    for (final String type in <String>[
      'line',
      'bar',
      'pie',
      'scatter',
      'heatmap',
      'candlestick',
      'radar',
      'gauge',
      'funnel',
      'boxplot',
    ]) {
      expect(registry.resolve(type), isA<SeriesRenderer>(), reason: type);
    }

    // Parsing is still strict: unknown series types throw (only the Widget layer swallows).
    expect(
      () => ChartModel.parse(<String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'treemap'},
        ],
      }),
      throwsA(isA<UnsupportedSeriesException>()),
    );
  });

  test('exports the chart error surface', () {
    // `EChartsChart.errorBuilder` contract: kind enum + error snapshot + builder alias.
    final types = <Type>[
      EChartsChartError,
      EChartsErrorBuilder,
      EChartsErrorKind,
    ];
    expect(types, hasLength(3));
    expect(EChartsErrorKind.values, <EChartsErrorKind>[
      EChartsErrorKind.invalidOption,
      EChartsErrorKind.unsupported,
      EChartsErrorKind.buildFailure,
    ]);

    const error = EChartsChartError(
      kind: EChartsErrorKind.unsupported,
      message: 'chart build failed: multi-grid',
    );
    expect(error.kind, EChartsErrorKind.unsupported);
    expect(error.cause, isNull);
    expect(error.stackTrace, isNull);
    expect(error.toString(), contains('unsupported'));

    Widget builder(BuildContext context, EChartsChartError error) =>
        const SizedBox.shrink();
    final EChartsErrorBuilder asBuilder = builder;
    expect(asBuilder, isA<EChartsErrorBuilder>());
  });

  test('exports scroll legend layout surface', () {
    // ChartBuilder.legendLayout returns LegendLayout; all three types must be referenceable from public
    // entry points, so outside code can read pagination geometry without importing lib/src.
    final types = <Type>[LegendConfig, LegendItem, LegendLayout];
    expect(types, hasLength(3));

    const layout = LegendLayout(
      height: 0,
      items: <LegendItem>[],
      config: LegendConfig(type: 'scroll'),
    );
    expect(layout.pageCount, 1);
    expect(layout.pages, isEmpty);
    expect(layout.pageIndex, 0);
    expect(layout.showPageController, isFalse);
    expect(layout.items, isEmpty);
    // Each pages entry is an index into the **full legend order**; items hold only the current page.
    expect(layout.config.isScroll, isTrue);
    expect(layout.config.pageIconSize, 15);
  });
}

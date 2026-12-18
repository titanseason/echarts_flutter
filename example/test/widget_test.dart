// Option Maps in tests deliberately use mutable literals to simulate JSON decoding results.
// ignore_for_file: prefer_const_literals_to_create_immutables

import 'dart:convert';
import 'dart:io';

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:echarts_flutter_example/app_theme.dart';
import 'package:echarts_flutter_example/case_page.dart';
import 'package:echarts_flutter_example/chart_support.dart';
import 'package:echarts_flutter_example/example_l10n.dart';
import 'package:echarts_flutter_example/interaction_demo_page.dart';
import 'package:echarts_flutter_example/main.dart';
import 'package:echarts_flutter_example/official_auto_cases.dart';
import 'package:echarts_flutter_example/official_catalog.dart';
import 'package:echarts_flutter_example/official_example_page.dart';
import 'package:echarts_flutter_example/series_demo_page.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    appThemeMode.value = ThemeMode.light;
    // Language is process-level state: after any case switches to English it must be reset, otherwise later Chinese assertions fail.
    appLocale.value = const Locale('zh');
    // rootBundle caches loadString's Future: if a case ends before the Future completes,
    // the cached pending Future belongs to a destroyed fake-async zone and later cases hang forever.
    rootBundle.clear();
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  Future<void> pumpCatalog(
    WidgetTester tester, {
    Size size = const Size(600, 900),
  }) async {
    // Default narrow-screen viewport with dpr fixed at 1, so logical size equals physical resolution.
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(const ExampleApp());
    for (var i = 0; i < 400; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find
          .byKey(const ValueKey<String>('category-rail'))
          .evaluate()
          .isNotEmpty) {
        return;
      }
    }
    fail('Official example catalog failed to load');
  }

  Future<void> pumpCase(
    WidgetTester tester,
    ChartCase item,
    Finder ready,
  ) async {
    await tester.pumpWidget(MaterialApp(home: CasePage(chartCase: item)));
    for (var i = 0; i < 100; i++) {
      // Give rootBundle's real async I/O a chance to finish, then pump one frame.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (ready.evaluate().isNotEmpty) return;
    }
    fail('CasePage did not become ready: ${item.id}');
  }

  testWidgets(
      'List page can open “Series demos”; all fifteen demos render charts',
      (WidgetTester tester) async {
    await tester.pumpWidget(const ExampleApp());

    await tester.tap(find.byTooltip('系列示例'));
    await tester.pumpAndSettle();

    expect(find.text('系列示例'), findsOneWidget);
    expect(SeriesDemoPage.demos.length, 15);
    // Each of the fifteen example cards has a chart; ListView only builds the visible area, so assert at least one first.
    expect(find.byType(EChartsChart), findsWidgets);
    expect(tester.takeException(), isNull);

    // Scroll to the bottom to make sure heatmap / candlestick / radar / gauge / funnel can also build without throwing.
    await tester.scrollUntilVisible(
      find.text('漏斗图 · 转化'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('漏斗图 · 转化'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('All six newly added series demo capabilities render charts',
      (WidgetTester tester) async {
    await tester.pumpWidget(const ExampleApp());

    await tester.tap(find.byTooltip('系列示例'));
    await tester.pumpAndSettle();

    const List<String> titles = <String>[
      '箱线图 · 五数概括 + 异常点',
      '象形柱 · 重复图形',
      '主题河流 · 时间单轴',
      '平行坐标 · 三轴两行',
      '和弦图 · 三节点',
      '矩阵坐标系 · 2×2 热力图',
    ];

    // Scroll to each new card in turn: this finds the titles and also ensures widget builds don't throw.
    for (final String title in titles) {
      await tester.scrollUntilVisible(
        find.text(title),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    int countPaths(Element? root) {
      if (root == null) return 0;
      var count = root is PathElement ? 1 : 0;
      for (final Element child in root.children) {
        count += countPaths(child);
      }
      return count;
    }

    // Don't rely only on widget survival: build each option directly; the series layer must draw elements.
    for (final String title in titles) {
      final SeriesDemo demo = SeriesDemoPage.demos
          .firstWhere((SeriesDemo item) => item.title == title);
      final ChartScene scene = ChartScene();
      ChartBuilder(
        model: ChartModel.parse(demo.option),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        optionOverrides: demo.option,
        grid: demo.option['grid'],
      ).buildInto(scene, const Size(360, 260));
      expect(
        countPaths(scene.layerRoot(ChartLayer.series)),
        greaterThan(0),
        reason: '$title did not draw series primitives',
      );
    }
  });

  testWidgets(
      'List page can open “Interaction demos”; all six demos render charts',
      (WidgetTester tester) async {
    await tester.pumpWidget(const ExampleApp());

    await tester.tap(find.byTooltip('交互示例'));
    await tester.pumpAndSettle();

    expect(find.text('交互示例'), findsOneWidget);
    expect(InteractionDemoPage.demos.length, 6);
    expect(find.byType(EChartsChart), findsWidgets);
    expect(tester.takeException(), isNull);

    // Scroll to the SP5 / SP4 cards in turn to make sure they all build without throwing.
    await tester.scrollUntilVisible(
      find.text('legend scroll · 分页图例'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('legend scroll · 分页图例'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.text('visualMap · 热力图值域'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('visualMap · 热力图值域'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Detail page renders a real line chart plus option text',
      (WidgetTester tester) async {
    final ChartCase item =
        kLineCases.firstWhere((ChartCase c) => c.id == 'LINE-01');
    await pumpCase(tester, item, find.byType(EChartsChart));

    expect(find.text('LINE-01 · 基础折线图'), findsOneWidget);
    expect(find.byType(EChartsChart), findsOneWidget);
    expect(find.byType(ChartView), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(find.textContaining(item.officialTitle!), findsWidgets);
    expect(find.byKey(const ValueKey<String>('echarts-shot-LINE-01')),
        findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('option'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('"type": "line"'), findsOneWidget);
    // Option text is covered by the page-level SelectionArea; no nested SelectableText.
    expect(find.byType(SelectableText), findsNothing);
    expect(
      find.ancestor(
        of: find.textContaining('"type": "line"'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
      'Degraded case detail pages show the degradation reason; full cases do not',
      (
    WidgetTester tester,
  ) async {
    final ChartCase degraded =
        kLineCases.firstWhere((ChartCase c) => c.id == 'LINE-11');
    await pumpCase(tester, degraded, find.text('降级说明'));
    expect(find.text('降级支持'), findsOneWidget);
    expect(find.textContaining('验证方式：人工验证'), findsOneWidget);
    expect(
      find.textContaining('pin 的灯泡几何'),
      findsOneWidget,
    );

    final ChartCase full =
        kLineCases.firstWhere((ChartCase c) => c.id == 'LINE-01');
    await pumpCase(tester, full, find.text('完整支持'));
    expect(find.text('降级说明'), findsNothing);
    expect(find.textContaining('验证方式：人工验证'), findsOneWidget);
  });

  testWidgets(
      'Local variants with real gaps: detail stays degraded and shows the reason',
      (
    WidgetTester tester,
  ) async {
    final ChartCase degraded =
        kLineCases.firstWhere((ChartCase c) => c.id == 'LINE-14');
    expect(degraded.isVariant, isTrue);
    expect(displaySupportOf(degraded), CatalogSupport.degraded);
    await pumpCase(tester, degraded, find.text('降级说明'));
    expect(find.text('降级支持'), findsOneWidget);
    expect(find.textContaining('alignTicks'), findsOneWidget);
  });

  testWidgets('Non-line cases also render the Flutter + ECharts comparison',
      (WidgetTester tester) async {
    final ChartCase item =
        kSeriesCases.firstWhere((ChartCase c) => c.id == 'BAR-01');
    await pumpCase(tester, item, find.byType(EChartsChart));

    expect(find.text('BAR-01 · 基础柱状图'), findsOneWidget);
    expect(find.byType(EChartsChart), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('echarts-shot-BAR-01')),
        findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('option'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('"type": "bar"'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Variant cases are marked custom and have no official link',
      (WidgetTester tester) async {
    final ChartCase item =
        kLineCases.firstWhere((ChartCase c) => c.id == 'LINE-02');
    expect(item.isVariant, isTrue);
    expect(item.link, isNull);
    // No real feature gap: no longer downgraded by default for isVariant.
    expect(displaySupportOf(item), CatalogSupport.full);
    await pumpCase(tester, item, find.byType(EChartsChart));

    expect(find.text('完整支持'), findsOneWidget);
    expect(find.text('降级说明'), findsNothing);
    expect(find.textContaining('验证方式：人工验证'), findsOneWidget);
    expect(find.textContaining('无官方对应示例'), findsOneWidget);
    expect(find.textContaining('自定义变体'), findsWidgets);
  });

  testWidgets(
      'Comparison layout: stacked on narrow screens, side by side on wide screens',
      (WidgetTester tester) async {
    Future<void> pumpAt(Size size) async {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ComparisonView(
              key: ValueKey<Size>(size),
              caseId: 'LINE-01',
              option: <String, dynamic>{
                'xAxis': <String, dynamic>{
                  'type': 'category',
                  'data': <String>['a', 'b'],
                },
                'yAxis': <String, dynamic>{'type': 'value'},
                'series': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'line',
                    'data': <num>[1, 2]
                  },
                ],
              },
              unsupportedReason: null,
            ),
          ),
        ),
      ));
      await tester.pump();
    }

    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpAt(const Size(400, 900));
    final Offset mobileFlutter =
        tester.getTopLeft(find.byKey(const ValueKey<String>('flutter-panel')));
    final Offset mobileEcharts =
        tester.getTopLeft(find.byKey(const ValueKey<String>('echarts-panel')));
    expect(mobileEcharts.dy, greaterThan(mobileFlutter.dy));
    expect(mobileEcharts.dx, mobileFlutter.dx);

    await pumpAt(const Size(1000, 800));
    final Offset wideFlutter =
        tester.getTopLeft(find.byKey(const ValueKey<String>('flutter-panel')));
    final Offset wideEcharts =
        tester.getTopLeft(find.byKey(const ValueKey<String>('echarts-panel')));
    expect(wideEcharts.dy, wideFlutter.dy);
    expect(wideEcharts.dx, greaterThan(wideFlutter.dx));
  });

  testWidgets('Cases out of the SP6-A1 scope fall back to a placeholder card',
      (WidgetTester tester) async {
    // LINE-20 has two grids; SP6-A1 only supports a single grid with multiple axes.
    final ChartCase item =
        kLineCases.firstWhere((ChartCase c) => c.id == 'LINE-20');
    await pumpCase(
      tester,
      item,
      find.text('该用例暂不在 SP6-A1 渲染范围内'),
    );

    expect(find.text('该用例暂不在 SP6-A1 渲染范围内'), findsOneWidget);
    expect(find.byType(EChartsChart), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test(
      'Comparison page and ECharts screenshots share the same 800x520 logical size',
      () {
    expect(kComparisonChartWidth, 800);
    expect(kComparisonChartHeight, 520);
  });

  test('Every case has a fixture and screenshots, and its JSON parses', () {
    for (final ChartCase chartCase in kAllCases) {
      final File file = File('assets/options/${chartCase.id}.json');
      expect(file.existsSync(), isTrue,
          reason: 'Missing fixture: ${chartCase.id}');
      final Object? decoded = jsonDecode(file.readAsStringSync());
      expect(decoded, isA<Map<String, Object?>>(), reason: chartCase.id);
      for (final String suffix in <String>['', '_dark']) {
        final File shot = File('assets/echarts/${chartCase.id}$suffix.png');
        expect(shot.existsSync(), isTrue,
            reason: 'Missing ECharts screenshot: ${chartCase.id}$suffix');
        expect(shot.lengthSync(), greaterThan(1000), reason: chartCase.id);
        final List<int> bytes = shot.readAsBytesSync();
        int be32(int offset) =>
            (bytes[offset] << 24) |
            (bytes[offset + 1] << 16) |
            (bytes[offset + 2] << 8) |
            bytes[offset + 3];
        expect(be32(16), 800, reason: '${chartCase.id}$suffix width');
        expect(be32(20), 520, reason: '${chartCase.id}$suffix height');
      }
    }
  });

  test('Every non-line case builds series primitives', () {
    for (final ChartCase chartCase in kSeriesCases) {
      final Map<String, dynamic> option = jsonDecode(
              File('assets/options/${chartCase.id}.json').readAsStringSync())
          as Map<String, dynamic>;
      final ChartScene scene = ChartScene();
      final ChartBuilder builder = ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        optionOverrides: option,
        grid: option['grid'],
      );
      builder.buildInto(scene, const Size(360, 260));
      expect(scene.layerRoot(ChartLayer.series), isNotNull,
          reason: '${chartCase.id} did not draw series');
    }
  });

  test('Only the two fixtures genuinely out of scope are judged unsupported',
      () {
    final Directory dir = Directory('assets/options');
    final List<String> unsupported = <String>[];
    for (final FileSystemEntity entity in dir.listSync()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      final String name = entity.uri.pathSegments.last.replaceAll('.json', '');
      final Map<String, dynamic> option =
          jsonDecode(entity.readAsStringSync()) as Map<String, dynamic>;
      if (chartUnsupportedReason(option) != null) unsupported.add(name);
    }
    unsupported.sort();
    // LINE-13 exceeds the category limit, LINE-20 has two grids; LINE-14's dual Y axes are supported.
    expect(unsupported, <String>['LINE-13', 'LINE-20']);
  });
  test(
      'Cases silently ignoring official fields are explicitly degraded, no longer marked fully supported',
      () {
    const ids = <String>[
      'LINE-11', // markPoint default pin geometry approximated
      'LINE-15', // lineStyle shadow / axisLine.onZero not implemented
      'LINE-17', // minorSplitLine not implemented
      'GAUGE-01', // detail.valueAnimation not implemented
      'FUNNEL-01', // toolbox / border not implemented
      'PIE-01', // emphasis shadow not implemented
    ];
    for (final id in ids) {
      final ChartCase item = kAllCases.firstWhere((ChartCase c) => c.id == id);
      expect(item.supported, isTrue, reason: '$id should still build');
      expect(
        item.catalogSupport,
        CatalogSupport.degraded,
        reason:
            '$id has key official option fields ignored and must be marked degraded',
      );
    }
  });

  test('LINE-19 fully supported; LINE-11 stays degraded due to default styles',
      () {
    final line19 = kAllCases.firstWhere((ChartCase c) => c.id == 'LINE-19');
    expect(line19.supported, isTrue);
    expect(line19.catalogSupport, CatalogSupport.full);
    final line11 = kAllCases.firstWhere((ChartCase c) => c.id == 'LINE-11');
    expect(line11.supported, isTrue);
    expect(
      line11.catalogSupport,
      CatalogSupport.degraded,
      reason:
          'markPoint default pin/50/inside and markLine default dashed + endpoints are not implemented',
    );
  });

  test('Local case groups sum up and IDs are unique', () {
    expect(
      kAllCases,
      hasLength(kLineCases.length + kSeriesCases.length + kAutoCases.length),
    );
    final ids = kAllCases.map((ChartCase c) => c.id).toSet();
    expect(ids.length, kAllCases.length);
  });

  test('Official catalog has 365 entries with complete thumbnails', () {
    final raw = File('assets/official/examples.json').readAsStringSync();
    final examples =
        (jsonDecode(raw) as List<dynamic>).cast<Map<String, dynamic>>();
    expect(examples, hasLength(365));
    expect(examples.first['id'], 'line-simple');
    expect(examples.first['title'], '基础折线图');
    for (final example in examples) {
      expect(
        File('assets/official/thumbs/${example['thumb']}').existsSync(),
        isTrue,
        reason: 'missing thumbnail ${example['thumb']}',
      );
      final option = '${example['id']}.js';
      expect(
        File('assets/official/options/$option').existsSync(),
        isTrue,
        reason: 'missing option source $option',
      );
    }
  });

  testWidgets('Local case page keeps LINE-02, which has no official link',
      (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: LocalCasesPage()));
    expect(find.text('LINE-02 · 多系列折线'), findsOneWidget);
    expect(find.text('自定义变体'), findsWidgets);
  });

  testWidgets('Home page shows all examples in official catalog order',
      (WidgetTester tester) async {
    await pumpCatalog(tester);

    expect(find.text('ECharts 示例'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('category-rail')), findsOneWidget);
    // The default 600px narrow screen has only two columns.
    expect(find.byKey(const ValueKey<String>('catalog-list')), findsNothing);
    expect(find.byKey(const ValueKey<String>('catalog-detail')), findsNothing);
    expect(find.text('ECharts 示例 365 个'), findsOneWidget);
    // The first category in the official site's left rail is the line chart; the first item on the right is 「基础折线图」.
    expect(find.text('折线图'), findsWidgets);
    expect(find.text('基础折线图'), findsOneWidget);
    expect(find.textContaining('官方 40 个'), findsOneWidget);
  });

  testWidgets(
      'Overview shows the global unsupported-capability notes without duplicating the category list',
      (WidgetTester tester) async {
    await pumpCatalog(tester);

    // Only shown below the overview stats; the second column's category list doesn't repeat it.
    expect(find.text(kGlobalSupportNote), findsOneWidget);
    expect(kGlobalSupportNote, contains('通用未支持：toolbox'));
  });

  testWidgets(
      'Wide three-column layout: tapping the list opens details inline in the third column',
      (WidgetTester tester) async {
    await pumpCatalog(tester, size: const Size(800, 900));
    final Finder detail = find.byKey(const ValueKey<String>('catalog-detail'));
    expect(detail, findsOneWidget);
    expect(find.text('从中间列选择一个图表'), findsOneWidget);
    // The second column is capped at 320px; the detail view takes the remaining width.
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('catalog-list'))).width,
      320,
    );

    await tester.tap(find.text('基础折线图').first);
    await tester.pump();

    expect(find.byType(CasePage), findsOneWidget);
    expect(find.text('从中间列选择一个图表'), findsNothing);
    expect(find.text('基础折线图 · line-simple'), findsOneWidget);
    // Detail-page text supports selection / copy: one SelectionArea for the third column's title and one for the embedded CasePage body.
    expect(
      find.descendant(of: detail, matching: find.byType(SelectionArea)),
      findsNWidgets(2),
    );
    expect(
      find.ancestor(
        of: find.text('基础折线图 · line-simple'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    // The embedded CasePage reuses the third column and must not bring its own AppBar.
    expect(
      find.descendant(
        of: find.byType(CasePage),
        matching: find.byType(AppBar),
      ),
      findsNothing,
    );
  });

  testWidgets('Three-column boundary: two columns at 799 / three at 800',
      (WidgetTester tester) async {
    await pumpCatalog(tester, size: const Size(799, 900));
    expect(find.byKey(const ValueKey<String>('catalog-list')), findsNothing);
    expect(find.byKey(const ValueKey<String>('catalog-detail')), findsNothing);
    // 799 - rail 126 - divider 1 = 672。
    expect(tester.getSize(find.byType(ListTile).first).width, 672);
    expect(tester.takeException(), isNull);

    await pumpCatalog(tester, size: const Size(800, 900));
    expect(find.byKey(const ValueKey<String>('catalog-list')), findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('catalog-detail')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('catalog-list'))).width,
      320,
    );
    // 800 - rail 126 - two dividers - list 320 = 352.
    expect(
      tester
          .getSize(find.byKey(const ValueKey<String>('catalog-detail')))
          .width,
      352,
    );
    expect(find.text('从中间列选择一个图表'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Left column fixed at 126: no jump at 800 / 900 / 1024 / 1600', (
    WidgetTester tester,
  ) async {
    await pumpCatalog(tester, size: const Size(800, 900));
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('category-rail'))).width,
      126,
    );
    expect(tester.takeException(), isNull);

    await pumpCatalog(tester, size: const Size(900, 900));
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('category-rail'))).width,
      126,
    );
    // 900 - 126 - two dividers - list 320 = 452.
    expect(
      tester
          .getSize(find.byKey(const ValueKey<String>('catalog-detail')))
          .width,
      452,
    );
    expect(tester.takeException(), isNull);

    await pumpCatalog(tester, size: const Size(1024, 900));
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('category-rail'))).width,
      126,
    );
    // 1024 - 126 - two dividers - list 320 = 576.
    expect(
      tester
          .getSize(find.byKey(const ValueKey<String>('catalog-detail')))
          .width,
      576,
    );
    expect(tester.takeException(), isNull);

    await pumpCatalog(tester, size: const Size(1600, 900));
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('category-rail'))).width,
      126,
    );
    // 1600 - 126 - two dividers - list 320 = 1152.
    expect(
      tester
          .getSize(find.byKey(const ValueKey<String>('catalog-detail')))
          .width,
      1152,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Three-column sizes: 800 / 1600', (WidgetTester tester) async {
    await pumpCatalog(tester, size: const Size(800, 900));
    expect(
      tester
          .getSize(find.byKey(const ValueKey<String>('catalog-detail')))
          .width,
      352,
    );
    expect(tester.takeException(), isNull);

    await pumpCatalog(tester, size: const Size(1600, 900));
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('category-rail'))).width,
      126,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('catalog-list'))).width,
      320,
    );
    // 1600 - 126 - two dividers - list 320 = 1152.
    expect(
      tester
          .getSize(find.byKey(const ValueKey<String>('catalog-detail')))
          .width,
      1152,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Shrinking to a narrow screen drops the three-column selection',
      (WidgetTester tester) async {
    await pumpCatalog(tester, size: const Size(1000, 900));
    await tester.tap(find.text('基础折线图').first);
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('catalog-detail')),
        matching: find.text('基础折线图 · line-simple'),
      ),
      findsOneWidget,
    );

    // Shrink to a narrow screen: the third column disappears and list items no longer show a selected state.
    tester.view.physicalSize = const Size(700, 900);
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('catalog-detail')), findsNothing);
    final Finder tile = find.ancestor(
      of: find.text('基础折线图'),
      matching: find.byType(ListTile),
    );
    expect(tester.widget<ListTile>(tile).selected, isFalse);

    // Tapping on a narrow screen opens the standalone detail page, with the title inside the AppBar.
    await tester.tap(find.text('基础折线图').first);
    await tester.pump();
    final Finder appBarTitle = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('LINE-01 · 基础折线图'),
    );
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (appBarTitle.evaluate().isNotEmpty) break;
    }
    expect(appBarTitle, findsOneWidget);

    // After going back, the screen is wide again: the selection has been cleared and the third column returns to its empty state.
    // After forcing the language to Chinese, the system back button's tooltip is 「返回」, and `tester.pageBack()`
    // only recognizes the English "Back", so pop the route directly here.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(1000, 900);
    await tester.pump();
    expect(find.text('从中间列选择一个图表'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'New dataset case appears in the bar chart catalog marked fully supported',
      (
    WidgetTester tester,
  ) async {
    await pumpCatalog(tester);
    final Finder rail = find.byKey(const ValueKey<String>('category-rail'));
    await tester.tap(
      find.descendant(of: rail, matching: find.text('柱状图')).first,
    );
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('最简单的数据集（dataset）'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    final Finder tile = find.ancestor(
      of: find.text('最简单的数据集（dataset）'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: tile, matching: find.text('完整支持')),
      findsOneWidget,
    );
  });

  testWidgets(
      'Auto-onboarded cases with specific gaps are marked degraded · auto-verified',
      (
    WidgetTester tester,
  ) async {
    await pumpCatalog(tester);
    final Finder rail = find.byKey(const ValueKey<String>('category-rail'));
    await tester.tap(
      find.descendant(of: rail, matching: find.text('柱状图')).first,
    );
    await tester.pump();

    final ChartCase item =
        kAutoCases.firstWhere((ChartCase c) => c.id == 'EX-bar1');
    expect(item.catalogSupport, CatalogSupport.degraded);
    expect(displaySupportOf(item), CatalogSupport.degraded);
    await tester.scrollUntilVisible(
      find.text('某地区蒸发量和降水量'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    final Finder tile = find.ancestor(
      of: find.text('某地区蒸发量和降水量'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: tile, matching: find.text('降级支持 · 自动验证')),
      findsOneWidget,
    );
  });

  testWidgets(
      'Auto-onboarded cases with no known gaps: fully supported in catalog and detail, with support notes kept in detail',
      (
    WidgetTester tester,
  ) async {
    await pumpCatalog(tester);
    await tester.scrollUntilVisible(
      find.text('大数据量面积图'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    final Finder tile = find.ancestor(
      of: find.text('大数据量面积图'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: tile, matching: find.text('完整支持 · 自动验证')),
      findsOneWidget,
    );

    // The detail badge and the catalog share displaySupportOf; the original degradationNote is still shown as-is.
    final ChartCase item =
        kAutoCases.firstWhere((ChartCase c) => c.id == 'EX-area-simple');
    expect(item.catalogSupport, CatalogSupport.degraded);
    expect(item.verification, ChartVerification.auto);
    expect(displaySupportOf(item), CatalogSupport.full);
    await pumpCase(tester, item, find.text('支持度说明'));
    expect(find.text('完整支持'), findsOneWidget);
    expect(find.text(item.degradationNote!), findsOneWidget);
    expect(find.text('降级说明'), findsNothing);
    expect(find.textContaining('验证方式：自动验证'), findsOneWidget);
  });

  testWidgets(
      'gauge valueAnimation is a global capability: fully supported in catalog/detail with notes kept',
      (
    WidgetTester tester,
  ) async {
    final ChartCase item =
        kAutoCases.firstWhere((ChartCase c) => c.id == 'EX-gauge-progress');
    expect(item.catalogSupport, CatalogSupport.degraded);
    expect(item.degradationNote, contains('valueAnimation'));
    expect(displaySupportOf(item), CatalogSupport.full);
    await pumpCase(tester, item, find.text('支持度说明'));
    expect(find.text('完整支持'), findsOneWidget);
    expect(find.text(item.degradationNote!), findsOneWidget);
    expect(find.text('降级说明'), findsNothing);
  });

  testWidgets(
      'Tapping a fully supported example opens the Flutter comparison page',
      (WidgetTester tester) async {
    // Narrow screens (<800px) keep the "tap to open the standalone detail page" navigation; wide screens embed the three columns.
    await pumpCatalog(tester);

    final Finder fullTile = find.ancestor(
      of: find.text('基础折线图'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: fullTile, matching: find.text('完整支持')),
      findsOneWidget,
      reason:
          'Auto-scanned cases must not downgrade manually marked full cases',
    );
    await tester.tap(find.text('基础折线图').first);
    await tester.pump();
    final Finder appBarTitle = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('LINE-01 · 基础折线图'),
    );
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (appBarTitle.evaluate().isNotEmpty) break;
    }
    // Wait for the route transition to finish and the old list page's AppBar to leave.
    // Poll instead of a fixed delay: transition duration varies across Flutter versions.
    for (var i = 0; i < 100; i++) {
      if (find.byType(AppBar).evaluate().length == 1) break;
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(appBarTitle, findsOneWidget);
    // The standalone detail page has exactly one AppBar; the three-column-embedded CasePage must not bring its own AppBar.
    expect(find.byType(CasePage), findsOneWidget);
    expect(find.byType(AppBar), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(CasePage),
        matching: find.byType(AppBar),
      ),
      findsOneWidget,
    );
    // The AppBar title has exactly one SelectionArea, with the title text inside it.
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.text('LINE-01 · 基础折线图'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
  });

  testWidgets('List state matches detail: line gradient / bar dynamic data', (
    WidgetTester tester,
  ) async {
    // Narrow screens (<800px) keep the "tap to open the standalone detail page" navigation; wide screens embed the three columns.
    await pumpCatalog(tester);

    Finder railItem(String label) => find.descendant(
          of: find.byKey(const ValueKey<String>('category-rail')),
          matching: find.text(label),
        );
    Finder panelList() => find.byType(Scrollable).last;

    // Line chart · bump chart: the list marks it 「不支持」, and the detail page only shows the official sample.
    await tester.scrollUntilVisible(
      find.text('折线图的渐变'),
      200,
      scrollable: panelList(),
    );
    await tester.ensureVisible(find.text('折线图的渐变'));
    await tester.pumpAndSettle();
    final Finder bumpTile = find.ancestor(
      of: find.text('折线图的渐变'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: bumpTile, matching: find.text('不支持')),
      findsOneWidget,
    );
    await tester.tap(find.text('折线图的渐变'));
    await tester.pumpAndSettle();
    expect(find.textContaining('只展示官方样例'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();

    // Bar chart · dynamic data: multi-X-axis dataZoom is still beyond the rendering scope; list and detail must agree.
    await tester.tap(railItem('柱状图'));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('动态数据'),
      200,
      scrollable: panelList(),
    );
    final Finder barTile = find.ancestor(
      of: find.text('动态数据'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: barTile, matching: find.text('不支持')),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('动态数据'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('动态数据'));
    await tester.pumpAndSettle();
    expect(find.textContaining('只展示官方样例'), findsOneWidget);
  });

  testWidgets(
      'Car gauge is marked unsupported and shows only the official sample',
      (WidgetTester tester) async {
    await pumpCatalog(tester);

    final Finder rail = find.byKey(const ValueKey<String>('category-rail'));
    // The gauge category sits at the bottom of the rail and ListView.builder hasn't built it yet, so scroll to it first.
    await tester.scrollUntilVisible(
      find.descendant(of: rail, matching: find.text('仪表盘')),
      200,
      scrollable: find.descendant(
        of: rail,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(
      find.descendant(of: rail, matching: find.text('仪表盘')).first,
    );
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('汽车仪表盘'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    final Finder tile = find.ancestor(
      of: find.text('汽车仪表盘'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: tile, matching: find.text('不支持')),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('汽车仪表盘'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('汽车仪表盘'));
    await tester.pumpAndSettle();

    expect(find.textContaining('只展示官方样例'), findsOneWidget);
    expect(find.byType(ComparisonView), findsNothing);
    expect(find.byType(EChartsChart), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Unsupported examples show only the official sample',
      (WidgetTester tester) async {
    // Since SP6-B4, calendar-simple can render; verify with a still-unsupported graph example
    // the "unsupported examples only show the official sample" fallback path.
    const example = OfficialExample(
      id: 'calendar-graph',
      title: '日历关系图',
      category: 'calendar',
      categoryLabel: '日历图',
      thumb: 'calendar-graph.webp',
    );
    // A tall enough viewport so thumbnail loading doesn't push the option source out of ListView's lazy-build range.
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(
      home: OfficialExamplePage(example: example),
    ));
    await tester.pump();
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find.textContaining('graphData').evaluate().isNotEmpty) break;
    }

    expect(find.text('日历关系图'), findsOneWidget);
    expect(find.textContaining('只展示官方样例'), findsOneWidget);
    expect(find.text('option（官方源码）'), findsOneWidget);
    expect(find.textContaining('graphData'), findsOneWidget);
    // One page-level SelectionArea plus one for the AppBar title; the source no longer uses SelectableText.
    expect(find.byType(SelectableText), findsNothing);
    expect(find.byType(SelectionArea), findsNWidgets(2));
    expect(
      find.ancestor(
        of: find.text('日历关系图'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Language button switches between Chinese and English',
      (WidgetTester tester) async {
    await pumpCatalog(tester);

    // Chinese by default: the button shows 「中文」 and titles are Chinese.
    expect(find.byTooltip('Language / 语言'), findsOneWidget);
    expect(find.text('ECharts 示例'), findsOneWidget);
    expect(find.text('中文'), findsOneWidget);

    await tester.tap(find.byTooltip('Language / 语言'));
    await tester.pump();

    expect(find.text('ECharts Examples'), findsOneWidget);
    expect(find.text('EN'), findsOneWidget);
    expect(find.text('ECharts 示例'), findsNothing);

    // Switch back to Chinese and confirm the button works both ways.
    await tester.tap(find.byTooltip('Language / 语言'));
    await tester.pump();
    expect(find.text('ECharts 示例'), findsOneWidget);
    expect(find.text('中文'), findsOneWidget);
  });

  testWidgets(
      'English UI: gallery / category / detail titles all switch to English',
      (WidgetTester tester) async {
    appLocale.value = const Locale('en');
    await pumpCatalog(tester, size: const Size(800, 900));

    // Overview + category rail.
    expect(find.text('ECharts Examples'), findsOneWidget);
    expect(find.text('ECharts examples 365'), findsOneWidget);
    expect(find.text('Line'), findsWidgets);
    expect(find.text('40 official examples'), findsOneWidget);
    expect(find.textContaining('Full support'), findsWidgets);
    expect(find.text('Select a chart from the middle column'), findsOneWidget);
    expect(kGlobalSupportNoteEn, contains('Not supported in general'));
    expect(find.text(kGlobalSupportNoteEn), findsOneWidget);

    // List item titles come from kOfficialTitlesEn.
    await tester.tap(find.text('Basic Line Chart').first);
    await tester.pump();

    // Detail title: official English title · official id.
    expect(find.text('Basic Line Chart · line-simple'), findsOneWidget);
    // The embedded CasePage only shows its summary / metrics after the asset finishes loading asynchronously.
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (find
          .text('7 categories, 1 line series, 7 points')
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
    expect(
      find.text('7 categories, 1 line series, 7 points'),
      findsOneWidget,
    );
    expect(find.text('Priority P0'), findsOneWidget);
    expect(find.text('1 series'), findsOneWidget);
    expect(find.textContaining('Verification: manual'), findsOneWidget);
    expect(find.textContaining('Top-level fields: xAxis'), findsOneWidget);
    expect(find.text('Flutter implementation'), findsOneWidget);
    expect(find.textContaining('ECharts implementation'), findsOneWidget);
  });

  testWidgets('Theme button switches between light and dark',
      (WidgetTester tester) async {
    await pumpCatalog(tester);
    expect(find.byTooltip('主题：日间（点击切换）'), findsOneWidget);

    await tester.tap(find.byTooltip('主题：日间（点击切换）'));
    await tester.pump();
    expect(find.byTooltip('主题：暗黑（点击切换）'), findsOneWidget);

    await tester.tap(find.byTooltip('主题：暗黑（点击切换）'));
    await tester.pump();
    expect(find.byTooltip('主题：日间（点击切换）'), findsOneWidget);
  });
}

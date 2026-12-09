import 'package:echarts_flutter_example/chart_case.dart';
import 'package:echarts_flutter_example/main.dart' show kAllCases;
import 'package:echarts_flutter_example/official_auto_cases.dart';
import 'package:flutter_test/flutter_test.dart';

/// Catalog list rule: degraded cases with no gaps beyond the generic ones are promoted to full; the detail badge and the catalog
/// share `displaySupportOf`, but the original `degradationNote` is still shown.
void main() {
  ChartCase auto(String id) =>
      kAutoCases.firstWhere((ChartCase item) => item.id == id);

  ChartCase synthetic(
    String note, {
    CatalogSupport? support = CatalogSupport.degraded,
    bool supported = true,
    bool isVariant = false,
    ChartVerification verification = ChartVerification.manual,
  }) {
    return ChartCase(
      id: 'T',
      title: 'T',
      priority: 'P2',
      summary: 'T',
      supported: supported,
      isVariant: isVariant,
      verification: verification,
      catalogSupport: support,
      degradationNote: note,
    );
  }

  const List<String> globalOnlyIds = <String>[
    'EX-area-simple',
    'EX-bar-animation-delay',
    'EX-bar-label-rotation',
    'EX-bump-chart',
    'EX-funnel-customize',
    'EX-line-tooltip-touch',
    'EX-gauge-grade',
    'EX-gauge-progress',
    'EX-scatter-aqi-color',
    // Only display callbacks were stripped; nothing else unsupported.
    'EX-bar-polar-real-estate',
    'EX-bar-stack-normalization',
    'EX-bar-waterfall',
    'EX-bar-waterfall2',
    'EX-matrix-correlation-scatter',
    'EX-matrix-covariance',
  ];

  const List<String> concreteGapIds = <String>[
    'EX-bar1',
    'EX-pie-roseType-simple',
    'EX-funnel-mutiple',
    'EX-bar-rich-text',
    'EX-scatter-weight',
  ];

  test('Degraded cases with only global gaps show as fully supported in the catalog', () {
    for (final String id in globalOnlyIds) {
      final ChartCase item = auto(id);
      expect(item.catalogSupport, CatalogSupport.degraded, reason: id);
      expect(item.degradationNote, isNotNull, reason: id);
      expect(isOnlyGlobalDegradation(item), isTrue, reason: id);
      expect(displaySupportOf(item), CatalogSupport.full, reason: id);
      // The detail-page rule must not be rewritten.
      expect(item.catalogSupport, CatalogSupport.degraded, reason: id);
    }
  });

  test('Degraded cases with specific gaps stay degraded', () {
    for (final String id in concreteGapIds) {
      final ChartCase item = auto(id);
      expect(item.catalogSupport, CatalogSupport.degraded, reason: id);
      expect(isOnlyGlobalDegradation(item), isFalse, reason: id);
      expect(displaySupportOf(item), CatalogSupport.degraded, reason: id);
    }
  });

  test('No known gaps: auto verification promotes to full support, manual verification stays degraded', () {
    const String fallback = '自动接入：数据与坐标可构型；未检测到已知未支持项（样式/交互未逐项人工核对）。';
    final ChartCase autoItem =
        synthetic(fallback, verification: ChartVerification.auto);
    expect(autoItem.degradationNote, contains('未检测到已知未支持项'));
    expect(isOnlyGlobalDegradation(autoItem), isFalse);
    expect(displaySupportOf(autoItem), CatalogSupport.full);
    // The detail page still keeps degraded so the fallback wording stays visible.
    expect(autoItem.catalogSupport, CatalogSupport.degraded);

    final ChartCase manualItem = synthetic(fallback);
    expect(displaySupportOf(manualItem), CatalogSupport.degraded);
  });

  test('Local variants are judged by real gaps, no longer degraded by default', () {
    const ChartCase noGap = ChartCase(
      id: 'V-02',
      title: 'V',
      priority: 'P2',
      summary: 'V',
      isVariant: true,
    );
    expect(noGap.catalogSupport, isNull);
    expect(displaySupportOf(noGap), CatalogSupport.full,
        reason: 'isVariant cannot auto-degrade');

    final ChartCase concreteGap = synthetic(
      '本地变体：官方 option 的 alignTicks 未实现。',
      support: null,
      isVariant: true,
    );
    expect(displaySupportOf(concreteGap), CatalogSupport.degraded);

    final ChartCase globalGap = synthetic(
      'toolbox 未实现。',
      support: null,
      isVariant: true,
    );
    expect(displaySupportOf(globalGap), CatalogSupport.full);

    final ChartCase explicitDegraded = synthetic(
      '本地变体：官方 option 的 alignTicks 未实现。',
      isVariant: true,
    );
    expect(displaySupportOf(explicitDegraded), CatalogSupport.degraded);

    final ChartCase fallback = synthetic(
      '自动接入：数据与坐标可构型；未检测到已知未支持项（样式/交互未逐项人工核对）。',
      support: null,
      isVariant: true,
    );
    expect(displaySupportOf(fallback), CatalogSupport.full);
  });

  test('Audit of 26 local variants one by one: no-gap ones are full, LINE-14 degraded, two out of scope', () {
    final List<ChartCase> variants =
        kAllCases.where((ChartCase item) => item.isVariant).toList();
    expect(variants, hasLength(26));

    const Set<String> unsupported = <String>{'LINE-13', 'LINE-20'};
    const Set<String> degraded = <String>{'LINE-14'};
    for (final ChartCase item in variants) {
      final CatalogSupport support = displaySupportOf(item);
      if (unsupported.contains(item.id)) {
        expect(support, CatalogSupport.unsupported, reason: item.id);
        expect(item.supported, isFalse, reason: item.id);
        expect(item.degradationNote, isNotNull, reason: item.id);
      } else if (degraded.contains(item.id)) {
        expect(support, CatalogSupport.degraded, reason: item.id);
        expect(item.catalogSupport, CatalogSupport.degraded, reason: item.id);
        expect(item.degradationNote, contains('alignTicks'), reason: item.id);
      } else {
        expect(support, CatalogSupport.full, reason: item.id);
        expect(item.catalogSupport, isNull, reason: item.id);
      }
    }
  });

  test('verification distinguishes auto onboarding from manual review', () {
    expect(kAutoCases, isNotEmpty);
    for (final ChartCase item in kAutoCases) {
      expect(item.verification, ChartVerification.auto, reason: item.id);
    }
    final Set<String> autoIds =
        kAutoCases.map((ChartCase item) => item.id).toSet();
    for (final ChartCase item in kAllCases) {
      if (autoIds.contains(item.id)) continue;
      expect(item.verification, ChartVerification.manual, reason: item.id);
    }
  });

  test('Specific gaps are not misjudged by global keywords', () {
    const List<String> gaps = <String>[
      'axisPointer.cross 未实现',
      'brush 交互未实现',
      'markPoint/markLine/markArea 按子集渲染',
      '分段 visualMap 点击筛选未实现（图例仅展示，点击不改变图表）',
      'visualMap.inRange.colorLightness 未实现',
      'axisLabel.rich 未实现（富文本/图标按纯文本）',
      'rich 段边框未实现',
      'pie 扇区圆角未实现',
      'funnel label.position:left 未实现（按右侧）',
      'gauge 指针几何未实现',
      'dataZoom 交互未实现',
      '点击/框选交互未复现，仅静态首帧',
    ];
    for (final String gap in gaps) {
      final ChartCase item = synthetic(
        '自动接入：数据与坐标可构型；toolbox 未实现；$gap。',
      );
      expect(isOnlyGlobalDegradation(item), isFalse, reason: gap);
      expect(displaySupportOf(item), CatalogSupport.degraded, reason: gap);
    }
  });

  test('Global capability markers are covered item by item', () {
    const List<String> globals = <String>[
      'toolbox 未实现',
      '3D/GL 示例依赖外部渲染',
      'WebGL 未实现',
      '地图/geo 组件未实现',
      '依赖外部数据的官方示例',
      'gauge detail.valueAnimation 未实现（数值直出）',
      'detail.valueAnimation 未实现（数值直出）',
      'gauge 图片图标未实现',
      '部分系列多 map 未实现',
      'visualMap 多控制器布局未实现精确 box 自动避让（缺省位置可能重叠）',
      'pictorialBar 径向渐变未实现',
      'pictorialBar 图片渐变未实现',
      'markArea 渐变填充未实现',
      'rich width/height 固定段盒未实现',
      'rich 背景图片/对象未实现',
      'token 固定宽高/旋转/背景图未实现',
      '轴标签函数 formatter 未实现',
      'axisLabel 函数 formatter 未实现',
    ];
    for (final String gap in globals) {
      final ChartCase item = synthetic(
        '自动接入：数据与坐标可构型；$gap。',
      );
      expect(isOnlyGlobalDegradation(item), isTrue, reason: gap);
      expect(displaySupportOf(item), CatalogSupport.full, reason: gap);
    }
  });

  test('Auto-onboarding and stripped-callback prefixes are ignored', () {
    expect(
      isOnlyGlobalDegradation(
        synthetic('自动接入：数据与坐标可构型；已剥离仅展示回调：tooltip.formatter。'),
      ),
      isTrue,
    );
    expect(
      isOnlyGlobalDegradation(
        synthetic(
          '自动接入：数据与坐标可构型；toolbox 未实现；'
          '已剥离仅展示回调：series[0].animationDelay、animationDelayUpdate。',
        ),
      ),
      isTrue,
    );
  });

  test('isOnlyGlobalDegradation only applies to explicitly degraded cases', () {
    final ChartCase globalNote = synthetic('自动接入：数据与坐标可构型；toolbox 未实现。');
    expect(isOnlyGlobalDegradation(globalNote), isTrue);

    const ChartCase noNote = ChartCase(
      id: 'T-null',
      title: 'T',
      priority: 'P2',
      summary: 'T',
      catalogSupport: CatalogSupport.degraded,
    );
    expect(isOnlyGlobalDegradation(noNote), isFalse);
    expect(displaySupportOf(noNote), CatalogSupport.degraded);

    final ChartCase alreadyFull = synthetic(
      '自动接入：数据与坐标可构型；toolbox 未实现。',
      support: CatalogSupport.full,
    );
    expect(isOnlyGlobalDegradation(alreadyFull), isFalse);
    expect(displaySupportOf(alreadyFull), CatalogSupport.full);

    final ChartCase unsupported = synthetic(
      '自动接入：数据与坐标可构型；toolbox 未实现。',
      support: CatalogSupport.unsupported,
      supported: false,
    );
    expect(isOnlyGlobalDegradation(unsupported), isFalse);
    expect(displaySupportOf(unsupported), CatalogSupport.unsupported);

    final ChartCase inferredDegraded = synthetic(
      '自动接入：数据与坐标可构型；toolbox 未实现。',
      support: null,
      isVariant: true,
    );
    expect(isOnlyGlobalDegradation(inferredDegraded), isFalse);
    // Without an explicit label, infer from the note: only generic gaps left → full.
    expect(displaySupportOf(inferredDegraded), CatalogSupport.full);
  });

  test('Explicit full is still re-checked as “no specific gaps besides global capabilities”', () {
    final ChartCase concrete = synthetic(
      'toolbox 未实现；axisPointer.cross 未实现。',
      support: CatalogSupport.full,
    );
    expect(displaySupportOf(concrete), CatalogSupport.degraded);

    final ChartCase globalOnly = synthetic(
      'toolbox 未实现；gauge detail.valueAnimation 未实现（数值直出）。',
      support: CatalogSupport.full,
    );
    expect(displaySupportOf(globalOnly), CatalogSupport.full);
  });

  test('Global unsupported copy and judgments live in chart_case.dart', () {
    expect(kGlobalSupportNote, contains('通用未支持：toolbox'));
    expect(kGlobalSupportNote, contains('markArea 渐变填充'));
    expect(kGlobalSupportNote, contains('visualMap 部分系列多 map'));
    expect(kGlobalSupportNote, contains('精确 box 布局'));
    expect(kGlobalSupportNote, isNot(contains('visualMap 多控制器')));
    expect(kGlobalSupportNote, contains('formatter 仅支持字符串模板'));
    expect(kGlobalSupportNote, contains('函数回调不支持'));
  });
}

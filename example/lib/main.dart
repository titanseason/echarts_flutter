import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_theme.dart';
import 'chart_case.dart';

export 'chart_case.dart';
import 'case_page.dart';
import 'example_l10n.dart';
import 'interaction_demo_page.dart';
import 'official_auto_cases.dart';
import 'official_catalog.dart';
import 'official_example_page.dart';
import 'series_demo_page.dart';
import 'sp1_perf_probe_page.dart';

/// When built with `--dart-define=SP1_PROBE=true`, the app starts directly on the SP1 probe page
/// (runs the same SP1 scenario on a real device without `flutter drive`; see sp1_perf_probe.dart).
/// Normal builds are unaffected and still open the case list page.
const bool kSp1Probe = bool.fromEnvironment('SP1_PROBE');

/// Metadata for one line-chart test case.
///
const List<ChartCase> kLineCases = <ChartCase>[
  ChartCase(
    id: 'LINE-01',
    title: '基础折线图',
    titleEn: 'Basic Line Chart',
    priority: 'P0',
    officialTitle: '基础折线图',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-simple',
    summary: '7 个类目、1 条折线、7 个拐点',
    summaryEn: '7 categories, 1 line series, 7 points',
  ),
  ChartCase(
    id: 'LINE-02',
    title: '多系列折线',
    titleEn: 'Multiple Line Series',
    priority: 'P0',
    isVariant: true,
    summary: '3 条独立折线，共享类目坐标，互不堆叠',
    summaryEn: '3 independent lines sharing category coordinates, not stacked',
  ),
  ChartCase(
    id: 'LINE-03',
    title: '基础平滑折线图',
    titleEn: 'Basic Smooth Line Chart',
    priority: 'P0',
    officialTitle: '基础平滑折线图',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-smooth',
    summary: 'smooth 插值曲线经过全部拐点且不过冲',
    summaryEn:
        'smooth interpolation curve passes through every point without overshoot',
  ),
  ChartCase(
    id: 'LINE-04',
    title: '阶梯折线图',
    titleEn: 'Step Line Chart',
    priority: 'P0',
    officialTitle: '阶梯折线图',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-step',
    summary: 'step start / middle / end 三种台阶形态',
    summaryEn: 'step start / middle / end step shapes',
  ),
  ChartCase(
    id: 'LINE-05',
    title: '基础面积图',
    titleEn: 'Basic Area Chart',
    priority: 'P0',
    officialTitle: '基础面积图',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=area-basic',
    summary: '面积填充闭合到 y 轴基线',
    summaryEn: 'Area fill closes down to the y-axis baseline',
  ),
  ChartCase(
    id: 'LINE-06',
    title: '堆叠折线图',
    titleEn: 'Stacked Line Chart',
    priority: 'P0',
    officialTitle: '堆叠折线图',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-stack',
    summary: '5 个系列累加堆叠；6.1 legend 默认在底部，官方原示例 grid.bottom 3% 会重叠',
    summaryEn:
        '5 series stacked cumulatively; in 6.1 the legend defaults to the bottom, so the official example\'s grid.bottom of 3% overlaps it',
  ),
  ChartCase(
    id: 'LINE-08',
    title: '空值断点',
    titleEn: 'Null Breaks',
    priority: 'P0',
    isVariant: true,
    summary: "'-' 与 null 都在数据处断开折线",
    summaryEn: '\'-\' and null both break the line at the data point',
  ),
  ChartCase(
    id: 'LINE-07',
    title: '渐变堆叠面积图',
    titleEn: 'Gradient Stacked Area Chart',
    priority: 'P1',
    officialTitle: '渐变堆叠面积图',
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=area-stack-gradient',
    summary: '5 层堆叠面积 + 纵向渐变 + 无描边',
    summaryEn: '5 stacked area layers + vertical gradient + no stroke',
  ),
  ChartCase(
    id: 'LINE-09',
    title: 'connectNulls',
    titleEn: 'connectNulls',
    priority: 'P1',
    isVariant: true,
    summary: '空值默认断开，connectNulls 后连成一段',
    summaryEn:
        'Nulls break the line by default; connectNulls joins them into one segment',
  ),
  ChartCase(
    id: 'LINE-10',
    title: '自定义折线图样式',
    titleEn: 'Custom Line Style',
    priority: 'P1',
    officialTitle: '自定义折线图样式',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-style',
    summary: '三角形符号、虚线、符号描边与填充色',
    summaryEn: 'Triangle symbols, dashed line, symbol stroke and fill colors',
  ),
  ChartCase(
    id: 'LINE-11',
    degradationNote:
        'markPoint 缺省 pin 的灯泡几何为近似实现（比 ECharts 略窄）；缺省 50px、标签 inside、markLine 虚线 + 圆/箭头端点已对齐。',
    degradationNoteEn:
        'The default markPoint pin bulb geometry is an approximation (slightly narrower than ECharts); the default 50px size, inside label, dashed markLine and circle/arrow endpoints are aligned.',
    catalogSupport: CatalogSupport.degraded,
    title: '未来一周气温变化',
    titleEn: 'Temperature Changes in the Coming Week',
    priority: 'P1',
    officialTitle: '未来一周气温变化',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-marker',
    summary: 'markPoint max/min 与 markLine average/max',
    summaryEn: 'markPoint max/min and markLine average/max',
  ),
  ChartCase(
    id: 'LINE-13',
    title: '大数据 10 万点',
    titleEn: '100k Data Points',
    priority: 'P1',
    isVariant: true,
    supported: false,
    catalogSupport: CatalogSupport.unsupported,
    degradationNote:
        '10 万类目超出轴模型上限（10000），当前渲染子集无法构型；`sampling: lttb` 抽稀已接线，但需值 / 时间轴才能进入绘制；性能门槛见 `benchmark/`。',
    degradationNoteEn:
        '100k categories exceed the axis model limit (10000), so the current rendering subset cannot build it; `sampling: lttb` downsampling is wired up but needs a value / time axis to reach painting; see `benchmark/` for the performance gate.',
    summary: '10 万点无符号渲染 + lttb 抽稀 + 性能门槛',
    summaryEn:
        '100k points rendered without symbols + lttb downsampling + performance gate',
  ),
  ChartCase(
    id: 'LINE-14',
    degradationNote:
        '本地变体：数据/样式与官方 multiple-y-axis 不同；官方 option 的 alignTicks、axisLine.lineStyle 颜色、axisTick.alignWithLabel 未实现（axisLabel 字符串模板已支持）。',
    degradationNoteEn:
        'Local variant: data/style differ from the official multiple-y-axis example; alignTicks, axisLine.lineStyle colors and axisTick.alignWithLabel from the official option are not implemented (axisLabel string templates are supported).',
    catalogSupport: CatalogSupport.degraded,
    title: '多 Y 轴示例',
    titleEn: 'Multiple Y Axes',
    priority: 'P1',
    officialTitle: '多 Y 轴示例',
    isVariant: true,
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=multiple-y-axis',
    summary: '左右两轴独立刻度，两条线各按自己的轴映射',
    summaryEn:
        'Independent scales on the left and right axes; each line maps to its own axis',
  ),
  ChartCase(
    id: 'LINE-15',
    degradationNote:
        'lineStyle.shadowColor/shadowBlur/shadowOffsetY 未实现；axisLabel 字符串模板已支持。',
    degradationNoteEn:
        'lineStyle.shadowColor/shadowBlur/shadowOffsetY are not implemented; axisLabel string templates are supported.',
    catalogSupport: CatalogSupport.degraded,
    title: '垂直折线图（Y轴为类目轴）',
    titleEn: 'Vertical Line Chart (Category Y Axis)',
    priority: 'P1',
    officialTitle: '垂直折线图（Y轴为类目轴）',
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=line-y-category',
    summary: '类目轴在 y 方向，数值轴在 x 方向',
    summaryEn: 'Category axis on y, value axis on x',
  ),
  ChartCase(
    id: 'LINE-16',
    title: '时间轴折线图',
    titleEn: 'Time Axis Line Chart',
    priority: 'P1',
    officialTitle: '时间轴折线图',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=area-time-axis',
    summary: 'time 轴按时间比例分布 + inside/slider 缩放',
    summaryEn:
        'time axis distributes points by time proportion + inside/slider zoom',
  ),
  ChartCase(
    id: 'LINE-17',
    degradationNote: 'yAxis.minorSplitLine 未实现；主网格与对数刻度已支持。',
    degradationNoteEn:
        'yAxis.minorSplitLine is not implemented; the main grid and log ticks are supported.',
    catalogSupport: CatalogSupport.degraded,
    title: '对数轴示例',
    titleEn: 'Logarithmic Axis',
    priority: 'P1',
    officialTitle: '对数轴示例',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-log',
    summary: '等比数据在 log 轴上呈直线，含次级网格线',
    summaryEn:
        'Geometric data forms a straight line on the log axis, with minor grid lines',
  ),
  ChartCase(
    id: 'LINE-18',
    title: 'dataZoom 滑块',
    titleEn: 'dataZoom Slider',
    priority: 'P1',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-race',
    summary: '60 个类目按 25%~55% 区间初始显示并可拖动',
    summaryEn:
        '60 categories initially shown over the 25%-55% window and draggable',
  ),
  ChartCase(
    id: 'LINE-12',
    title: '折线图的标记线',
    titleEn: 'Line Chart Mark Lines',
    priority: 'P2',
    officialTitle: '折线图的标记线',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-markline',
    summary: 'markLine 标签 start / middle / end 定位',
    summaryEn: 'markLine label placement at start / middle / end',
  ),
  ChartCase(
    id: 'LINE-19',
    catalogSupport: CatalogSupport.full,
    title: '一天用电量分布',
    titleEn: 'Daily Electricity Distribution',
    priority: 'P2',
    officialTitle: '一天用电量分布',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-sections',
    summary: 'visualMap pieces 按区间换色 + 高峰底色区域',
    summaryEn:
        'visualMap pieces recolor by range + peak-period background area',
  ),
  ChartCase(
    id: 'LINE-20',
    title: '折线图的渐变',
    titleEn: 'Line Chart Gradient',
    priority: 'P2',
    officialTitle: '折线图的渐变',
    isVariant: true,
    supported: false,
    catalogSupport: CatalogSupport.unsupported,
    degradationNote:
        '两个上下排列的 grid（gridIndex 1）超出 SP6-A1 单 grid 多轴范围；渐变 visualMap 本身已支持。',
    degradationNoteEn:
        'Two vertically stacked grids (gridIndex 1) are outside the SP6-A1 single-grid multi-axis scope; the gradient visualMap itself is supported.',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-gradient',
    summary: '上下两个 grid，分别按 y 值与 x 索引渐变',
    summaryEn:
        'Two stacked grids, gradient by y value and by x index respectively',
  ),
  ChartCase(
    id: 'LINE-21',
    title: '双数值轴折线图',
    titleEn: 'Dual Value Axis Line Chart',
    priority: 'P2',
    officialTitle: '双数值轴折线图',
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=line-in-cartesian-coordinate-system',
    summary: '数据为 [x, y] 对，按数值坐标定位',
    summaryEn: 'Data are [x, y] pairs positioned by value coordinates',
  ),
  ChartCase(
    id: "POLAR-01",
    title: "极坐标双数值轴",
    titleEn: 'Polar Dual Value Axes',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "极坐标 tooltip 不绘制 axisPointer（官方 axisPointer.type=cross），仅显示 tooltip 内容。",
    degradationNoteEn:
        'The polar tooltip does not draw the axisPointer (official axisPointer.type=cross); only the tooltip content is shown.',
    officialTitle: "极坐标双数值轴",
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-polar',
    summary: "[radius, angle] 折线 + 极坐标双数值轴",
    summaryEn: '[radius, angle] line + polar dual value axes',
  ),
  ChartCase(
    id: "POLAR-02",
    title: "极坐标双数值轴",
    titleEn: 'Polar Dual Value Axes',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "极坐标 tooltip 不绘制 axisPointer（官方 axisPointer.type=cross），仅显示 tooltip 内容。",
    degradationNoteEn:
        'The polar tooltip does not draw the axisPointer (official axisPointer.type=cross); only the tooltip content is shown.',
    officialTitle: "极坐标双数值轴",
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=line-polar2',
    summary: "极坐标双数值轴 + 360 点折线",
    summaryEn: 'Polar dual value axes + 360-point line',
  ),
  ChartCase(
    id: "MULTIAXIS-01",
    title: "多 X 轴",
    titleEn: 'Multiple X Axes',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "官方 axisPointer.label.formatter 回调已移除；axisTick.alignWithLabel / axisLine.onZero 未实现。",
    degradationNoteEn:
        'The official axisPointer.label.formatter callback has been removed; axisTick.alignWithLabel / axisLine.onZero are not implemented.',
    officialTitle: "多 X 轴",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=multiple-x-axis',
    summary: "上下双 X 轴独立绑定",
    summaryEn: 'Two independent X axes, top and bottom',
  ),
];

/// Base cases for non-line series: one per implemented series, linked to the official ECharts examples.
const List<ChartCase> kSeriesCases = <ChartCase>[
  ChartCase(
    id: 'BAR-01',
    title: '基础柱状图',
    titleEn: 'Basic Bar Chart',
    priority: 'P0',
    officialTitle: '基础柱状图',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=bar-simple',
    summary: '7 个类目、1 个系列，官方基础柱状图',
    summaryEn: '7 categories, 1 series, the official basic bar chart',
  ),
  ChartCase(
    id: 'PIE-01',
    title: '某站点用户访问来源',
    titleEn: 'User Visit Sources of a Site',
    priority: 'P0',
    catalogSupport: CatalogSupport.degraded,
    degradationNote: 'emphasis.itemStyle.shadow* 未实现；扇区、标签与图例已支持。',
    degradationNoteEn:
        'emphasis.itemStyle.shadow* is not implemented; sectors, labels and legend are supported.',
    officialTitle: '某站点用户访问来源',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=pie-simple',
    summary: '五个扇区按值分配角度，标签沿引导线放在外侧',
    summaryEn: 'Five sectors sized by value, labels outside along leader lines',
  ),
  ChartCase(
    id: 'SCATTER-01',
    title: '基础散点图',
    titleEn: 'Basic Scatter Chart',
    priority: 'P0',
    officialTitle: '基础散点图',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=scatter-simple',
    summary: '双数值轴，数据为 [x, y] 对，按数值坐标定位',
    summaryEn:
        'Dual value axes; data are [x, y] pairs positioned by value coordinates',
  ),
  ChartCase(
    id: 'HEATMAP-01',
    title: '笛卡尔坐标系上的热力图',
    titleEn: 'Heatmap on Cartesian Coordinates',
    priority: 'P0',
    officialTitle: '笛卡尔坐标系上的热力图',
    isVariant: true,
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=heatmap-cartesian',
    summary: '双类目轴 + [x, y, value]，颜色由连续 visualMap 映射',
    summaryEn:
        'Dual category axes + [x, y, value]; colors mapped by a continuous visualMap',
  ),
  ChartCase(
    id: 'CANDLE-01',
    title: '基础 K 线图',
    titleEn: 'Basic Candlestick Chart',
    priority: 'P0',
    officialTitle: '基础 K 线图',
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=candlestick-simple',
    summary: '数据项为 [open, close, low, high]，涨跌配色与影线',
    summaryEn:
        'Data items are [open, close, low, high], with up/down colors and wicks',
  ),
  ChartCase(
    id: 'RADAR-01',
    title: '基础雷达图',
    titleEn: 'Basic Radar Chart',
    priority: 'P0',
    officialTitle: '基础雷达图',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=radar',
    summary: '六个指标，两个数据多边形叠加，areaStyle 填充',
    summaryEn: 'Six indicators, two data polygons overlaid, areaStyle fill',
  ),
  ChartCase(
    id: 'GAUGE-01',
    degradationNote:
        'detail.valueAnimation 未实现（数值直出）；splitNumber / 指针几何 / anchor / progress 弧与刻度已支持。',
    degradationNoteEn:
        'detail.valueAnimation is not implemented (the value is shown directly); splitNumber / pointer geometry / anchor / progress arc and ticks are supported.',
    catalogSupport: CatalogSupport.degraded,
    title: '带标签数字动画的基础仪表盘',
    titleEn: 'Basic Gauge with Animated Label Numbers',
    priority: 'P0',
    officialTitle: '带标签数字动画的基础仪表盘',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=gauge-simple',
    summary: '225° → -45° 弧带，指针按 value 在 [min, max] 上映射',
    summaryEn: '225° → -45° arc band; the pointer maps value onto [min, max]',
  ),
  ChartCase(
    id: 'FUNNEL-01',
    degradationNote: 'toolbox 未实现；漏斗标签/引导线/层宽已支持，itemStyle 边框仅部分支持。',
    degradationNoteEn:
        'toolbox is not implemented; funnel labels/leader lines/layer widths are supported, itemStyle borders only partially.',
    catalogSupport: CatalogSupport.degraded,
    title: '漏斗图',
    titleEn: 'Funnel Chart',
    priority: 'P0',
    officialTitle: '漏斗图',
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=funnel',
    summary: '按值降序，层宽线性映射到 minSize / maxSize',
    summaryEn:
        'Sorted descending by value; layer widths map linearly to minSize / maxSize',
  ),
  ChartCase(
    id: 'BAR-02',
    title: '堆叠柱状图',
    titleEn: 'Stacked Bar Chart',
    priority: 'P1',
    officialTitle: '堆叠柱状图',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=bar-stack',
    summary: '三个系列共享 stack，柱高按 dataIndex 累加',
    summaryEn:
        'Three series share a stack; bar heights accumulate by dataIndex',
  ),
  ChartCase(
    id: 'BAR-03',
    title: '世界人口总量 - 条形图',
    titleEn: 'World Population - Bar Chart',
    priority: 'P1',
    officialTitle: '世界人口总量 - 条形图',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=bar-y-category',
    summary: '类目轴在 y 方向，数值轴在 x 方向',
    summaryEn: 'Category axis on y, value axis on x',
  ),
  ChartCase(
    id: 'PIE-02',
    title: '环形图',
    titleEn: 'Doughnut Chart',
    priority: 'P1',
    officialTitle: '环形图',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=pie-doughnut',
    summary: '内外半径形成中空，标签显示名称与百分比',
    summaryEn:
        'Inner and outer radii form a hollow center; labels show name and percentage',
  ),
  ChartCase(
    id: 'PIE-03',
    title: '南丁格尔玫瑰图',
    titleEn: 'Nightingale Rose Chart',
    priority: 'P1',
    officialTitle: '南丁格尔玫瑰图',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=pie-roseType',
    summary: 'roseType=radius，半径随数值变化',
    summaryEn: 'roseType=radius; radius varies with value',
  ),
  ChartCase(
    id: 'SCATTER-02',
    title: '自定义 symbol',
    titleEn: 'Custom Symbol',
    priority: 'P1',
    officialTitle: '基础散点图',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=scatter-simple',
    summary: '三角形 symbol + [w,h] 尺寸 + 系列颜色',
    summaryEn: 'Triangle symbol + [w,h] size + series color',
  ),
  ChartCase(
    id: 'SCATTER-03',
    title: '类目轴散点',
    titleEn: 'Category Axis Scatter',
    priority: 'P1',
    officialTitle: '基础散点图',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=scatter-simple',
    summary: 'x 轴为类目，标量数据按索引定位',
    summaryEn: 'x axis is categorical; scalar data positioned by index',
  ),
  ChartCase(
    id: 'HEATMAP-02',
    title: '热力图 + 可调值域',
    titleEn: 'Heatmap + Adjustable Value Range',
    priority: 'P1',
    officialTitle: '笛卡尔坐标系上的热力图',
    isVariant: true,
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=heatmap-cartesian',
    summary: 'calculable visualMap：拖动手柄收窄 0..40 值域',
    summaryEn:
        'calculable visualMap: drag the handles to narrow the 0..40 range',
  ),
  ChartCase(
    id: 'HEATMAP-03',
    title: '收窄 visualMap 值域',
    titleEn: 'Narrowed visualMap Range',
    priority: 'P1',
    officialTitle: '笛卡尔坐标系上的热力图',
    isVariant: true,
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=heatmap-cartesian',
    summary: 'min=20 / max=80，范围外的值夹到端点色',
    summaryEn:
        'min=20 / max=80; values outside the range clamp to the endpoint colors',
  ),
  ChartCase(
    id: 'CANDLE-02',
    title: '自定义涨跌配色',
    titleEn: 'Custom Up/Down Colors',
    priority: 'P1',
    officialTitle: '基础 K 线图',
    isVariant: true,
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=candlestick-simple',
    summary: 'itemStyle.color / color0 覆盖默认红绿',
    summaryEn: 'itemStyle.color / color0 override the default red/green',
  ),
  ChartCase(
    id: 'CANDLE-03',
    title: '无边框 K 线',
    titleEn: 'Borderless Candlesticks',
    priority: 'P1',
    officialTitle: '基础 K 线图',
    isVariant: true,
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=candlestick-simple',
    summary: 'borderWidth=0，实体只填充；barWidth 70%',
    summaryEn: 'borderWidth=0, bodies are fill-only; barWidth 70%',
  ),
  ChartCase(
    id: 'RADAR-02',
    title: '自定义起始角 / 方向',
    titleEn: 'Custom Start Angle / Direction',
    priority: 'P1',
    officialTitle: '自定义雷达图',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=radar-custom',
    summary: 'startAngle=0、clockwise=true，单系列面积',
    summaryEn: 'startAngle=0, clockwise=true, single-series area',
  ),
  ChartCase(
    id: 'RADAR-03',
    title: '不同指标上限',
    titleEn: 'Different Indicator Maximums',
    priority: 'P1',
    officialTitle: '基础雷达图',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=radar',
    summary: '每个 indicator 独立 max，两系列对比',
    summaryEn: 'Each indicator has its own max; two series compared',
  ),
  ChartCase(
    id: 'GAUGE-02',
    title: '多指针仪表盘',
    titleEn: 'Multi-Pointer Gauge',
    priority: 'P1',
    officialTitle: '速度仪表盘',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=gauge-speed',
    summary: '两个数据项各一个指针，各自配置文本偏移',
    summaryEn: 'Two data items, one pointer each, with their own text offsets',
  ),
  ChartCase(
    id: 'GAUGE-03',
    title: '自定义角度与分段',
    titleEn: 'Custom Angles and Segments',
    priority: 'P1',
    officialTitle: '带标签数字动画的基础仪表盘',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=gauge-simple',
    summary: '180° → 0°，splitNumber=4，分段弧带',
    summaryEn: '180° → 0°, splitNumber=4, segmented arc band',
  ),
  ChartCase(
    id: 'FUNNEL-02',
    title: '升序漏斗',
    titleEn: 'Ascending Funnel',
    priority: 'P1',
    officialTitle: '漏斗图',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=funnel',
    summary: 'sort=ascending，层宽由小到大排列',
    summaryEn: 'sort=ascending; layer widths grow from small to large',
  ),
  ChartCase(
    id: 'FUNNEL-03',
    title: '左对齐漏斗',
    titleEn: 'Left-Aligned Funnel',
    priority: 'P1',
    officialTitle: '漏斗图(对比)',
    isVariant: true,
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=funnel-align',
    summary: 'funnelAlign=left，自定义 minSize / maxSize',
    summaryEn: 'funnelAlign=left, custom minSize / maxSize',
  ),
  ChartCase(
    id: "DATASET-01",
    title: "最简单的数据集（dataset）",
    titleEn: 'Simplest Dataset',
    priority: 'P1',
    officialTitle: "最简单的数据集（dataset）",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=dataset-simple0',
    summary: "dataset source 三列自动映射为 3 条柱系列",
    summaryEn: 'Three dataset source columns auto-map to 3 bar series',
  ),
  ChartCase(
    id: "DATASET-02",
    title: "对象数组的输入格式",
    titleEn: 'Object Array Input Format',
    priority: 'P1',
    officialTitle: "对象数组的输入格式",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=dataset-simple1',
    summary: "对象数组 source + dimensions，3 条柱系列",
    summaryEn: 'Object-array source + dimensions, 3 bar series',
  ),
  ChartCase(
    id: "DATASET-03",
    title: "默认 encode 设置",
    titleEn: 'Default Encode Settings',
    priority: 'P1',
    officialTitle: "默认 encode 设置",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=dataset-default',
    summary: "4 个饼图按 dataset 列自动 encode",
    summaryEn: '4 pie charts auto-encoded by dataset column',
  ),
  ChartCase(
    id: "POLAR-03",
    title: "极坐标系下的堆叠柱状图",
    titleEn: 'Stacked Bar in Polar Coordinates',
    priority: 'P1',
    officialTitle: "极坐标系下的堆叠柱状图",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=bar-polar-stack',
    summary: "极坐标周向堆叠柱",
    summaryEn: 'Tangential stacking in polar coordinates',
  ),
  ChartCase(
    id: "POLAR-04",
    title: "极坐标系下的堆叠柱状图",
    titleEn: 'Stacked Bar in Polar Coordinates',
    priority: 'P1',
    officialTitle: "极坐标系下的堆叠柱状图",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=bar-polar-stack-radial',
    summary: "极坐标径向堆叠柱",
    summaryEn: 'Radial stacking in polar coordinates',
  ),
  ChartCase(
    id: "POLAR-05",
    title: "圆角环形图",
    titleEn: 'Round-Cap Ring Chart',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote: "roundCap 未实现，当前画直角扇区。",
    degradationNoteEn:
        'roundCap is not implemented; square sectors are drawn instead.',
    officialTitle: "圆角环形图",
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=polar-roundCap',
    summary: "极坐标柱 + roundCap 对比",
    summaryEn: 'Polar bars + roundCap comparison',
  ),
  ChartCase(
    id: "POLAR-06",
    title: "极坐标柱状图标签",
    titleEn: 'Polar Bar Labels',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote: "极坐标轴样式选项按主题缺省绘制；柱标签颜色与 middle 自动旋转已对齐。",
    degradationNoteEn:
        'Polar axis style options are drawn with theme defaults; bar label colors and middle auto-rotation are aligned.',
    officialTitle: "极坐标柱状图标签",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=bar-polar-label-radial',
    summary: "极坐标径向柱标签",
    summaryEn: 'Radial polar bar labels',
  ),
  ChartCase(
    id: "POLAR-07",
    title: "极坐标柱状图标签",
    titleEn: 'Polar Bar Labels',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote: "极坐标轴样式选项按主题缺省绘制；柱标签颜色与 middle 自动旋转已对齐。",
    degradationNoteEn:
        'Polar axis style options are drawn with theme defaults; bar label colors and middle auto-rotation are aligned.',
    officialTitle: "极坐标柱状图标签",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=bar-polar-label-tangential',
    summary: "极坐标周向柱标签",
    summaryEn: 'Tangential polar bar labels',
  ),
  ChartCase(
    id: "POLAR-08",
    title: "GitHub 打卡气泡图（极坐标）",
    titleEn: 'GitHub Punch Card (Polar)',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "symbolSize 回调与 tooltip 函数 formatter 未实现，按缺省尺寸/文本降级；radiusAxis.axisLabel 样式未实现。",
    degradationNoteEn:
        'The symbolSize callback and tooltip function formatter are not implemented, degrading to default size/text; radiusAxis.axisLabel styles are not implemented.',
    officialTitle: "GitHub 打卡气泡图（极坐标）",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=scatter-polar-punchCard',
    summary: "极坐标双类目轴打卡气泡",
    summaryEn: 'Punch-card bubbles on polar dual category axes',
  ),
  ChartCase(
    id: "CALENDAR-01",
    title: "农历日历图",
    titleEn: 'Lunar Calendar Chart',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote: "农历/节气标签依赖函数 formatter，当前只画热力格，不画农历文字；日历热力映射已支持。",
    degradationNoteEn:
        'Lunar date / solar term labels depend on a function formatter; only the heatmap cells are drawn, without lunar text; calendar heat mapping is supported.',
    officialTitle: "农历日历图",
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=calendar-lunar',
    summary: "日历热力图 + 农历/节气标签",
    summaryEn: 'Calendar heatmap + lunar date / solar term labels',
  ),
  ChartCase(
    id: "MIX-01",
    title: "折柱混合",
    titleEn: 'Line-Bar Mix',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "toolbox（dataView / magicType / restore / saveAsImage）未实现；series tooltip.valueFormatter 回调已移除，tooltip 数值按缺省格式。",
    degradationNoteEn:
        'toolbox (dataView / magicType / restore / saveAsImage) is not implemented; the series tooltip.valueFormatter callback has been removed, so tooltip values use the default format.',
    officialTitle: "折柱混合",
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=mix-line-bar',
    summary: "柱 + 折线双 Y 轴组合",
    summaryEn: 'Bar + line on dual Y axes',
  ),
  // Boxplot: the official option uses `dataset.transform: boxplot`, which this subset does
  // not support, so the fixture provides precomputed five-number summaries and outliers directly.
  ChartCase(
    id: "BOXPLOT-01",
    title: "基础盒须图（纵向）",
    titleEn: 'Basic Boxplot (Vertical)',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote: "官方示例使用 dataset.transform: boxplot；本地 fixture 预计算五数概括与异常点",
    degradationNoteEn:
        'The official example uses dataset.transform: boxplot; the local fixture precomputes the five-number summary and outliers',
    officialTitle: "基础盒须图",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=boxplot-light-velocity',
    summary: "类目 x + 数值 y，箱体 / 中位线 / 须 + 异常点散点叠加",
    summaryEn:
        'Category x + value y; box / median line / whiskers + outlier scatter overlay',
  ),
  ChartCase(
    id: "BOXPLOT-02",
    title: "基础盒须图（横向）",
    titleEn: 'Basic Boxplot (Horizontal)',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote: "官方示例使用 dataset.transform: boxplot；本地 fixture 预计算五数概括与异常点",
    degradationNoteEn:
        'The official example uses dataset.transform: boxplot; the local fixture precomputes the five-number summary and outliers',
    officialTitle: "垂直方向盒须图",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=boxplot-light-velocity2',
    summary: "类目 y + 数值 x，箱体几何随轴方向旋转，异常点叠加",
    summaryEn:
        'Category y + value x; box geometry rotates with the axis direction, outliers overlaid',
  ),
  // PictorialBar: the official option is used as-is; the renderer covers symbol repetition /
  // clipping / path:// / linear gradients, but animation and per-item image symbols are outside the subset.
  ChartCase(
    id: "PICTO-01",
    title: "虚线柱状图效果",
    titleEn: 'Dashed Bar Effect',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "动画 / 弹性缓动未实现；折线 symbol: 'emptyCircle' 回退内置 rect；bar 线性渐变已按每根柱自身包围盒生成。",
    degradationNoteEn:
        'Animation / elastic easing is not implemented; the line symbol: \'emptyCircle\' falls back to the built-in rect; bar linear gradients are generated per bar bounding box.',
    officialTitle: "虚线柱状图效果",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=pictorialBar-dotted',
    summary: "重复 rect glyph 铺满柱体，与折线 / 双柱叠加",
    summaryEn:
        'Repeated rect glyphs fill the bars, overlaid with a line and dual bars',
  ),
  ChartCase(
    id: "PICTO-02",
    title: "驯鹿的速度",
    titleEn: 'Reindeer Speed',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "动画 / 弹性缓动未实现；逐数据项 symbol 只支持内置 8 种 + path://（image:// 跳过）；tooltip.formatter 回调已移除，按缺省格式。",
    degradationNoteEn:
        'Animation / elastic easing is not implemented; per-item symbols only support the 8 built-ins + path:// (image:// is skipped); the tooltip.formatter callback has been removed, so the default format is used.',
    officialTitle: "驯鹿的速度",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=pictorialBar-velocity',
    summary: "path:// 图标按 symbolSize / symbolOffset 定位在柱端",
    summaryEn:
        'path:// icons positioned at bar ends by symbolSize / symbolOffset',
  ),
  // ThemeRiver: only the horizontal singleAxis subset is supported; river layers stack centered,
  // category legends can be statically closed, and axis-triggered tooltips degrade to data-item tooltips.
  ChartCase(
    id: "THEMERIVER-01",
    title: "主题河流图",
    titleEn: 'Theme River',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "singleAxis 仅支持水平 time / value / category 子集（vertical、多单轴未实现）；tooltip.trigger: 'axis' 未实现，降级为数据项 tooltip；boundaryGap、axisLabel 样式、axisPointer 与动画 / 缓动未实现；emphasis.itemStyle.shadow* 未实现，只做颜色 / 透明度强调；时间轴标签布局为近似值；类目图例点击不切换类目（仅 legend.selected 静态生效）。",
    degradationNoteEn:
        'singleAxis only supports the horizontal time / value / category subset (vertical and multiple single axes are not implemented); tooltip.trigger: \'axis\' is not implemented and degrades to a data-item tooltip; boundaryGap, axisLabel styles, axisPointer and animation / easing are not implemented; emphasis.itemStyle.shadow* is not implemented, only color / opacity emphasis; time axis label layout is approximate; clicking category legend items does not toggle categories (only legend.selected applies statically).',
    officialTitle: "主题河流图",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=themeRiver-basic',
    summary: "水平时间单轴 + 六个类目河道居中堆叠",
    summaryEn:
        'Horizontal time single axis + six category rivers stacked centered',
  ),
  ChartCase(
    id: "THEMERIVER-02",
    title: "Lastfm 主题河流图",
    titleEn: 'Lastfm Theme River',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "singleAxis 仅支持水平 value 子集（max: 'dataMax' 已支持）；无 legend，类目图例不绘制；tooltip / animation / axisPointer 未配置；河流边界采用单调三次平滑，与 ECharts 的 0.4 张力曲线存在细微差异；series.label 未实现（官方本身 show: false）。",
    degradationNoteEn:
        'singleAxis only supports the horizontal value subset (max: \'dataMax\' is supported); there is no legend, so category legend items are not drawn; tooltip / animation / axisPointer are not configured; river boundaries use monotone cubic smoothing, slightly different from ECharts\' 0.4-tension curve; series.label is not implemented (the official example itself has show: false).',
    officialTitle: "Lastfm 主题河流图",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=themeRiver-lastfm',
    summary: "20 个乐队 × 20 个时间点的河流层，单轴 max: dataMax",
    summaryEn:
        '20 bands × 20 time points of river layers, single axis max: dataMax',
  ),
  // Parallel coordinates: parallelAxis defines vertical axes, and each row of series.data is bound
  // to its axis by `dim`. Axis names / ticks / category labels, polylines, per-row visualMap coloring, and
  // the color-band controller are all supported; brush, axisExpand, and animation are outside the subset.
  ChartCase(
    id: "PARALLEL-01",
    title: "基础平行坐标",
    titleEn: 'Basic Parallel Coordinates',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "轴刻度按项目 nice 规则近似（与 ECharts 的 5 段分段可能差 1 档）；动画 / axisPointer / 刷选（brush）未实现；axisLabel 只支持颜色 / 字号 / 字符串 formatter，旋转与富文本未支持；lineStyle.type 只画实线（显式非实线打 debug 日志）。",
    degradationNoteEn:
        'Axis ticks are approximated by this project\'s nice rule (may differ by one step from ECharts\' 5-segment split); animation / axisPointer / brush are not implemented; axisLabel only supports color / font size / string formatter, rotation and rich text are unsupported; lineStyle.type only draws solid lines (explicit non-solid types log a debug message).',
    officialTitle: "基础平行坐标",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=parallel-simple',
    summary: "4 根垂直平行轴（3 value + 1 category）+ 3 行折线",
    summaryEn:
        '4 vertical parallel axes (3 value + 1 category) + 3 polyline rows',
  ),
  ChartCase(
    id: "PARALLEL-02",
    title: "AQI 分布（平行坐标）",
    titleEn: 'AQI Distribution (Parallel Coordinates)',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "visualMap.dimension 逐行着色与色带控制器已支持；动画 / axisPointer / 刷选（brush）未实现；轴刻度按 nice 规则近似（与 ECharts 的 5 段分段可能差 1 档）；parallelAxisDefault 的 axisLine / axisLabel / nameTextStyle 颜色与 splitLine.show 已生效。",
    degradationNoteEn:
        'visualMap.dimension per-row coloring and the color-band controller are supported; animation / axisPointer / brush are not implemented; axis ticks are approximated by the nice rule (may differ by one step from ECharts\' 5-segment split); parallelAxisDefault axisLine / axisLabel / nameTextStyle colors and splitLine.show take effect.',
    officialTitle: "AQI 分布",
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=parallel-aqi',
    summary: "8 轴（含 1 个类目轴）× 3 城市 31 天折线",
    summaryEn:
        '8 axes (including 1 category axis) × 3 cities × 31 days of polylines',
  ),
  // Matrix coordinate system: the x / y dimensions support hierarchy trees, and heatmap / scatter land in cells
  // by label lookup. Level sizes, merged cells (body/corner data), header rich text, and
  // animation are outside the subset; hierarchy-span geometry matches ECharts (a parent label covers its descendant leaves).
  ChartCase(
    id: "MATRIX-01",
    title: "简单的矩阵图",
    titleEn: 'Simple Matrix Chart',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "matrix.levels / 单元格 size / body 合并单元格与 clip 未实现（所有层等分表头、数据格等分）；表头 label 只支持颜色 / 字号 / 字符串 formatter（rich、旋转、阴影未实现）；visualMap 控制器不绘制（官方为水平顶部色带），颜色映射本身生效；动画未实现。层级树跨度已支持：A / A3 等父标签覆盖全部后代叶子。",
    degradationNoteEn:
        'matrix.levels / cell size / body merged cells and clip are not implemented (all levels split the header evenly, data cells split evenly); header labels only support color / font size / string formatter (rich, rotation and shadows are not implemented); the visualMap controller is not drawn (officially a horizontal color band at the top), though the color mapping itself takes effect; animation is not implemented. Hierarchy spans are supported: parent labels such as A / A3 cover all descendant leaves.',
    officialTitle: "简单的矩阵图",
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=matrix-simple',
    summary: "x 两层层级树（A → A1/A2/A3 → A31/A32）+ 2 行，6 个热力格",
    summaryEn:
        'Two-level x hierarchy tree (A → A1/A2/A3 → A31/A32) + 2 rows, 6 heatmap cells',
  ),
  ChartCase(
    id: "MATRIX-02",
    title: "相关矩阵（热力图）",
    titleEn: 'Correlation Matrix (Heatmap)',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "matrix.levels / 单元格 size / body 合并单元格与 clip 未实现（8×8 等分）；表头 label 只支持颜色 / 字号 / 字符串 formatter；visualMap 控制器不绘制（官方为水平顶部色带），连续色带映射生效；动画未实现。数据只覆盖下三角，其余格保持矩阵网格的空心样式。",
    degradationNoteEn:
        'matrix.levels / cell size / body merged cells and clip are not implemented (8×8 even split); header labels only support color / font size / string formatter; the visualMap controller is not drawn (officially a horizontal color band at the top), though the continuous color mapping takes effect; animation is not implemented. Data only covers the lower triangle; the remaining cells keep the hollow matrix-grid style.',
    officialTitle: "相关矩阵（热力图）",
    link:
        'https://echarts.apache.org/examples/zh/editor.html?c=matrix-correlation-heatmap',
    summary: "8×8 标签矩阵 + 下三角 36 个相关系数热力格",
    summaryEn:
        '8×8 label matrix + 36 correlation heatmap cells in the lower triangle',
  ),
  // Chord diagram: ring nodes are assigned angles by incoming link values, nodes are connected by ribbons,
  // and clockwise / minAngle / padAngle / lineStyle.color are supported.
  ChartCase(
    id: "CHORD-01",
    title: "基础和弦图",
    titleEn: 'Basic Chord Diagram',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "动画未实现（首帧直接落终态）；itemStyle.borderRadius 用切角 + 二次贝塞尔近似 zrender 的圆弧圆角，整圈节点不画圆角；emphasis.focus: 'adjacency' 只做近似（节点提亮、非相邻 ribbon 降透明），不区分边 / 节点的 adjacency 范围；边 label、边 tooltip、labelLayout 与富标签未实现；legend.selected 静态生效，但点击节点图例项不会切换显隐（图例点击只切换整条 series）。",
    degradationNoteEn:
        'Animation is not implemented (the first frame lands directly on the final state); itemStyle.borderRadius approximates zrender\'s arc rounding with chamfers + quadratic Beziers, and full-circle nodes get no rounding; emphasis.focus: \'adjacency\' is only approximate (nodes brighten, non-adjacent ribbons fade) without distinguishing edge / node adjacency scope; edge labels, edge tooltips, labelLayout and rich labels are not implemented; legend.selected applies statically, but clicking node legend items does not toggle visibility (legend clicks only toggle whole series).',
    officialTitle: "基础和弦图",
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=chord-simple',
    summary: "4 个节点 / 3 条 link，clockwise: false + lineStyle.color: 'target'",
    summaryEn:
        '4 nodes / 3 links, clockwise: false + lineStyle.color: \'target\'',
  ),
  ChartCase(
    id: "CHORD-02",
    title: "和弦图 minAngle",
    titleEn: 'Chord Diagram minAngle',
    priority: 'P1',
    catalogSupport: CatalogSupport.degraded,
    degradationNote:
        "动画未实现；minAngle 用注水法把过小 / 孤立节点抬到最小角，剩余角度在未受限节点间按值重分（与 ECharts 的借角算法在极端比例下可能有细微差异）；itemStyle.borderRadius 为近似圆角；emphasis adjacency、边 label / tooltip、labelLayout、富标签未实现；legend.selected 静态生效，点击节点图例项不切换显隐。",
    degradationNoteEn:
        'Animation is not implemented; minAngle uses a water-filling approach to raise undersized / isolated nodes to the minimum angle and redistributes the remaining angle among unconstrained nodes by value (may differ slightly from ECharts\' angle-borrowing algorithm at extreme ratios); itemStyle.borderRadius rounding is approximate; emphasis adjacency, edge labels / tooltips, labelLayout and rich labels are not implemented; legend.selected applies statically, and clicking node legend items does not toggle visibility.',
    officialTitle: "和弦图 minAngle",
    link: 'https://echarts.apache.org/examples/zh/editor.html?c=chord-minAngle',
    summary: "6 个节点 / 3 条 link，minAngle: 30 保留孤立节点可见",
    summaryEn: '6 nodes / 3 links, minAngle: 30 keeps isolated nodes visible',
  ),
];

/// All cases shown on the home page: 24 line + 47 non-line/new-capability + 65 fully auto-onboarded.
const List<ChartCase> kAllCases = <ChartCase>[
  ...kLineCases,
  ...kSeriesCases,
  ...kAutoCases,
];

void main() {
  runApp(const ExampleApp());
}

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: appLocale,
      builder: (BuildContext context, Locale locale, Widget? _) {
        return ValueListenableBuilder<ThemeMode>(
          valueListenable: appThemeMode,
          builder: (BuildContext context, ThemeMode mode, Widget? _) {
            return MaterialApp(
              title: ExampleL10n(locale)
                  .t('echarts_flutter 图表示例', 'echarts_flutter Chart Examples'),
              theme: ThemeData(
                colorSchemeSeed: const Color(0xFF5470C6),
                useMaterial3: true,
              ),
              darkTheme: ThemeData(
                colorSchemeSeed: const Color(0xFF5470C6),
                brightness: Brightness.dark,
                useMaterial3: true,
              ),
              themeMode: mode,
              locale: locale,
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                ExampleL10nDelegate(),
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: ExampleL10n.supportedLocales,
              // Gallery-wide text selection: every page's text can be drag-selected and copied.
              // SelectionArea needs an Overlay ancestor, and MaterialApp.builder sits above the
              // Navigator's Overlay, so provide one here.
              builder: (BuildContext context, Widget? child) => Overlay(
                initialEntries: <OverlayEntry>[
                  OverlayEntry(
                    builder: (BuildContext context) =>
                        SelectionArea(child: child ?? const SizedBox.shrink()),
                  ),
                ],
              ),
              home: kSp1Probe ? const Sp1PerfProbePage() : const CaseListPage(),
            );
          },
        );
      },
    );
  }
}

/// How well an official example is supported by the current Flutter subset.
/// Catalog entry: official example + local comparison case (if any).
class CatalogEntry {
  const CatalogEntry({
    required this.example,
    required this.support,
    this.chartCase,
  });

  final OfficialExample example;
  final CatalogSupport support;
  final ChartCase? chartCase;
}

class _CatalogData {
  const _CatalogData({required this.groups});

  final List<_CategoryGroup> groups;

  int get count => groups.fold<int>(0, (sum, g) => sum + g.entries.length);

  int get full => groups.fold<int>(0, (sum, g) => sum + g.full);

  int get degraded => groups.fold<int>(0, (sum, g) => sum + g.degraded);

  int get unsupported => groups.fold<int>(0, (sum, g) => sum + g.unsupported);
}

class _CategoryGroup {
  const _CategoryGroup({
    required this.id,
    required this.label,
    required this.entries,
  });

  final String id;
  final String label;
  final List<CatalogEntry> entries;

  int get full => entries.where((e) => e.support == CatalogSupport.full).length;

  int get degraded =>
      entries.where((e) => e.support == CatalogSupport.degraded).length;

  int get unsupported =>
      entries.where((e) => e.support == CatalogSupport.unsupported).length;

  int get supported => full + degraded;
}

class CaseListPage extends StatefulWidget {
  const CaseListPage({super.key});

  @override
  State<CaseListPage> createState() => _CaseListPageState();
}

class _CaseListPageState extends State<CaseListPage> {
  late final Future<_CatalogData> _catalog = _loadCatalog();
  int _selected = 0;
  CatalogEntry? _selectedEntry;

  static Future<_CatalogData> _loadCatalog() async {
    final examples = await loadOfficialExamples();
    final byId = <String, List<ChartCase>>{};
    for (final item in kAllCases) {
      final id = _officialId(item.link);
      if (id == null) continue;
      (byId[id] ??= <ChartCase>[]).add(item);
    }
    final entries = <CatalogEntry>[
      for (final example in examples)
        _entryFor(example, byId[example.id] ?? const <ChartCase>[]),
    ];
    final grouped = <String, List<CatalogEntry>>{};
    for (final entry in entries) {
      (grouped[entry.example.category] ??= <CatalogEntry>[]).add(entry);
    }
    return _CatalogData(
      groups: <_CategoryGroup>[
        for (final item in grouped.entries)
          _CategoryGroup(
            id: item.key,
            label: item.value.first.example.categoryLabel.isEmpty
                ? item.key
                : item.value.first.example.categoryLabel,
            entries: item.value,
          ),
      ],
    );
  }

  static CatalogEntry _entryFor(
    OfficialExample example,
    List<ChartCase> candidates,
  ) {
    // Take the best support level, not "the first explicit level". Otherwise an auto-onboarded
    // degraded case could downgrade a hand-written full case with the same ID.
    CatalogSupport best = CatalogSupport.unsupported;
    ChartCase? bestCase;
    for (final item in candidates) {
      final CatalogSupport status = _supportOf(item);
      if (_supportRank(status) > _supportRank(best) ||
          (status == best &&
              bestCase != null &&
              bestCase.id.startsWith('EX-') &&
              !item.id.startsWith('EX-'))) {
        best = status;
        bestCase = item;
      }
    }
    // Without a local Flutter case, the detail page can only show the official sample and the option source;
    // it no longer marks "theoretically renderable" as supported via static scanning, so the list and detail pages can't disagree.
    return CatalogEntry(
      example: example,
      support: best,
      chartCase: bestCase,
    );
  }

  static CatalogSupport _supportOf(ChartCase item) => displaySupportOf(item);

  static int _supportRank(CatalogSupport support) {
    switch (support) {
      case CatalogSupport.unsupported:
        return 0;
      case CatalogSupport.degraded:
        return 1;
      case CatalogSupport.full:
        return 2;
    }
  }

  static String? _officialId(String? link) {
    if (link == null) return null;
    final String? id = Uri.tryParse(link)?.queryParameters['c'];
    return id == null || id.isEmpty ? null : id;
  }

  @override
  Widget build(BuildContext context) {
    final ExampleL10n l10n = ExampleL10n.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.t('ECharts 示例', 'ECharts Examples')),
        actions: <Widget>[
          IconButton(
            tooltip: l10n.t('交互示例', 'Interaction demos'),
            icon: const Icon(Icons.touch_app_outlined, size: 20),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (BuildContext _) => const InteractionDemoPage(),
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.t('系列示例', 'Series demos'),
            icon: const Icon(Icons.widgets_outlined, size: 20),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (BuildContext _) => const SeriesDemoPage(),
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.t('本地用例', 'Local cases'),
            icon: const Icon(Icons.science_outlined, size: 20),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (BuildContext _) => const LocalCasesPage(),
              ),
            ),
          ),
          const LanguageButton(),
          const ThemeModeButton(),
        ],
      ),
      body: FutureBuilder<_CatalogData>(
        future: _catalog,
        builder: (BuildContext context, AsyncSnapshot<_CatalogData> snap) {
          if (snap.hasError) {
            return Center(
              child: Text(
                l10n.t(
                  '加载官方示例目录失败：${snap.error}',
                  'Failed to load the official example catalog: ${snap.error}',
                ),
              ),
            );
          }
          final data = snap.data;
          if (data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final index = _selected.clamp(0, data.groups.length - 1);
          final group = data.groups[index];
          return Column(
            children: <Widget>[
              _CatalogSummary(data: data),
              Expanded(
                child: LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints constraints) {
                    // The left rail is fixed at 126px so no width jumps around; the list is fixed at 320,
                    // and the detail view takes the remaining width.
                    final threeColumn = constraints.maxWidth >= 800;
                    void openEntry(CatalogEntry entry) {
                      if (threeColumn) {
                        setState(() => _selectedEntry = entry);
                        return;
                      }
                      // Narrow screens use a standalone route and don't keep the three-column selection; after going back it must not
                      // show the previous three-column detail when the screen widens again.
                      setState(() => _selectedEntry = null);
                      final chartCase = entry.chartCase;
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (BuildContext _) => chartCase == null
                              ? OfficialExamplePage(example: entry.example)
                              : CasePage(chartCase: chartCase),
                        ),
                      );
                    }

                    return Row(
                      children: <Widget>[
                        _CategoryRail(
                          key: const ValueKey<String>('category-rail'),
                          groups: data.groups,
                          selectedIndex: index,
                          onSelected: (int value) {
                            setState(() {
                              _selected = value;
                              _selectedEntry = null;
                            });
                          },
                        ),
                        const VerticalDivider(width: 1),
                        if (threeColumn)
                          // At the 800px three-column threshold the third column is only 352px wide; if the threshold is lowered,
                          // the list width must be lowered together, otherwise the Row overflows horizontally.
                          SizedBox(
                            key: const ValueKey<String>('catalog-list'),
                            width: 320,
                            child: _CategoryPanel(
                              key: ValueKey<String>(group.id),
                              group: group,
                              selectedEntry: _selectedEntry,
                              onEntryTap: openEntry,
                            ),
                          )
                        else
                          Expanded(
                            child: _CategoryPanel(
                              key: ValueKey<String>(group.id),
                              group: group,
                              // Narrow screens have no third column, so no three-column selection is shown.
                              selectedEntry: null,
                              onEntryTap: openEntry,
                            ),
                          ),
                        if (threeColumn) ...<Widget>[
                          const VerticalDivider(width: 1),
                          Expanded(
                            flex: 3,
                            child: _CatalogDetailPane(
                              key: const ValueKey<String>('catalog-detail'),
                              entry: _selectedEntry,
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CatalogSummary extends StatelessWidget {
  const _CatalogSummary({required this.data});

  final _CatalogData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ExampleL10n l10n = ExampleL10n.of(context);
    return Container(
      width: double.infinity,
      color: theme.colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 16,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                l10n.t(
                  'ECharts 示例 ${data.count} 个',
                  'ECharts examples ${data.count}',
                ),
                style: theme.textTheme.titleSmall,
              ),
              _SummaryStat(
                color: const Color(0xFF2E7D32),
                label: l10n.t('完整支持', 'Full support'),
                value: data.full,
              ),
              _SummaryStat(
                color: const Color(0xFF1565C0),
                label: l10n.t('降级支持', 'Degraded support'),
                value: data.degraded,
              ),
              _SummaryStat(
                color: const Color(0xFFD93025),
                label: l10n.t('不支持', 'Unsupported'),
                value: data.unsupported,
              ),
            ],
          ),
          const SizedBox(height: 2),
          const _GlobalSupportNote(),
        ],
      ),
    );
  }
}

class _GlobalSupportNote extends StatelessWidget {
  const _GlobalSupportNote();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ExampleL10n l10n = ExampleL10n.of(context);
    return Text(
      l10n.t(kGlobalSupportNote, kGlobalSupportNoteEn),
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.outline,
        height: 1.35,
      ),
    );
  }
}

class _SummaryStat extends StatelessWidget {
  const _SummaryStat({
    required this.color,
    required this.label,
    required this.value,
  });

  final Color color;
  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          '$label $value',
          style: Theme.of(context)
              .textTheme
              .labelMedium
              ?.copyWith(color: color, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _CategoryRail extends StatelessWidget {
  const _CategoryRail({
    super.key,
    required this.groups,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<_CategoryGroup> groups;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ExampleL10n l10n = ExampleL10n.of(context);
    return SizedBox(
      width: 126,
      child: ListView.builder(
        primary: false,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        itemCount: groups.length,
        itemBuilder: (BuildContext context, int index) {
          final selected = index == selectedIndex;
          final group = groups[index];
          return Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Material(
              color: selected
                  ? theme.colorScheme.primary.withOpacity(0.12)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => onSelected(index),
                child: Container(
                  height: 58,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.centerLeft,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        l10n.categoryLabel(group.id, group.label),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: selected ? theme.colorScheme.primary : null,
                          fontWeight: selected ? FontWeight.w600 : null,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text.rich(
                        TextSpan(
                          children: <InlineSpan>[
                            TextSpan(
                              text: l10n.isZh
                                  ? '支${group.full} '
                                  : '${group.full} / ',
                              style: const TextStyle(color: Color(0xFF2E7D32)),
                            ),
                            TextSpan(
                              text: l10n.isZh
                                  ? '降${group.degraded} '
                                  : '${group.degraded} / ',
                              style: const TextStyle(color: Color(0xFF1565C0)),
                            ),
                            TextSpan(
                              text: l10n.isZh
                                  ? '否${group.unsupported}'
                                  : '${group.unsupported}',
                              style: const TextStyle(color: Color(0xFFD93025)),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            theme.textTheme.labelSmall?.copyWith(fontSize: 10),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CategoryPanel extends StatelessWidget {
  const _CategoryPanel({
    super.key,
    required this.group,
    required this.selectedEntry,
    required this.onEntryTap,
  });

  final _CategoryGroup group;
  final CatalogEntry? selectedEntry;
  final ValueChanged<CatalogEntry> onEntryTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ExampleL10n l10n = ExampleL10n.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  l10n.categoryLabel(group.id, group.label),
                  style: theme.textTheme.titleLarge,
                ),
              ),
              Text(
                l10n.t(
                  '官方 ${group.entries.length} 个',
                  '${group.entries.length} official examples',
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Text(
            l10n.t(
              '完整支持 ${group.full} · 降级支持 ${group.degraded} · '
                  '不支持 ${group.unsupported}',
              'Full support ${group.full} · Degraded support '
                  '${group.degraded} · Unsupported ${group.unsupported}',
            ),
            style: theme.textTheme.bodySmall,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Wrap(
            spacing: 12,
            runSpacing: 4,
            children: <Widget>[
              _SupportLegend(
                color: const Color(0xFF2E7D32),
                label: l10n.t('完整支持', 'Full support'),
              ),
              _SupportLegend(
                color: const Color(0xFF1565C0),
                label: l10n.t('降级支持', 'Degraded support'),
              ),
              _SupportLegend(
                color: const Color(0xFFD93025),
                label: l10n.t('不支持', 'Unsupported'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            primary: false,
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: group.entries.length,
            itemBuilder: (BuildContext context, int index) {
              final entry = group.entries[index];
              return _CatalogTile(
                entry: entry,
                selected: identical(entry, selectedEntry),
                onTap: () => onEntryTap(entry),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SupportLegend extends StatelessWidget {
  const _SupportLegend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }
}

class _CatalogTile extends StatelessWidget {
  const _CatalogTile({
    required this.entry,
    required this.selected,
    required this.onTap,
  });

  final CatalogEntry entry;
  final bool selected;
  final VoidCallback onTap;

  static const Color _full = Color(0xFF2E7D32);
  static const Color _degraded = Color(0xFF1565C0);
  static const Color _unsupported = Color(0xFFD93025);

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ExampleL10n l10n = ExampleL10n.of(context);
    final color = switch (entry.support) {
      CatalogSupport.full => _full,
      CatalogSupport.degraded => _degraded,
      CatalogSupport.unsupported => _unsupported,
    };
    final status = switch (entry.support) {
      CatalogSupport.full => l10n.t('完整支持', 'Full support'),
      CatalogSupport.degraded => l10n.t('降级支持', 'Degraded support'),
      CatalogSupport.unsupported => l10n.t('不支持', 'Unsupported'),
    };
    // Auto-verification is not manual item-by-item checking: when full, the "· 自动验证" suffix states the source explicitly.
    final bool autoVerified =
        entry.chartCase?.verification == ChartVerification.auto;
    final String subtitle = entry.support == CatalogSupport.unsupported
        ? status
        : autoVerified
            ? l10n.t('$status · 自动验证', '$status · auto-verified')
            : status;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.asset(
          entry.example.thumbnailPath,
          width: 64,
          height: 48,
          fit: BoxFit.cover,
          errorBuilder:
              (BuildContext context, Object error, StackTrace? stack) {
            return Container(
              width: 64,
              height: 48,
              color: theme.colorScheme.surfaceContainerHighest,
              child: Icon(
                Icons.image_not_supported_outlined,
                size: 20,
                color: theme.colorScheme.outline,
              ),
            );
          },
        ),
      ),
      title: Text(
        l10n.officialTitle(entry.example.id, entry.example.title),
        style: theme.textTheme.titleSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall,
      ),
      selected: selected,
      selectedTileColor: theme.colorScheme.primary.withOpacity(0.08),
      trailing: Icon(
        Icons.chevron_right,
        color: theme.colorScheme.outline,
      ),
      onTap: onTap,
    );
  }
}

/// Third column of the wide three-column layout: embeds the selected chart's detail inline, without opening a new route.
class _CatalogDetailPane extends StatelessWidget {
  const _CatalogDetailPane({super.key, required this.entry});

  final CatalogEntry? entry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ExampleL10n l10n = ExampleL10n.of(context);
    final selected = entry;
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Column(
        children: <Widget>[
          SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      selected == null
                          ? l10n.t('图表详情', 'Chart details')
                          : '${l10n.officialTitle(selected.example.id, selected.example.title)}'
                              ' · ${selected.example.id}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  if (selected != null)
                    IconButton(
                      tooltip: l10n.t('全屏打开', 'Open full screen'),
                      icon: const Icon(Icons.open_in_full, size: 18),
                      onPressed: () {
                        final chartCase = selected.chartCase;
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (BuildContext _) => chartCase == null
                                ? OfficialExamplePage(example: selected.example)
                                : CasePage(chartCase: chartCase),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: selected == null
                ? Center(
                    child: Text(
                      l10n.t(
                        '从中间列选择一个图表',
                        'Select a chart from the middle column',
                      ),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  )
                : selected.chartCase == null
                    ? OfficialExamplePage(
                        key: ValueKey<String>(
                          'detail-${selected.example.id}',
                        ),
                        example: selected.example,
                        embedded: true,
                      )
                    : CasePage(
                        key: ValueKey<String>(
                          'detail-${selected.chartCase!.id}',
                        ),
                        chartCase: selected.chartCase!,
                        embedded: true,
                      ),
          ),
        ],
      ),
    );
  }
}

/// Local cases: the official catalog only keeps the best case per official example, so variants / cases without an official
/// link are reached here instead of disappearing from the UI.
class LocalCasesPage extends StatelessWidget {
  const LocalCasesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ExampleL10n l10n = ExampleL10n.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.t('本地用例', 'Local cases')),
        actions: const <Widget>[LanguageButton(), ThemeModeButton()],
      ),
      body: ListView.builder(
        primary: false,
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: kAllCases.length,
        itemBuilder: (BuildContext context, int index) {
          final item = kAllCases[index];
          return ListTile(
            title: Text('${item.id} · ${l10n.caseTitle(item)}'),
            subtitle: Text(
              item.isVariant
                  ? l10n.t('自定义变体', 'Custom variant')
                  : l10n.t('官方原版', 'Official original'),
              style: theme.textTheme.labelSmall,
            ),
            trailing: Icon(
              Icons.chevron_right,
              color: theme.colorScheme.outline,
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (BuildContext _) => CasePage(chartCase: item),
              ),
            ),
          );
        },
      ),
    );
  }
}

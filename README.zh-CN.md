# echarts_flutter

[![pub package](https://img.shields.io/pub/v/echarts_flutter.svg)](https://pub.dev/packages/echarts_flutter)

> English: [README.md](README.md)

用 Flutter 原生画 ECharts 的 option 子集，**不跑 JS，也不嵌 WebView**。

> **这是子集，不是 ECharts 的完整替代。** 它覆盖 option 语言的常用部分，但高级组件和部分视觉 / 交互细节尚未实现。接入前请先看下面的[支持到什么程度](#支持到什么程度)，并用真实 option 做验收。

图表由 Flutter Canvas 直接绘制，option 的写法尽量保持 ECharts 原样。适合后台报表、监控看板和移动端数据页。

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/teaser-zh.jpg" width="880" alt="echarts_flutter 渲染的精选图表">

*17 种图表族中的六例，全部由 echarts_flutter 本身渲染。全部示例见[示例图](#示例图)。*

## 亮点

- 不依赖浏览器渲染 ECharts 风格的 `option`。
- 14 个 ECharts 系列类型：折线、柱状、饼、散点、K 线、雷达、盒须、热力、平行、漏斗、仪表盘、象形柱、和弦、主题河流；另支持 calendar / matrix 坐标组合和 dataset 数据组件。
- 直角、极坐标、日历、矩阵、平行、单轴布局。
- 交互：tooltip、legend、dataZoom、visualMap、emphasis、axisPointer。
- theme / locale 使用显式 Flutter 值，不依赖浏览器全局。
- `EChartsOptionParser` 支持 JSON / JavaScript 对象字符串。
- `EChartsChart.errorBuilder` 处理致命错误。
- Android、iOS、macOS、Windows、Linux、Web。

## 覆盖情况

| 指标 | 数值 |
|---|---:|
| 能渲染的 ECharts 系列类型 | 14 / 23 |
| 有支持的 Option 一级字段 | 20 / 29 |
| 官方示例目录条目 | 365 |
| 完整支持 / 降级支持 / 不支持 | 66 / 66 / 233 |
| 可对比官方条目 | 132 |
| 可构建示例覆盖的 ECharts 字段名 | 198 / 488 |

365 是目录入口数，不是去重示例数。支持级别定义、逐图表族缺口和字段级统计见[支持到什么程度](#支持到什么程度)。

## 5 分钟上手

### 环境

- Flutter 3.22.x（CI 固定 3.22.3）
- Dart `>=3.4.0 <4.0.0`
- 包已发布到 [pub.dev](https://pub.dev/packages/echarts_flutter)，包名 `echarts_flutter`，当前版本 `1.0.1`

### 添加依赖

```yaml
# <your_app>/pubspec.yaml
dependencies:
  flutter:
    sdk: flutter
  echarts_flutter: ^1.0.0
```

也可以用 path 或 git 依赖。本仓库和你的 App 同级时：

```yaml
dependencies:
  echarts_flutter:
    path: ../echarts_flutter
```

也可以直接依赖 git：

```yaml
dependencies:
  echarts_flutter:
    git:
      url: https://github.com/titanseason/echarts_flutter.git
      ref: main
```

然后执行 `flutter pub get`。

### 最小示例

```dart
import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide ColorTween, Element, Tween;

class RevenueChart extends StatelessWidget {
  const RevenueChart({super.key});

  @override
  Widget build(BuildContext context) {
    final option = {
      'tooltip': {'trigger': 'axis'},
      'xAxis': {
        'type': 'category',
        'data': ['Mon', 'Tue', 'Wed', 'Thu', 'Fri'],
      },
      'yAxis': {'type': 'value'},
      'series': [
        {
          'type': 'line',
          'smooth': true,
          'data': [120, 200, 150, 80, 170],
        },
      ],
    };

    return SizedBox(
      height: 320,
      child: EChartsChart(option: option),
    );
  }
}
```

`EChartsChart` 的常用参数：

| 参数 | 默认值 | 作用 |
|---|---|---|
| `option` | 必填 | ECharts option 子集 |
| `theme` | `ThemeModel.light` | 浅色 / 暗色主题 |
| `locale` | `Locale('en')` | 时间轴、日历、tooltip 时间文本的语言 |
| `errorBuilder` | `null` | 整张图无法渲染时的兜底 Widget |

两个容易踩的点：

- **必须给有界高度**。放在 `Column`、`ListView` 或滚动容器里时，外面包一层 `SizedBox` 或 `Expanded`；没有高度时画布保持空白。
- **更新 option 要传新的 Map**。内部按内容比较，原地改同一个 Map 不会被发现。

### 运行示例

```bash
cd example
flutter pub get
flutter run -d macos    # 或 flutter run -d <设备 id>
```

示例是一个图表画廊：首页可以浏览官方示例目录，右上角还能进入本地用例、交互示例和系列示例，并切换浅色 / 暗色。也可以直接打开线上画廊：https://titanseason.github.io/echarts_flutter/（GitHub Pages 托管的 ECharts 画廊）。更多说明见 [`example/README.md`](example/README.md)。

## option 字符串也能用

如果 option 来自接口、文件或 ECharts 示例源码，可以先转成 Map。**标准 JSON 和前端 JS 对象写法都支持，也可以不写 `const option =`，直接传对象。**

```dart
// 1. 标准 JSON（双引号 key / 双引号字符串）
final jsonOption = EChartsOptionParser.parse('''
{
  "xAxis": {"type": "category", "data": ["Mon", "Tue", "Wed"]},
  "yAxis": {"type": "value"},
  "series": [{"type": "bar", "data": [120, 200, 150]}]
}
''');

// 2. 不写 const option=，直接写对象（单引号、无引号 key、尾逗号都可以）
final bareOption = EChartsOptionParser.parse('''
{
  xAxis: { type: 'category', data: ['Mon', 'Tue', 'Wed'] },
  yAxis: { type: 'value' },
  series: [{ type: 'bar', data: [120, 200, 150] }],
}
''');

// 3. const / var / let 包装
final assignedOption = EChartsOptionParser.parse('''
const option = {
  xAxis: { type: 'category', data: ['Mon'] },
  series: [{ type: 'bar', data: [120] }],
};
''');

// 4. myChart.setOption 包装
final setOptionOption = EChartsOptionParser.parse('''
myChart.setOption({
  series: [{ type: 'bar', data: [120, 200] }]
});
''');

SizedBox(
  height: 300,
  child: EChartsChart(option: bareOption),
);
```

支持的前端常见写法：

- 标准 JSON，以及单引号字符串、无引号 key
- `//` 和 `/* ... */` 注释
- 对象 / 数组末尾的尾逗号
- `var` / `let` / `const option = {...}`、`option = {...}`
- `myChart.setOption({...})`

不支持函数、箭头函数、`new Date(...)`、变量引用、`${...}` 模板插值、`1 + 2` 这类表达式；遇到会抛 `FormatException`。不想处理异常时用 `EChartsOptionParser.tryParse`，失败返回 `null`。

两个入口容易混：

| 入口 | 输入 | 检查什么 | 失败时 |
|---|---|---|---|
| `EChartsOptionParser.parse(String)` | option 字符串 | 只查语法，能转成 Map 就行；不管 series 是否支持 | 抛 `FormatException` |
| `ChartModel.parse(Map)` | 已解析的 option | 检查语义和能否渲染，比如 series 类型、坐标系组合 | 未知 series 抛 `UnsupportedSeriesException`；超出子集抛 `UnsupportedError`；结构非法抛 `ArgumentError` |

简单说：字符串解析只负责“写得对不对”，`ChartModel.parse` 才负责“这张图能不能画”。

## 常用配置

### theme

```dart
final isDark = Theme.of(context).brightness == Brightness.dark;

EChartsChart(
  option: option,
  theme: isDark ? ThemeModel.dark : ThemeModel.light,
);
```

- 内置 `ThemeModel.light` / `ThemeModel.dark`，默认浅色。
- 图表**不会自动读取** Flutter 的 `ThemeData`，需要按上面的方式显式传。
- 只做静态切换，没有颜色过渡动画。
- `option.backgroundColor` 优先于主题背景色。

### locale

```dart
EChartsChart(
  option: option,
  locale: Localizations.maybeLocaleOf(context) ?? const Locale('en'),
);
```

- 默认 `Locale('en')`。
- `zh` 开头（`zh` / `zh-CN` / `zh-TW`）显示中文月份和星期名，其余语言回退英文。
- 影响时间轴月份 / 星期名、tooltip 时间文本、日历月份 / 星期名。
- 不翻译 tooltip 标题、legend 名称等业务文本。

### formatter 字符串

所有 formatter **只支持字符串模板**，函数不会执行。

| 位置 | 能用什么 | 例子 | 备注 |
|---|---|---|---|
| 折线 / 柱状 / 散点等 `label` | `{a}` `{b}` `{c}` | `'{b}: {c}'` | 要显式写 `label.show: true` |
| 饼图 `label` | `{a}` `{b}` `{c}` `{d}` | `'{b}\n{c} ({d}%)'` | `{d}` 是百分比 |
| 漏斗 `label` | `{a}` `{b}` `{c}` | `'{b}\n{c}'` | 没有百分比，写 `{d}` 会原样显示 |
| `axisLabel` | `{value}` | `'{value} °C'` | 模板里没有 `{value}` 时，整段就是标签 |
| `tooltip`（item / axis） | `{a}` `{b}` `{c}` `{d}` | `'{b}: {c}'` | axis 触发时逐行替换，标题仍是轴值；没有百分比时 `{d}` 变成空串 |
| `gauge.detail` / `gauge.axisLabel` | `{value}` | `'{value} km/h'` | `title.formatter` 不支持 |
| line `endLabel` | `{a}` `{b}` `{c}` | `'{a}: {c}'` | 只画直角坐标最后一个有效点 |
| markPoint / markLine / markArea `label` | `{a}` `{b}` `{c}` | `'{b}: {c}'` | markArea 没有 `{c}`；markPoint 的 `{a}` 为空 |
| rich 样式段 | `{style\|text}` + 上面的占位符 | `'{name\|{b}}'` | 只在部分位置生效 |

占位符含义：`{a}` 系列名，`{b}` 数据项名，`{c}` 数值，`{d}` 百分比。`\n` 在 Dart 字符串里就是换行。模板不是 JS 表达式，不能写 `params.value` 或其它代码；不认识的占位符会原样保留。

一个折线图的完整写法：

```dart
final option = {
  'tooltip': {'trigger': 'axis', 'formatter': '{b}: {c}'},
  'xAxis': {'type': 'category', 'data': ['Mon', 'Tue', 'Wed']},
  'yAxis': {
    'type': 'value',
    'axisLabel': {'formatter': '{value} °C'},
  },
  'series': [
    {
      'type': 'line',
      'name': '温度',
      'data': [12, 15, 9],
      'label': {'show': true, 'formatter': '{b}: {c}'},
    },
  ],
};
```

饼图：

```dart
'series': [
  {
    'type': 'pie',
    'data': [
      {'name': '直接访问', 'value': 335},
      {'name': '邮件营销', 'value': 310},
    ],
    'label': {'formatter': '{b}\n{c} ({d}%)'},
  },
],
```

仪表盘：

```dart
'series': [
  {
    'type': 'gauge',
    'detail': {'formatter': '{value} km/h'},
    'data': [{'value': 72}],
  },
],
```

rich 富文本：

```dart
'label': {
  'show': true,
  'formatter': '{name|{b}}\n{value|{c} 件}',
  'rich': {
    'name': {'color': '#64748b', 'fontSize': 10},
    'value': {'color': '#2563eb', 'fontSize': 14, 'fontWeight': 'bold'},
  },
},
```

rich 支持 `color`、`fontSize`、`fontWeight`、`fontStyle`、`lineHeight`、`padding`、`backgroundColor`、`borderRadius`、`align`、`fontFamily`。轴标签、tooltip、legend 里的 rich 不解析，`{style|text}` 会按字面量显示。

函数 formatter 不会执行，不同位置的处理也不一样：

- series label / axisLabel / gauge detail：按未配置处理，显示默认文本。
- tooltip：回退到默认内容。
- line `endLabel`：直接跳过这个标签。

## 出错了怎么办

配置问题分三档：

| 档位 | 你会看到 | 典型情况 |
|---|---|---|
| 忽略 | 正常出图，只是配置没生效 | 不认识的字段、`toolbox`、部分样式 |
| 降级 | 仍然出图，但样式或交互换成简化版 | 部分不支持的样式、部分交互 |
| 致命 | 整张图不渲染 | 未知 series、多个 grid、类目超过 1 万、多日历等 |

致命错误可以被 `errorBuilder` 接住：

```dart
EChartsChart(
  option: option,
  errorBuilder: (context, error) {
    return Center(
      child: Text('图表暂时无法显示\n${error.message}'),
    );
  },
);
```

不传 `errorBuilder` 时保持空图。`EChartsChart` 会捕获异常，不会白屏，也不会让整页崩溃。

如果想在传入前严格校验，用 `ChartModel.parse`：

```dart
try {
  ChartModel.parse(option);
  // 可以渲染
} on UnsupportedSeriesException catch (error) {
  // 未知 series 类型
  debugPrint('$error');
}
```

属性级的不支持**不会抛异常**，只会忽略或降级。需要排查时看 debug 构建的控制台日志；release 构建默认静默。

## 支持到什么程度

下面的数字是 2026-11-09 的工作区快照，来自 `tools/coverage/report.json`。

| 指标 | 数量 |
|---|---:|
| 官方示例目录条目 | 365 |
| 去重后的示例 | 329 |
| 能离线转成 JSON | 169 |
| 当前能画 | 124 |
| 能拿来做自动对比 | 118 |
| 目录支持度 | 66 完整 / 66 降级 / 233 不支持 |
| 可对比 | 132（66 完整 + 66 降级） |
| 自动接入的用例 | 65 |
| 本地用例 | 136 |
| 对比截图 | 272 张（136 条 × 浅色 / 暗色） |

目录按入口统计，同一个示例可能出现在多个分类，所以 365 条目录比 329 个去重示例多。124 / 118 是去重后的示例数；66 / 66 / 233 和 132 是目录入口数。

“能画”不等于“能自动对比”：自动对比还要求截图完整、数据非空、不依赖动态内容。

三个支持级别用大白话说：

- **完整**：能画，而且除了下面「通用未支持能力」之外，没有发现这张图的具体缺口。**不等于**和 ECharts 像素级一致。
- **降级**：能画，但有具体没覆盖的样式或交互；示例详情页会写明哪里降级。
- **不支持**：当前画不出来，比如多 grid、类目太多，或者超出子集范围。

另外两点：

- **自动验证 ≠ 人工逐像素核对**。自动验证只说明这张图能从官方 option 自动接入并通过渲染检查，样式和交互细节仍可能没覆盖。
- **本地变体不代表降级**。变体只是数据或样式和官方示例不同，支持度按真实功能缺口判定。

### Option 字段级覆盖

上面的 365 是“示例数”，不是“option 字段数”。把 ECharts 6 的 TypeScript 定义（`.refs/echarts/src` 下 595 个 TS 文件）从 `EChartsOption` 递归展开后：

- 去重字段名：**488 个**
- 嵌套路径：约 **29,570 条**
- 官方系列类型：23 个
- Option 一级字段：29 个

| 口径 | 覆盖 |
|---|---:|
| 源码显式读取 / 处理的字段名（粗略） | 214 / 488 = 43.9% |
| 124 个可构建官方示例覆盖的字段名 | 198 / 488 = 40.6% |
| 169 个可转换官方示例覆盖的字段名 | 230 / 488 = 47.1% |
| 可构建示例 / 可转换示例已用字段 | 198 / 230 = 86.1% |
| 系列类型 | 14 / 23 = 60.9% |
| Option 一级字段（有支持，含子集） | 20 / 29 = 69.0% |

这里的“Option 一级字段”指 `EChartsOption` 的第一层 key，不是 UI 组件或 React 组件。比如 `title`、`tooltip`、`legend`、`grid`、`xAxis`、`yAxis`、`dataset`、`series` 都算一个 Option 一级字段。

- **有支持（20 个）**：`dataset`、`title`、`grid`、`radar`、`polar`、`angleAxis`、`radiusAxis`、`xAxis`、`yAxis`、`singleAxis`、`parallel`、`parallelAxis`、`calendar`、`matrix`、`tooltip`、`axisPointer`、`legend`、`dataZoom`、`visualMap`、`series`
- **未支持（9 个）**：`aria`、`geo`、`toolbox`、`brush`、`timeline`、`thumbnail`、`graphic`、`options`、`baseOption`

结论：**常用字段覆盖很高**（可转换示例已用字段的 86%），但全量 schema 还有大量长尾字段（map/geo/3D、关系图、toolbox/brush/timeline、动画回调、高级样式）没覆盖。对外汇报建议同时写“官方示例 36% 可对比”和“字段名覆盖约 40%”，不要只写一个数。

### 通用未支持能力

这些缺口对所有图表族都适用，各图表族的表里不再重复：

- `toolbox`、`timeline`、`brush`
- 3D / GL、`map` / `geo`、`graph` / `sankey` / `tree` / `treemap` / `sunburst`、`lines` / `effectScatter` / `custom`
- 函数 formatter
- 复杂富文本：固定宽高、旋转、背景图、阴影、文字描边
- `visualMap` 的精确 box 布局和自动避让；部分系列的多 map 只消费第一条
- `gauge` 图片图标和动画；`pictorialBar` 径向 / 图片渐变；`markArea` 渐变填充

### 各图表族

| 图表族 | 能画什么 | 还缺什么（不含上面的通用项） |
|---|---|---|
| 折线 `line` | 平滑、阶梯、堆叠、面积、时间轴、dataZoom、markPoint / markLine / markArea、endLabel、rich、`sampling`（`lttb` / `average`） | hover 时渐变会变成纯色；`sampling` 仅支持 `lttb` / `average`，`max` / `min` / `sum` 未实现（降级为全量绘制）；`smoothMonotone` 未支持；部分轴样式和标签出界规则与官方不同 |
| 柱状 `bar` | 堆叠、横向、极坐标、圆角、线性渐变、mark* | 数据项级 itemStyle 的 `borderColor` / `borderWidth` / `borderType` / `opacity` / `shadow*` / `decal` 不生效（只支持 `color` 和 `borderRadius`）；`barMinWidth` 未实现；极坐标部分轴样式未覆盖 |
| 饼 `pie` | 基础饼、环形、玫瑰图、引导线、rich | `colorBy: 'series'`、emphasis 阴影、`endAngle`、`padAngle`、扇区圆角、数据项级 label / rich、`labelLine.maxSurfaceAngle` 未实现 |
| 散点 `scatter` | 双数值轴、类目轴、symbol、visualMap | `symbolSize` 回调、`colorBy: 'data'`、matrix scatter 数据项级 `symbol` / `symbolSize` / `itemStyle`、polar scatter 连续 visualMap 未实现 |
| K 线 `candlestick` | 涨跌配色、无边框、dataset | 大数据 / 动态更新、markLine / markArea 的部分端点与标签样式未实现 |
| 雷达 `radar` | 多系列、自定义角度、splitArea 多边形、visualMap | 数据项图例点击只灰显、显式 `axisLabel` / `axisTick`、`axisName.formatter` 未实现 |
| 盒须 `boxplot` | 五数概括、横向、异常点、多系列 | `dataset.transform: boxplot`、动画、`emphasis` 阴影 / `large`、数据项级 `emphasis.itemStyle` 未实现 |
| 热力 `heatmap` | 直角、matrix、calendar | calendar 数据标签、matrix heatmap 数据项级 label、密集热力图刻度间隔与 ECharts 有差异 |
| 日历 `calendar` | 单日历 heatmap / scatter，标签跟随 locale | 多日历、农历 / 节气标签、连续型 visualMap 控制器未实现 |
| 平行 `parallel` | 轴、visualMap 逐行着色 | `axisExpand`、brush、动画、piecewise visualMap、轴标签旋转未实现 |
| 漏斗 `funnel` | 标签、引导线、层宽、inside 对比色 | `label.position: 'left'`、`orient: 'horizontal'`、部分边框样式未实现 |
| 仪表盘 `gauge` | progress、anchor、多指针、splitNumber、roundCap、线性渐变、rich | `axisLine` 渐变对象、`title.formatter`、detail 文本框（宽高 / 背景 / 边框）未实现 |
| 象形柱 `pictorialBar` | symbol 重复、`path://`、线性渐变、mark* | `image://` symbol、负值方向的 symbol 镜像未实现 |
| 和弦 `chord` | 节点、ribbon、minAngle | 边 label / tooltip、动画、`labelLayout` 未实现 |
| 主题河流 `themeRiver` | 水平 singleAxis | vertical / 多 singleAxis、axis tooltip、动画、dataZoom、palette 逐项取色未实现 |
| 矩阵 `matrix` | 层级表头 + heatmap / scatter | `matrix.levels` / 单元格 size、body 合并单元格、clip、数据项级 label、表头旋转 / 阴影未实现 |
| 数据集 `dataset` | 二维数组、对象数组、encode、filter / sort | `dataset.link`、transform + row layout、series 级 `dimensions` / `sourceHeader`、keyed columns、`{@dimension}` 未实现 |


### 示例图

#### 折线 `line`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/line-zh.jpg" width="720" alt="line 示例">

#### 柱状 `bar`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/bar-zh.jpg" width="720" alt="bar 示例">

#### 饼 `pie`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/pie-zh.jpg" width="720" alt="pie 示例">

#### 散点 `scatter`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/scatter-zh.jpg" width="720" alt="scatter 示例">

#### K 线 `candlestick`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/candlestick-zh.jpg" width="720" alt="candlestick 示例">

#### 雷达 `radar`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/radar-zh.jpg" width="720" alt="radar 示例">

#### 盒须 `boxplot`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/boxplot-zh.jpg" width="720" alt="boxplot 示例">

#### 热力 `heatmap`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/heatmap-zh.jpg" width="720" alt="heatmap 示例">

#### 日历 `calendar`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/calendar-zh.jpg" width="720" alt="calendar 示例">

#### 平行 `parallel`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/parallel-zh.jpg" width="720" alt="parallel 示例">

#### 漏斗 `funnel`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/funnel-zh.jpg" width="720" alt="funnel 示例">

#### 仪表盘 `gauge`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/gauge-zh.jpg" width="720" alt="gauge 示例">

#### 象形柱 `pictorialBar`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/pictorial-bar-zh.jpg" width="720" alt="pictorial-bar 示例">

#### 和弦 `chord`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/chord-zh.jpg" width="720" alt="chord 示例">

#### 主题河流 `themeRiver`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/theme-river-zh.jpg" width="720" alt="theme-river 示例">

#### 矩阵 `matrix`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/matrix-zh.jpg" width="720" alt="matrix 示例">

#### 数据集 `dataset`

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/dataset-zh.jpg" width="720" alt="dataset 示例">

## Web 实时对比（仅示例）

示例详情页在 Web 上会用同源 iframe 加载本地 ECharts，实时渲染同一份 option，方便和 Flutter 侧对照；非 Web、加载失败或超时会回退到静态 PNG。

这只是示例画廊的对比功能，**不是** `EChartsChart` 的渲染路径。包本身仍然只做 Dart / Flutter 原生绘制。

## 开发与验证

```bash
# 根工程
flutter pub get
flutter analyze
flutter test                 # 2024 条

# 示例工程
cd example
flutter pub get
flutter analyze
flutter test                 # 78 条
cd ..

# golden 只比对，不改基线
tools/check_goldens.sh       # 32 个用例

# 覆盖报告 / 自动接入用例 / 截图契约
tools/check_coverage.sh
```

### 性能（Android 真机）

测试设备：OPPO PJV110 / Android 15 / mt6895 / 1080×2412 / dpr 3.0，`--profile` 构建。口径是“页面每 5 帧切换一次主题、强制整图重建”的压力测试，不是正常浏览的稳态帧率。

| 场景 | 优化前 p90 build | 优化后 p90 build | 约提升 | 结果 |
|---|---:|---:|---:|---|
| line 10k | 1090–1160 ms | 18.5–24.8 ms | 约 50× | ≤32 ms 目标达成 |
| heatmap 20k | 158–167 ms | 12.1–18.5 ms（中位 15.2 ms） | 约 10× | ≤32 ms 目标达成；16 ms 未稳定 |

**做过的优化**

- **轴标签**：只测量采样点和最终会显示的标签；`containLabel` 复用同一套抽稀结果，并在绘图区收缩后重新测量，避免 10k 标签全量测量和标签被裁。
- **line**：实现 `sampling: 'lttb'` / `'average'`，10k 点按像素宽度降采样；symbol、tooltip、标签仍使用原始数据。
- **heatmap**：20k 单元格合成 1 次 `drawVertices`；单遍扁平数组构建；跨主题复用几何缓存；hover / emphasis 复用缓存；及时释放被替换的 `ui.Vertices`。
- **交互**：大点集延迟构建 `_byKey`；批量点登记保持原始顺序；批量图元通过 `resolveInteractionId` 保留逐格命中。
- **通用底座**：新增 `BatchElement` / `GridBatchElement` 批量图元基类、大数据策略阈值、精确 `VisualMapColorMapper`，并修复了 opacity-only `outOfRange`、短数据项、containLabel 收缩裁字等问题。

同轮补充：line `build_into` 7.4 ms、`p90 raster` 18.6 ms；heatmap warm `build_into` 1.3 ms、`p90 raster` 8.2 ms。


## 常见问题

**图表是空白的？**
大概率是高度为 0 或没有有界高度。用 `SizedBox(height: ...)` 或 `Expanded` 包一下。

**option 写错了，为什么只显示空图？**
`EChartsChart` 会捕获致命错误，默认渲染空图而不是抛异常。传 `errorBuilder` 可以看到错误信息；也可以在传入前调用 `ChartModel.parse` 做严格校验。

**为什么和官方截图不完全一样？**
这是 ECharts 的子集实现，不是逐像素复刻。自动验证只检查能否渲染，不代表样式和交互逐项核对过；本地变体的数据或样式也可能和官方不同。

**formatter 函数为什么不生效？**
只支持字符串模板，函数不会执行。请改成 `'{b}: {c}'` 这类写法，或者先在业务侧把值算好再传静态字符串。

**改了 option 为什么不刷新？**
内部按内容比较，且不支持原地修改同一个 Map。请构造一个新的 Map 传进去。

## 报告问题

如果图表渲染错误，或文档中的功能不工作，请提供：

1. 最小可复现的 `option`。
2. Flutter / 包版本和平台。
3. Flutter 输出截图，最好同时提供 ECharts 输出截图。
4. `ChartModel.parse(option)` 是否抛异常，或图表是否只是渲染为空。

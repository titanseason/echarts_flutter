# 支持度与覆盖情况

> English: [SUPPORT.md](SUPPORT.md)

`echarts_flutter` 实现 Apache ECharts option 语言的一个实用子集。本文说明
“支持”的含义、当前覆盖数字和已知缺口。

## 支持级别

| 级别 | 含义 |
|---|---|
| **完整支持** | 图表能构建，且除下面列出的通用未支持能力外没有已知具体缺口。**不等于**与 ECharts 像素级一致。 |
| **降级支持** | 图表能构建，但某个具体样式、交互或功能缺失或被近似处理。 |
| **不支持** | 当前子集无法构建，例如多 grid、未知 series 类型、类目数量超限。 |

自动验证只证明官方 option 能被转换并构建，不是人工逐像素核对。

## 覆盖数字

| 指标 | 数值 |
|---|---:|
| 官方目录条目 | 365 |
| 去重官方示例 | 329 |
| 能转成 JSON | 169 |
| 能构建 | 124 |
| 能自动对比 | 118 |
| 目录支持级别 | **66 完整 / 66 降级 / 233 不支持** |
| 可对比目录条目（完整 + 降级） | 132 |
| 本地对比用例 | 136 |
| 浅色 / 暗色截图 | 272 |

目录按入口统计，同一个示例可能出现在多个分类；66 / 66 / 233 是目录入口数，
124 / 118 是去重示例数。

### 字段级覆盖

ECharts 的 TypeScript 定义很大。把 ECharts 6 源码（595 个 TS 文件）里的
`EChartsOption` 递归展开后：

- **488 个去重字段名**
- 约 **29,570 条嵌套路径**
- 23 个官方系列类型
- 29 个 Option 一级字段

| 指标 | 覆盖 |
|---|---:|
| 源码中显式读取 / 处理的字段名（粗略） | 214 / 488 = 43.9% |
| 124 个可构建示例覆盖的字段名 | 198 / 488 = 40.6% |
| 169 个可转换示例覆盖的字段名 | 230 / 488 = 47.1% |
| 可转换示例已用字段中，也出现在可构建示例里的比例 | 198 / 230 = 86.1% |
| 系列类型 | 14 / 23 = 60.9% |
| 有支持的 Option 一级字段 | 20 / 29 = 69.0% |

“Option 一级字段”指 `EChartsOption` 的第一层 key，不是 UI 或 React 组件。
例如 `title`、`tooltip`、`legend`、`grid`、`xAxis`、`yAxis`、`dataset`、
`series` 都算一个。

有支持（20 个）：`dataset`、`title`、`grid`、`radar`、`polar`、
`angleAxis`、`radiusAxis`、`xAxis`、`yAxis`、`singleAxis`、`parallel`、
`parallelAxis`、`calendar`、`matrix`、`tooltip`、`axisPointer`、`legend`、
`dataZoom`、`visualMap`、`series`。

未支持（9 个）：`aria`、`geo`、`toolbox`、`brush`、`timeline`、`thumbnail`、
`graphic`、`options`、`baseOption`。

## 通用未支持能力

这些缺口对所有图表族都适用：

- `toolbox`、`timeline`、`brush`
- 3D / GL、`map` / `geo`、`graph` / `sankey` / `tree` / `treemap` /
  `sunburst`、`lines` / `effectScatter` / `custom`
- 函数 formatter（只支持字符串模板）
- 复杂富文本：固定宽高、旋转、背景图、阴影、文字描边
- `visualMap` 的精确 box 布局和自动避让；部分系列只消费第一条 visualMap
- gauge 图片图标和动画；pictorialBar 径向 / 图片渐变；markArea 渐变填充

## 各图表族

| 图表族 | 已知缺口 |
|---|---|
| 折线（line） | hover 时渐变会变成纯色；`sampling` 只支持 `lttb` / `average`（`max` / `min` / `sum` 回退全量）；`smoothMonotone` 未实现；部分轴样式和标签溢出规则不同。 |
| 柱状（bar） | 数据项级 `borderColor` / `borderWidth` / `borderType` / `opacity` / `shadow*` / `decal` 被忽略；数据项级只支持 `color` 和 `borderRadius`。`barMinWidth` 未实现；部分极坐标轴样式未覆盖。 |
| 饼（pie） | `colorBy: 'series'`、emphasis 阴影、`endAngle`、`padAngle`、扇区圆角、数据项级 label / rich text、`labelLine.maxSurfaceAngle` 未实现。 |
| 散点（scatter） | `symbolSize` 回调、`colorBy: 'data'`、matrix 数据项级 symbol / size / style、polar 连续 visualMap。 |
| K 线（candlestick） | 大数据 / 动态更新、部分 markLine / markArea 端点和标签样式。 |
| 雷达（radar） | 数据项图例点击只灰显；显式 `axisLabel` / `axisTick`；`axisName.formatter`。 |
| 盒须（boxplot） | `dataset.transform: boxplot`、动画、emphasis 阴影 / `large`、数据项级 emphasis 样式。 |
| 热力（heatmap） | calendar 数据标签、matrix 数据项级 label、密集热力图刻度间隔与 ECharts 有差异。 |
| 日历（calendar） | 多日历、农历 / 节气标签、连续型 visualMap 控制器。 |
| 平行（parallel） | `axisExpand`、brush、动画、piecewise visualMap、轴标签旋转。 |
| 漏斗（funnel） | `label.position: 'left'`、`orient: 'horizontal'`、部分边框样式。 |
| 仪表盘（gauge） | `axisLine` 渐变对象、`title.formatter`、detail 文本框（宽高 / 背景 / 边框）。 |
| 象形柱（pictorialBar） | `image://` symbol、负值方向的 symbol 镜像。 |
| 和弦（chord） | 边 label / tooltip、动画、`labelLayout`。 |
| 主题河流（themeRiver） | vertical / 多 singleAxis、axis tooltip、动画、dataZoom、per-item palette。 |
| 矩阵（matrix） | `matrix.levels` / 单元格 size、body 合并单元格、clip、数据项级 label、表头旋转 / 阴影。 |
| 数据集（dataset） | `dataset.link`、transform + row layout、series 级 `dimensions` / `sourceHeader`、keyed columns、`{@dimension}`。 |

## 性能

Android `--profile` 构建，OPPO PJV110（Android 15，1080×2412，dpr 3.0）。页面
测试每 5 帧切换一次主题、强制整图重建；这是压力测试，不是正常浏览的稳态帧率。

| 场景 | 优化前 p90 build | 优化后 p90 build | 结果 |
|---|---:|---:|---|
| line 10k | 1090–1160 ms | 18.5–24.8 ms | ≤32 ms 目标达成 |
| heatmap 20k | 158–167 ms | 12.1–18.5 ms（中位 15.2 ms） | ≤32 ms 达成；16 ms 未稳定 |

同轮补充：line `build_into` 7.4 ms、`p90 raster` 18.6 ms；heatmap warm
`build_into` 1.3 ms、`p90 raster` 8.2 ms。

## 报告问题

如果图表渲染错误，或文档中的功能不工作，请提供：

1. 最小可复现的 `option`。
2. Flutter / 包版本和平台。
3. Flutter 输出截图，最好同时提供 ECharts 输出截图。
4. `ChartModel.parse(option)` 是否抛异常，或图表是否只是渲染为空。

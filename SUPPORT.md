# Support and coverage

> 中文: [SUPPORT.zh-CN.md](SUPPORT.zh-CN.md)

`echarts_flutter` implements a practical subset of the Apache ECharts option
language. This page defines what "supported" means, gives the current coverage
numbers and lists the known gaps.

## Support levels

| Level | Meaning |
|---|---|
| **Full** | The chart builds, and no concrete gap is known beyond the universal unsupported features listed below. This does **not** mean pixel-identical to ECharts. |
| **Degraded** | The chart builds, but a specific style, interaction or feature is missing or approximated. |
| **Unsupported** | The current subset cannot build the chart, for example multiple grids, an unknown series type, or too many categories. |

Automatic verification only proves that an official option can be converted and
built. It is not a manual pixel-by-pixel review.

## Coverage numbers

| Metric | Value |
|---|---:|
| Official catalog entries | 365 |
| Unique official examples | 329 |
| Converted to JSON | 169 |
| Buildable | 124 |
| Comparable automatically | 118 |
| Catalog support levels | **66 full / 66 degraded / 233 unsupported** |
| Comparable catalog entries (full + degraded) | 132 |
| Local comparison cases | 136 |
| Light/dark screenshots | 272 |

The catalog counts entries; the same example can appear in multiple categories.
The 66 / 66 / 233 numbers are catalog entries, while 124 / 118 are unique
examples.

### Field-level coverage

ECharts' TypeScript definition is large. Expanding `EChartsOption` recursively
over the ECharts 6 source (595 TypeScript files) gives:

- **488 distinct option field names**
- about **29,570 nested option paths**
- 23 official series types
- 29 first-level option fields

| Metric | Coverage |
|---|---:|
| Field names read or handled in the source (rough) | 214 / 488 = 43.9% |
| Field names covered by the 124 buildable examples | 198 / 488 = 40.6% |
| Field names covered by the 169 convertible examples | 230 / 488 = 47.1% |
| Fields used by convertible examples that also appear in buildable examples | 198 / 230 = 86.1% |
| Series types | 14 / 23 = 60.9% |
| First-level option fields with some support | 20 / 29 = 69.0% |

"First-level option fields" means the first-level keys of `EChartsOption`, not
UI or React components. Examples: `title`, `tooltip`, `legend`, `grid`,
`xAxis`, `yAxis`, `dataset`, `series`.

Supported (20): `dataset`, `title`, `grid`, `radar`, `polar`, `angleAxis`,
`radiusAxis`, `xAxis`, `yAxis`, `singleAxis`, `parallel`, `parallelAxis`,
`calendar`, `matrix`, `tooltip`, `axisPointer`, `legend`, `dataZoom`,
`visualMap`, `series`.

Not supported (9): `aria`, `geo`, `toolbox`, `brush`, `timeline`, `thumbnail`,
`graphic`, `options`, `baseOption`.

## Universal unsupported features

These gaps apply to every chart family:

- `toolbox`, `timeline`, `brush`
- 3D / GL, `map` / `geo`, `graph` / `sankey` / `tree` / `treemap` / `sunburst`,
  `lines` / `effectScatter` / `custom`
- Function formatters (string templates only)
- Complex rich text: fixed width/height, rotation, background images, shadows,
  text borders
- Precise `visualMap` box layout and automatic avoidance; some series consume
  only the first visualMap
- Gauge image icons and animation; pictorialBar radial / image gradients;
  markArea gradient fills

## Chart families

| Family | Known gaps |
|---|---|
| Line (`line`) | Hover turns a gradient into a solid color; `sampling` only supports `lttb` / `average` (`max` / `min` / `sum` fall back to full data); `smoothMonotone` is not implemented; some axis styles and label overflow rules differ. |
| Bar (`bar`) | Per-item `borderColor` / `borderWidth` / `borderType` / `opacity` / `shadow*` / `decal` are ignored; only `color` and `borderRadius` work per item. `barMinWidth` is missing; some polar axis styles are not covered. |
| Pie (`pie`) | `colorBy: 'series'`, emphasis shadow, `endAngle`, `padAngle`, sector corner radius, per-item labels/rich text and `labelLine.maxSurfaceAngle` are missing. |
| Scatter (`scatter`) | `symbolSize` callback, `colorBy: 'data'`, matrix per-item symbol/size/style, polar continuous visualMap. |
| Candlestick | Large/dynamic data, some markLine/markArea endpoints and label styles. |
| Radar | Item legend clicks only grey out the series; explicit `axisLabel` / `axisTick`; `axisName.formatter`. |
| Boxplot | `dataset.transform: boxplot`, animation, emphasis shadow / `large`, per-item emphasis styles. |
| Heatmap | Calendar data labels, matrix per-item labels, dense heatmap tick spacing differs from ECharts. |
| Calendar | Multiple calendars, lunar / solar-term labels, continuous visualMap controller. |
| Parallel | `axisExpand`, brush, animation, piecewise visualMap, rotated axis labels. |
| Funnel | `label.position: 'left'`, `orient: 'horizontal'`, some border styles. |
| Gauge | `axisLine` gradient objects, `title.formatter`, detail text box (width/height/background/border). |
| Pictorial bar | `image://` symbols, negative-value symbol mirroring. |
| Chord | Edge labels/tooltips, animation, `labelLayout`. |
| Theme river | Vertical / multiple single axes, axis tooltip, animation, dataZoom, per-item palette. |
| Matrix | `matrix.levels` / cell sizes, merged body cells, clip, per-item labels, header rotation/shadow. |
| Dataset | `dataset.link`, transform + row layout, series-level `dimensions` / `sourceHeader`, keyed columns, `{@dimension}`. |

## Performance

Android profile build, OPPO PJV110 (Android 15, 1080×2412, dpr 3.0). The page
test switches theme every five frames, forcing a full rebuild; it is a stress
test, not steady-state browsing.

| Scenario | Before p90 build | After p90 build | Result |
|---|---:|---:|---|
| line 10k | 1090–1160 ms | 18.5–24.8 ms | ≤32 ms target met |
| heatmap 20k | 158–167 ms | 12.1–18.5 ms (median 15.2 ms) | ≤32 ms met; 16 ms not stable |

Same-run details: line `build_into` 7.4 ms and `p90 raster` 18.6 ms; heatmap
warm `build_into` 1.3 ms and `p90 raster` 8.2 ms.

## Reporting a gap

If a chart renders incorrectly or a documented feature does not work, include:

1. The minimal `option` map.
2. Flutter / package versions and platform.
3. A screenshot of the Flutter output and, if possible, the ECharts output.
4. Whether `ChartModel.parse(option)` throws or the chart renders empty.

# echarts_flutter

[![pub package](https://img.shields.io/pub/v/echarts_flutter.svg)](https://pub.dev/packages/echarts_flutter)

A Dart-native Flutter renderer for a practical subset of Apache ECharts options.
No WebView. No JavaScript runtime. Charts are drawn directly on the Flutter
canvas.

> **This is a subset, not a drop-in replacement for ECharts.** It renders a
> useful part of the option language, but advanced components and some visual /
> interaction details are not implemented. Check [Coverage](#coverage) and
> [Supported charts](#supported-charts) below (中文:
> [README.zh-CN.md](README.zh-CN.md)) and validate your real option before
> shipping.

Live gallery: the [ECharts gallery](https://titanseason.github.io/echarts_flutter/)
is hosted on GitHub Pages.

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/teaser-en.jpg" width="880" alt="Selected charts rendered by echarts_flutter">

*Six of the 17 chart families, rendered by echarts_flutter itself. See
[Examples](#examples) for all of them.*

## Highlights

- ECharts-style `option` maps, rendered without a browser.
- 14 ECharts series types: line, bar, pie, scatter, candlestick, radar,
  boxplot, heatmap, parallel, funnel, gauge, pictorialBar, chord, themeRiver.
  Calendar and matrix coordinate combinations plus `dataset` are also supported.
- Cartesian, polar, calendar, matrix, parallel and single-axis layouts.
- Interactions: tooltip, legend, dataZoom, visualMap, emphasis, axis pointer.
- Theme and locale are explicit Flutter values, not browser globals.
- JSON / JavaScript-object option strings via `EChartsOptionParser`.
- Structured fatal errors via `EChartsChart.errorBuilder`.
- Runs on Android, iOS, macOS, Windows, Linux and Web.

## Coverage

| Metric | Value |
|---|---|
| ECharts series types renderable | 14 / 23 |
| Option first-level fields with some support | 20 / 29 |
| Official example catalog entries | 365 |
| Unique official examples | 329 |
| Converted to JSON | 169 |
| Buildable | 124 |
| Comparable automatically | 118 |
| Fully supported / degraded / unsupported entries | 66 / 66 / 233 |
| Comparable catalog entries (full + degraded) | 132 |
| Local comparison cases | 136 |
| Light/dark screenshots | 272 |
| ECharts option field names covered by buildable examples | 198 / 488 |

The catalog counts entries; the same example can appear in multiple categories.
The 66 / 66 / 233 and 132 numbers are catalog entries, while 124 / 118 are
unique examples.

### Support levels

| Level | Meaning |
|---|---|
| **Full** | The chart builds, and no concrete gap is known beyond the universal unsupported features listed under [Supported charts](#supported-charts). This does **not** mean pixel-identical to ECharts. |
| **Degraded** | The chart builds, but a specific style, interaction or feature is missing or approximated. |
| **Unsupported** | The current subset cannot build the chart, for example multiple grids, an unknown series type, or too many categories. |

Automatic verification only proves that an official option can be converted and
built. It is not a manual pixel-by-pixel review.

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

## Quick start

Requirements:

- Flutter 3.22.x (CI uses 3.22.3)
- Dart `>=3.4.0 <4.0.0`

The package is published on [pub.dev](https://pub.dev/packages/echarts_flutter)
as `echarts_flutter` (current version 1.0.1).

```yaml
dependencies:
  flutter:
    sdk: flutter
  echarts_flutter: ^1.0.0
```

Minimal chart:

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

`EChartsChart` needs a bounded height. Put it in a `SizedBox`, `Expanded` or
another widget that gives finite width and height.

Common parameters:

| Parameter | Default | Purpose |
|---|---|---|
| `option` | required | ECharts option subset |
| `theme` | `ThemeModel.light` | Light / dark palette |
| `locale` | `Locale('en')` | Time-axis, calendar and tooltip time text |
| `errorBuilder` | `null` | Fallback widget when the chart cannot be built |

Pass a **new map** when the option changes; in-place mutation of the same map is
not detected.

## Option strings

If the option comes from an API, a file or an ECharts example, parse it first:

```dart
final option = EChartsOptionParser.parse('''
{
  xAxis: { type: 'category', data: ['Mon', 'Tue', 'Wed'] },
  yAxis: { type: 'value' },
  series: [{ type: 'bar', data: [120, 200, 150] }],
}
''');
```

The parser accepts standard JSON and the common JavaScript object subset:
single quotes, unquoted keys, comments, trailing commas, `const option = {...}`
and `myChart.setOption({...})`. Functions, template interpolation, variable
references and expressions are not supported.

Two entry points are easy to confuse:

| Entry point | Input | Checks | Failure |
|---|---|---|---|
| `EChartsOptionParser.parse(String)` | option string | syntax only | `FormatException` |
| `ChartModel.parse(Map)` | parsed option | semantics and renderability | `UnsupportedSeriesException` / `UnsupportedError` / `ArgumentError` |

`EChartsOptionParser.tryParse` returns `null` instead of throwing.

## Error handling

The renderer uses three levels:

1. **Ignore** — unknown fields that do not affect drawing.
2. **Degrade** — an unsupported style or interaction falls back to a simpler
   rendering; the chart still draws.
3. **Fatal** — a structural problem (unknown series type, multiple grids,
   category limit, etc.).

`EChartsChart` catches fatal errors and renders an empty chart by default. Pass
`errorBuilder` to show your own fallback:

```dart
EChartsChart(
  option: option,
  errorBuilder: (context, error) => Center(
    child: Text('Chart failed: ${error.message}'),
  ),
)
```

Property-level gaps do not throw; they are ignored or degraded. Use
`ChartModel.parse(option)` if you want strict validation before rendering.

## Supported charts

| Family | Can render | Main known gaps |
|---|---|---|
| Line (`line`) | smooth, step, stack, area, time axis, dataZoom, marks, endLabel, rich text, LTTB / average sampling | hover turns a gradient into a solid color; `sampling` only supports `lttb` / `average` (`max` / `min` / `sum` fall back to full data); `smoothMonotone` is not implemented; some axis styles and label overflow rules differ |
| Bar (`bar`) | stack, horizontal, polar, rounded corners, linear gradients, marks | per-item `borderColor` / `borderWidth` / `borderType` / `opacity` / `shadow*` / `decal` are ignored (only `color` and `borderRadius` work per item); `barMinWidth` is missing; some polar axis styles are not covered |
| Pie (`pie`) | basic, doughnut, rose, label lines, rich text | `colorBy: 'series'`, emphasis shadow, `endAngle`, `padAngle`, sector corner radius, per-item labels/rich text, `labelLine.maxSurfaceAngle` |
| Scatter (`scatter`) | value/category axes, symbols, visualMap | `symbolSize` callback, `colorBy: 'data'`, matrix per-item symbol/size/style, polar continuous visualMap |
| Candlestick | up/down colors, no border, dataset | large/dynamic data, some markLine/markArea endpoints and label styles |
| Radar | multiple series, custom angles, polygon splitArea, visualMap | item legend clicks only grey out the series; explicit `axisLabel` / `axisTick`; `axisName.formatter` |
| Boxplot | five-number summary, horizontal, outliers, multiple series | `dataset.transform: boxplot`, animation, emphasis shadow / `large`, per-item emphasis styles |
| Heatmap | cartesian, matrix, calendar | calendar data labels, matrix per-item labels, dense heatmap tick spacing differs from ECharts |
| Calendar | single calendar heatmap/scatter, localized labels | multiple calendars, lunar / solar-term labels, continuous visualMap controller |
| Parallel | axes, visualMap row coloring | `axisExpand`, brush, animation, piecewise visualMap, rotated axis labels |
| Funnel | labels, label lines, layer widths, inside contrast colors | `label.position: 'left'`, `orient: 'horizontal'`, some border styles |
| Gauge | progress, anchor, multiple pointers, splitNumber, roundCap, gradients, rich text | `axisLine` gradient objects, `title.formatter`, detail text box (width/height/background/border) |
| Pictorial bar | symbol repeat, `path://`, linear gradients, marks | `image://` symbols, negative-value symbol mirroring |
| Chord | nodes, ribbons, minAngle | edge labels/tooltips, animation, `labelLayout` |
| Theme river | horizontal single axis | vertical / multiple single axes, axis tooltip, animation, dataZoom, per-item palette |
| Matrix | hierarchical headers + heatmap/scatter | `matrix.levels` / cell sizes, merged body cells, clip, per-item labels, header rotation/shadow |
| Dataset | 2D arrays, object arrays, encode, filter/sort | `dataset.link`, transform + row layout, series-level `dimensions` / `sourceHeader`, keyed columns, `{@dimension}` |

Universal gaps, applying to every chart family:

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

### Examples

#### Line

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/line-en.jpg" width="720" alt="Line examples">

#### Bar

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/bar-en.jpg" width="720" alt="Bar examples">

#### Pie

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/pie-en.jpg" width="720" alt="Pie examples">

#### Scatter

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/scatter-en.jpg" width="720" alt="Scatter examples">

#### Candlestick

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/candlestick-en.jpg" width="720" alt="Candlestick examples">

#### Radar

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/radar-en.jpg" width="720" alt="Radar examples">

#### Boxplot

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/boxplot-en.jpg" width="720" alt="Boxplot examples">

#### Heatmap

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/heatmap-en.jpg" width="720" alt="Heatmap examples">

#### Calendar

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/calendar-en.jpg" width="720" alt="Calendar examples">

#### Parallel

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/parallel-en.jpg" width="720" alt="Parallel examples">

#### Funnel

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/funnel-en.jpg" width="720" alt="Funnel examples">

#### Gauge

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/gauge-en.jpg" width="720" alt="Gauge examples">

#### Pictorial bar

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/pictorial-bar-en.jpg" width="720" alt="Pictorial bar examples">

#### Chord

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/chord-en.jpg" width="720" alt="Chord examples">

#### Theme river

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/theme-river-en.jpg" width="720" alt="Theme river examples">

#### Matrix

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/matrix-en.jpg" width="720" alt="Matrix examples">

#### Dataset

<img src="https://raw.githubusercontent.com/titanseason/echarts_flutter/main/assets/readme/examples/dataset-en.jpg" width="720" alt="Dataset examples">

## Performance

Android profile build on an OPPO PJV110 (Android 15, 1080×2412, dpr 3.0). The
stress test switches the theme every five frames and forces a full rebuild; it
is not a steady-state browsing benchmark.

| Scenario | Before p90 build | After p90 build | Approx. improvement |
|---|---:|---:|---:|
| line 10k | 1090–1160 ms | 18.5–24.8 ms | ~50× |
| heatmap 20k | 158–167 ms | 12.1–18.5 ms (median 15.2 ms) | ~10× |

The 16 ms target is not stable for heatmap; the accepted ceiling is 32 ms.
Same-run details: line `build_into` 7.4 ms and `p90 raster` 18.6 ms; heatmap
warm `build_into` 1.3 ms and `p90 raster` 8.2 ms.

## Example app

```bash
cd example
flutter pub get
flutter run -d chrome     # or macos / a connected device
```

The example app is a gallery of official ECharts examples and local comparison
cases. Run it locally with the command above, or open the hosted gallery at
https://titanseason.github.io/echarts_flutter/.

## Development

```bash
flutter pub get
flutter analyze
flutter test                 # 2024 tests

cd example
flutter pub get
flutter analyze
flutter test                 # 78 tests
cd ..

tools/check_goldens.sh       # 32 golden cases
tools/check_coverage.sh
```

Official example coverage is generated by `tools/scan_official_coverage.mjs`;
see `tools/coverage/README.md`.

## Reporting a gap

If a chart renders incorrectly or a documented feature does not work, include:

1. The minimal `option` map.
2. Flutter / package versions and platform.
3. A screenshot of the Flutter output and, if possible, the ECharts output.
4. Whether `ChartModel.parse(option)` throws or the chart renders empty.

## License

Apache License 2.0. See [LICENSE](LICENSE), [NOTICE](NOTICE) and
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

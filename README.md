# echarts_flutter

[![pub package](https://img.shields.io/pub/v/echarts_flutter.svg)](https://pub.dev/packages/echarts_flutter)

A Dart-native Flutter renderer for a practical subset of Apache ECharts options.
No WebView. No JavaScript runtime. Charts are drawn directly on the Flutter
canvas.

> **This is a subset, not a drop-in replacement for ECharts.** It renders a
> useful part of the option language, but advanced components and some visual /
> interaction details are not implemented. Check [SUPPORT.md](SUPPORT.md)
> (中文: [SUPPORT.zh-CN.md](SUPPORT.zh-CN.md)) and validate your real option
> before shipping.

Live gallery: the [ECharts gallery](https://titanseason.github.io/echarts_flutter/)
is hosted on GitHub Pages.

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
| Fully supported / degraded / unsupported entries | 66 / 66 / 233 |
| Comparable official entries | 132 |
| ECharts option field names covered by buildable examples | 198 / 488 |

The 365 number counts catalog entries, not unique examples. See
[SUPPORT.md](SUPPORT.md) for definitions, the full chart-family gap table and
the field-level methodology.

## Quick start

Requirements:

- Flutter 3.22.x (CI uses 3.22.3)
- Dart `>=3.4.0 <4.0.0`

The package is published on [pub.dev](https://pub.dev/packages/echarts_flutter)
as `echarts_flutter` (current version 0.1.1).

```yaml
dependencies:
  flutter:
    sdk: flutter
  echarts_flutter: ^0.1.1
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

| Family | Can render | Main known gaps | Examples |
|---|---|---|---|
| Line (`line`) | smooth, step, stack, area, time axis, dataZoom, marks, endLabel, rich text, LTTB / average sampling | gradient becomes solid on hover; `max`/`min`/`sum` sampling; `smoothMonotone`; some axis styles | <img src="assets/readme/examples/line-en.jpg" width="440" alt="line examples"> |
| Bar (`bar`) | stack, horizontal, polar, rounded corners, linear gradients, marks | per-item `borderColor` / `borderWidth` / `borderType` / `opacity` / `shadow*` / `decal`; `barMinWidth`; some polar styles | <img src="assets/readme/examples/bar-en.jpg" width="440" alt="bar examples"> |
| Pie (`pie`) | basic, doughnut, rose, label lines, rich text | `colorBy: 'series'`, emphasis shadow, `endAngle`, `padAngle`, sector radius, per-item label / rich | <img src="assets/readme/examples/pie-en.jpg" width="440" alt="pie examples"> |
| Scatter (`scatter`) | value/category axes, symbols, visualMap | `symbolSize` callback, `colorBy: 'data'`, matrix per-item styles, polar continuous visualMap | <img src="assets/readme/examples/scatter-en.jpg" width="330" alt="scatter examples"> |
| Candlestick | up/down colors, no border, dataset | large/dynamic updates, some mark endpoints and label styles | <img src="assets/readme/examples/candlestick-en.jpg" width="330" alt="candlestick examples"> |
| Radar | multiple series, custom angles, polygon splitArea, visualMap | item legend toggling only greys out; explicit axisLabel/axisTick; axisName formatter | <img src="assets/readme/examples/radar-en.jpg" width="440" alt="radar examples"> |
| Boxplot | five-number summary, horizontal, outliers, multiple series | `dataset.transform: boxplot`, animation, emphasis shadow / large, per-item emphasis styles | <img src="assets/readme/examples/boxplot-en.jpg" width="220" alt="boxplot examples"> |
| Heatmap | cartesian, matrix, calendar | calendar data labels, matrix per-item labels, dense-axis tick spacing | <img src="assets/readme/examples/heatmap-en.jpg" width="330" alt="heatmap examples"> |
| Calendar | single calendar heatmap/scatter, localized labels | multiple calendars, lunar/solar-term labels, continuous visualMap controller | <img src="assets/readme/examples/calendar-en.jpg" width="330" alt="calendar examples"> |
| Parallel | axes, visualMap row coloring | `axisExpand`, brush, animation, piecewise visualMap, rotated labels | <img src="assets/readme/examples/parallel-en.jpg" width="220" alt="parallel examples"> |
| Funnel | labels, label lines, layer widths, inside contrast colors | `label.position: 'left'`, horizontal orientation, some borders | <img src="assets/readme/examples/funnel-en.jpg" width="440" alt="funnel examples"> |
| Gauge | progress, anchor, multiple pointers, splitNumber, roundCap, gradients, rich text | `axisLine` gradient objects, `title.formatter`, detail text box | <img src="assets/readme/examples/gauge-en.jpg" width="440" alt="gauge examples"> |
| Pictorial bar | symbol repeat, `path://`, linear gradients, marks | `image://` symbols, negative-value symbol mirroring | <img src="assets/readme/examples/pictorial-bar-en.jpg" width="440" alt="pictorial-bar examples"> |
| Chord | nodes, ribbons, minAngle | edge labels/tooltips, animation, `labelLayout` | <img src="assets/readme/examples/chord-en.jpg" width="330" alt="chord examples"> |
| Theme river | horizontal single axis | vertical / multiple axes, axis tooltip, animation, dataZoom, per-item palette | <img src="assets/readme/examples/theme-river-en.jpg" width="220" alt="theme-river examples"> |
| Matrix | hierarchical headers + heatmap/scatter | matrix levels/cell sizes, merged cells, clip, per-item labels, header rotation/shadow | <img src="assets/readme/examples/matrix-en.jpg" width="440" alt="matrix examples"> |
| Dataset | 2D arrays, object arrays, encode, filter/sort | `dataset.link`, transform + row layout, series-level dimensions/sourceHeader, keyed columns, `{@dimension}` | <img src="assets/readme/examples/dataset-en.jpg" width="330" alt="dataset examples"> |

Universal gaps include `toolbox`, `timeline`, `brush`, 3D/GL, `map`/`geo`,
`graph`/`sankey`/`tree`/`treemap`/`sunburst`, `lines`/`effectScatter`/`custom`,
function formatters, complex rich text, precise visualMap box layout, gauge
image icons/animation and pictorialBar image gradients.

## Performance

Android profile build on an OPPO PJV110 (Android 15, 1080×2412, dpr 3.0). The
stress test switches the theme every five frames and forces a full rebuild; it
is not a steady-state browsing benchmark.

| Scenario | Before p90 build | After p90 build | Approx. improvement |
|---|---:|---:|---:|
| line 10k | 1090–1160 ms | 18.5–24.8 ms | ~50× |
| heatmap 20k | 158–167 ms | 12.1–18.5 ms (median 15.2 ms) | ~10× |

The 16 ms target is not stable for heatmap; the accepted ceiling is 32 ms.
See [SUPPORT.md](SUPPORT.md#performance) for build_into / raster details.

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

## License

Apache License 2.0. See [LICENSE](LICENSE), [NOTICE](NOTICE) and
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

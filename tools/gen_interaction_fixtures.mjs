// Generates SP4 interaction reference fixtures from a real ECharts runtime.
//
// Usage:
//   cd tools && node gen_interaction_fixtures.mjs
//
// Writes:
//   test/fixtures/interaction/tooltip_cases.json
//   test/fixtures/interaction/legend_cases.json
//
// Nothing in the output is hand-typed: tooltip rows come from
// `echarts/lib/component/tooltip/seriesFormatTooltip.js`
// (`defaultSeriesFormatTooltip`) evaluated on an SSR chart, pie percentages
// come from `series.getDataParams(dataIndex).percent`, and legend item positions
// are read back from the SVG text transforms plus the zrender display list.
//
// `expected` blocks are a *projection* of those ECharts values onto the Dart
// renderer's documented format. Deviations are explicit in `SUPPORT.md`
// and are called out per case below.
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

import * as echarts from 'echarts';
import { defaultSeriesFormatTooltip } from 'echarts/lib/component/tooltip/seriesFormatTooltip.js';
import { getECData } from 'echarts/lib/util/innerStore.js';

const here = dirname(fileURLToPath(import.meta.url));
const outDir = resolve(here, '../test/fixtures/interaction');
const echartsVersion = JSON.parse(
  readFileSync(resolve(here, 'node_modules/echarts/package.json'), 'utf8'),
).version;

mkdirSync(outDir, { recursive: true });

/** Runs `fn` against a fresh SSR chart; always disposes. */
function withChart(option, fn, { width = 400, height = 300, renderer = 'svg' } = {}) {
  const chart = echarts.init(null, null, {
    renderer,
    ssr: true,
    width,
    height,
  });
  try {
    chart.setOption({ animation: false, ...option }, { notMerge: true });
    return fn(chart);
  } finally {
    chart.dispose();
  }
}

/** Mirrors `_formatNum` in `lib/src/interaction/tooltip_content.dart`. */
function formatNumber(value) {
  if (typeof value !== 'number') return String(value);
  if (!Number.isFinite(value)) return String(value);
  if (Number.isInteger(value)) return String(value);
  return String(value);
}

/**
 * ECharts dim names for candlestick are `open` / `close` / `lowest` /
 * `highest`. The Dart renderer uses `Open` / `Close` / `Low` / `High`
 * (technical spec §4.2). The mapping is applied here so the fixture states
 * both the raw ECharts label and the Dart label.
 */
const CANDLE_LABELS = {
  open: 'Open',
  close: 'Close',
  lowest: 'Low',
  highest: 'High',
};

function itemExpected(type, caseSpec, fragment, params) {
  if (type === 'candlestick') {
    // The Dart renderer only knows a data item name from `{name, value}` maps;
    // list-form candlesticks carry no name, so the title is the series name
    // alone. ECharts instead emits the category as an extra first block. That
    // deviation is documented (SUPPORT.md §6).
    return {
      title: fragment.noHeader ? null : fragment.header,
      rows: fragment.blocks.slice(1).map((block) => ({
        echartsName: block.name,
        name: CANDLE_LABELS[block.name] ?? block.name,
        value: formatNumber(block.value),
      })),
      percent: null,
    };
  }

  if (!fragment.blocks.length) {
    throw new Error(`${caseSpec.id}: no tooltip block produced`);
  }
  const block = fragment.blocks[0];
  const value = formatNumber(block.value);
  const percent = typeof params.percent === 'number' ? params.percent : null;
  const withPercent =
    (type === 'pie' || type === 'funnel') && percent != null
      ? `${value} (${percent.toFixed(2)}%)`
      : value;
  return {
    title: fragment.noHeader ? null : fragment.header,
    rows: [
      {
        name: block.name,
        value: withPercent,
      },
    ],
    percent,
  };
}

function itemCase(spec) {
  const { option, seriesIndex = 0, dataIndex } = spec;
  const type = option.series[seriesIndex].type;
  const raw = withChart(option, (chart) => {
    const series = chart.getModel().getSeriesByIndex(seriesIndex);
    if (!series) throw new Error(`${spec.id}: series ${seriesIndex} missing`);
    const fragment = defaultSeriesFormatTooltip({
      series,
      dataIndex,
      multipleSeries: false,
    });
    const params = series.getDataParams(dataIndex);
    return { fragment, percent: params.percent ?? null };
  });
  return {
    id: spec.id,
    kind: 'item',
    note: spec.note,
    option,
    seriesIndex,
    dataIndex,
    type,
    echarts: {
      fragment: raw.fragment,
      percent: raw.percent,
    },
    expected: itemExpected(type, spec, raw.fragment, raw),
  };
}

function axisCase(spec) {
  const { option, dataIndex } = spec;
  const raw = withChart(option, (chart) => {
    const model = chart.getModel();
    const fragments = [];
    for (let i = 0; i < option.series.length; i += 1) {
      fragments.push(
        defaultSeriesFormatTooltip({
          series: model.getSeriesByIndex(i),
          dataIndex,
          multipleSeries: true,
        }),
      );
    }
    return fragments;
  });
  const title = option.xAxis.data[dataIndex];
  return {
    id: spec.id,
    kind: 'axis',
    note: spec.note,
    option,
    seriesIndex: null,
    dataIndex,
    type: 'axis',
    echarts: { fragments: raw },
    expected: {
      title,
      rows: raw.map((fragment) => {
        const block = fragment.blocks[0];
        return { name: block.name, value: formatNumber(block.value) };
      }),
      percent: null,
    },
  };
}

// ---------------------------------------------------------------------------
// tooltip_cases.json
// ---------------------------------------------------------------------------

const tooltipCases = [
  itemCase({
    id: 'tooltip-bar-item',
    note: 'Bar item: header = series name, row = category + value.',
    option: {
      tooltip: { trigger: 'item' },
      xAxis: { type: 'category', data: ['Mon', 'Tue', 'Wed'] },
      yAxis: { type: 'value' },
      series: [{ type: 'bar', name: 'Sales', data: [10, 20, 30] }],
    },
    dataIndex: 1,
  }),
  itemCase({
    id: 'tooltip-pie-item',
    note:
      'Pie item: ECharts default markup carries the raw value; percent comes ' +
      'from getDataParams().percent. The Dart renderer appends it as (45.00%), ' +
      'matching the common `{b}: {c} ({d}%)` formatter shape.',
    option: {
      tooltip: { trigger: 'item' },
      series: [
        {
          type: 'pie',
          name: 'Source',
          data: [
            { value: 45, name: 'A' },
            { value: 30, name: 'B' },
            { value: 25, name: 'C' },
          ],
        },
      ],
    },
    dataIndex: 0,
  }),
  itemCase({
    id: 'tooltip-candlestick-item',
    note:
      'Candlestick: ECharts emits the category as an extra first block and uses ' +
      'dimension names open / close / lowest / highest. The Dart renderer puts ' +
      'the category in the title and capitalizes the four labels.',
    option: {
      tooltip: { trigger: 'item' },
      xAxis: { type: 'category', data: ['1/3', '1/4'] },
      yAxis: { type: 'value' },
      series: [
        {
          type: 'candlestick',
          name: 'Price',
          data: [
            [23.5, 25.1, 22.8, 25.6],
            [25.1, 24.4, 23.9, 25.8],
          ],
        },
      ],
    },
    dataIndex: 0,
  }),
  axisCase({
    id: 'tooltip-axis-multi-series',
    note:
      'Axis trigger: one defaultSeriesFormatTooltip per series with ' +
      'multipleSeries=true. Row order follows series declaration order.',
    option: {
      tooltip: { trigger: 'axis' },
      xAxis: { type: 'category', data: ['Mon', 'Tue', 'Wed'] },
      yAxis: { type: 'value' },
      series: [
        { type: 'bar', name: 'Sales', data: [10, 20, 30] },
        { type: 'line', name: 'Trend', data: [5, 15, 25] },
      ],
    },
    dataIndex: 1,
  }),
];

for (const c of tooltipCases) {
  if (!c.expected.rows.length) throw new Error(`${c.id}: empty expected rows`);
}

writeFileSync(
  resolve(outDir, 'tooltip_cases.json'),
  `${JSON.stringify(
    {
      source: `echarts@${echartsVersion}`,
      generatedBy: 'tools/gen_interaction_fixtures.mjs',
      method:
        'SSR chart + echarts/lib/component/tooltip/seriesFormatTooltip.js ' +
        'defaultSeriesFormatTooltip; pie percent from getDataParams().percent. ' +
        'expected = Dart renderer projection (documented deviations in ' +
        'SUPPORT.md §6).',
      cases: tooltipCases,
    },
    null,
    2,
  )}\n`,
);

// ---------------------------------------------------------------------------
// legend_cases.json
// ---------------------------------------------------------------------------

const legendOption = {
  legend: {
    left: 'center',
    top: 0,
    itemWidth: 25,
    itemHeight: 14,
    itemGap: 8,
    padding: 5,
    textStyle: { fontSize: 12, fontFamily: 'monospace' },
  },
  xAxis: { type: 'category', data: ['a', 'b', 'c'] },
  yAxis: { type: 'value' },
  series: [
    { type: 'line', name: 'Series Alpha', data: [1, 2, 3] },
    { type: 'line', name: 'Series Beta', data: [3, 2, 1] },
  ],
};

const legendLabels = legendOption.series.map((series) => series.name);

/** Reads `translate(x y)` from every SVG <text> whose body is a legend label. */
function parseLegendText(svg, labels) {
  const items = [];
  const pattern = /<text\b[^>]*transform="translate\(([-\d.]+) ([-\d.]+)\)"[^>]*>([^<]*)<\/text>/g;
  for (const match of svg.matchAll(pattern)) {
    const label = match[3];
    if (!labels.includes(label)) continue;
    items.push({ label, x: Number(match[1]), y: Number(match[2]) });
  }
  return items;
}

/**
 * Reads the invisible legend hit rect for each item from the zrender display
 * list. Rect geometry is relative to the item group; width/height are the
 * measured item box (ECharts includes a 1px bleed on the left edge).
 */
function parseLegendBoxes(chart, itemCount) {
  const boxes = [];
  for (const el of chart.getZr().storage.getDisplayList(true)) {
    const ecData = getECData(el);
    if (ecData.ssrType !== 'legend' || el.type !== 'rect') continue;
    const rect = el.getBoundingRect();
    boxes.push({ dataIndex: ecData.dataIndex, width: rect.width, height: rect.height });
  }
  boxes.sort((a, b) => a.dataIndex - b.dataIndex);
  if (boxes.length !== itemCount) {
    throw new Error(`expected ${itemCount} legend boxes, got ${boxes.length}`);
  }
  return boxes;
}

const { textItems, boxes, width, height } = withChart(
  legendOption,
  (chart) => {
    const svg = chart.renderToSVGString();
    return {
      textItems: parseLegendText(svg, legendLabels),
      boxes: parseLegendBoxes(chart, legendLabels.length),
      width: chart.getWidth(),
      height: chart.getHeight(),
    };
  },
  { width: 400, height: 300 },
);

if (textItems.length !== legendLabels.length) {
  throw new Error(`expected ${legendLabels.length} legend labels, got ${textItems.length}`);
}
for (let i = 0; i < textItems.length; i += 1) {
  if (textItems[i].label !== legendLabels[i]) {
    throw new Error(`legend order mismatch at ${i}: ${textItems[i].label}`);
  }
}

const legendItems = textItems.map((text, i) => ({
  label: text.label,
  x: text.x,
  y: text.y,
  width: boxes[i].width,
  height: boxes[i].height,
}));

writeFileSync(
  resolve(outDir, 'legend_cases.json'),
  `${JSON.stringify(
    {
      source: `echarts@${echartsVersion}`,
      generatedBy: 'tools/gen_interaction_fixtures.mjs',
      method:
        'SSR SVG renderer. Item x/y come from the SVG <text> transform; ' +
        'width/height come from the invisible legend hit rect in the zrender ' +
        'display list. textStyle.fontFamily=monospace makes zrender measure ' +
        'each glyph at 12px, the same advance the Flutter test font uses, so ' +
        'positions are comparable pixel for pixel. ECharts plain legend does ' +
        'not wrap in SSR (it overflows), so only the one-row case is exported; ' +
        'see SUPPORT.md §6. `echarts` contains only measured item ' +
        'boxes; `contract` contains option-derived layout locks, not ECharts ' +
        'measurements.',
      cases: [
        {
          id: 'legend-two-series',
          note:
            'Two line series, centered one-row legend. ECharts item boxes carry ' +
            'a 1px bleed on the left, so width and later-item x can differ from ' +
            'the Dart hit rect by up to 1px; the parity test allows that.',
          chart: { width, height },
          option: legendOption,
          echarts: {
            renderer: 'svg',
            // Only item boxes are read back from ECharts.
            items: legendItems,
          },
          // Option-derived layout locks, NOT ECharts measurements. These values
          // come from the legend option written above; the parity test uses them
          // to prove the Dart layout honors its declared contract.
          contract: {
            note:
              'Option-derived layout contract, not an ECharts measurement. ' +
              'rowHeight / rowGap / padding are copied from the legend option; ' +
              'boxHeight = rowHeight + padding * 2 for one row.',
            rowHeight: legendOption.legend.itemHeight,
            rowGap: legendOption.legend.itemGap,
            padding: legendOption.legend.padding,
            boxHeight:
              legendOption.legend.itemHeight + legendOption.legend.padding * 2,
          },
        },
      ],
    },
    null,
    2,
  )}\n`,
);

console.log(`wrote ${outDir}/tooltip_cases.json`);
console.log(`wrote ${outDir}/legend_cases.json`);

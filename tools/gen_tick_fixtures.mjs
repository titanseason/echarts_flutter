// Generates the axis tick reference fixtures from a real ECharts runtime.
//
// Usage:
//   cd tools && npm install && node gen_tick_fixtures.mjs
//
// Writes:
//   test/fixtures/axis/linear_cases.json
//   test/fixtures/axis/time_cases.json
//
// The point of this script is that no expected tick value is ever typed by
// hand: every `echartsTicks` entry below comes out of the ECharts SSR build
// that is pinned in tools/package.json.
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

import * as echarts from 'echarts';

const here = dirname(fileURLToPath(import.meta.url));
const outDir = resolve(here, '../test/fixtures/axis');

const chart = echarts.init(null, null, {
  renderer: 'svg',
  ssr: true,
  width: 600,
  height: 400,
});

/**
 * Reads the axis scale ticks for one axis option.
 *
 * A line series is always present: an axis with no series has an empty data
 * extent, which is not the situation these fixtures are meant to describe.
 */
function readTicks(axis, seriesData) {
  chart.setOption(
    {
      useUTC: true,
      xAxis: axis,
      yAxis: { type: 'value' },
      series: [{ type: 'line', data: seriesData ?? [] }],
    },
    { notMerge: true },
  );
  const axisModel = chart.getModel().getComponent('xAxis', 0);
  const ticks = axisModel.axis.scale.getTicks().map((tick) => tick.value);
  if (!ticks.length) {
    throw new Error(`axis produced no ticks: ${JSON.stringify(axis)}`);
  }
  return ticks;
}

// ---------------------------------------------------------------------------
// value axis cases
// ---------------------------------------------------------------------------

/**
 * `scale` (when present) is what the Dart test feeds to `LinearScale`.
 * For most cases it mirrors `axis`; the single-point cases need it because
 * ECharts derives the extent from the series data instead of `max`.
 */
const linearCases = [
  // baseline / splitNumber 3 / 5 / 10
  { id: 'linear-01', axis: { type: 'value', min: 0, max: 100, splitNumber: 5 } },
  { id: 'linear-02', axis: { type: 'value', min: 3, max: 97, splitNumber: 5 } },
  { id: 'linear-03', axis: { type: 'value', min: 3, max: 97, splitNumber: 3 } },
  { id: 'linear-04', axis: { type: 'value', min: 3, max: 97, splitNumber: 10 } },
  { id: 'linear-05', axis: { type: 'value', min: 0, max: 100, splitNumber: 3 } },
  { id: 'linear-06', axis: { type: 'value', min: 0, max: 100, splitNumber: 10 } },
  { id: 'linear-07', axis: { type: 'value', min: 0, max: 100, splitNumber: 1 } },
  { id: 'linear-08', axis: { type: 'value', min: 0, max: 360, splitNumber: 5 } },

  // negative domain
  { id: 'linear-09', axis: { type: 'value', min: -50, max: -5, splitNumber: 5 } },
  { id: 'linear-10', axis: { type: 'value', min: -100, max: -20, splitNumber: 10 } },
  { id: 'linear-11', axis: { type: 'value', min: -3.7, max: -0.2, splitNumber: 3 } },

  // crossing zero
  { id: 'linear-12', axis: { type: 'value', min: -37, max: 42, splitNumber: 5 } },
  { id: 'linear-13', axis: { type: 'value', min: -0.5, max: 0.5, splitNumber: 4 } },
  { id: 'linear-14', axis: { type: 'value', min: -1200, max: 3400, splitNumber: 6 } },
  { id: 'linear-15', axis: { type: 'value', min: -1, max: 1, splitNumber: 10 } },

  // single point (zero span)
  { id: 'linear-16', axis: { type: 'value', min: 0, max: 0, splitNumber: 5 } },
  {
    id: 'linear-17',
    axis: { type: 'value', min: 20, scale: true },
    series: [[20, 1]],
    scale: { min: 20, max: 20, splitNumber: 5 },
  },
  {
    id: 'linear-18',
    axis: { type: 'value', min: -20, scale: true },
    series: [[-20, 1]],
    scale: { min: -20, max: -20, splitNumber: 5 },
  },

  // small ranges
  { id: 'linear-19', axis: { type: 'value', min: 0.001, max: 0.009, splitNumber: 5 } },
  { id: 'linear-20', axis: { type: 'value', min: 0.1, max: 0.3, splitNumber: 3 } },
  { id: 'linear-21', axis: { type: 'value', min: 5.5, max: 6.8, splitNumber: 5 } },
  { id: 'linear-22', axis: { type: 'value', min: 0, max: 0.0009, splitNumber: 5 } },

  // large ranges
  { id: 'linear-23', axis: { type: 'value', min: 0, max: 1000000, splitNumber: 5 } },
  { id: 'linear-24', axis: { type: 'value', min: 123456789, max: 987654321, splitNumber: 5 } },
  { id: 'linear-25', axis: { type: 'value', min: 1000000000, max: 10000000000, splitNumber: 6 } },
  { id: 'linear-26', axis: { type: 'value', min: -1000000, max: 1000000, splitNumber: 8 } },

  // explicit interval
  { id: 'linear-27', axis: { type: 'value', min: 0, max: 100, interval: 7 } },
  { id: 'linear-28', axis: { type: 'value', min: 3, max: 97, interval: 25 } },
  { id: 'linear-29', axis: { type: 'value', min: -10, max: 10, interval: 3 } },
  { id: 'linear-30', axis: { type: 'value', min: 0, max: 1, interval: 0.25 } },
  { id: 'linear-31', axis: { type: 'value', min: 0, max: 100, interval: 30 } },

  // minInterval / maxInterval
  { id: 'linear-32', axis: { type: 'value', min: 0, max: 10, splitNumber: 10, minInterval: 3 } },
  { id: 'linear-33', axis: { type: 'value', min: 0, max: 100, splitNumber: 5, maxInterval: 2 } },
  {
    id: 'linear-34',
    axis: { type: 'value', min: 0, max: 100, splitNumber: 5, minInterval: 3, maxInterval: 8 },
  },
  { id: 'linear-35', axis: { type: 'value', min: 0, max: 1, splitNumber: 10, minInterval: 0.3 } },

  // reversed domain and odd spans
  { id: 'linear-36', axis: { type: 'value', min: 97, max: 3, splitNumber: 5 } },
  { id: 'linear-37', axis: { type: 'value', min: -97, max: -3, splitNumber: 7 } },

  // explicit interval whose min already sits on the interval grid
  { id: 'linear-38', axis: { type: 'value', min: 0, max: 97, interval: 25 } },
  { id: 'linear-39', axis: { type: 'value', min: 99, max: 200, interval: 33 } },

  // auto extent: ECharts expands an un-fixed end outward to the interval grid
  {
    id: 'linear-40',
    axis: { type: 'value', splitNumber: 5 },
    series: [[150, 0], [230, 1], [224, 2], [218, 3], [135, 4], [147, 5], [260, 6]],
    scale: { min: 0, max: 260, splitNumber: 5, autoMin: true, autoMax: true },
  },
  {
    id: 'linear-41',
    axis: { type: 'value', splitNumber: 5, max: 260 },
    series: [[150, 0], [230, 1], [224, 2], [218, 3], [135, 4], [147, 5], [260, 6]],
    scale: { min: 0, max: 260, splitNumber: 5, autoMin: true, autoMax: false },
  },
  {
    id: 'linear-42',
    axis: { type: 'value', splitNumber: 5, min: 20 },
    series: [[35, 0], [240, 1], [260, 2]],
    scale: { min: 20, max: 260, splitNumber: 5, autoMin: false, autoMax: true },
  },
];

// ---------------------------------------------------------------------------
// time axis cases
// ---------------------------------------------------------------------------

const ms = (iso) => +new Date(iso);

/**
 * ECharts default splitNumber for a time axis is 10 (`TimeScale#calcNiceTicks`
 * falls back to 10), and this package defaults to 5, so every case states 10
 * explicitly and the Dart test constructs `TimeScale(splitNumber: 10)`.
 *
 * `max` is deliberately never aligned to the tick grid: `TimeScale#getTicks`
 * pushes `extent[1]` itself as the last tick, so an aligned max would be the
 * extent tick only and there would be nothing to compare against.
 */
const timeCases = [
  // seconds
  { id: 'time-01', min: '2026-01-01T10:00:03Z', max: '2026-01-01T10:00:27Z' },
  { id: 'time-02', min: '2026-03-14T08:15:07Z', max: '2026-03-14T08:15:53Z' },
  { id: 'time-03', min: '2026-05-31T23:59:11Z', max: '2026-06-01T00:01:47Z' },

  // minutes
  { id: 'time-04', min: '2026-01-01T10:03:12Z', max: '2026-01-01T10:37:41Z' },
  { id: 'time-05', min: '2026-07-04T10:41:09Z', max: '2026-07-04T11:23:37Z' },
  { id: 'time-06', min: '2026-01-01T01:10:07Z', max: '2026-01-01T03:40:53Z' },

  // hours
  { id: 'time-07', min: '2026-01-01T00:12:00Z', max: '2026-01-01T06:37:00Z' },
  { id: 'time-08', min: '2026-12-31T21:07:00Z', max: '2027-01-01T04:53:00Z' },
  { id: 'time-09', min: '2026-02-11T09:41:00Z', max: '2026-02-12T03:19:00Z' },

  // days
  { id: 'time-10', min: '2026-03-03T05:00:00Z', max: '2026-03-17T19:00:00Z' },
  { id: 'time-11', min: '2026-03-02T05:00:00Z', max: '2026-03-21T19:47:00Z' },

  // months
  { id: 'time-12', min: '2025-01-15T00:00:00Z', max: '2026-11-10T00:00:00Z' },
  { id: 'time-13', min: '2024-02-10T00:00:00Z', max: '2026-11-20T00:00:00Z' },

  // years
  { id: 'time-14', min: '2016-05-10T00:00:00Z', max: '2030-02-20T00:00:00Z' },
  { id: 'time-15', min: '2019-12-31T12:00:00Z', max: '2028-01-02T12:00:00Z' },

  // month ranges that cross a year boundary
  { id: 'time-16', min: '2024-05-10T00:00:00Z', max: '2026-02-20T00:00:00Z' },
  { id: 'time-17', min: '2025-08-14T00:00:00Z', max: '2027-05-09T00:00:00Z' },
];

// ---------------------------------------------------------------------------

const linearOutput = {
  source: `echarts@${echarts.version}`,
  generatedBy: 'tools/gen_tick_fixtures.mjs',
  useUTC: true,
  derivation:
    'expectedTicks === echartsTicks. Explicit min/max are fixed endpoints; '
    + 'un-fixed ends are expanded outward to the interval grid by '
    + 'IntervalScale#calcNiceExtent (e.g. 0..260 -> 0..300).',
  cases: linearCases.map((c) => {
    const scaleArgs = c.scale ?? {
      min: c.axis.min,
      max: c.axis.max,
      splitNumber: c.axis.splitNumber,
      interval: c.axis.interval,
      minInterval: c.axis.minInterval,
      maxInterval: c.axis.maxInterval,
      autoMin: c.axis.min == null,
      autoMax: c.axis.max == null,
    };
    const echartsTicks = readTicks(c.axis, c.series);
    const out = { id: c.id, axis: c.axis, echartsTicks, expectedTicks: echartsTicks };
    if (c.series) {
      out.series = c.series;
    }
    if (c.scale) {
      out.scale = scaleArgs;
    }
    return out;
  }),
};

const timeOutput = {
  source: `echarts@${echarts.version}`,
  generatedBy: 'tools/gen_tick_fixtures.mjs',
  useUTC: true,
  splitNumber: 10,
  derivation:
    'TimeScale#getTicks returns [extent[0], ...innerTicks, extent[1]]: the two '
    + 'extent entries are unaligned endpoint markers that this package '
    + 'deliberately does not emit (see lib/src/coord/time_scale.dart). '
    + 'expectedTicks = echartsTicks with those two entries stripped; the test '
    + 're-derives and cross-checks the strip from echartsTicks.',
  cases: timeCases.map((c) => {
    const axis = { type: 'time', min: ms(c.min), max: ms(c.max), splitNumber: 10 };
    const echartsTicks = readTicks(axis, []);
    if (echartsTicks[0] !== axis.min || echartsTicks[echartsTicks.length - 1] !== axis.max) {
      throw new Error(`${c.id}: extent endpoints were not emitted by echarts`);
    }
    const expectedTicks = echartsTicks.slice(1, -1);
    if (!expectedTicks.length) {
      throw new Error(`${c.id}: no inner ticks`);
    }
    return { id: c.id, axis, echartsTicks, expectedTicks };
  }),
};

mkdirSync(outDir, { recursive: true });
for (const [name, payload] of [
  ['linear_cases.json', linearOutput],
  ['time_cases.json', timeOutput],
]) {
  writeFileSync(resolve(outDir, name), `${JSON.stringify(payload, null, 2)}\n`);
  console.log(`${name}: ${payload.cases.length} cases (${payload.source})`);
}

// The SSR chart keeps zrender internals alive; exit explicitly so `npm run`
// does not hang.
process.exit(0);

// Converts every local official ECharts example option source to JSON in a
// deterministic Node `vm` sandbox and records what can / cannot be verified.
//
// Usage:
//   node tools/scan_official_coverage.mjs [--out <dir>]
//
// Inputs (offline, no network):
//   example/assets/official/examples.json
//   example/assets/official/options/<id>.js
//
// Outputs:
//   tools/coverage/manifest.json
//   tools/coverage/options/<id>.json  (gitignored; regenerated on demand)
//
// Hard rules:
// - 3D / GL / map / geo categories are excluded by id (66 unique ids).
// - Remote data loaders ($.get / $.getJSON / $.when / XHR / fetch) are never
//   stubbed: the case is `blocked:data`. ecStat / d3 / other runtime libraries
//   are `blocked:library`. We do not fabricate zero/empty data.
// - Timers are not executed: any setTimeout / setInterval / rAF source is
//   `blocked:dynamic`. One option is captured from a top-level assignment or
//   exactly one myChart.setOption call; multiple calls are dynamic too.
// - Functions that affect data or geometry make a case non-verifiable. Only
//   presentation-only functions (formatter / tooltip / label text) may be
//   stripped and marked in `stripped`.
// - Seeded PRNG by official id, frozen Date in UTC, fresh vm context per case,
//   sorted ids, atomic writes. Two runs must be byte-identical.
// - Floats are quantized to 14 significant digits before JSON / hashing because
//   Math.sin / Math.cos can differ in the last bits between V8 versions.
//   (15 was not enough: line-function still drifted between macOS arm64 and
//   Linux x64 in trial run 42426876753, so tightened by one digit.)
//   Integers (including safe integers of any magnitude) are kept verbatim;
//   non-finite values are rejected with one stable message (never serialized).
// - Large datasets are rejected before or during execution with deterministic
//   limits, never by wall-clock duration. The 30s vm timeout is only a last
//   resort for unknown pathological sources; static preflight + the in-sandbox
//   allocation guard are the deterministic classification basis.
// - Scan results are cached by source + scanner fingerprint + vm timeout
//   (tools/coverage/cache, gitignored). A cache hit skips the vm entirely; a
//   changed source or timeout always misses because both are part of the key.
import { createHash } from 'node:crypto';
import { existsSync, readFileSync, mkdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '..');
const examplesPath = resolve(root, 'example/assets/official/examples.json');
const sourceDir = resolve(root, 'example/assets/official/options');
const scannerPath = fileURLToPath(import.meta.url);

const SCANNER_VERSION = 'official-option-scan-v3';
const CACHE_VERSION = 2;
const DEFAULT_VM_TIMEOUT_MS = 30000;
const MAX_OPTION_BYTES = 2 * 1024 * 1024;
const MAX_ARRAY_ITEMS = 100000;
const MAX_OPTION_NODES = 300000;
const MAX_DECLARED_DATA_POINTS = 100000;
const FLOAT_SIGNIFICANT_DIGITS = 14;

function positiveIntegerEnv(name, fallback) {
  const raw = process.env[name];
  if (raw === undefined || raw === '') return fallback;
  const value = Number(raw);
  if (!Number.isInteger(value) || value <= 0) {
    throw new Error(`${name} must be a positive integer (milliseconds)`);
  }
  return value;
}

const VM_TIMEOUT_MS = positiveIntegerEnv('COVERAGE_VM_TIMEOUT_MS', DEFAULT_VM_TIMEOUT_MS);

const EXCLUDED_CATEGORIES = new Set([
  'bar3D',
  'surface',
  'globe',
  'scatter3D',
  'lines3D',
  'graphGL',
  'map3D',
  'line3D',
  'scatterGL',
  'linesGL',
  'flowGL',
  'map',
  'geo',
]);

const FIXED_NOW = Date.UTC(2026, 0, 1, 0, 0, 0);
process.env.TZ = 'UTC';

function codeUnitCompare(a, b) {
  if (a < b) return -1;
  if (a > b) return 1;
  return 0;
}

function hashSeed(text) {
  let hash = 2166136261;
  for (let i = 0; i < text.length; i += 1) {
    hash ^= text.charCodeAt(i);
    hash = Math.imul(hash, 16777619);
  }
  return hash >>> 0;
}

function mulberry32(seed) {
  let state = seed >>> 0;
  return () => {
    state = (state + 0x6d2b79f5) | 0;
    let value = Math.imul(state ^ (state >>> 15), 1 | state);
    value = (value + Math.imul(value ^ (value >>> 7), 61 | value)) ^ value;
    return ((value ^ (value >>> 14)) >>> 0) / 4294967296;
  };
}

function fnv1aHex(text) {
  let hash = 2166136261;
  const bytes = Buffer.from(text, 'utf8');
  for (const byte of bytes) {
    hash ^= byte;
    hash = Math.imul(hash, 16777619);
  }
  return `fnv1a32:${(hash >>> 0).toString(16).padStart(8, '0')}`;
}

function sha256Hex(text) {
  return createHash('sha256').update(text, 'utf8').digest('hex');
}

class ScanLimitError extends Error {}

// Quantize generated floats so Math.sin / Math.cos last-bit differences between
// V8 versions cannot change JSON text or the option hash. 14 significant digits
// collapses differences smaller than ~1e-13 relative (1e5 + 1e-11 and 1e5 + 2e-11
// collapse to the same value) while staying far inside IEEE double precision. Safe
// integers are returned verbatim; larger integers go through the same
// significant-digit pass (finite, stable, never NaN / Infinity). `-0` becomes 0.
function normalizeNumber(value, path) {
  if (!Number.isFinite(value)) {
    throw new Error(`Non-finite number (NaN/Infinity) @ ${path || '<root>'}`);
  }
  if (value === 0) return 0; // also collapses -0
  if (Number.isSafeInteger(value)) return value;
  const quantized = Number(value.toPrecision(FLOAT_SIGNIFICANT_DIGITS));
  return quantized === 0 ? 0 : quantized;
}

function scannerFingerprint() {
  return sha256Hex(readFileSync(scannerPath, 'utf8')).slice(0, 16);
}

function cacheKeyFor(id, source, categories, scannerHash, timeoutMs = VM_TIMEOUT_MS) {
  return sha256Hex(
    [
      `cache:${CACHE_VERSION}`,
      `scanner:${SCANNER_VERSION}:${scannerHash}`,
      `id:${id}`,
      `categories:${[...categories].sort().join(',')}`,
      `timeout:${timeoutMs}`,
      source,
    ].join('\0'),
  ).slice(0, 16);
}

function cachePathFor(cacheDir, id, key) {
  return resolve(cacheDir, `${id}-${key}.json`);
}

function readCacheEntry(path, id, key) {
  if (!existsSync(path)) return null;
  try {
    const record = JSON.parse(readFileSync(path, 'utf8'));
    if (
      record.cacheVersion !== CACHE_VERSION ||
      record.id !== id ||
      record.key !== key ||
      !record.result
    ) {
      return null;
    }
    const result = record.result;
    if (typeof result.converted !== 'boolean') return null;
    if (!('blocked' in result) || !Array.isArray(result.stripped)) return null;
    if (result.converted) {
      if (typeof result.optionText !== 'string') return null;
      if (result.optionHash !== fnv1aHex(result.optionText)) return null;
      JSON.parse(result.optionText);
    } else if (typeof result.blocked !== 'string' || typeof result.error !== 'string') {
      return null;
    }
    return result;
  } catch {
    return null; // Corrupt/partial cache entries are misses, never fatal.
  }
}

function writeCacheEntry(path, id, key, result) {
  const record = { cacheVersion: CACHE_VERSION, id, key, result };
  writeAtomic(path, `${JSON.stringify(record)}\n`);
}

function writeAtomic(path, content) {
  const temporary = `${path}.tmp-${process.pid}`;
  writeFileSync(temporary, content, 'utf8');
  renameSync(temporary, path);
}

class FixedDate extends Date {
  constructor(...args) {
    super(...(args.length === 0 ? [FIXED_NOW] : args));
  }

  static now() {
    return FIXED_NOW;
  }

  toLocaleTimeString() {
    return '00:00:00';
  }

  toLocaleDateString() {
    return '2026/1/1';
  }

  toLocaleString() {
    return '2026/1/1 00:00:00';
  }
}

function noop() {}

function makeGradient(type, coords, colorStops, globalCoord) {
  const stops = Array.isArray(colorStops)
    ? colorStops.map((stop) => ({
        offset: stop?.offset ?? 0,
        color: stop?.color ?? 'transparent',
      }))
    : [];
  if (type === 'linear') {
    return {
      type: 'linear',
      x: coords[0],
      y: coords[1],
      x2: coords[2],
      y2: coords[3],
      colorStops: stops,
      global: Boolean(globalCoord),
    };
  }
  return {
    type: 'radial',
    x: coords[0],
    y: coords[1],
    r: coords[2],
    colorStops: stops,
    global: Boolean(globalCoord),
  };
}

class StubGraphicElement {
  constructor(props = {}) {
    Object.assign(this, props);
    this.shape = { ...(props.shape ?? {}) };
    this.style = { ...(props.style ?? {}) };
  }

  setShape(shape) {
    Object.assign(this.shape, shape);
    return this;
  }

  setStyle(style) {
    Object.assign(this.style, style);
    return this;
  }

  attr() {
    return this;
  }

  on() {
    return this;
  }

  off() {
    return this;
  }

  animate() {
    return this;
  }

  stopAnimation() {
    return this;
  }

  remove() {}

  add() {}

  getBoundingRect() {
    throw new Error('getBoundingRect() is not in the static scan subset');
  }
}

function pad(value) {
  return String(value).padStart(2, '0');
}

function formatTimeValue(pattern, value, bracedTwelveHour = false) {
  const date = value instanceof Date ? value : new FixedDate(value);
  if (Number.isNaN(date.getTime())) return '';
  const hour12 = date.getUTCHours() % 12 || 12;
  const tokens = {
    '{yyyy}': String(date.getUTCFullYear()),
    '{yy}': String(date.getUTCFullYear()).slice(-2),
    '{MM}': pad(date.getUTCMonth() + 1),
    '{M}': String(date.getUTCMonth() + 1),
    '{dd}': pad(date.getUTCDate()),
    '{d}': String(date.getUTCDate()),
    '{HH}': pad(date.getUTCHours()),
    '{H}': String(date.getUTCHours()),
    '{hh}': pad(bracedTwelveHour ? hour12 : date.getUTCHours()),
    '{h}': String(bracedTwelveHour ? hour12 : date.getUTCHours()),
    '{mm}': pad(date.getUTCMinutes()),
    '{m}': String(date.getUTCMinutes()),
    '{ss}': pad(date.getUTCSeconds()),
    '{s}': String(date.getUTCSeconds()),
  };
  let output = String(pattern);
  for (const [token, replacement] of Object.entries(tokens)) {
    output = output.split(token).join(replacement);
  }
  return output
    .replace(/yyyy/g, String(date.getUTCFullYear()))
    .replace(/yy/g, String(date.getUTCFullYear()).slice(-2))
    .replace(/MM/g, pad(date.getUTCMonth() + 1))
    .replace(/dd/g, pad(date.getUTCDate()))
    .replace(/HH/g, pad(date.getUTCHours()))
    .replace(/hh/g, pad(date.getUTCHours()))
    .replace(/mm/g, pad(date.getUTCMinutes()))
    .replace(/ss/g, pad(date.getUTCSeconds()));
}

function linearMap(value, domainMin, domainMax, rangeMin, rangeMax) {
  if (domainMax === domainMin) return rangeMin;
  return rangeMin + ((value - domainMin) / (domainMax - domainMin)) * (rangeMax - rangeMin);
}

function deepMerge(...objects) {
  const output = {};
  for (const object of objects) {
    if (!object || typeof object !== 'object') continue;
    for (const [key, value] of Object.entries(object)) {
      if (value && typeof value === 'object' && !Array.isArray(value)) {
        output[key] = deepMerge(output[key], value);
      } else {
        output[key] = value;
      }
    }
  }
  return output;
}

function makeSandbox(id) {
  const prng = mulberry32(hashSeed(id));
  const sandboxMath = Object.create(Math);
  Object.defineProperty(sandboxMath, 'random', {
    value: prng,
    writable: true,
    configurable: true,
  });

  const state = { setOptionCalls: [], handlers: 0, zrHandlers: 0 };
  const chartStub = new Proxy(
    {},
    {
      get(target, prop) {
        if (prop === 'getWidth') return () => 800;
        if (prop === 'getHeight') return () => 520;
        if (prop === 'getOption') {
          return () => {
            throw new Error('myChart.getOption() is not in the static scan subset');
          };
        }
        if (prop === 'getDom') return () => ({ style: {} });
        if (prop === 'getZr') {
          return () =>
            new Proxy(
              {},
              {
                get(_, zrProp) {
                  if (typeof zrProp === 'symbol') return undefined;
                  if (zrProp === 'on') {
                    return () => {
                      state.zrHandlers += 1;
                      return chartStub;
                    };
                  }
                  return () => chartStub;
                },
              },
            );
        }
        if (prop === 'setOption') {
          return (option) => {
            state.setOptionCalls.push(option);
            return chartStub;
          };
        }
        if (prop === 'on') {
          return () => {
            state.handlers += 1;
            return chartStub;
          };
        }
        if (typeof prop === 'symbol') return undefined;
        return () => chartStub;
      },
    },
  );

  const gradient = (type) =>
    function GradientStub(...args) {
      if (type === 'linear') {
        return makeGradient('linear', [args[0], args[1], args[2], args[3]], args[4], args[5]);
      }
      return makeGradient('radial', [args[0], args[1], args[2]], args[3], args[4]);
    };

  const echarts = {
    graphic: {
      LinearGradient: gradient('linear'),
      RadialGradient: gradient('radial'),
      Image: StubGraphicElement,
      Rect: StubGraphicElement,
      Circle: StubGraphicElement,
      Polygon: StubGraphicElement,
      Text: StubGraphicElement,
      Group: StubGraphicElement,
      clipRectByRect: (rect) => rect,
    },
    format: {
      addCommas: (value) => String(value).replace(/\B(?=(\d{3})+(?!\d))/g, ','),
      encodeHTML: (value) => String(value),
      formatTime: formatTimeValue,
      getTextRect: () => {
        throw new Error('getTextRect() is not in the static scan subset');
      },
    },
    number: {
      round: (value, precision = 0) => {
        const factor = 10 ** precision;
        return Math.round(value * factor) / factor;
      },
      parseDate: (value) => (value instanceof Date ? value.getTime() : new Date(value).getTime()),
      linearMap,
    },
    time: {
      parse: (value) => new Date(value).getTime(),
      format: (value, pattern) => formatTimeValue(pattern, value, true),
      roundTime: (value) => value,
    },
    color: {
      lift: (color) => color,
      modifyHSL: (color) => color,
    },
    util: {
      clone: (value) => JSON.parse(JSON.stringify(value)),
      each: (collection, callback) => {
        if (Array.isArray(collection)) {
          collection.forEach((item, index, array) => callback(item, index, array));
        } else if (collection && typeof collection === 'object') {
          Object.keys(collection).forEach((key) => callback(collection[key], key, collection));
        }
        return collection;
      },
      extend: (...objects) => Object.assign(...objects),
      merge: (...objects) => deepMerge(...objects),
    },
  };

  const documentStub = {
    createElement: () => ({ style: {}, getContext: () => null, toDataURL: () => '' }),
    getElementById: () => null,
    querySelector: () => null,
    addEventListener: noop,
    removeEventListener: noop,
    body: { style: {} },
  };
  const windowStub = {
    document: documentStub,
    devicePixelRatio: 1,
    innerWidth: 800,
    innerHeight: 520,
    addEventListener: noop,
    removeEventListener: noop,
    alert: noop,
  };

  const sandbox = {
    option: undefined,
    myChart: chartStub,
    echarts,
    CDN_PATH: '',
    ROOT_PATH: '',
    app: { config: {}, configParameters: {} },
    document: documentStub,
    window: windowStub,
    console: { log: noop, warn: noop, error: noop, info: noop, debug: noop },
    Math: sandboxMath,
    Date: FixedDate,
  };
  windowStub.window = windowStub;
  sandbox.global = sandbox;
  sandbox.self = sandbox;
  return { sandbox, state };
}

// Deterministic in-sandbox allocation guard. It fires before the wall-clock
// timeout for the known "generate 500k points" examples, so slow and fast
// machines classify them the same way.
const SANDBOX_GUARD_SOURCE = `
(() => {
  const maxItems = ${MAX_ARRAY_ITEMS};
  const fail = (length) => {
    const error = new Error('__coverage_scan_limit__:' + length);
    error.name = 'CoverageScanLimit';
    throw error;
  };
  const wrapped = new Set();
  for (const name of [
    'Array',
    'Float32Array',
    'Float64Array',
    'Int8Array',
    'Int16Array',
    'Int32Array',
    'Uint8Array',
    'Uint16Array',
    'Uint32Array'
  ]) {
    const Original = globalThis[name];
    if (typeof Original !== 'function' || wrapped.has(Original)) continue;
    wrapped.add(Original);
    globalThis[name] = new Proxy(Original, {
      construct(target, args, newTarget) {
        const first = args[0];
        const length = typeof first === 'number'
          ? first
          : (first && typeof first.length === 'number' ? first.length : 0);
        if (length > maxItems) fail(length);
        return Reflect.construct(target, args, newTarget);
      }
    });
  }
  const push = Array.prototype.push;
  Array.prototype.push = function (...items) {
    if (this.length + items.length > maxItems) fail(this.length + items.length);
    return push.apply(this, items);
  };
})();
`;

const DROP = Symbol('drop');

function classifyStrippedPath(path) {
  const normal = path.toLowerCase();
  const leaf = normal.split('.').pop() ?? '';
  if (
    leaf.includes('formatter') ||
    leaf.includes('label') ||
    leaf.includes('color') ||
    leaf.includes('style') ||
    leaf.includes('tooltip') ||
    leaf.includes('opacity') ||
    leaf.includes('font')
  ) {
    return 'presentation';
  }
  if (
    /(^|\.)series\[\d+\]\.data($|\.)/.test(normal) ||
    normal.includes('dataset.source') ||
    normal.includes('dataset.transform') ||
    normal.endsWith('.source') ||
    normal.includes('.data[')
  ) {
    return 'data';
  }
  if (
    normal.includes('symbolsize') ||
    normal.includes('symboloffset') ||
    normal.includes('symbolrotate') ||
    normal.includes('borderradius') ||
    normal.includes('barwidth') ||
    normal.includes('barheight') ||
    normal.includes('linewidth') ||
    normal.includes('coordinate')
  ) {
    return 'geometry';
  }
  if (
    normal.includes('formatter') ||
    normal.includes('tooltip') ||
    normal.includes('label') ||
    normal.includes('animationdelay') ||
    normal.includes('animationduration') ||
    normal.includes('animationeasing') ||
    normal.includes('onclick') ||
    normal.includes('ondblclick') ||
    normal.includes('onmouse') ||
    normal.includes('title') ||
    normal.includes('legend') ||
    normal.includes('visualmap') ||
    normal.includes('color') ||
    normal.includes('style') ||
    normal.includes('opacity') ||
    normal.includes('font') ||
    normal.endsWith('.position') ||
    normal.endsWith('.offset')
  ) {
    return 'presentation';
  }
  if (
    normal.includes('layout') ||
    normal.includes('position') ||
    normal.includes('offset') ||
    normal.includes('radius') ||
    normal.includes('center') ||
    normal.includes('width') ||
    normal.includes('height') ||
    normal.includes('graphic')
  ) {
    return 'geometry';
  }
  return 'unknown';
}

function sanitize(value, stripped, path, seen, budget) {
  budget.nodes += 1;
  if (budget.nodes > MAX_OPTION_NODES) {
    throw new ScanLimitError(
      `Too many option nodes (over ${MAX_OPTION_NODES}); exceeds the static scan limit`,
    );
  }
  if (typeof value === 'function') {
    stripped.push({ path: path || '<root>', kind: classifyStrippedPath(path) });
    return DROP;
  }
  if (value === undefined) return DROP;
  if (value === null) return null;
  if (typeof value === 'string' || typeof value === 'boolean') return value;
  if (typeof value === 'number') {
    return normalizeNumber(value, path);
  }
  if (typeof value === 'bigint') return normalizeNumber(Number(value), path);
  if (value instanceof Date) return value.toISOString();
  if (ArrayBuffer.isView(value) && !(value instanceof DataView) && typeof value.length === 'number') {
    if (value.length > MAX_ARRAY_ITEMS) {
      throw new ScanLimitError(
        `Too many typed array elements (${value.length} items); exceeds the static scan limit (${MAX_ARRAY_ITEMS})`,
      );
    }
    return Array.from(value, (item) => sanitize(item, stripped, path, seen, budget));
  }
  if (Array.isArray(value)) {
    if (value.length > MAX_ARRAY_ITEMS) {
      throw new ScanLimitError(
        `Too many array elements (${value.length} items); exceeds the static scan limit (${MAX_ARRAY_ITEMS})`,
      );
    }
    if (seen.has(value)) throw new Error(`Circular reference @ ${path || '<root>'}`);
    seen.add(value);
    const output = [];
    for (let i = 0; i < value.length; i += 1) {
      const item = sanitize(value[i], stripped, `${path}[${i}]`, seen, budget);
      // ECharts treats undefined array slots as gaps; keep the index stable.
      output.push(item === DROP ? null : item);
    }
    seen.delete(value);
    return output;
  }
  if (typeof value.__scanBrowserObject === 'string') {
    throw new Error(`Browser runtime object cannot be JSON-serialized: ${value.__scanBrowserObject}`);
  }
  const tag = Object.prototype.toString.call(value);
  if (tag !== '[object Object]') {
    throw new Error(`Unsupported object type @ ${path || '<root>'}: ${tag}`);
  }
  if (seen.has(value)) throw new Error(`Circular reference @ ${path || '<root>'}`);
  seen.add(value);
  const output = {};
  for (const key of Object.keys(value)) {
    const item = sanitize(value[key], stripped, path ? `${path}.${key}` : key, seen, budget);
    if (item !== DROP) output[key] = item;
  }
  seen.delete(value);
  return output;
}

function findTransforms(option) {
  let found = null;
  const seen = new WeakSet();
  const visit = (value) => {
    if (found || !value || typeof value !== 'object') return;
    if (seen.has(value)) return;
    seen.add(value);
    if (Array.isArray(value)) {
      value.forEach(visit);
      return;
    }
    for (const [key, item] of Object.entries(value)) {
      if (key === 'transform') {
        found = 'dataset.transform';
        return;
      }
      visit(item);
    }
  };
  visit(option);
  return found;
}

function seriesList(option) {
  if (Array.isArray(option.series)) return option.series;
  if (option.series && typeof option.series === 'object') return [option.series];
  return [];
}

function dataValueHasNonZero(value) {
  if (typeof value === 'number') return Number.isFinite(value) && value !== 0;
  if (typeof value === 'string') {
    const number = Number(value);
    return Number.isFinite(number) && number !== 0;
  }
  if (!value || typeof value !== 'object') return false;
  if (Array.isArray(value)) return value.some((item) => dataValueHasNonZero(item));
  if ('value' in value) return dataValueHasNonZero(value.value);
  if ('x' in value || 'y' in value) {
    return dataValueHasNonZero(value.x) || dataValueHasNonZero(value.y);
  }
  if (value.children) return dataValueHasNonZero(value.children);
  return false;
}

// Dataset object rows carry values under arbitrary dimension keys (e.g.
// `{product:'Tea', 2015: 43.3}`), so every primitive counts.
function anyPrimitiveHasNonZero(value) {
  if (typeof value === 'number') return Number.isFinite(value) && value !== 0;
  if (typeof value === 'string') {
    const number = Number(value);
    return Number.isFinite(number) && number !== 0;
  }
  if (!value || typeof value !== 'object') return false;
  if (Array.isArray(value)) return value.some((item) => anyPrimitiveHasNonZero(item));
  return Object.values(value).some((item) => anyPrimitiveHasNonZero(item));
}

function hasNonZeroData(option) {
  if (option.dataset) {
    const datasets = Array.isArray(option.dataset) ? option.dataset : [option.dataset];
    for (const dataset of datasets) {
      if (dataset && anyPrimitiveHasNonZero(dataset.source)) return true;
    }
  }
  for (const series of seriesList(option)) {
    if (!series || typeof series !== 'object') continue;
    for (const key of ['data', 'nodes', 'links', 'edges']) {
      if (dataValueHasNonZero(series[key])) return true;
    }
  }
  return false;
}

function dataProblem(option) {
  const series = seriesList(option);
  if (series.length === 0) return 'option has no series (components only)';
  if (option.dataset) {
    const datasets = Array.isArray(option.dataset) ? option.dataset : [option.dataset];
    for (const dataset of datasets) {
      if (dataset && dataset.source !== undefined) {
        const source = dataset.source;
        if (Array.isArray(source) && source.length > 0) return null;
        if (source && typeof source === 'object' && Object.keys(source).length > 0) return null;
      }
    }
  }
  const hasData = series.some((item) => {
    if (!item || typeof item !== 'object') return false;
    for (const key of ['data', 'nodes', 'links', 'edges']) {
      const data = item[key];
      if (Array.isArray(data) && data.length > 0) return true;
      if (data && typeof data === 'object' && !Array.isArray(data)) return true;
    }
    return false;
  });
  return hasData ? null : 'option has no series data (may depend on remote/async data)';
}

function hasMainContent(option) {
  if (option.timeline || option.baseOption) return 'timeline';
  if (option.geo) return 'geo';
  const series = seriesList(option);
  if (option.graphic && series.length === 0) return 'graphic';
  return null;
}

function firstLine(error) {
  const message = error && error.message ? error.message : String(error);
  const index = message.indexOf('\n');
  return index < 0 ? message : message.slice(0, index);
}

const REMOTE_DATA = [
  /\$\.\s*(get|getJSON|getScript|ajax|when)\b/,
  /\bXMLHttpRequest\b/,
  /\bfetch\s*\(/,
  /\bnew\s+Image\s*\(/,
  /\bd3\.json\b/,
];
const LIBRARY = [/\becStat\b/, /\bd3\./, /\bL\./, /\bproj4\b/, /\bTHREE\b/, /\$\s*[.(]/];
const TIMERS = [/\bsetTimeout\s*\(/, /\bsetInterval\s*\(/, /\brequestAnimationFrame\s*\(/];
const GEO_SOURCE = [/registerMap/, /coordinateSystem\s*:\s*['"]geo/, /geoIndex/, /\bgeo\s*:/];
const DYNAMIC_MARKUP = [/\bdocument\b/, /\bnew\s+Image\s*\(/, /\bcreateElement\s*\(/];
const DECLARED_COUNT = /\b(?:const|let|var)\s+([A-Za-z_$][A-Za-z0-9_$]*(?:count|size|length|num|total|len|points?)[A-Za-z0-9_$]*)\s*=\s*([0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)\s*;/gi;

// Static, machine-independent rejection for examples that declare a huge
// dataset up front (bar-large: 5e5 points, candlestick-large: 2e5). Executing
// them is correct but slow, and a slow runner used to turn the same source into
// a timeout (`blocked:parse`). This guard never looks at elapsed time.
function preflightLargeData(source) {
  for (const match of source.matchAll(DECLARED_COUNT)) {
    const name = match[1];
    const count = Number(match[2]);
    if (!Number.isFinite(count) || count < MAX_DECLARED_DATA_POINTS) continue;
    const escaped = name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const drivesLoop = new RegExp(`<\\s*${escaped}\\b`).test(source);
    const allocates = new RegExp(
      `new\\s+(?:Array|Float(?:32|64)Array|Int(?:8|16|32)Array|Uint(?:8|16|32)Array)\\s*\\(\\s*${escaped}\\b`,
    ).test(source);
    const passedToGenerator = new RegExp(`\\b${escaped}\\b\\s*\\)`).test(source);
    if (drivesLoop || allocates || passedToGenerator) {
      return { count, name };
    }
  }
  return null;
}

function blockedBeforeRun(source) {
  if (REMOTE_DATA.some((pattern) => pattern.test(source))) {
    return { blocked: 'data', error: 'Depends on remote data ($.get/$.getJSON/$.when/XHR/fetch); not executed' };
  }
  if (LIBRARY.some((pattern) => pattern.test(source))) {
    return { blocked: 'library', error: 'Depends on ecStat / d3 / external libraries; static scan does not execute' };
  }
  if (TIMERS.some((pattern) => pattern.test(source))) {
    return { blocked: 'dynamic', error: 'Uses timers (setTimeout/setInterval/rAF); the first-frame option cannot be used as a validation sample' };
  }
  if (GEO_SOURCE.some((pattern) => pattern.test(source))) {
    return { blocked: 'content', error: 'Uses geo / registerMap; map examples are excluded' };
  }
  if (/\bregisterTransform\b/.test(source)) {
    return { blocked: 'content', error: 'Uses registerTransform; the static JSON does not contain transform results' };
  }
  if (DYNAMIC_MARKUP.some((pattern) => pattern.test(source))) {
    return { blocked: 'content', error: 'Depends on browser DOM / Image; cannot be reproduced statically' };
  }
  return null;
}

function convert(id, source, categories) {
  const early = blockedBeforeRun(source);
  if (early) return { converted: false, ...early };
  const large = preflightLargeData(source);
  if (large) {
    return {
      converted: false,
      blocked: 'content',
      error:
        `The example declares ${large.count} data points (${large.name}), ` +
        `exceeding the static scan limit (${MAX_DECLARED_DATA_POINTS}); not executed`,
    };
  }

  const { sandbox, state } = makeSandbox(id);
  vm.createContext(sandbox, { name: `coverage:${id}` });
  try {
    vm.runInContext(SANDBOX_GUARD_SOURCE, sandbox, {
      filename: 'scan-guard.js',
      timeout: VM_TIMEOUT_MS,
      breakOnSigint: false,
    });
    new vm.Script(source, { filename: `${id}.js` }).runInContext(sandbox, {
      timeout: VM_TIMEOUT_MS,
      breakOnSigint: false,
    });
  } catch (error) {
    const message = firstLine(error);
    const limit = message.match(/__coverage_scan_limit__:(\d+)/);
    if (limit) {
      return {
        converted: false,
        blocked: 'content',
        error: `Data volume too large (${limit[1]} points); exceeds the static scan limit (${MAX_ARRAY_ITEMS}); aborted`,
      };
    }
    return { converted: false, blocked: 'parse', error: `Execution failed: ${message}` };
  }

  if (state.setOptionCalls.length > 1) {
    return { converted: false, blocked: 'dynamic', error: 'Multiple myChart.setOption calls; this is a dynamically updating example' };
  }

  let raw = sandbox.option;
  let captureMode = 'option';
  if (raw === undefined && state.setOptionCalls.length === 1) {
    raw = state.setOptionCalls[0];
    captureMode = 'setOption';
  }
  if (raw === undefined || raw === null) {
    return { converted: false, blocked: 'parse', error: 'No option generated (no top-level assignment or single setOption)' };
  }
  if (typeof raw !== 'object' || Array.isArray(raw)) {
    return { converted: false, blocked: 'parse', error: 'option is not an object' };
  }

  const transform = findTransforms(raw);
  if (transform) {
    return { converted: false, blocked: 'content', error: `Contains ${transform}; the static JSON does not contain transform results` };
  }
  if (categories.includes('graphic') && raw.graphic) {
    return { converted: false, blocked: 'content', error: 'graphic is the main content of this example; the current catalog does not support it' };
  }
  const main = hasMainContent(raw);
  if (main) {
    return { converted: false, blocked: 'content', error: `Main content depends on ${main}; the current catalog does not support it` };
  }

  const stripped = [];
  let option;
  try {
    option = sanitize(raw, stripped, '', new Set(), { nodes: 0 });
  } catch (error) {
    if (error instanceof ScanLimitError) {
      return { converted: false, blocked: 'content', error: error.message };
    }
    return { converted: false, blocked: 'parse', error: firstLine(error) };
  }
  if (!option || typeof option !== 'object' || Array.isArray(option)) {
    return { converted: false, blocked: 'parse', error: 'option is not an object' };
  }

  const problem = dataProblem(option);
  if (problem) return { converted: false, blocked: 'content', error: problem };
  if (!hasNonZeroData(option)) {
    return { converted: false, blocked: 'content', error: 'series data has no non-zero values (suspected empty or all-zero data)' };
  }

  const geometry = stripped.filter((item) => item.kind !== 'presentation');
  if (geometry.length > 0) {
    return {
      converted: true,
      blocked: 'function',
      error: `Stripped data/geometry functions: ${geometry[0].path}`,
      captureMode,
      seriesCount: seriesList(option).length,
      handlerCount: state.handlers,
      zrHandlerCount: state.zrHandlers,
      option,
      stripped,
    };
  }

  const bytes = Buffer.byteLength(JSON.stringify(option), 'utf8');
  if (bytes > MAX_OPTION_BYTES) {
    return {
      converted: false,
      blocked: 'content',
      error: `option too large (${(bytes / 1024 / 1024).toFixed(1)} MB); not included in the comparison catalog`,
    };
  }

  return {
    converted: true,
    blocked: null,
    error: null,
    captureMode,
    seriesCount: seriesList(option).length,
    handlerCount: state.handlers,
    zrHandlerCount: state.zrHandlers,
    option,
    stripped,
  };
}

function parseArgs(argv) {
  const options = {
    outDir: resolve(root, 'tools/coverage'),
    cacheDir: process.env.COVERAGE_CACHE_DIR
      ? resolve(process.env.COVERAGE_CACHE_DIR)
      : resolve(root, 'tools/coverage/cache'),
    useCache: true,
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--out' || arg === '--cache') {
      const value = argv[i + 1];
      if (!value) throw new Error(`${arg} requires a directory argument`);
      if (arg === '--out') options.outDir = resolve(value);
      else options.cacheDir = resolve(value);
      i += 1;
    } else if (arg === '--no-cache') {
      options.useCache = false;
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  return options;
}

function scanWithCache(id, source, categories, cache) {
  const key = cacheKeyFor(id, source, categories, cache.scannerHash);
  const path = cachePathFor(cache.dir, id, key);
  if (cache.enabled) {
    const cached = readCacheEntry(path, id, key);
    if (cached) {
      cache.hits += 1;
      return cached;
    }
    cache.misses += 1;
  }

  const result = convert(id, source, categories);
  const record = result.converted
    ? {
        converted: true,
        blocked: result.blocked,
        error: result.error,
        captureMode: result.captureMode,
        seriesCount: result.seriesCount,
        handlerCount: result.handlerCount,
        zrHandlerCount: result.zrHandlerCount,
        stripped: result.stripped,
        optionText: `${JSON.stringify(result.option, null, 2)}\n`,
        optionHash: null,
      }
    : {
        converted: false,
        blocked: result.blocked,
        error: result.error,
        captureMode: null,
        seriesCount: 0,
        handlerCount: 0,
        zrHandlerCount: 0,
        stripped: [],
        optionText: null,
        optionHash: null,
      };
  if (record.converted) record.optionHash = fnv1aHex(record.optionText);
  if (cache.enabled) {
    try {
      writeCacheEntry(path, id, key, record);
    } catch {
      // The cache is best-effort: a read-only or full disk must not fail a scan.
    }
  }
  return record;
}

function main() {
  const options = parseArgs(process.argv.slice(2));
  const outDir = options.outDir;
  const optionsOutDir = resolve(outDir, 'options');
  const cache = {
    enabled: options.useCache,
    dir: options.cacheDir,
    scannerHash: scannerFingerprint(),
    hits: 0,
    misses: 0,
  };
  if (cache.enabled) {
    try {
      mkdirSync(cache.dir, { recursive: true });
    } catch (error) {
      cache.enabled = false;
      console.warn(`cache disabled: ${firstLine(error)}`);
    }
  }

  const examples = JSON.parse(readFileSync(examplesPath, 'utf8'));
  const unique = new Map();
  for (const example of examples) {
    if (!unique.has(example.id)) {
      unique.set(example.id, {
        id: example.id,
        title: example.title,
        categories: [example.category],
      });
    } else {
      unique.get(example.id).categories.push(example.category);
    }
  }

  rmSync(optionsOutDir, { recursive: true, force: true });
  mkdirSync(optionsOutDir, { recursive: true });

  const entries = [];
  const blockedCounts = {};
  let converted = 0;
  let excluded = 0;

  for (const item of [...unique.values()].sort((a, b) => codeUnitCompare(a.id, b.id))) {
    const excludedCategory = item.categories.find((category) =>
      EXCLUDED_CATEGORIES.has(category),
    );
    if (excludedCategory) {
      excluded += 1;
      entries.push({
        id: item.id,
        title: item.title,
        category: excludedCategory,
        categories: [...new Set(item.categories)],
        excluded: true,
        converted: false,
        blocked: 'excluded',
        error: null,
        captureMode: null,
        seriesCount: 0,
        handlerCount: 0,
        zrHandlerCount: 0,
        hasFunctions: false,
        stripped: [],
        optionHash: null,
      });
      continue;
    }

    const category = item.categories[0];
    let source;
    try {
      source = readFileSync(resolve(sourceDir, `${item.id}.js`), 'utf8');
    } catch (error) {
      entries.push({
        id: item.id,
        title: item.title,
        category,
        categories: [...new Set(item.categories)],
        excluded: false,
        converted: false,
        blocked: 'parse',
        error: `Missing official option source: ${firstLine(error)}`,
        captureMode: null,
        seriesCount: 0,
        handlerCount: 0,
        zrHandlerCount: 0,
        hasFunctions: false,
        stripped: [],
        optionHash: null,
      });
      continue;
    }

    const result = scanWithCache(item.id, source, item.categories, cache);
    const base = {
      id: item.id,
      title: item.title,
      category,
      categories: [...new Set(item.categories)],
      excluded: false,
      captureMode: result.captureMode ?? null,
      seriesCount: result.seriesCount ?? 0,
      handlerCount: result.handlerCount ?? 0,
      zrHandlerCount: result.zrHandlerCount ?? 0,
      hasFunctions: (result.stripped ?? []).length > 0,
      stripped: result.stripped ?? [],
    };

    if (!result.converted) {
      blockedCounts[result.blocked] = (blockedCounts[result.blocked] ?? 0) + 1;
      entries.push({
        ...base,
        converted: false,
        blocked: result.blocked,
        error: result.error,
        optionHash: null,
      });
      continue;
    }

    converted += 1;
    writeAtomic(resolve(optionsOutDir, `${item.id}.json`), result.optionText);
    if (result.blocked) {
      blockedCounts[result.blocked] = (blockedCounts[result.blocked] ?? 0) + 1;
    }
    entries.push({
      ...base,
      converted: true,
      blocked: result.blocked,
      error: result.error,
      optionHash: result.optionHash,
    });
  }

  const manifest = {
    source: 'example/assets/official/examples.json',
    totalEntries: examples.length,
    uniqueIds: unique.size,
    excludedIds: excluded,
    inScopeEntries: examples.filter((item) => !EXCLUDED_CATEGORIES.has(item.category)).length,
    inScopeUniqueIds: unique.size - excluded,
    inScopeCategoryUniqueIds: new Set(
      examples
        .filter((item) => !EXCLUDED_CATEGORIES.has(item.category))
        .map((item) => item.id),
    ).size,
    convertedIds: converted,
    blockedCounts,
    entries,
  };

  writeAtomic(resolve(outDir, 'manifest.json'), `${JSON.stringify(manifest, null, 2)}\n`);
  console.log(
    `scanned ${manifest.uniqueIds} official ids (${manifest.totalEntries} entries): ` +
      `${converted} converted, ${excluded} excluded, ${manifest.uniqueIds - converted - excluded} blocked`,
  );
  console.log(`blocked: ${JSON.stringify(blockedCounts)}`);
  console.log(`wrote ${outDir}/manifest.json and ${converted} option JSON files`);
  if (cache.enabled) {
    console.log(`cache: ${cache.hits} hits, ${cache.misses} misses (${cache.dir})`);
  } else {
    console.log('cache: disabled');
  }
}

if (process.argv[1] !== undefined && resolve(process.argv[1]) === scannerPath) {
  main();
}

export { cacheKeyFor, convert, fnv1aHex, normalizeNumber, preflightLargeData };

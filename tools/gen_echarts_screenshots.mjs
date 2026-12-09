// Generates static ECharts screenshots for every option fixture.
//
// Usage:
//   cd tools && node gen_echarts_screenshots.mjs
//   node gen_echarts_screenshots.mjs --only LINE-01,BAR-01
//   node gen_echarts_screenshots.mjs --prune
//
// Requires a local Chrome/Chromium (headless). Override the binary with:
//   CHROME_BIN=/path/to/chrome node gen_echarts_screenshots.mjs
//
// Writes:
//   example/assets/echarts/<case-id>.png
//   example/assets/echarts/<case-id>_dark.png
//   example/assets/echarts/manifest.json
//
// Screenshots are 800x520 (same 20:13 aspect as the app panel), light + dark,
// non-blank checked, atomically replaced. The manifest records each option's
// FNV-1a hash so the CI contract test can detect a fixture/screenshot drift
// without running Chrome or the network.
import { execFileSync } from 'node:child_process';
import {
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  renameSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';
import { inflateSync } from 'node:zlib';

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '..');
const optionsDir = resolve(root, 'example/assets/options');
const outDir = resolve(root, 'example/assets/echarts');
const manifestPath = resolve(outDir, 'manifest.json');
const echartsSource = resolve(here, 'node_modules/echarts/dist/echarts.min.js');

const args = process.argv.slice(2);
let only = null;
let prune = false;
for (let i = 0; i < args.length; i += 1) {
  if (args[i] === '--only') {
    const value = args[i + 1];
    if (!value) throw new Error('--only requires comma-separated case ids');
    only = new Set(value.split(',').map((item) => item.trim()).filter(Boolean));
    i += 1;
  } else if (args[i] === '--prune') {
    prune = true;
  } else {
    throw new Error(`Unknown argument: ${args[i]}`);
  }
}

const chromeCandidates = [
  process.env.CHROME_BIN,
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  '/Applications/Chromium.app/Contents/MacOS/Chromium',
  '/usr/bin/google-chrome',
  '/usr/bin/chromium',
].filter(Boolean);
const chrome = chromeCandidates.find((candidate) => existsSync(candidate));
if (!chrome) {
  throw new Error(
    `Chrome/Chromium not found. Set CHROME_BIN. Tried:\n${chromeCandidates.join('\n')}`,
  );
}

const SHOT_WIDTH = 800;
const SHOT_HEIGHT = 520;
const echarts = readFileSync(echartsSource, 'utf8');
const tmp = resolve(tmpdir(), `echarts-flutter-shots-${process.pid}`);
mkdirSync(tmp, { recursive: true });
mkdirSync(outDir, { recursive: true });

const allIds = readdirSync(optionsDir)
  .filter((name) => name.endsWith('.json'))
  .map((name) => name.slice(0, -'.json'.length))
  .sort();
const ids = only ? allIds.filter((id) => only.has(id)) : allIds;
if (only) {
  const missing = [...only].filter((id) => !allIds.includes(id));
  if (missing.length > 0) throw new Error(`--only contains unknown fixtures: ${missing.join(', ')}`);
}

const variants = [
  { suffix: '', theme: null, background: '#ffffff' },
  { suffix: '_dark', theme: 'dark', background: '#040810' },
];

function fnv1aHex(buffer) {
  let hash = 2166136261;
  for (const byte of buffer) {
    hash ^= byte;
    hash = Math.imul(hash, 16777619);
  }
  return `fnv1a32:${(hash >>> 0).toString(16).padStart(8, '0')}`;
}

/** Minimal PNG reader for Chrome's non-interlaced 8-bit RGB/RGBA output. */
function readPng(path) {
  const data = readFileSync(path);
  const signature = '89504e470d0a1a0a';
  if (data.subarray(0, 8).toString('hex') !== signature) {
    throw new Error(`Not a PNG: ${path}`);
  }
  let offset = 8;
  let width = 0;
  let height = 0;
  let bitDepth = 0;
  let colorType = 0;
  let interlace = 0;
  const idat = [];
  while (offset < data.length) {
    const length = data.readUInt32BE(offset);
    const type = data.subarray(offset + 4, offset + 8).toString('ascii');
    const chunk = data.subarray(offset + 8, offset + 8 + length);
    if (type === 'IHDR') {
      width = chunk.readUInt32BE(0);
      height = chunk.readUInt32BE(4);
      bitDepth = chunk[8];
      colorType = chunk[9];
      interlace = chunk[12];
    } else if (type === 'IDAT') {
      idat.push(chunk);
    } else if (type === 'IEND') {
      break;
    }
    offset += 12 + length;
  }
  if (bitDepth !== 8 || (colorType !== 2 && colorType !== 6) || interlace !== 0) {
    throw new Error(
      `Unsupported PNG format: ${path} (bitDepth=${bitDepth}, colorType=${colorType}, interlace=${interlace})`,
    );
  }
  const channels = colorType === 6 ? 4 : 3;
  const raw = inflateSync(Buffer.concat(idat));
  const stride = width * channels;
  const pixels = Buffer.alloc(stride * height);
  let source = 0;
  for (let y = 0; y < height; y += 1) {
    const filter = raw[source];
    source += 1;
    const row = raw.subarray(source, source + stride);
    source += stride;
    const previous = y === 0 ? null : pixels.subarray((y - 1) * stride, y * stride);
    const target = pixels.subarray(y * stride, (y + 1) * stride);
    for (let x = 0; x < stride; x += 1) {
      const left = x >= channels ? target[x - channels] : 0;
      const up = previous ? previous[x] : 0;
      const upLeft = previous && x >= channels ? previous[x - channels] : 0;
      let value = row[x];
      switch (filter) {
        case 0:
          break;
        case 1:
          value = (value + left) & 0xff;
          break;
        case 2:
          value = (value + up) & 0xff;
          break;
        case 3:
          value = (value + Math.floor((left + up) / 2)) & 0xff;
          break;
        case 4: {
          const p = left + up - upLeft;
          const pa = Math.abs(p - left);
          const pb = Math.abs(p - up);
          const pc = Math.abs(p - upLeft);
          const predictor = pa <= pb && pa <= pc ? left : pb <= pc ? up : upLeft;
          value = (value + predictor) & 0xff;
          break;
        }
        default:
          throw new Error(`Unknown PNG filter ${filter}: ${path}`);
      }
      target[x] = value;
    }
  }
  return { width, height, channels, pixels };
}

function assertNotBlank(path, background) {
  const image = readPng(path);
  if (image.width !== SHOT_WIDTH || image.height !== SHOT_HEIGHT) {
    throw new Error(
      `Screenshot size mismatch: ${path} ${image.width}x${image.height}, expected ${SHOT_WIDTH}x${SHOT_HEIGHT}`,
    );
  }
  const bg = background.replace('#', '');
  const br = parseInt(bg.slice(0, 2), 16);
  const bgColor = parseInt(bg.slice(2, 4), 16);
  const bb = parseInt(bg.slice(4, 6), 16);
  let nonBackground = 0;
  for (let i = 0; i < image.pixels.length; i += image.channels) {
    const r = image.pixels[i];
    const g = image.pixels[i + 1];
    const b = image.pixels[i + 2];
    if (
      Math.abs(r - br) > 12 ||
      Math.abs(g - bgColor) > 12 ||
      Math.abs(b - bb) > 12
    ) {
      nonBackground += 1;
    }
  }
  const total = image.width * image.height;
  const ratio = nonBackground / total;
  if (nonBackground < 500 || ratio < 0.002) {
    throw new Error(
      `Too few screenshot pixels (possibly blank): ${path} nonBackground=${nonBackground}/${total}`,
    );
  }
}

const previousManifest = existsSync(manifestPath)
  ? JSON.parse(readFileSync(manifestPath, 'utf8'))
  : { width: SHOT_WIDTH, height: SHOT_HEIGHT, cases: {} };
const cases = only ? { ...(previousManifest.cases ?? {}) } : {};

let generated = 0;
for (const id of ids) {
  const optionBuffer = readFileSync(resolve(optionsDir, `${id}.json`));
  const optionHash = fnv1aHex(optionBuffer);
  const option = JSON.parse(optionBuffer.toString('utf8'));
  const record = { optionHash, light: null, dark: null };
  for (const variant of variants) {
    const html = `<!doctype html>
<html><head><meta charset="utf-8">
<style>
  html, body { margin: 0; padding: 0; background: ${variant.background}; width: ${SHOT_WIDTH}px; height: ${SHOT_HEIGHT}px; overflow: hidden; }
  #chart { width: ${SHOT_WIDTH}px; height: ${SHOT_HEIGHT}px; }
</style>
<script>${echarts}</script>
</head><body><div id="chart"></div>
<script>
  const option = ${JSON.stringify({ ...option, animation: false })};
  echarts.init(
    document.getElementById('chart'),
    ${JSON.stringify(variant.theme)},
    { renderer: 'canvas', locale: 'ZH' }
  ).setOption(option);
</script>
</body></html>`;
    const fileName = `${id}${variant.suffix}.png`;
    const htmlPath = resolve(tmp, `${id}${variant.suffix}.html`);
    const pngPath = resolve(outDir, fileName);
    const temporaryPng = resolve(outDir, `${id}${variant.suffix}.tmp-${process.pid}.png`);
    writeFileSync(htmlPath, html);
    rmSync(temporaryPng, { force: true });
    execFileSync(
      chrome,
      [
        '--headless=new',
        '--disable-gpu',
        '--hide-scrollbars',
        '--no-first-run',
        '--no-default-browser-check',
        '--run-all-compositor-stages-before-draw',
        '--virtual-time-budget=3000',
        '--force-device-scale-factor=1',
        `--window-size=${SHOT_WIDTH},${SHOT_HEIGHT}`,
        `--screenshot=${temporaryPng}`,
        `file://${htmlPath}`,
      ],
      { stdio: 'ignore' },
    );
    if (!existsSync(temporaryPng) || statSync(temporaryPng).size < 1000) {
      throw new Error(`screenshot failed for ${fileName}`);
    }
    assertNotBlank(temporaryPng, variant.background);
    renameSync(temporaryPng, pngPath);
    record[variant.suffix === '' ? 'light' : 'dark'] = {
      file: fileName,
      bytes: statSync(pngPath).size,
      pngHash: fnv1aHex(readFileSync(pngPath)),
      width: SHOT_WIDTH,
      height: SHOT_HEIGHT,
    };
    generated += 1;
    console.log(`wrote ${fileName}`);
  }
  cases[id] = record;
}

const sortedCases = {};
for (const id of Object.keys(cases).sort()) sortedCases[id] = cases[id];
const manifestTemporary = `${manifestPath}.tmp-${process.pid}`;
writeFileSync(
  manifestTemporary,
  `${JSON.stringify({ width: SHOT_WIDTH, height: SHOT_HEIGHT, cases: sortedCases }, null, 2)}\n`,
  'utf8',
);
renameSync(manifestTemporary, manifestPath);

if (prune) {
  const allowed = new Set(Object.keys(sortedCases));
  let removed = 0;
  for (const name of readdirSync(outDir)) {
    if (!name.endsWith('.png')) continue;
    const id = name.replace(/_dark\.png$/, '').replace(/\.png$/, '');
    if (!allowed.has(id)) {
      rmSync(resolve(outDir, name), { force: true });
      removed += 1;
    }
  }
  console.log(`pruned ${removed} orphan screenshots`);
}

rmSync(tmp, { recursive: true, force: true });
console.log(`generated ${generated} ECharts screenshots in ${outDir}`);

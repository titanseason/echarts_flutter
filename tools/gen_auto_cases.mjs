// Generates `example/lib/official_auto_cases.dart` and copies fixtures for
// every official example that is *verified* by the scan report and is not
// already mapped by a hand-written case in `example/lib/main.dart`.
//
// Usage (after the offline scan and scan test):
//   node tools/scan_official_coverage.mjs
//   cd example && flutter test test/tools/coverage_scan_test.dart
//   cd .. && node tools/gen_auto_cases.mjs
//   node tools/gen_echarts_screenshots.mjs --prune
//
// Auto cases carry `verification: ChartVerification.auto` and keep
// `CatalogSupport.degraded`; the catalog's displaySupportOf() promotes them to
// full only when the note says no known unsupported item / only global gaps.
// `verified` means the option converts, builds, and has usable series data.
// Known visual gaps, stripped callbacks, and interaction handlers are listed in
// the degradation note.
import { copyFileSync, existsSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '..');
const args = process.argv.slice(2);
const check = args.includes('--check');
for (const arg of args) {
  if (arg !== '--check') throw new Error(`Unknown argument: ${arg}`);
}
const coverageDir = process.env.COVERAGE_DIR
  ? resolve(process.env.COVERAGE_DIR)
  : resolve(root, 'tools/coverage');
const manifestPath = resolve(coverageDir, 'manifest.json');
const reportPath = resolve(coverageDir, 'report.json');
const examplesPath = resolve(root, 'example/assets/official/examples.json');
const mainDartPath = resolve(root, 'example/lib/main.dart');
const autoDartPath = resolve(root, 'example/lib/official_auto_cases.dart');
const optionsDir = resolve(root, 'example/assets/options');
const screenshotsDir = resolve(root, 'example/assets/echarts');

const BASE_NOTE = '自动接入：数据与坐标可构型';

// Official examples that were converted but the current Flutter rendering subset cannot faithfully reproduce. They keep their catalog
// entries (so the detail page can explain why), but must be explicitly marked unsupported and cannot serve as comparison cases.
const UNSUPPORTED_IDS = new Set(['gauge-car']);

function readJson(path) {
  return JSON.parse(readFileSync(path, 'utf8'));
}

function fail(message) {
  console.error(`gen_auto_cases: ${message}`);
  process.exit(1);
}

function codeUnitCompare(a, b) {
  if (a < b) return -1;
  if (a > b) return 1;
  return 0;
}

for (const path of [manifestPath, reportPath]) {
  if (!existsSync(path)) {
    fail(`Missing ${path}. Run the offline scan and scan tests first.`);
  }
}

const manifest = readJson(manifestPath);
const report = readJson(reportPath);
const examples = readJson(examplesPath);

if (!manifest || !Array.isArray(manifest.entries)) fail('manifest is missing entries');
if (!report || !Array.isArray(report.entries) || !Array.isArray(report.catalog)) {
  fail('report is missing entries / catalog; rerun the scan tests');
}
if (report.entries.length !== manifest.uniqueIds) {
  fail(
    `report entries ${report.entries.length} != manifest uniqueIds ${manifest.uniqueIds}; rerun the scan tests`,
  );
}
if (report.catalog.length !== examples.length) {
  fail(`report catalog ${report.catalog.length} != examples ${examples.length}`);
}

const titleById = new Map();
for (const example of examples) {
  if (!titleById.has(example.id)) titleById.set(example.id, example.title);
}

/** Every official id referenced by a hand-written case, including variants. */
function manualOfficialIds() {
  const source = readFileSync(mainDartPath, 'utf8');
  const ids = new Set();
  const blocks = source.matchAll(/ChartCase\(([\s\S]*?)\n  \),/g);
  for (const block of blocks) {
    const text = block[1];
    const link = text.match(/link:\s*[\n ]*["']([^"']+)["']/);
    if (!link) continue;
    try {
      const id = new URL(link[1]).searchParams.get('c');
      if (id) ids.add(id);
    } catch {
      // A non-URL link doesn't map to an official id.
    }
  }
  return ids;
}

const manualIds = manualOfficialIds();
const autoEntries = report.entries
  .filter((entry) => entry.verified === true)
  .filter((entry) => entry.excluded !== true)
  .filter((entry) => !manualIds.has(entry.id))
  .sort((a, b) => codeUnitCompare(a.id, b.id));

const autoCaseIds = autoEntries.map((entry) => `EX-${entry.id}`);

function dartString(value) {
  return JSON.stringify(value);
}

function seriesOf(option) {
  if (Array.isArray(option.series)) return option.series;
  return option.series && typeof option.series === 'object' ? [option.series] : [];
}

function degradationNote(entry, option) {
  const parts = [];
  if (option.toolbox) parts.push('toolbox 未实现');
  if (option.graphic) parts.push('graphic 覆盖层未实现');
  if (option.brush) parts.push('brush 交互未实现');
  if (
    (option.tooltip && option.tooltip.axisPointer &&
      option.tooltip.axisPointer.type === 'cross') ||
    (option.axisPointer && option.axisPointer.type === 'cross')
  ) {
    parts.push('axisPointer.cross 未实现');
  }
  const markSeries = seriesOf(option).filter(
    (series) => series && (series.markPoint || series.markLine || series.markArea),
  );
  if (markSeries.length > 0) {
    // pictorialBar's markPoint / markLine / markArea are wired up (H8) and no longer listed as
    // unrendered; boxplot / themeRiver still don't support mark*.
    const markUnsupported = markSeries.some((series) =>
      ['boxplot', 'themeRiver'].includes(series.type),
    );
    parts.push(
      markUnsupported
        ? 'markPoint/markLine/markArea 未渲染'
        : 'markPoint/markLine/markArea 按子集渲染',
    );
  }

  for (const gap of entry.gaps ?? []) {
    if (typeof gap === 'string' && gap.length > 0) parts.push(gap);
  }
  if ((entry.handlerCount ?? 0) > 0 || (entry.zrHandlerCount ?? 0) > 0) {
    parts.push('点击/框选交互未复现，仅静态首帧');
  }

  const paths = (entry.stripped ?? [])
    .filter((item) => item.kind === 'presentation')
    .map((item) => item.path)
    .filter((path, index, all) => all.indexOf(path) === index);
  if (paths.length > 0) {
    const shown = paths.slice(0, 3).join('、');
    parts.push(`已剥离仅展示回调：${shown}${paths.length > 3 ? ' 等' : ''}`);
  }

  if (parts.length === 0) {
    return `${BASE_NOTE}；未检测到已知未支持项（样式/交互未逐项人工核对）。`;
  }
  return `${BASE_NOTE}；${parts.join('；')}。`;
}

const lines = [];
lines.push('// GENERATED FILE - do not edit by hand.');
lines.push('//');
lines.push('// Source: tools/coverage/report.json entries with verified == true that');
lines.push('// are not mapped by a hand-written case in main.dart. Regenerate with:');
lines.push('//   node tools/scan_official_coverage.mjs');
lines.push('//   cd example && flutter test test/tools/coverage_scan_test.dart');
lines.push('//   cd .. && node tools/gen_auto_cases.mjs');
lines.push('//   node tools/gen_echarts_screenshots.mjs --prune');
lines.push('//');
lines.push(`// ${autoEntries.length} auto cases. Every case is verified by the offline`);
lines.push('// scan; CatalogSupport is still degraded unless UNSUPPORTED_IDS marks it');
lines.push('// unsupported. displaySupportOf() promotes cases with no known gap.');
lines.push('');
lines.push("import 'chart_case.dart';");
lines.push('');
lines.push('/// Auto-generated by scanning all official options: verified official examples onboarded for comparison.');
lines.push('const List<ChartCase> kAutoCases = <ChartCase>[');
for (const entry of autoEntries) {
  const title = titleById.get(entry.id) ?? entry.id;
  const optionFile = resolve(coverageDir, 'options', `${entry.id}.json`);
  if (!existsSync(optionFile)) fail(`Missing converted option: ${optionFile}`);
  const option = JSON.parse(readFileSync(optionFile, 'utf8'));
  const unsupported = UNSUPPORTED_IDS.has(entry.id);
  lines.push('  ChartCase(');
  lines.push(`    id: 'EX-${entry.id}',`);
  lines.push(`    title: ${dartString(title)},`);
  lines.push("    priority: 'P2',");
  lines.push('    verification: ChartVerification.auto,');
  if (unsupported) {
    lines.push('    supported: false,');
    lines.push('    catalogSupport: CatalogSupport.unsupported,');
  } else {
    lines.push('    catalogSupport: CatalogSupport.degraded,');
  }
  lines.push(`    degradationNote: ${dartString(degradationNote(entry, option))},`);
  lines.push(`    officialTitle: ${dartString(title)},`);
  lines.push(`    link: 'https://echarts.apache.org/examples/zh/editor.html?c=${entry.id}',`);
  lines.push("    summary: '官方 option 自动接入，按当前渲染子集对比。',");
  lines.push('  ),');
}
lines.push('];');
lines.push('');

const dartContent = lines.join('\n');
const allowedFixtures = new Set(autoCaseIds.map((id) => `${id}.json`));
const allowedShots = new Set(
  autoCaseIds.flatMap((id) => [`${id}.png`, `${id}_dark.png`]),
);
const shotsManifestPath = resolve(screenshotsDir, 'manifest.json');
const allowedCaseIds = new Set(autoCaseIds);
function staleManifestKeys() {
  if (!existsSync(shotsManifestPath)) return [];
  const data = JSON.parse(readFileSync(shotsManifestPath, 'utf8'));
  return Object.keys(data.cases ?? {})
    .filter((id) => id.startsWith('EX-') && !allowedCaseIds.has(id));
}
function pruneManifestKeys() {
  if (!existsSync(shotsManifestPath)) return 0;
  const data = JSON.parse(readFileSync(shotsManifestPath, 'utf8'));
  const cases = data.cases ?? {};
  const stale = Object.keys(cases)
    .filter((id) => id.startsWith('EX-') && !allowedCaseIds.has(id));
  if (stale.length === 0) return 0;
  for (const id of stale) delete cases[id];
  const sorted = {};
  for (const id of Object.keys(cases).sort()) sorted[id] = cases[id];
  writeFileSync(
    shotsManifestPath,
    `${JSON.stringify({ ...data, cases: sorted }, null, 2)}\n`,
    'utf8',
  );
  return stale.length;
}
const staleFixtures = readdirSync(optionsDir)
  .filter((name) => name.startsWith('EX-') && name.endsWith('.json'))
  .filter((name) => !allowedFixtures.has(name));

if (check) {
  const problems = [];
  if (!existsSync(autoDartPath) || readFileSync(autoDartPath, 'utf8') !== dartContent) {
    problems.push(`${autoDartPath} is not the latest generated output`);
  }
  for (const entry of autoEntries) {
    const source = resolve(coverageDir, 'options', `${entry.id}.json`);
    const destination = resolve(optionsDir, `EX-${entry.id}.json`);
    if (!existsSync(source)) {
      problems.push(`Missing converted option: ${source}`);
    } else if (
      !existsSync(destination) ||
      !readFileSync(source).equals(readFileSync(destination))
    ) {
      problems.push(`${destination} differs from the scan result`);
    }
  }
  for (const name of staleFixtures) problems.push(`Extra fixture: ${name}`);
  for (const id of staleManifestKeys()) problems.push(`Screenshot manifest contains a deleted case: ${id}`);
  if (problems.length > 0) {
    console.error('gen_auto_cases --check failed:');
    for (const problem of problems) console.error(`  - ${problem}`);
    process.exit(1);
  }
  console.log(`auto cases are up to date (${autoEntries.length} cases)`);
  process.exit(0);
}

writeFileSync(autoDartPath, dartContent, 'utf8');
console.log(`wrote ${autoDartPath} with ${autoEntries.length} auto cases`);

let copied = 0;
for (const entry of autoEntries) {
  const source = resolve(coverageDir, 'options', `${entry.id}.json`);
  if (!existsSync(source)) fail(`Missing converted option: ${source}`);
  copyFileSync(source, resolve(optionsDir, `EX-${entry.id}.json`));
  copied += 1;
}

let removedFixtures = 0;
for (const name of staleFixtures) {
  rmSync(resolve(optionsDir, name), { force: true });
  removedFixtures += 1;
}
let removedShots = 0;
for (const name of readdirSync(screenshotsDir)) {
  if (!name.startsWith('EX-')) continue;
  if (name.endsWith('.png') && !allowedShots.has(name)) {
    rmSync(resolve(screenshotsDir, name), { force: true });
    removedShots += 1;
  }
}
if (removedShots > 0) {
  console.log(`removed ${removedShots} screenshots for removed auto cases`);
}
const removedManifestKeys = pruneManifestKeys();
if (removedManifestKeys > 0) {
  console.log(`removed ${removedManifestKeys} stale screenshot manifest entries`);
}

console.log(
  `copied ${copied} fixtures; removed ${removedFixtures} stale fixtures; ` +
    `${manualIds.size} manual official ids skipped`,
);

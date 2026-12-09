// Tests for the offline official-option scanner.
//
//   node --test tools/scan_official_coverage_test.mjs
//
// The integration case runs the real CLI three times in a temporary cache dir:
//   1. full scan with COVERAGE_VM_TIMEOUT_MS=1 (warms the cache under timeout:1)
//   2. full scan with the default 30s timeout -> every key must miss
//   3. full scan with the default timeout again -> every key must hit and the
//      manifest must be byte-identical to run 2.
// A timeout change must never be served from a cache entry produced with a
// different timeout: a 1ms classification (blocked:parse) is not a stable
// verdict for user code.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, resolve } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import { cacheKeyFor, normalizeNumber } from './scan_official_coverage.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const scannerPath = resolve(here, 'scan_official_coverage.mjs');

function parseCacheSummary(output) {
  const match = output.match(/cache: (\d+) hits, (\d+) misses /);
  assert.ok(match, `Scan output is missing cache stats: ${output}`);
  return { hits: Number(match[1]), misses: Number(match[2]) };
}

function runScanner(outDir, env) {
  return execFileSync(process.execPath, [scannerPath, '--out', outDir], {
    encoding: 'utf8',
    env,
  });
}

test('normalizeNumber quantizes large floats to significant digits', () => {
  // ~1 ULP noise near 1e5 (Math.sin / Math.cos differences across V8) must be normalized.
  assert.equal(
    normalizeNumber(1e5 + 1e-11, 'v'),
    normalizeNumber(1e5 + 2e-11, 'v'),
  );
  assert.equal(normalizeNumber(1e5 + 1e-11, 'v'), 1e5);

  // 1e20 + 1e5 / + 2e5 are all beyond the safe-integer range but must still be finite and stable.
  const huge = normalizeNumber(1e20 + 1e5, 'v');
  assert.ok(Number.isFinite(huge));
  assert.equal(huge, normalizeNumber(1e20 + 2e5, 'v'));
  assert.equal(huge, 1e20);

  // Rules for safe integers, decimals, and -0.
  assert.equal(normalizeNumber(1e5, 'v'), 1e5);
  assert.equal(normalizeNumber(-3, 'v'), -3);
  assert.equal(normalizeNumber(0.1 + 0.2, 'v'), 0.3);
  assert.equal(normalizeNumber(-0, 'v'), 0);
  assert.ok(!Object.is(normalizeNumber(-0, 'v'), -0));

  // NaN / Infinity are still rejected with the same wording.
  assert.throws(() => normalizeNumber(NaN, 'v'), /Non-finite number/);
  assert.throws(() => normalizeNumber(Infinity, 'v'), /Non-finite number/);
});

test('cache key distinguishes vm timeout', () => {  const source = 'option = { series: [{ type: "bar", data: [1] }] };';
  const categories = ['bar'];
  const scannerHash = 'deadbeefdeadbeef';

  const fast = cacheKeyFor('demo', source, categories, scannerHash, 1);
  const slow = cacheKeyFor('demo', source, categories, scannerHash, 30000);
  assert.notEqual(fast, slow);

  // Same inputs (including category order) stay stable.
  assert.equal(fast, cacheKeyFor('demo', source, categories, scannerHash, 1));
  assert.equal(
    cacheKeyFor('demo', source, ['bar', 'line'], scannerHash, 1),
    cacheKeyFor('demo', source, ['line', 'bar'], scannerHash, 1),
  );
});

test('changing timeout invalidates the scan cache; rerunning with the default timeout hits the cache fully and the manifest matches', () => {
  const workspace = mkdtempSync(resolve(tmpdir(), 'echarts-coverage-test-'));
  const cacheDir = resolve(workspace, 'cache');
  const fastOut = resolve(workspace, 'fast');
  const slowOut = resolve(workspace, 'slow');
  const warmOut = resolve(workspace, 'warm');
  const baseEnv = { ...process.env, COVERAGE_CACHE_DIR: cacheDir };
  delete baseEnv.COVERAGE_VM_TIMEOUT_MS;

  try {
    const fast = parseCacheSummary(
      runScanner(fastOut, { ...baseEnv, COVERAGE_VM_TIMEOUT_MS: '1' }),
    );
    assert.ok(fast.misses > 0, 'a 1ms scan must produce cache writes');

    const slow = parseCacheSummary(runScanner(slowOut, baseEnv));
    assert.equal(slow.hits, 0, 'the default timeout must not hit the 1ms cache');
    assert.equal(slow.misses, fast.misses);

    const warm = parseCacheSummary(runScanner(warmOut, baseEnv));
    assert.equal(warm.hits, slow.misses, 'rerunning with the default timeout must hit the cache fully');
    assert.equal(warm.misses, 0);

    const slowManifest = readFileSync(resolve(slowOut, 'manifest.json'));
    const warmManifest = readFileSync(resolve(warmOut, 'manifest.json'));
    assert.deepEqual(warmManifest, slowManifest);
  } finally {
    rmSync(workspace, { recursive: true, force: true });
  }
});

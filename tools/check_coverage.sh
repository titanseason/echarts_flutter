#!/usr/bin/env bash
# Coverage contract checks.
#
# Default (CI): read the committed tools/coverage/report.json and verify every
# verified id has a ChartCase + fixture + light/dark 800x520 screenshot. This
# needs no network, Chrome, or generated option JSON.
#
# Offline audit:
#   tools/check_coverage.sh --scan [--no-cache]
# Regenerates the scan into $RUNNER_TEMP (or a temp dir), runs the scan test
# there, and diffs manifest/report/auto cases/fixtures against the checkout.
# The scan reuses tools/coverage/cache (gitignored) by default; --no-cache
# forces a full vm scan. CI restores that directory with actions/cache.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

mode="${1:-contract}"
shift || true
case "$mode" in
  contract)
    if [[ "$#" -gt 0 ]]; then
      echo "Usage: tools/check_coverage.sh [--scan [--no-cache]]" >&2
      exit 2
    fi
    (
      cd example
      flutter test test/tools/coverage_guard_test.dart
    )
    ;;
  --scan)
    # Some macOS dev setups (DevEco Studio) put a `diff` that rejects `-u`
    # earlier in PATH. Pin the system diff so the mismatch output is real.
    diff_bin="${DIFF:-/usr/bin/diff}"
    if [[ ! -x "$diff_bin" ]]; then
      diff_bin="$(command -v diff || true)"
    fi
    if [[ -z "$diff_bin" ]] || ! "$diff_bin" -u /dev/null /dev/null >/dev/null 2>&1; then
      echo "No diff supporting -u found (set the DIFF environment variable to specify one)" >&2
      exit 1
    fi
    tmp_root="${RUNNER_TEMP:-$(mktemp -d)}"
    tmp="$tmp_root/coverage-check-$$"
    trap 'rm -rf "$tmp"' EXIT
    mkdir -p "$tmp"
    node tools/scan_official_coverage.mjs --out "$tmp" "$@"
    (
      cd example
      COVERAGE_DIR="$tmp" flutter test test/tools/coverage_scan_test.dart
    )
    for file in manifest.json report.json; do
      if [[ ! -f "$tmp/$file" ]]; then
        echo "Offline scan did not generate $tmp/$file" >&2
        exit 1
      fi
      if ! cmp -s "$tmp/$file" "tools/coverage/$file"; then
        echo "tools/coverage/$file differs from the offline scan result:" >&2
        "$diff_bin" -u "tools/coverage/$file" "$tmp/$file" | head -80 >&2 || true
        exit 1
      fi
    done
    COVERAGE_DIR="$tmp" node tools/gen_auto_cases.mjs --check
    echo "offline scan matches committed coverage artifacts"
    ;;
  *)
    echo "Usage: tools/check_coverage.sh [--scan]" >&2
    exit 2
    ;;
esac

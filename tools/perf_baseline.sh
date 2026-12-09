#!/usr/bin/env bash
# Run the existing performance benchmarks and write the commands, observed values, and threshold verdicts to build/perf-baseline.md.
#
# The assertions in the benchmark files are the acceptance bar; the benchmark itself prints the budget values:
#   scene_benchmark_test.dart  2000 elements drawn < 12ms; RSS growth over 100 resizes < 15MB
#   coord_benchmark_test.dart  100k toPixel calls < 25ms; 1000-label layout < 15ms; single-axis build < 2ms
#   hit_benchmark_test.dart    5000 elements, 500 hit queries, average < 50us
#   rich_text_benchmark_test.dart  1000 rich-text labels laid out < 60ms
# The script parses [benchmark] / [benchmark-budget] lines instead of maintaining threshold numbers twice.
#
# Usage: tools/perf_baseline.sh
# Exit codes: 0 = all benchmarks pass; 1 = a benchmark failed or a metric is missing; 127 = flutter not found.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
cd "$root"

if ! command -v flutter >/dev/null 2>&1; then
  echo "[perf] flutter not found. Please install Flutter 3.22.x and add it to PATH." >&2
  exit 127
fi

if [[ ! -d .dart_tool ]]; then
  echo "[perf] On first run, run flutter pub get first"
  flutter pub get || exit 1
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/echarts-perf.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

scene_log="$tmp/scene.log"
coord_log="$tmp/coord.log"
hit_log="$tmp/hit.log"
rich_log="$tmp/rich.log"
scene_status=0
coord_status=0
hit_status=0
rich_status=0

echo "[perf] flutter test benchmark/scene_benchmark_test.dart"
if flutter test benchmark/scene_benchmark_test.dart --reporter expanded 2>&1 | tee "$scene_log"; then
  scene_status=0
else
  scene_status=$?
fi

echo
echo "[perf] flutter test benchmark/coord_benchmark_test.dart"
if flutter test benchmark/coord_benchmark_test.dart --reporter expanded 2>&1 | tee "$coord_log"; then
  coord_status=0
else
  coord_status=$?
fi

echo
echo "[perf] flutter test benchmark/hit_benchmark_test.dart"
if flutter test benchmark/hit_benchmark_test.dart --reporter expanded 2>&1 | tee "$hit_log"; then
  hit_status=0
else
  hit_status=$?
fi

echo
echo "[perf] flutter test benchmark/rich_text_benchmark_test.dart"
if flutter test benchmark/rich_text_benchmark_test.dart --reporter expanded 2>&1 | tee "$rich_log"; then
  rich_status=0
else
  rich_status=$?
fi

# Take the last number from a "<prefix><value><unit>" line.
extract_number() {
  local log="$1"
  local prefix="$2"
  local unit="$3"
  awk -v prefix="$prefix" -v unit="$unit" '
    index($0, prefix) == 1 {
      v = substr($0, length(prefix) + 1)
      if (length(v) > length(unit) &&
          substr(v, length(v) - length(unit) + 1) == unit) {
        last = substr(v, 1, length(v) - length(unit))
      }
    }
    END { if (last != "") print last }
  ' "$log"
}

overall=0
rows=""

# add_row <name> <observed> <budget> <unit> <benchmark exit code>
add_row() {
  local name="$1"
  local value="$2"
  local budget="$3"
  local unit="$4"
  local status="$5"
  local number_re='^-?[0-9]+(\.[0-9]+)?$'
  local result

  # Check the exit code first: on a compile error / assertion failure, the missing metric is the result, not the cause.
  if [[ "$status" -ne 0 ]]; then
    [[ -z "$value" ]] && value="—"
    [[ -z "$budget" ]] && budget="—"
    result="FAIL (test exit code ${status})"
    overall=1
  elif [[ -z "$value" ]]; then
    result="FAIL (no metric collected)"
    value="—"
    overall=1
  elif [[ -z "$budget" ]]; then
    result="FAIL (no budget collected)"
    budget="—"
    overall=1
  elif [[ ! "$value" =~ $number_re ]]; then
    result="FAIL (metric is not a number: ${value})"
    overall=1
  elif [[ ! "$budget" =~ $number_re ]]; then
    result="FAIL (budget is not a number: ${budget})"
    overall=1
  elif awk -v v="$value" -v b="$budget" 'BEGIN { exit !(v < b) }'; then
    result="PASS"
  else
    result="FAIL (exceeds threshold)"
    overall=1
  fi

  rows+="| ${name} | ${value} ${unit} | < ${budget} ${unit} | ${result} |"$'\n'
}

scene_paint_label="update + paintLayer (2000 elements)"
scene_rss_label="rss growth after 100 resizes"
coord_pixel_label="100k toPixel"
coord_layout_label="1000-label layout"
coord_axis_label="one axis build"

scene_paint="$(extract_number "$scene_log" "[benchmark] ${scene_paint_label}: " "ms")"
scene_paint_budget="$(extract_number "$scene_log" "[benchmark-budget] ${scene_paint_label}: " "ms")"
scene_rss="$(extract_number "$scene_log" "[benchmark] ${scene_rss_label}: " "MB")"
scene_rss_budget="$(extract_number "$scene_log" "[benchmark-budget] ${scene_rss_label}: " "MB")"
coord_pixel="$(extract_number "$coord_log" "[benchmark] ${coord_pixel_label}: " "ms")"
coord_pixel_budget="$(extract_number "$coord_log" "[benchmark-budget] ${coord_pixel_label}: " "ms")"
coord_layout="$(extract_number "$coord_log" "[benchmark] ${coord_layout_label}: " "ms")"
coord_layout_budget="$(extract_number "$coord_log" "[benchmark-budget] ${coord_layout_label}: " "ms")"
coord_axis="$(extract_number "$coord_log" "[benchmark] ${coord_axis_label}: " "ms")"
coord_axis_budget="$(extract_number "$coord_log" "[benchmark-budget] ${coord_axis_label}: " "ms")"
hit_label="hitTest avg (5000 elements, 500 queries)"
hit="$(extract_number "$hit_log" "[benchmark] ${hit_label}: " "us")"
hit_budget="$(extract_number "$hit_log" "[benchmark-budget] ${hit_label}: " "us")"
rich_label="1000 rich labels layout"
rich="$(extract_number "$rich_log" "[benchmark] ${rich_label}: " "ms")"
rich_budget="$(extract_number "$rich_log" "[benchmark-budget] ${rich_label}: " "ms")"

add_row "2000 elements update + paintLayer" "$scene_paint" "$scene_paint_budget" "ms" "$scene_status"
add_row "Resident memory growth after 100 resizes" "$scene_rss" "$scene_rss_budget" "MB" "$scene_status"
add_row "100,000 CartesainCoord.toPixel calls" "$coord_pixel" "$coord_pixel_budget" "ms" "$coord_status"
add_row "Layout of 1000 axis labels" "$coord_layout" "$coord_layout_budget" "ms" "$coord_status"
add_row "Single-chart axis geometry build" "$coord_axis" "$coord_axis_budget" "ms" "$coord_status"
add_row "Average hit test over 5000 elements" "$hit" "$hit_budget" "us" "$hit_status"
add_row "Layout of 1000 rich-text labels" "$rich" "$rich_budget" "ms" "$rich_status"

generated_at="$(date -u '+%Y-%m-%d %H:%M UTC')"
commit="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
version_json="$(flutter --version --machine 2>/dev/null || true)"
version_field() {
  printf '%s\n' "$version_json" |
    sed -n "s/.*\"$1\": \"\\([^\"]*\\)\".*/\\1/p" |
    head -n 1
}
flutter_version="$(version_field flutterVersion)"
dart_version="$(version_field dartSdkVersion)"
engine_revision="$(version_field engineRevision)"
[[ -n "$flutter_version" ]] || flutter_version="unknown"
[[ -n "$dart_version" ]] || dart_version="unknown"
[[ -n "$engine_revision" ]] || engine_revision="unknown"
machine="$(uname -sm)"
cpu="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || grep -m1 '^model name' /proc/cpuinfo 2>/dev/null | sed 's/^model name[[:space:]]*:[[:space:]]*//' || echo unknown)"

report="$root/build/perf-baseline.md"
tmp_report="$tmp/sp7-baseline.md"

{
  echo "# SP7 Engineering Baseline Report"
  echo
  echo "> This file is auto-generated by \`tools/perf_baseline.sh\` and records one real run."
  echo "> Baseline numbers vary with machine load; CI does not check this file — pass/fail is decided by the benchmark assertions and exit codes."
  echo
  echo "- Generated at: ${generated_at}"
  echo "- Workspace HEAD at generation time (before commit):\`${commit}\`"
  echo "- Flutter: ${flutter_version} (Dart ${dart_version})"
  echo "- Engine revision:\`${engine_revision}\`"
  echo "- Machine: ${machine} / ${cpu}"
  echo
  echo "## Commands run"
  echo
  echo '```bash'
  echo "flutter test benchmark/scene_benchmark_test.dart"
  echo "flutter test benchmark/coord_benchmark_test.dart"
  echo "flutter test benchmark/hit_benchmark_test.dart"
  echo "flutter test benchmark/rich_text_benchmark_test.dart"
  echo "# Or run everything at once and generate this report:"
  echo "tools/perf_baseline.sh"
  echo '```'
  echo
  echo "## Observed values and thresholds"
  echo
  echo "| Benchmark | Observed | Pass threshold | Result |"
  echo "|---|---:|---:|---|"
  printf '%s' "$rows"
  echo
  echo "Scene benchmark exit code: \`${scene_status}\`; coordinate benchmark exit code: \`${coord_status}\`; hit-test benchmark exit code: \`${hit_status}\`; rich-text benchmark exit code: \`${rich_status}\`."
  echo "When any assertion in a benchmark file fails, all metrics from that file are marked FAIL."
  echo "Budget values come from the \`[benchmark-budget]\` lines printed by the benchmarks; the script does not maintain thresholds separately."
  echo
  echo "## Raw benchmark output"
  echo
  echo '```text'
  grep -h '^\[benchmark\]' "$scene_log" "$coord_log" "$hit_log" "$rich_log" || true
  echo '```'
  echo
  if [[ "$overall" -eq 0 ]]; then
    echo "**Conclusion: all benchmarks passed.**"
  else
    echo "**Conclusion: there are failing items, see the table above.**"
  fi
} > "$tmp_report"

if ! mv "$tmp_report" "$report"; then
  echo "[perf] Failed to write report: $report" >&2
  exit 1
fi
echo
echo "[perf] Report written to $report"
if [[ "$overall" -eq 0 ]]; then
  echo "[perf] PASS: all performance benchmarks passed"
else
  echo "[perf] FAIL: some benchmarks did not meet their targets" >&2
fi
exit "$overall"

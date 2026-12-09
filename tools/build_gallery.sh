#!/usr/bin/env bash
# Build the deployable Web example gallery (the example's release web output).
#
# Usage:
#   tools/build_gallery.sh
#   GALLERY_BASE_HREF=/echarts/ tools/build_gallery.sh   # Use when deploying under a sub-path
#
# Output: example/build/web/ (already ignored in .gitignore, so it won't be committed by mistake).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
example="$root/example"
out="$example/build/web"
base_href="${GALLERY_BASE_HREF:-/}"

if [[ "$base_href" != /* || "$base_href" != */ ]]; then
  echo "[gallery] GALLERY_BASE_HREF must start and end with /, currently: $base_href" >&2
  exit 2
fi

if ! command -v flutter >/dev/null 2>&1; then
  echo "[gallery] flutter not found. Please install Flutter 3.22.x and add it to PATH." >&2
  exit 127
fi

cd "$example"

echo "[gallery] flutter pub get"
flutter pub get

# --no-web-resources-cdn: bundles CanvasKit and other resources into the output so the build doesn't depend on an external CDN.
# --pwa-strategy=none: local previews don't get a stale Service Worker cache.
echo "[gallery] flutter build web --release --base-href $base_href"
flutter build web \
  --release \
  --base-href "$base_href" \
  --pwa-strategy=none \
  --no-web-resources-cdn

if [[ ! -f "$out/index.html" ]]; then
  echo "[gallery] Build finished but $out/index.html was not found" >&2
  exit 1
fi

# With --no-web-resources-cdn, a local CanvasKit is required, otherwise production falls back to the CDN
# or ends up missing resources; a successful build doesn't mean it works.
if [[ ! -f "$out/canvaskit/canvaskit.wasm" ]]; then
  echo "[gallery] Missing $out/canvaskit/canvaskit.wasm: the --no-web-resources-cdn output is incomplete" >&2
  exit 1
fi

echo
echo "[gallery] Build succeeded: ${out} ($(du -sh "$out" | awk '{print $1}'))"
echo "[gallery] Local preview (must use HTTP; double-clicking index.html directly does not work):"
if [[ "$base_href" == "/" ]]; then
  echo "  python3 -m http.server 8080 --directory \"$out\""
  echo "  Then open http://localhost:8080/"
else
  subpath="${base_href#/}"
  subpath="${subpath%/}"
  preview_root="$example/build"
  preview_link="$preview_root/$subpath"
  echo "  # base-href=${base_href}: create a same-name symlink in the parent directory, then serve the parent directory"
  echo "  mkdir -p \"$(dirname "$preview_link")\""
  echo "  ln -sfn \"$out\" \"$preview_link\""
  echo "  python3 -m http.server 8080 --directory \"$preview_root\""
  echo "  Then open http://localhost:8080/${subpath}/"
fi

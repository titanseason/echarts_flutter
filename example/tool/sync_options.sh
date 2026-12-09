#!/usr/bin/env bash
# Sync the repo-root fixtures into example's assets (the asset directory does not support symlinks across platforms).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
src="$here/../../test/fixtures/line"
dst="$here/../assets/options"
mkdir -p "$dst"
rm -f "$dst"/*.json
cp "$src"/*.json "$dst"/
echo "synced $(ls -1 "$dst" | wc -l | tr -d ' ') option files -> $dst"

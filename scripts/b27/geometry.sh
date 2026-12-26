#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
out="${1:-build/geometry}"
mkdir -p "$out"
if [[ -e "$out/samples.json" ]]; then echo "Use a new output directory" >&2; exit 2; fi
src=()
find CamCard/App/{Domain,Application,Infrastructure/{Persistence,Export,Rectify}} -type f -name '*.swift' | LC_ALL=C sort > "$work/sources.txt"
test -s "$work/sources.txt"
while IFS= read -r f; do src+=("$f"); done < "$work/sources.txt"
git rev-parse HEAD >"$out/revision.txt"
xcodebuild -version >"$out/xcode.txt"
sw_vers >"$out/platform.txt"
xcrun swiftc -swift-version 5 "${src[@]}" scripts/b27/geometry/main.swift -o "$work/geometry"
"$work/geometry" "$out"
test -s "$out/samples.json"

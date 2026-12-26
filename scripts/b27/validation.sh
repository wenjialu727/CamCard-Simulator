#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
find CamCard/App/{Domain,Application,Infrastructure/Persistence,Infrastructure/Export} -type f -name '*.swift' | LC_ALL=C sort > "$work/sources.txt"
src=()
while IFS= read -r f; do src+=("$f"); done < "$work/sources.txt"
test -s "$work/sources.txt"
xcodebuild -version
sw_vers
git rev-parse HEAD HEAD:CamCard
xcrun swiftc -swift-version 5 "${src[@]}" CamCard/App/Infrastructure/OCR/VisionTextRecognizer.swift \
  scripts/b27/validation/main.swift -o "$work/measure"
"$work/measure"

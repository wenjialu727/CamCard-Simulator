#!/usr/bin/env bash
set -euo pipefail
work=$(mktemp -d)
base=1aa39eafa308bafcb708ce8ebe4b71a29e099ffc
git archive "$base" CamCard/App | tar -xf - -C "$work"
for path in CamCard/App "$work/CamCard/App"; do
    src=()
    find "$path"/{Domain,Application,Infrastructure/Persistence,Infrastructure/Export} -name '*.swift' | LC_ALL=C sort > "$work/list"
    test -s "$work/list"
    while IFS= read -r f; do src+=("$f"); done < "$work/list"
    xcrun swiftc -swift-version 5 "${src[@]}" "$path/Infrastructure/OCR/VisionTextRecognizer.swift" scripts/b33/main.swift -o "$work/measure"
    if [ "$path" = CamCard/App ]; then
        echo METHOD33 current
        "$work/measure" "$work"
    else
        echo METHOD33 stable
        "$work/measure" "$work" replay
    fi
done

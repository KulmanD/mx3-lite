#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
sources=()
for file in Sources/MX3Lite/*.swift; do
    if [[ "$file" != Sources/MX3Lite/MX3Lite.swift ]]; then sources+=("$file"); fi
done
mkdir -p .build/probes
case "$*" in
    ""|input)
        swiftc -O -whole-module-optimization -DINPUT_PROBE "${sources[@]}" \
            scripts/performance/input-probe.swift -o .build/probes/input
        exec .build/probes/input
        ;;
    "shortcut systemEvents"|"shortcut 0"|"shortcut 2"|"shortcut 5"|"shortcut 10")
        swiftc -O -whole-module-optimization -DSHORTCUT_PROBE "${sources[@]}" \
            scripts/performance/shortcut-probe.swift -o .build/probes/shortcut
        MX3_SHORTCUT="$2" exec .build/probes/shortcut --run-foreground
        ;;
    *)
        echo "Usage: bash $0 [input | shortcut systemEvents|0|2|5|10]" >&2
        exit 64
        ;;
esac

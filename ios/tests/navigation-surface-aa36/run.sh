#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="${MOTONAV_TEST_OUTPUT:-$ROOT/.build/tests/navigation-surface-aa36}"
mkdir -p "$OUT"
python3 "$ROOT/ios/tests/navigation-surface-aa36/Extract-Production.py" "$OUT"
swiftc -O \
  "$ROOT/ios/MotoNav/SDKDrivingSurface.swift" \
  "$OUT/ProductionStyleSetting.swift" \
  "$ROOT/ios/tests/navigation-surface-aa36/SDKStubs.swift" \
  "$ROOT/ios/tests/navigation-surface-aa36/main.swift" \
  -o "$OUT/navigation-surface-aa36"
"$OUT/navigation-surface-aa36"

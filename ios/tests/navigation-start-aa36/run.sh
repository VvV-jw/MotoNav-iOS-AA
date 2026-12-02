#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
BUILD="${MOTONAV_TEST_OUTPUT:-$ROOT/.build/navigation-start-aa36}"
mkdir -p "$BUILD/bin" "$BUILD/module-cache"
python3 "$ROOT/ios/tests/navigation-start-aa36/extract-production.py" "$BUILD"
swiftc -O -module-cache-path "$BUILD/module-cache" \
  "$ROOT/ios/MotoNav/ArrivalPolicy.swift" \
  "$ROOT/ios/MotoNav/LocationReadiness.swift" \
  "$ROOT/ios/MotoNav/NavigationPosePolicy.swift" \
  "$ROOT/ios/MotoNav/NavigationRecovery.swift" \
  "$ROOT/ios/MotoNav/JourneyPolicy.swift" \
  "$ROOT/ios/MotoNav/RouteFlowPolicy.swift" \
  "$ROOT/ios/MotoNav/MapGeo.swift" \
  "$ROOT/ios/tests/navigation-start-aa36/SDKStubs.swift" \
  "$BUILD/ProductionNavigationStart.swift" \
  "$ROOT/ios/tests/navigation-start-aa36/main.swift" \
  -o "$BUILD/bin/navigation-start-aa36"
"$BUILD/bin/navigation-start-aa36"

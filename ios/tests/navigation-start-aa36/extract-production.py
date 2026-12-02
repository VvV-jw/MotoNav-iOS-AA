#!/usr/bin/env python3
"""Replay real navigation entry methods against explicit SDK/device boundaries."""
from pathlib import Path
import hashlib
import json
import sys

ROOT = Path(__file__).resolve().parents[3]
OUTPUT = Path(sys.argv[1])
OUTPUT.mkdir(parents=True, exist_ok=True)
SOURCE = ROOT / "ios/MotoNav/NaviBridge.swift"
text = SOURCE.read_text(encoding="utf-8")
records = []


def extract(signature, source="ios/MotoNav/NaviBridge.swift"):
    actual = (ROOT / source).read_text(encoding="utf-8")
    start = actual.index(signature)
    brace = actual.index("{", start)
    depth, end = 1, brace + 1
    while depth:
        depth += (actual[end] == "{") - (actual[end] == "}")
        end += 1
    body = actual[start:end]
    records.append({
        "source": source,
        "signature": signature,
        "sha256": hashlib.sha256(body.encode()).hexdigest(),
    })
    return body.removeprefix("private ")


signatures = [
    "struct RouteOption: Identifiable",
    "private struct SDKVehicle",
    "private func freshRecoveryPosition() -> (lat: Double, lng: Double)?",
    "func myPosition() -> (lat: Double, lng: Double)?",
    "func select(routeID: Int)",
    "func recordSDKMode(",
    "@discardableResult func restartSimulation(",
    "func stop()",
    "var navigationOwner: UInt64?",
    "var canStartNavigation: Bool",
    "private func failNavigationStart(_ reason: String)",
    "func start(emulate: Bool)",
    "private func publishSDKRoutes(",
    "static func distM(",
]
generated = "import Foundation\n"
generated += extract("enum SDKDrivingMode", "ios/MotoNav/SDKDrivingSurface.swift") + "\n"
generated += "extension NaviBridge {\n"
generated += "\n\n".join(extract(signature) for signature in signatures)
generated += "\n}\n"
(OUTPUT / "ProductionNavigationStart.swift").write_text(generated, encoding="utf-8")
(OUTPUT / "production-source.json").write_text(json.dumps({
    "sourceSHA256": hashlib.sha256(SOURCE.read_bytes()).hexdigest(),
    "methods": records,
    "scope": "Production method bodies unchanged; only private visibility removed for test adapters.",
}, indent=2) + "\n", encoding="utf-8")
print("Extracted real navigation start/origin/selection methods for boundary replay.")

#!/usr/bin/env python3
"""Extract the real settings property and audit production surface ownership."""
from pathlib import Path
import hashlib
import json
import sys

ROOT = Path(__file__).resolve().parents[3]
OUT = Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)


def block(text, signature):
    start = text.index(signature)
    at = text.index("{", start)
    depth, end = 1, at + 1
    while depth:
        depth += (text[end] == "{") - (text[end] == "}")
        end += 1
    return text[start:end]


settings = (ROOT / "ios/MotoNav/Settings.swift").read_text(encoding="utf-8")
property_source = block(settings, "@Published var theme: Int")
adapted = property_source.replace("@Published var theme: Int", "var theme: Int = 2", 1)
generated = (
    "import Foundation\nfinal class StyleSettingsHarness {\n"
    "    let ud = StyleDefaults()\n"
    "    var buildingSyncs = 0\n"
    "    func syncBuildingContinuity() { buildingSyncs += 1 }\n"
    + adapted
    + "\n}\n"
)
(OUT / "ProductionStyleSetting.swift").write_text(generated, encoding="utf-8")
view = (ROOT / "ios/MotoNav/NaviScreen.swift").read_text(encoding="utf-8")
bridge = (ROOT / "ios/MotoNav/NaviBridge.swift").read_text(encoding="utf-8")
assert "removeDataRepresentative" not in block(view, "static func dismantleUIView(")
assert "coordinator.surface.detach(" in block(view, "static func dismantleUIView(")
assert "makeCoordinator() -> Coordinator" in view
assert "surface: navi.drivingSurface, owner: navi.navigationOwner" in view
assert "currentOwner: NaviBridge.shared.navigationOwner" in view
assert "let drivingSurface = SDKDrivingSurface()" in bridge
assert "drivingSurface.end(owner: token)" in block(bridge, "private func finish(")
for signature in (
    "func rebuildManager()", "private func replaceIdleSDKManager()",
    "func releaseForWebMetadata()", "func clearPlan()",
):
    assert "drivingSurface.reset()" in block(bridge, signature), signature
records = {
    name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
    for name in (
        "ios/MotoNav/SDKDrivingSurface.swift", "ios/MotoNav/NaviScreen.swift",
        "ios/MotoNav/NaviBridge.swift", "ios/MotoNav/Settings.swift",
    )
}
(OUT / "production-source.json").write_text(json.dumps({
    "sourceSHA256": records,
    "settingsPropertySHA256": hashlib.sha256(property_source.encode()).hexdigest(),
    "scope": "Real SDKDrivingSurface compiled unchanged with explicit UI/SDK boundaries; real theme setter only loses its Published wrapper and gains a test initial value.",
    "liveSDKEngineContinuityTested": False,
}, indent=2) + "\n", encoding="utf-8")
print("PASS production surface ownership wiring and real style setter extraction.")

#!/usr/bin/env python3
"""Check the app's destination and control contracts without claiming native UI execution."""
from pathlib import Path
import json
import re

ROOT = Path(__file__).resolve().parents[1]


def read(name):
    return (ROOT / name).read_text(encoding="utf-8")


def main():
    content = read("ios/MotoNav/ContentView.swift")
    device = read("ios/MotoNav/DeviceDashboardView.swift")
    keys = read("ios/MotoNav/KeySetupView.swift")
    previews = read("ios/previews/AppPagesPreview.swift")
    adapters = read("ios/previews/AppPagesAdapters.swift")
    tests = read("ios/previews/AppPagesUITests.swift")
    capture = read("scripts/capture-app-pages.sh")
    reuse = read("scripts/verify-native-app-pages.py")

    tabs = re.findall(r'\.tabItem\s*\{\s*Label\("([^"]+)"', content)
    assert tabs == ["导航", "圆屏", "设置"], tabs
    assert "@State private var page = 0" in content
    assert "TabView(selection: $page)" in content
    assert "NavigationStack { content }" in device
    assert "if #available(iOS 16.0, *)" in device
    assert "NavigationView { content }.navigationViewStyle(.stack)" in device
    assert "showDeviceSettings" not in content
    assert "private var displayCard" not in content
    assert "private var settingsCard" not in content
    assert "DeviceSummaryCard" not in device
    assert device.count("NavigationStyleControls(settings: settings)") == 1
    assert "NavigationStyleControls(settings: settings)" not in content

    device_routes = {
        "device.connection.open", "device.adjustments.open", "device.elements.open",
        "device.music.open", "device.notifications.open", "device.refresh.open",
    }
    settings_routes = {
        "settings.voice", "settings.offline", "settings.maps",
        "settings.appearance", "settings.diagnostics",
    }
    for identifier in device_routes:
        assert f'.accessibilityIdentifier("{identifier}")' in device, identifier
    for identifier in settings_routes:
        assert f'.accessibilityIdentifier("{identifier}")' in content, identifier
    for binding in (
        "$settings.theme", "$settings.nightMode", "$settings.rotationDeg",
        "$settings.brightAuto", "$settings.brightDay", "$settings.brightNight",
        "$settings.brightness", "$settings.progressRing", "$settings.leadMs",
        "$settings.curve", "$settings.mapOn", "$settings.trail", "$settings.clean",
        "$settings.buildings", "$settings.musicHID", "$settings.swapMediaButtons",
        "$settings.musicLyrics", "$settings.bootBrand",
    ):
        assert binding in device, binding
    for action in ("ble.setScreenMHz($0)", "ble.setScreenFast($0)",
                   "ble.retryBuildingCapability()", "MusicBridge.shared.authorize()",
                   "test: ble.testNotification", "refresh: ble.retryNotificationCapability"):
        assert action in device, action
    assert "KeySetupView(embedded: true)" in content
    assert "if embedded { setupContents }" in keys
    assert "else { AppNavigationContainer { setupContents } }" in keys
    for guard in (
        "guard !navigationBlockedByCruise() else { return }",
        ".disabled(routeSwitchBlocked)", "viaEditTicket = navi.beginViaEditing()",
        "navi.start(emulate: emulate)", "navi.restorePendingRecovery()",
    ):
        assert guard in content, guard
    assert 'Text("摩托车").tag(0); Text("汽车").tag(2)' in content
    assert 'PillButton(title: "开始导航"' in content
    assert 'PillButton(title: "模拟"' in content

    assert 'scene.contains("display") ? 1' in previews
    assert 'scene.contains("voice") ? 2' in previews
    assert 'scene.contains("device") ? 3' in previews
    assert 'scene.contains("settings") || scene.contains("keys") ? 4 : 0' in previews
    assert "@Published var screenMHz = 40" in adapters
    assert "@Published var screenFast = 0" in adapters
    legacy_tests = {
        "testCoastAndGTA6StyleSelectionUsesRealSettingsCommands",
        "testAudioVolumeAndPhysicalButtonSettings", "testDayNightSwitchPreservesActiveNavigation",
        "testMainTabsRemainReachable", "testContinueSavedPreparationCallsControlOnce",
        "testDiscardSavedPreparation", "testMismatchedStyleRemainsRecoverable",
        "testSavingAndFailureDoNotDisableMaintenance", "testLargeFontBottomTabsRemainReachable",
        "testLargeFontSimulationControlsRemainReachable", "testJourneyLibraryEmptyRenameAndDelete",
        "testSavedJourneyRequiresFreshPhoneLocation", "testViaDraftCancelPreservesOriginalOrder",
        "testViaDraftAppliesReorderAndDeletionOnce", "testMutedHomeRestoresVoiceInPlace",
        "testReturnToDriveNavigationDoesNotStartOrStopTrip",
        "testIndependentNavigationRestoresVoiceWithoutStopping",
        "testMapHomeSearchKeepsMotorcyclePlanningExplicit",
        "testIndependentCompactControlsExpandWithoutEndingTrip",
        "testRoundDeviceConnectionSearchAndStopUseLiveState",
        "testDeviceSettingsAndNotificationsRemainReachable",
    }
    test_names = re.findall(r"\bfunc (test\w+)\(", tests)
    assert len(test_names) == len(set(test_names)) == 24, test_names
    assert legacy_tests.issubset(test_names), sorted(legacy_tests - set(test_names))
    for stale_route in ("tab.voice", "tab.keys", "tab.display"):
        assert stale_route not in tests, stale_route
    assert 'app.tabBars.buttons.count, 3' in tests
    assert "summary['totalTestCount']==24" in capture
    assert "summary['totalTestCount']==summary['passedTests']==24" in reuse
    assert "previewSourceHashes" in capture and "previewSourceHashes" in reuse

    scene_block = re.search(r"SCENES=\((.*?)\n\)", capture, re.S)
    assert scene_block is not None
    base_scenes = re.findall(r"\bpage-[a-z0-9-]+", scene_block.group(1))
    scenes = set(base_scenes) | {scene + "-night" for scene in base_scenes if "night" not in scene}
    assert len(scenes) == 107, len(scenes)
    print(json.dumps({
        "status": "PASS",
        "kind": "static source and preview contract check",
        "primaryDestinations": tabs,
        "deviceDestinations": len(device_routes),
        "generalSettingsDestinations": len(settings_routes),
        "requestedNativeSceneCaptures": len(scenes),
        "nativeUITestMethodsPrepared": len(test_names),
        "nativeCompilationExecuted": False,
        "nativeUITestsExecuted": False,
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()

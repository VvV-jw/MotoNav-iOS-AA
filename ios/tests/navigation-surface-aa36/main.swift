import Foundation

var checks = 0
func check(_ value: Bool, _ message: String) {
    checks += 1
    precondition(value, message)
}
final class Delegate: AMapNaviDriveViewDelegate {}

check(SDKDrivingMode.expected(simulation: true) == 2 && SDKDrivingMode.expected(simulation: false) == 1,
      "SDK navigation mode values match the public SDK enum")
for active in [false, true] {
    for simulation in [false, true] {
        for reported in [0, 1, 2] {
            let interrupted = SDKDrivingMode.simulationInterrupted(active: active, simulation: simulation, reported: reported)
            check(interrupted == (active && simulation && reported != 2),
                  "Only an active simulation leaving emulator mode reports simulation interruption")
        }
    }
}

// The legacy page-scoped weak view disappears when the page is dismantled.
do {
    let manager = AMapNaviDriveManager()
    var page: AMapNaviDriveView? = AMapNaviDriveView(frame: .zero)
    weak var observer = page
    manager.addDataRepresentative(page!)
    manager.emitPosition(1)
    manager.removeDataRepresentative(page!)
    page = nil
    check(observer == nil && manager.removals == 1,
          "Baseline reproduces page teardown losing the SDK view; it does not claim the SDK engine itself stopped")
}

// Both GPS and simulation use the same production surface ownership path.
for simulated in [false, true] {
    let store = SDKDrivingSurface(), manager = AMapNaviDriveManager()
    let controller = Delegate(), owner: UInt64 = simulated ? 12 : 11
    let created = AMapNaviDriveView.created, released = AMapNaviDriveView.released
    var presentation = UUID()
    var page = store.present(owner: owner, currentOwner: owner, presentation: presentation,
        manager: manager, delegate: controller, night: false)
    weak var held = page
    check(page != nil && page?.delegate === controller, "Current navigation page receives its SDK view")
    check(page?.showTrafficLights == true && page?.showTrafficLightView == true,
          "SDK traffic-light presentation stays enabled")
    for sequence in 1...1000 {
        manager.emitPosition(sequence)
        check(held?.lastSequence == sequence, "A genuine boundary callback reaches the retained surface")
        store.detach(page!, owner: owner, presentation: presentation)
        page = nil
        check(held != nil && held?.delegate == nil, "Leaving the page keeps the SDK view without retaining its UI delegate")
        manager.emitPosition(sequence + 1000)
        check(held?.lastSequence == sequence + 1000, "Detached session remains registered for real boundary callbacks")
        let previousPresentation = presentation
        presentation = UUID()
        page = store.present(owner: owner, currentOwner: owner, presentation: presentation,
            manager: manager, delegate: controller, night: sequence % 2 == 0)
        check(page === held && manager.registrations == 1 && manager.removals == 0,
              "Reopening navigation and changing the palette reuse one registered SDK object")
        store.detach(page!, owner: owner, presentation: previousPresentation)
        check(page?.delegate === controller, "Late old-page teardown cannot detach the new presentation")
    }
    check(AMapNaviDriveView.created == created + 1, "Repeated page presentations allocate exactly one SDK view")
    store.end(owner: owner + 100)
    check(manager.removals == 0 && held != nil, "An old or unrelated session cannot release the current surface")
    store.end(owner: owner)
    check(manager.removals == 1 && page?.delegate == nil, "Explicit session end unregisters once")
    page = nil
    check(held == nil && AMapNaviDriveView.released == released + 1,
          "The completed session releases its strong SDK view ownership")
    store.end(owner: owner)
    store.reset()
    check(manager.removals == 1, "Repeated cleanup cannot unregister twice")
}

do {
    let store = SDKDrivingSurface(), firstManager = AMapNaviDriveManager()
    let secondManager = AMapNaviDriveManager(), controller = Delegate()
    let firstPresentation = UUID(), secondPresentation = UUID()
    let old = store.present(owner: 20, currentOwner: 20, presentation: firstPresentation,
        manager: firstManager, delegate: controller, night: false)!
    let current = store.present(owner: 21, currentOwner: 21, presentation: secondPresentation,
        manager: secondManager, delegate: controller, night: true)!
    check(old !== current && firstManager.removals == 1 && secondManager.registrations == 1,
          "A new session uses a fresh view and unregisters from the original manager")
    store.detach(old, owner: 20, presentation: firstPresentation)
    store.end(owner: 20)
    check(current.delegate === controller && secondManager.removals == 0,
          "Late completion and dismantle from a previous session preserve the new session")
    let stale = store.present(owner: 20, currentOwner: 21, presentation: UUID(),
        manager: firstManager, delegate: controller, night: false)
    check(stale == nil && current.delegate === controller && secondManager.removals == 0,
          "A stale presentation cannot reacquire ownership or replace the current surface")
    let replacementManager = AMapNaviDriveManager()
    let replacement = store.present(owner: 21, currentOwner: 21, presentation: UUID(),
        manager: replacementManager, delegate: controller, night: false)!
    check(replacement !== current && secondManager.removals == 1 && replacementManager.registrations == 1,
          "Manager replacement cannot reuse a view bound to an old SDK singleton")
    store.reset()
    check(replacementManager.removals == 1, "Idle manager teardown releases its associated view")
}

do {
    let store = SDKDrivingSurface(), manager = AMapNaviDriveManager()
    let presentation = UUID()
    var page = store.present(owner: nil, currentOwner: nil, presentation: presentation,
        manager: manager, delegate: nil, night: false)
    weak var held = page
    store.detach(page!, owner: nil, presentation: presentation)
    page = nil
    check(held == nil && manager.removals == 1, "An arrival-only page does not retain a view after dismissal")
}

do {
    let settings = StyleSettingsHarness(), ble = BleLink.shared, feeder = MapFeeder.shared
    ble.clear()
    let traceCount = MapPipelineTrace.styles
    settings.theme = 2
    check(ble.cancellations == 0 && ble.commands.isEmpty && feeder.previousStyles.isEmpty,
          "Assigning the active theme cannot cancel or restart an in-flight map")
    check(settings.ud.writes == 0 && settings.buildingSyncs == 0 && MapPipelineTrace.styles == traceCount,
          "A no-op selection has no persistence, trace or synchronization side effects")
    settings.theme = 14
    check(ble.cancellations == 1 && ble.commands == ["#t,14,1"] && feeder.previousStyles == [2],
          "A real style transition still queues exactly one current theme command and map handoff")
    check(settings.ud.writes == 1 && settings.buildingSyncs == 1 && MapPipelineTrace.styles == traceCount + 1,
          "A real style selection retains its persistence and synchronization behavior")
    settings.theme = 14
    check(ble.cancellations == 1 && ble.commands.count == 1 && feeder.previousStyles.count == 1,
          "Selecting the new current theme again preserves its in-flight map")
}

print("Navigation surface ownership: \(checks) checks passed")

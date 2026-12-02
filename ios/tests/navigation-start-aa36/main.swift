import Foundation

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    precondition(condition(), message)
}
func resetBoundaries(age: TimeInterval = 0) {
    let service = LocationService.shared
    service.location = .init(coordinate: .init(latitude: 30, longitude: 120),
        horizontalAccuracy: 5, timestamp: Date().addingTimeInterval(-age))
    service.permission = .allowed; service.fullAccuracy = true
    service.startCalls = 0; service.preciseValues = []
    WebMotorSession.shared.running = false
    RoutePlanningGeneration.shared.invalidate()
    BleLink.shared.commands = []
    MapFeeder.shared.starts = 0; MapFeeder.shared.ends = 0; MapFeeder.shared.prepared = []
    RideRecorder.shared.starts = 0
    ShareGuide.shared.starts = 0; ShareGuide.shared.stops = 0
    MapPipelineTrace.modes = []
}
func candidate() -> NaviBridge {
    let bridge = NaviBridge()
    bridge.arrival.preparePlan()
    bridge.plannedOrigin = bridge.myPosition()
    bridge.routeOptions = [
        .init(id: 1, label: "Recommended", timeS: 900, length: 6800, lights: 10, toll: 0,
            coords: [.init(latitude: 30, longitude: 120), .init(latitude: 30.01, longitude: 120.01)]),
    ]
    return bridge
}
func stopped(_ bridge: NaviBridge) {
    bridge.tick?.invalidate(); bridge.tick = nil
    bridge.arrival.cancel(bridge.arrival.generation)
}
func invalidated(_ bridge: NaviBridge, _ label: String) {
    check(!bridge.navigating && !bridge.routeReady && bridge.planFailed, "\(label): rejected start is explicit")
    check(bridge.routeOptions.isEmpty && bridge.selectedRouteID == -1 && bridge.plannedGroup == nil,
          "\(label): stale candidate cannot leave enabled or misleading route cards")
    check(!bridge.info.isEmpty && !bridge.canStartNavigation, "\(label): a visible reason remains for replan")
}

// A stopped simulation's most recent position remains in memory by design.
// Replay the actual origin method to ensure that memory cannot route a new trip.
resetBoundaries()
do {
    let bridge = candidate()
    bridge.myLat = 32; bridge.myLng = 122
    _ = bridge.navigationPose.sdkFix(lat: 32, lng: 122, heading: 90, kmh: 60,
        uptime: ProcessInfo.processInfo.systemUptime)
    let phone = MapGeo.wgsToGcj(30, 120)
    let idle = bridge.myPosition()
    check(idle?.lat == phone.lat && idle?.lng == phone.lng,
          "Idle planning uses the current phone fix rather than an ended emulator's coordinate")
    bridge.navigating = true; bridge.emulating = true
    check(bridge.myPosition()?.lat == 32, "An active emulator can still display its actual fresh SDK pose")
    bridge.navigating = false
    LocationService.shared.location = .init(coordinate: .init(latitude: 30, longitude: 120),
        horizontalAccuracy: 5, timestamp: Date().addingTimeInterval(-45))
    check(bridge.myPosition() == nil, "A stopped session cannot substitute its position for stale phone GPS")
}

for reason in ["stale", "denied", "moved"] {
    resetBoundaries()
    let bridge = candidate()
    if reason == "stale" {
        LocationService.shared.location = .init(coordinate: .init(latitude: 30, longitude: 120),
            horizontalAccuracy: 5, timestamp: Date().addingTimeInterval(-45))
    } else if reason == "denied" {
        LocationService.shared.permission = .denied
    } else {
        bridge.plannedOrigin = (lat: 32, lng: 122)
    }
    bridge.start(emulate: false)
    invalidated(bridge, reason)
    check(bridge.driveRecoveryNeedsFreshFix, "\(reason): retry must plan against a new validated phone fix")
    check(bridge.manager.gpsStarts == 0 && BleLink.shared.commands.isEmpty,
          "\(reason): rejection never starts the SDK or clears the round display")
    // A query result from the new fix is the SDK boundary, not a fake replan.
    resetBoundaries()
    bridge.plannedOrigin = bridge.myPosition()
    bridge.plannedGroup = AMapNaviRouteGroup()
    let newRoute = AMapNaviRoute()
    bridge.publishSDKRoutes([NSNumber(value: 1): newRoute], ids: [1], selected: 1, current: newRoute)
    bridge.start(emulate: false)
    check(bridge.navigating && bridge.manager.gpsStarts == 1,
          "\(reason): a newly planned fresh candidate starts successfully")
    check(!bridge.driveRecoveryNeedsFreshFix && !bridge.planFailed,
          "\(reason): a valid retry clears the rejected-start state")
    stopped(bridge)
}

for failure in ["vehicle", "selection", "sdk-gps", "sdk-emulator"] {
    resetBoundaries()
    let bridge = candidate()
    switch failure {
    case "vehicle": bridge.allowVehicle = false
    case "selection":
        bridge.plannedGroup = nil; bridge.manager.naviRoute = nil
        bridge.manager.allowSelection = false
    default: bridge.manager.acceptStart = false
    }
    bridge.start(emulate: failure == "sdk-emulator")
    invalidated(bridge, failure)
    check(!bridge.emulating && !bridge.emuPaused, "\(failure): failed starts do not leave simulation controls armed")
    check(RideRecorder.shared.starts == 0 && !LocationService.shared.preciseValues.contains(true),
          "\(failure): failed SDK entry never begins recording or precise-navigation mode")
    if failure.hasPrefix("sdk-") {
        check(bridge.finishCalls == 1 && MapFeeder.shared.ends == 1 && bridge.tick == nil,
              "\(failure): provisional map session is cleaned up once")
    }
}

// Selection failure during publication used to leave routeReady=true/id=-1.
resetBoundaries()
do {
    let bridge = candidate()
    bridge.selectedRouteID = -1
    bridge.plannedGroup?.naviRouteID = 7
    bridge.plannedGroup?.allowSelection = false
    bridge.publishSDKRoutes([NSNumber(value: 1): AMapNaviRoute()], ids: [1], selected: 1, current: nil)
    invalidated(bridge, "initial route selection")
    check(MapFeeder.shared.prepared.isEmpty, "A rejected SDK route cannot begin background map preparation")
}

// Synchronous SDK callbacks and queued double taps both see the armed owner.
for emulate in [false, true] {
    resetBoundaries()
    let bridge = candidate()
    bridge.manager.onStart = { bridge.start(emulate: emulate) }
    bridge.start(emulate: emulate)
    bridge.start(emulate: emulate)
    check(bridge.manager.gpsStarts + bridge.manager.emulatorStarts == 1,
          "Reentrant and repeated starts cannot invoke the SDK twice")
    check(MapFeeder.shared.starts == 1 && BleLink.shared.commands.filter { $0 == "C" }.count == 1,
          "Duplicate clicks do not clear or restart the already active map")
    check(bridge.navigating && bridge.tick != nil, "Accepted start retains one live guidance owner")
    check(RideRecorder.shared.starts == (emulate ? 0 : 1), "Recording begins only for an accepted real trip")
    bridge.manager.onStart = nil; stopped(bridge)
}

for emulate in [false, true] {
    resetBoundaries()
    let bridge = candidate()
    bridge.travelMode = .motorcycle
    bridge.plannedVehicle = .init(mode: .motorcycle, plate: "TEST123", cc: 400)
    bridge.plannedGroup = nil
    bridge.start(emulate: emulate)
    check(bridge.navigating && bridge.travelMode == .motorcycle,
          "A valid motorcycle plan starts in its original SDK mode")
    check(ShareGuide.shared.starts == 0 && ShareGuide.shared.stops == 1,
          "Motorcycle entry never starts the extra driving-strategy share engine")
    check(bridge.manager.gpsStarts == (emulate ? 0 : 1) &&
          bridge.manager.emulatorStarts == (emulate ? 1 : 0),
          "The selected GPS/simulation intent is preserved for motorcycle navigation")
    stopped(bridge)
}

resetBoundaries()
do {
    let bridge = candidate()
    bridge.manager.onStart = {
        _ = bridge.arrival.complete(bridge.arrival.generation, event: .destination)
        bridge.navigating = false
    }
    bridge.start(emulate: false)
    check(!bridge.navigating && bridge.tick == nil && RideRecorder.shared.starts == 0,
          "Synchronous terminal callback cannot be overwritten by the start return")
    bridge.manager.onStart = nil
}

for blocked in 0..<9 {
    resetBoundaries()
    let bridge = candidate()
    switch blocked {
    case 0: bridge.routeReady = false
    case 1: bridge.selectedRouteID = -1
    case 2: bridge.editingVias = true
    case 3: bridge.calculating = true
    case 4: bridge.recoveryBusy = true
    case 5: bridge.navigating = true
    case 6: bridge.cruising = true
    case 7: WebMotorSession.shared.running = true
    default: _ = RoutePlanningGeneration.shared.begin()
    }
    check(!bridge.canStartNavigation, "UI and engine share the same blocked-entry condition: \(blocked)")
    bridge.start(emulate: true)
    check(bridge.manager.gpsStarts + bridge.manager.emulatorStarts == 0 && BleLink.shared.commands.isEmpty,
          "Ineligible entry leaves the SDK and current round display untouched: \(blocked)")
}
resetBoundaries(age: 45)
do {
    let bridge = candidate()
    bridge.start(emulate: true)
    check(bridge.navigating && bridge.manager.emulatorStarts == 1,
          "An explicitly selected simulation remains possible without new phone GPS")
    stopped(bridge)
}
resetBoundaries()
do {
    let bridge = candidate()
    bridge.start(emulate: true)
    let owner = bridge.navigationOwner!
    let oldManager = AMapNaviDriveManager()
    bridge.recordSDKMode(oldManager, reported: 1, reason: 3)
    check(!bridge.simulationInterrupted && MapPipelineTrace.modes.isEmpty,
          "An obsolete SDK manager cannot mark the active simulation interrupted")
    bridge.recordSDKMode(bridge.manager, reported: 2, reason: 3)
    bridge.recordSDKMode(bridge.manager, reported: 2, reason: 3)
    check(MapPipelineTrace.modes.count == 1 && MapPipelineTrace.modes.last?.expected == 2,
          "Identical sampled mode observations are coalesced against the expected emulator mode")
    bridge.recordSDKMode(bridge.manager, reported: 1, reason: 3)
    check(bridge.simulationInterrupted, "GPS mode in a simulation is interrupted, never fresh emulator guidance")
    bridge.recordSDKMode(bridge.manager, reported: 0, reason: 2)
    check(bridge.simulationInterrupted && bridge.navigating,
          "SDK mode observations do not silently stop, resume or replace the user's simulation")
    let startCount = bridge.manager.emulatorStarts, stopCount = bridge.manager.stops
    check(!bridge.restartSimulation(ifOwner: owner + 1) &&
          bridge.manager.emulatorStarts == startCount && bridge.manager.stops == stopCount,
          "A stale page owner cannot restart the current trip")
    let group = bridge.plannedGroup, destination = bridge.plannedOrigin
    check(bridge.restartSimulation(ifOwner: owner), "The current user can explicitly restart an interrupted simulation")
    check(bridge.navigationOwner != owner && bridge.plannedGroup === group &&
          bridge.plannedOrigin?.lat == destination?.lat && bridge.selectedRouteID == 1,
          "Restart creates a fresh guidance generation while preserving the accepted itinerary and selection")
    check(bridge.manager.emulatorStarts == startCount + 1 && bridge.manager.stops == stopCount + 2 &&
          !bridge.simulationInterrupted && !bridge.emuPaused,
          "Restart performs explicit stop then one emulator start without an automatic GPS fallback")
    check(!bridge.restartSimulation(ifOwner: owner), "The old restart action cannot act on its replacement trip")
    stopped(bridge)
}
for blocked in 0..<8 {
    resetBoundaries()
    let bridge = candidate()
    bridge.start(emulate: true)
    let owner = bridge.navigationOwner
    bridge.simulationInterrupted = true
    switch blocked {
    case 0: bridge.routeReady = false
    case 1: bridge.selectedRouteID = -1
    case 2: bridge.editingVias = true
    case 3: bridge.calculating = true
    case 4: bridge.recoveryBusy = true
    case 5: _ = RoutePlanningGeneration.shared.begin()
    case 6: WebMotorSession.shared.running = true
    default: bridge.emulating = false
    }
    let stops = bridge.manager.stops
    check(!bridge.restartSimulation(ifOwner: owner) && bridge.manager.stops == stops &&
          bridge.manager.emulatorStarts == 1 && bridge.navigating,
          "Invalid restart context preserves the existing trip until an explicit valid action: \(blocked)")
    stopped(bridge)
}
for synchronousEnd in [false, true] {
    resetBoundaries()
    let bridge = candidate()
    bridge.start(emulate: true)
    let owner = bridge.navigationOwner
    bridge.simulationInterrupted = true
    if synchronousEnd {
        bridge.manager.onStart = {
            _ = bridge.arrival.complete(bridge.arrival.generation, event: .destination)
            bridge.navigating = false
        }
    } else { bridge.manager.acceptStart = false }
    check(!bridge.restartSimulation(ifOwner: owner) && !bridge.navigating && bridge.tick == nil,
          "A refused or synchronously completed restart cannot leave a live guidance timer")
    if !synchronousEnd { invalidated(bridge, "refused explicit restart") }
    bridge.manager.onStart = nil
}
resetBoundaries()
do {
    let bridge = candidate()
    bridge.start(emulate: false)
    bridge.recordSDKMode(bridge.manager, reported: 1, reason: 3)
    check(!bridge.simulationInterrupted && MapPipelineTrace.modes.last?.expected == 1,
          "A real GPS trip remains a GPS trip when recording its SDK mode")
    check(!bridge.restartSimulation(ifOwner: bridge.navigationOwner) && bridge.manager.emulatorStarts == 0,
          "Real navigation cannot be restarted as simulation by the recovery control")
    stopped(bridge)
}
print("navigation-start-aa36 production replay: \(checks) checks passed")

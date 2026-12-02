import Foundation

// SDK, CoreLocation, persistence and BLE are explicit boundaries. Entry state,
// freshness checks, route selection and SDK-start decisions are production code.
struct CLLocationCoordinate2D {
    let latitude: Double, longitude: Double
}
struct TestLocation {
    let coordinate: CLLocationCoordinate2D
    let horizontalAccuracy: Double
    let timestamp: Date
}
final class LocationService {
    static let shared = LocationService()
    var location: TestLocation?
    var permission = LocationReadiness.Permission.allowed
    var fullAccuracy = true
    var startCalls = 0, preciseValues: [Bool] = []
    func start() { startCalls += 1 }
    func setPrecise(_ value: Bool) { preciseValues.append(value) }
    func readiness(at now: Date) -> LocationReadiness.Result {
        LocationReadiness.evaluate(permission: permission,
            fixAge: location.map { now.timeIntervalSince($0.timestamp) },
            accuracy: location?.horizontalAccuracy,
            validCoordinate: location.map {
                NavigationPosePolicy.validCoordinate(lat: $0.coordinate.latitude, lng: $0.coordinate.longitude)
            } ?? false, fullAccuracy: fullAccuracy)
    }
}
final class WebMotorSession {
    static let shared = WebMotorSession()
    var running = false
}
final class Settings {
    static let shared = Settings()
    var avoidHighway = false
}
final class BleLink {
    static let shared = BleLink()
    var commands: [String] = []
    func send(_ command: String) { commands.append(command) }
}
final class MapFeeder {
    static let shared = MapFeeder()
    var starts = 0, ends = 0, prepared: [String] = [], ghosts = 0
    func onNaviStart() { starts += 1 }
    func onNaviEnd() { ends += 1 }
    func prepareRoute(key: String, coords: [(lat: Double, lng: Double)]) { prepared.append(key) }
    func setGhost(_ value: [(lat: Double, lng: Double)]?) { ghosts += 1 }
}
final class RideRecorder {
    static let shared = RideRecorder()
    var starts = 0
    func start(_ name: String) { starts += 1 }
}
enum AmapShare {
    struct Route { let pts: [(lat: Double, lng: Double)] }
}
final class ShareGuide {
    static let shared = ShareGuide()
    var starts = 0, stops = 0
    func start(_ route: AmapShare.Route?, avoidHighway: Bool, emulate: Bool, myLat: Double, myLng: Double) {
        starts += 1
    }
    func stop() { stops += 1 }
}
enum MapPipelineTrace {
    static var modes: [(reported: Int, expected: Int, reason: Int)] = []
    static func event(_ name: String, _ fields: [String: Int]) {
        if name == "sdk-mode" {
            modes.append((fields["state"]!, fields["expectedMode"]!, fields["reason"]!))
        }
    }
}
struct AMapNaviPoint { let latitude: Double, longitude: Double }
struct AMapNaviRouteLabel { let content: String }
final class AMapNaviRoute {
    var routeTime = 900, routeLength = 6800, routeTrafficLightCount = 10, routeTollCost = 0
    var routeLabels: [AMapNaviRouteLabel]? = []
    var routeCoordinates = [
        AMapNaviPoint(latitude: 30, longitude: 120),
        AMapNaviPoint(latitude: 30.01, longitude: 120.01),
    ]
}
final class AMapNaviRouteGroup {
    var naviRouteID = 1
    var naviRoute: AMapNaviRoute? = AMapNaviRoute()
    var allowSelection = true
    var selections: [Int] = []
    func selectNaviRoute(withRouteID id: Int) -> Bool {
        selections.append(id)
        guard allowSelection else { return false }
        naviRouteID = id; return true
    }
}
final class AMapNaviDriveManager {
    var naviRouteID = 1
    var naviRoute: AMapNaviRoute? = AMapNaviRoute()
    var allowSelection = true, acceptStart = true
    var gpsStarts = 0, emulatorStarts = 0, stops = 0
    var speeds: [Int32] = [], selections: [Int] = []
    var onStart: (() -> Void)?, onStop: (() -> Void)?
    func stopNavi() { stops += 1; onStop?() }
    func selectNaviRoute(withRouteID id: Int) -> Bool {
        selections.append(id)
        guard allowSelection else { return false }
        naviRouteID = id; return true
    }
    func setEmulatorNaviSpeed(_ speed: Int32) { speeds.append(speed) }
    func startGPSNavi() -> Bool { gpsStarts += 1; onStart?(); return acceptStart }
    func startEmulatorNavi() -> Bool { emulatorStarts += 1; onStart?(); return acceptStart }
    func startGPSNavi(_ group: AMapNaviRouteGroup) -> Bool { startGPSNavi() }
    func startEmulatorNavi(_ group: AMapNaviRouteGroup) -> Bool { startEmulatorNavi() }
}

final class NaviBridge {
    let manager = AMapNaviDriveManager()
    let arrival = ArrivalPolicy()
    var routeReady = true, calculating = false, recoveryBusy = false, editingVias = false
    var navigating = false, cruising = false, planFailed = false
    var selectedRouteID = 1, travelMode = JourneyMode.drive
    var routeOptions: [RouteOption] = []
    var plannedGroup: AMapNaviRouteGroup? = AMapNaviRouteGroup()
    var plannedVehicle: SDKVehicle? = SDKVehicle(mode: .drive, plate: "", cc: 0)
    var plannedOrigin: (lat: Double, lng: Double)?
    var shareRoute: AmapShare.Route?
    var info = "路线规划好了", routeSummary = "", recoveryStatus = ""
    var extraInfo = "", planSeq = 0
    var simulationInterrupted = false
    var sdkModeSample: (reported: Int, expected: Int)?
    var myLat = Double.nan, myLng = Double.nan
    var navigationPose = NavigationPosePolicy()
    var driveRecoveryNeedsFreshFix = false
    var recoveryPassedVias = 0
    var emulating = false, emuPaused = false, emuSpeed = 60
    var tick: Timer?
    static let TICK = 0.2
    var allowVehicle = true, attachments = 0, callbackInstalls = 0
    var savedCheckpoints = 0, finishCalls = 0
    func attach() { attachments += 1 }
    func configureSDKVehicle(_ vehicle: SDKVehicle) -> Bool { allowVehicle }
    func resetState() {
        navigationPose = NavigationPosePolicy()
        simulationInterrupted = false; sdkModeSample = nil
    }
    func discardPendingRecovery() { RoutePlanningGeneration.shared.invalidate() }
    func invalidateArrival() {}
    func installCallbacks() { callbackInstalls += 1 }
    func saveSDKRecovery() { savedCheckpoints += 1 }
    func onTick() {}
    func checkShareMatch() {}
    func finish(_ command: String, _ text: String) {
        finishCalls += 1
        arrival.cancel(arrival.generation)
        navigating = false; simulationInterrupted = false; info = text
        tick?.invalidate(); tick = nil
        MapFeeder.shared.onNaviEnd(); ShareGuide.shared.stop()
        BleLink.shared.send(command)
    }
    static func distText(_ meters: Int) -> String { "\(meters)" }
    static func durText(_ seconds: Int) -> String { "\(seconds)" }
    deinit { tick?.invalidate() }
}

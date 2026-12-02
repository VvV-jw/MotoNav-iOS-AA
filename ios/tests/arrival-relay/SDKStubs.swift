import Foundation

@objc protocol AMapNaviDriveManagerDelegate {}
@objc protocol AMapNaviDriveDataRepresentable {}
final class AMapNaviDriveManager: NSObject {
    enum Mode: Int { case none, gps, emulator }
    var naviMode = Mode.none
}
final class AMapNaviRoute: NSObject {}
final class AMapNaviSuggestChangeMainNaviRouteInfo: NSObject {}
final class AMapNaviInfo: NSObject {}
final class AMapNaviLocation: NSObject {
    var timestamp: Date?
}
final class AMapNaviCameraInfo: NSObject {}
final class AMapNaviTrafficFacilityInfo: NSObject {}
final class AMapNaviCruiseInfo: NSObject {}
final class AMapNaviTrafficStatus: NSObject {}
enum MapPipelineTrace {
    static func event(_ name: String, _ fields: [String: Any] = [:]) {}
}

final class NaviBridge {
    let arrival = ArrivalPolicy()
    var calls: [String] = []
    var terminalCount = 0
    var offMain = false
    func acceptsCallback(_ token: UInt64) -> Bool { arrival.acceptsCallbacks(token) }
    func performCallback(_ token: UInt64, _ body: (NaviBridge) -> Void) {
        if !Thread.isMainThread { offMain = true }
        guard arrival.acceptsCallbacks(token) else { return }
        body(self)
    }
    func mnRouteSuccessOld(_ m: AMapNaviDriveManager) { calls.append("mnRouteSuccessOld") }
    func mnRouteSuccessNew(_ m: AMapNaviDriveManager, type: Int) { calls.append("mnRouteSuccessNew") }
    func mnRouteFail(_ m: AMapNaviDriveManager, error: NSError?) { calls.append("mnRouteFail") }
    func mnSound(_ m: AMapNaviDriveManager, text: String?, type: Int) { calls.append("mnSound") }
    func mnSoundPlaying(_ m: AMapNaviDriveManager) -> Bool { calls.append("mnSoundPlaying"); return true }
    func mnArrived(_ m: AMapNaviDriveManager) { calls.append("mnArrived"); if arrival.complete(arrival.generation, event: .destination) { terminalCount += 1 } }
    func mnEmuEnd(_ m: AMapNaviDriveManager) { calls.append("mnEmuEnd"); if arrival.complete(arrival.generation, event: .emulator) { terminalCount += 1 } }
    func mnYaw(_ m: AMapNaviDriveManager) { calls.append("mnYaw") }
    func mnJam(_ m: AMapNaviDriveManager) { calls.append("mnJam") }
    func mnGps(_ m: AMapNaviDriveManager, strength: Int) { calls.append("mnGps") }
    func recordSDKMode(_ m: AMapNaviDriveManager, reported: Int, reason: Int) { calls.append("sdk-mode:\(reported):\(reason)") }
    func mnSuggest(_ m: AMapNaviDriveManager, info s: AMapNaviSuggestChangeMainNaviRouteInfo?) { calls.append("mnSuggest") }
    func mnNaviRoute(_ m: AMapNaviDriveManager, route: AMapNaviRoute?) { calls.append("mnNaviRoute") }
    func mnNaviInfo(_ m: AMapNaviDriveManager, info n: AMapNaviInfo?) { calls.append("mnNaviInfo") }
    func mnLocation(_ m: AMapNaviDriveManager, location l: AMapNaviLocation?) { calls.append("mnLocation") }
    func mnCameras(_ m: AMapNaviDriveManager, cams: [AMapNaviCameraInfo]?) { calls.append("mnCameras") }
    func mnLaneNavi(_ m: AMapNaviDriveManager, active: Bool) { calls.append(active ? "mnLaneNavi:active" : "mnLaneNavi:inactive") }
    func mnLaneShow(_ m: AMapNaviDriveManager, back: String?, select: String?) { calls.append("mnLaneShow") }
    func mnLaneHide(_ m: AMapNaviDriveManager) { calls.append("mnLaneHide") }
    func mnFacilities(_ m: AMapNaviDriveManager, list: [AMapNaviTrafficFacilityInfo]?) { calls.append("mnFacilities") }
    func mnCruiseCams(_ m: AMapNaviDriveManager, list: [AMapNaviTrafficFacilityInfo]?) { calls.append("mnCruiseCams") }
    func mnCruiseInfo(_ m: AMapNaviDriveManager, info c: AMapNaviCruiseInfo?) { calls.append("mnCruiseInfo") }
    func mnTraffic(_ m: AMapNaviDriveManager, status: [AMapNaviTrafficStatus]?) { calls.append("mnTraffic") }
}

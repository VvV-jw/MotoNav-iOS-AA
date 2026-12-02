import Foundation

// This suite checks ownership; native UI tests cover the real view geometry.
struct CGRect {
    static let zero = CGRect()
}

protocol AMapNaviDriveViewDelegate: AnyObject {}
enum AMapNaviViewMapModeType { case day, night }

final class AMapNaviDriveView {
    static var created = 0
    static var released = 0
    weak var delegate: AMapNaviDriveViewDelegate?
    var showTrafficLights = false
    var showTrafficLightView = false
    var mapViewModeType = AMapNaviViewMapModeType.day
    var lastSequence = -1
    init(frame: CGRect) { Self.created += 1 }
    deinit { Self.released += 1 }
}

final class AMapNaviDriveManager {
    final class WeakView {
        weak var value: AMapNaviDriveView?
        init(_ value: AMapNaviDriveView) { self.value = value }
    }
    private var representatives: [WeakView] = []
    private(set) var registrations = 0
    private(set) var removals = 0
    private(set) var deliveries = 0
    func addDataRepresentative(_ view: AMapNaviDriveView) {
        registrations += 1
        representatives.append(WeakView(view))
    }
    func removeDataRepresentative(_ view: AMapNaviDriveView) {
        removals += 1
        representatives.removeAll { $0.value === view || $0.value == nil }
    }
    func emitPosition(_ sequence: Int) {
        for item in representatives {
            guard let view = item.value else { continue }
            view.lastSequence = sequence
            deliveries += 1
        }
    }
}

final class StyleDefaults {
    private(set) var writes = 0
    func set(_ value: Int, forKey: String) { writes += 1 }
}
final class BleLink {
    static let shared = BleLink()
    var cancellations = 0
    var commands: [String] = []
    func cancelMapBulk() { cancellations += 1 }
    func send(_ command: String) { commands.append(command) }
    func clear() { cancellations = 0; commands.removeAll() }
}
final class MapFeeder {
    static let shared = MapFeeder()
    var previousStyles: [Int] = []
    func changeStyle(from previous: Int) { previousStyles.append(previous) }
}
enum MapPipelineTrace {
    static var styles = 0
    static func event(_ name: String, _ fields: [String: Int]) { styles += 1 }
}

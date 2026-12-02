import Foundation
#if canImport(UIKit)
import UIKit
#endif

enum SDKDrivingMode {
    static func expected(simulation: Bool) -> Int { simulation ? 2 : 1 }
    static func simulationInterrupted(active: Bool, simulation: Bool, reported: Int) -> Bool {
        active && simulation && reported != expected(simulation: true)
    }
}

/// The navigation session owns its SDK view. Leaving the phone's navigation
/// page must not unbind the SDK's internal map and navigation handlers.
final class SDKDrivingSurface {
    private var owner: UInt64?
    private var presentation: UUID?
    private var view: AMapNaviDriveView?
    private weak var manager: AMapNaviDriveManager?

    func present(owner: UInt64?, currentOwner: UInt64?, presentation: UUID, manager: AMapNaviDriveManager,
                 delegate: AMapNaviDriveViewDelegate?, night: Bool) -> AMapNaviDriveView? {
        precondition(Thread.isMainThread)
        guard owner == currentOwner else { return nil }
        if self.owner != owner || self.manager !== manager { reset() }
        let surface: AMapNaviDriveView
        if let retained = view {
            surface = retained
        } else {
            surface = AMapNaviDriveView(frame: .zero)
            surface.showTrafficLights = true
            surface.showTrafficLightView = true
            self.owner = owner
            self.manager = manager
            view = surface
            manager.addDataRepresentative(surface)
        }
        self.presentation = presentation
        surface.delegate = delegate
        surface.mapViewModeType = night ? .night : .day
        return surface
    }

    func detach(_ surface: AMapNaviDriveView, owner: UInt64?, presentation: UUID) {
        precondition(Thread.isMainThread)
        guard self.owner == owner, self.presentation == presentation, view === surface else { return }
        surface.delegate = nil
        self.presentation = nil
        // Arrival-only pages have no active session to retain the view.
        if owner == nil { reset() }
    }

    func end(owner: UInt64) {
        precondition(Thread.isMainThread)
        guard self.owner == owner else { return }
        reset()
    }

    func reset() {
        precondition(Thread.isMainThread)
        if let surface = view {
            surface.delegate = nil
            manager?.removeDataRepresentative(surface)
        }
        view = nil
        manager = nil
        owner = nil
        presentation = nil
    }
}

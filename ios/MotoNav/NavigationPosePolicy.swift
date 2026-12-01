import Foundation

/// Validates new fixes before they can refresh the navigation watchdog.
struct NavigationPosePolicy {
    struct Pose {
        let lat: Double, lng: Double, heading: Double
        let kmh: Int
    }

    private(set) var lastSDKPositionAt: TimeInterval?
    private(set) var lastFallbackFixAt = Date.distantPast
    private(set) var lastHeading = 0.0

    static func validCoordinate(lat: Double, lng: Double) -> Bool {
        lat.isFinite && lng.isFinite && (-90...90).contains(lat) && (-180...180).contains(lng)
    }

    static func normalizedHeading(_ heading: Double) -> Double? {
        guard heading.isFinite, (0...360).contains(heading) else { return nil }
        return heading == 360 ? 0 : heading
    }

    static func speedKmh(metersPerSecond speed: Double) -> Int {
        guard speed.isFinite, speed > 0 else { return 0 }
        return Int((min(speed, 500 / 3.6) * 3.6).rounded())
    }

    static func wireCoordinate(_ meters: Double) -> Int? {
        let value = (meters * 10).rounded()
        guard value.isFinite, value >= Double(Int32.min), value <= Double(Int32.max) else { return nil }
        return Int(value)
    }

    mutating func sdkFix(lat: Double, lng: Double, heading: Double, kmh: Int,
                         uptime: TimeInterval) -> Pose? {
        guard Self.validCoordinate(lat: lat, lng: lng), uptime.isFinite, uptime >= 0 else { return nil }
        // An unavailable course must not discard a genuine new position.
        let direction = Self.normalizedHeading(heading) ?? lastHeading
        let pose = Pose(lat: lat, lng: lng, heading: direction, kmh: min(500, max(0, kmh)))
        if pose.kmh >= 4 { lastHeading = direction }
        lastSDKPositionAt = uptime
        return pose
    }

    mutating func fallbackFix(lat: Double, lng: Double, course: Double, speed: Double,
                              accuracy: Double, timestamp: Date, now: Date,
                              uptime: TimeInterval) -> Pose? {
        let age = now.timeIntervalSince(timestamp)
        guard Self.validCoordinate(lat: lat, lng: lng), uptime.isFinite, uptime >= 0,
              accuracy.isFinite, (0...50).contains(accuracy),
              age >= -1, age <= 3, timestamp > lastFallbackFixAt,
              lastSDKPositionAt.map({ uptime - $0 >= 2.5 }) ?? true else { return nil }
        let point = MapGeo.wgsToGcj(lat, lng)
        guard Self.validCoordinate(lat: point.lat, lng: point.lng) else { return nil }
        let direction = Self.normalizedHeading(course) ?? lastHeading
        let pose = Pose(lat: point.lat, lng: point.lng, heading: direction,
                        kmh: Self.speedKmh(metersPerSecond: speed))
        if pose.kmh >= 4 { lastHeading = direction }
        lastFallbackFixAt = timestamp
        // A fallback fix is not an SDK callback; do not postpone the next new fix.
        return pose
    }
}

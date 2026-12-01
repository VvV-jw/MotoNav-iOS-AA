import Foundation

var checks = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    precondition(value(), label); checks += 1
}

let invalidHeadings: [Double] = [-1, 360.01, .nan, .infinity, -.infinity]
for heading in invalidHeadings {
    check(NavigationPosePolicy.normalizedHeading(heading) == nil, "Invalid headings cannot become wire angles")
}
check(NavigationPosePolicy.normalizedHeading(0) == 0 &&
      NavigationPosePolicy.normalizedHeading(360) == 0 &&
      NavigationPosePolicy.normalizedHeading(359.9) == 359.9, "North and valid fractional headings are canonical")
for speed in [-1.0, .nan, .infinity, -.infinity] {
    check(NavigationPosePolicy.speedKmh(metersPerSecond: speed) == 0, "Unknown speed cannot trap during Int conversion")
}
check(NavigationPosePolicy.speedKmh(metersPerSecond: 10) == 36 &&
      NavigationPosePolicy.speedKmh(metersPerSecond: .greatestFiniteMagnitude) == 500,
      "Speed is bounded before multiplication and conversion")
for meters in [Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude, Double(Int32.max)] {
    check(NavigationPosePolicy.wireCoordinate(meters) == nil, "Invalid and overflowing positions cannot be packed")
}
check(NavigationPosePolicy.wireCoordinate(-1.25) == -13 &&
      NavigationPosePolicy.wireCoordinate(Double(Int32.max) / 10) == Int(Int32.max),
      "Decimeter wire coordinates round within signed 32-bit bounds")

let invalidCoordinates: [(Double, Double)] = [
    (.nan, 121), (31, .nan), (.infinity, 121), (31, -.infinity),
    (90.01, 121), (-90.01, 121), (31, 180.01), (31, -180.01)
]
var policy = NavigationPosePolicy()
let initial = policy.sdkFix(lat: 31, lng: 121, heading: .nan, kmh: 36, uptime: 100)
check(initial?.heading == 0 && initial?.lat == 31 && initial?.lng == 121,
      "A new SDK coordinate is usable even before any valid heading arrives")
check(policy.sdkFix(lat: 31, lng: 121, heading: 123.5, kmh: 36, uptime: 101)?.heading == 123.5,
      "A valid SDK course becomes the held direction")
for (index, heading) in invalidHeadings.enumerated() {
    let lng = 121 + Double(index + 1) / 1000
    let pose = policy.sdkFix(lat: 31, lng: lng, heading: heading, kmh: 36, uptime: 102 + Double(index))
    check(pose?.lng == lng && pose?.heading == 123.5,
          "Unavailable SDK course preserves each genuinely new position with a safe held direction")
}
check(policy.lastSDKPositionAt == 106 && policy.lastHeading == 123.5,
      "Only a valid emitted position can keep the SDK source fresh")
check(policy.sdkFix(lat: 31, lng: 121.006, heading: 270, kmh: 0, uptime: 106)?.heading == 270 &&
      policy.lastHeading == 123.5, "Stationary course noise cannot replace the held moving direction")
check(policy.sdkFix(lat: 31, lng: 121.007, heading: .nan, kmh: 36, uptime: 106)?.heading == 123.5,
      "Resuming with unknown course uses the last moving direction")

for (index, coordinate) in invalidCoordinates.enumerated() {
    check(policy.sdkFix(lat: coordinate.0, lng: coordinate.1, heading: 270, kmh: 36,
                        uptime: 107 + Double(index)) == nil, "Invalid SDK coordinates are rejected")
}
check(policy.lastSDKPositionAt == 106 && policy.lastHeading == 123.5,
      "Repeated invalid SDK callbacks cannot renew freshness or replace the safe direction")
check(policy.sdkFix(lat: 31, lng: 121, heading: 10, kmh: 30, uptime: .nan) == nil &&
      policy.lastSDKPositionAt == 106, "An invalid reception clock cannot renew freshness")

let wallClock = Date(timeIntervalSince1970: 1_800_000_000)
check(policy.fallbackFix(lat: 31, lng: 121, course: 40, speed: 10, accuracy: 5,
    timestamp: wallClock, now: wallClock, uptime: 108) == nil,
    "A recently valid SDK pose still owns navigation")
let fallback = policy.fallbackFix(lat: 31, lng: 121, course: -1, speed: 10, accuracy: 5,
    timestamp: wallClock, now: wallClock, uptime: 109)
check(fallback?.heading == 123.5 && fallback?.kmh == 36,
      "Invalid SDK coordinates cannot suppress a fresh Core Location fallback")
check(fallback != nil && abs(fallback!.lat - 31) > 0.0001 && abs(fallback!.lat - 31) < 0.02 &&
      abs(fallback!.lng - 121) > 0.0001 && abs(fallback!.lng - 121) < 0.02,
      "A native WGS-84 fallback is converted to the GCJ-02 map frame")
check(policy.lastSDKPositionAt == 106 && policy.lastFallbackFixAt == wallClock,
      "A fallback records its own real fix timestamp without pretending to be an SDK callback")
let secondTimestamp = wallClock.addingTimeInterval(1)
check(policy.fallbackFix(lat: 51.5, lng: -0.12, course: 360, speed: .greatestFiniteMagnitude,
    accuracy: 5, timestamp: secondTimestamp, now: secondTimestamp, uptime: 110)?.heading == 0,
    "Each new fallback remains eligible without an artificial 2.5-second fallback throttle")
check(policy.fallbackFix(lat: 51.5, lng: -0.12, course: 80, speed: 1, accuracy: 5,
    timestamp: secondTimestamp, now: secondTimestamp, uptime: 111) == nil,
    "The same cached Core Location fix is never republished as new")

for (lat, lng) in invalidCoordinates {
    check(policy.fallbackFix(lat: lat, lng: lng, course: 70, speed: 10, accuracy: 5,
        timestamp: wallClock.addingTimeInterval(2), now: wallClock.addingTimeInterval(2), uptime: 112) == nil,
        "Invalid fallback coordinates cannot enter GCJ conversion or refresh timestamps")
}
for (offset, accuracy) in [(-4.0, 5.0), (2.0, 5.0), (0.0, -1.0), (0.0, 51.0), (0.0, Double.nan)] {
    let now = wallClock.addingTimeInterval(10)
    check(policy.fallbackFix(lat: 31, lng: 121, course: 70, speed: 10, accuracy: accuracy,
        timestamp: now.addingTimeInterval(offset), now: now, uptime: 120) == nil,
        "Old, future-dated, or inaccurate native fixes cannot masquerade as current navigation")
}
check(policy.lastFallbackFixAt == secondTimestamp && policy.lastHeading == 0,
      "Rejected fallback inputs leave the last accepted state unchanged")
let outsideChinaTimestamp = wallClock.addingTimeInterval(11)
let outsideChina = policy.fallbackFix(lat: 51.5, lng: -0.12, course: 80, speed: 1, accuracy: 5,
    timestamp: outsideChinaTimestamp, now: outsideChinaTimestamp, uptime: 121)
check(outsideChina?.lat == 51.5 && outsideChina?.lng == -0.12,
      "Coordinates outside the GCJ region are not shifted")
check(policy.sdkFix(lat: 31, lng: 121, heading: 360, kmh: Int.max, uptime: 122)?.kmh == 500 &&
      policy.lastHeading == 0, "Resumed SDK positions normalize north and bound speed")
check(policy.fallbackFix(lat: 31, lng: 121, course: 80, speed: 1, accuracy: 5,
    timestamp: outsideChinaTimestamp.addingTimeInterval(1), now: outsideChinaTimestamp.addingTimeInterval(1),
    uptime: 123) == nil, "A resumed SDK source takes priority again")

print("Navigation pose policy: \(checks) checks passed")

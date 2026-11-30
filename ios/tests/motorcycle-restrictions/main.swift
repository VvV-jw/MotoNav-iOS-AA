import Foundation

private var checks = 0
private func check(_ value: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    if !value() { fatalError(message) }
}
private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func feature(_ id: String = "synthetic-boundary", _ lng: Double = 121) -> [String: Any] {
    [
        "type": "Feature",
        "properties": ["id": id, "name": "Synthetic restricted approach", "vehicle": "motorcycle",
                       "schedule": "always", "kind": "enforcedRestriction"],
        "geometry": ["type": "LineString", "coordinates": [[lng, 31], [lng, 31.0009], [lng, 31.0018]]]
    ]
}
private func feed() -> [String: Any] {
    [
        "type": "FeatureCollection", "schema": "motonav-motorcycle-restrictions-1",
        "coordinateSystem": "WGS84", "sourceName": "Test authority", "scope": "Synthetic test only",
        "sourceURL": "https://example.org/official-test-notice",
        "validFrom": "2020-01-01T00:00:00Z", "validUntil": "2030-01-01T00:00:00Z",
        "features": [feature()]
    ]
}
private func bytes(_ feed: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: feed) }
private func rejects(_ dictionary: [String: Any]) -> Bool {
    do { _ = try MotorcycleRestrictions.load(bytes(dictionary)); return false } catch { return true }
}
private func fix(_ lat: Double, _ seconds: Double = 0, lng: Double = 121, accuracy: Double = 5,
                 course: Double = 0, speed: Double = 20) -> MotorcycleRestrictions.Fix {
    .init(point: .init(lat: lat, lng: lng), accuracy: accuracy, course: course, speed: speed,
          date: now.addingTimeInterval(seconds))
}

let imported = try MotorcycleRestrictions.load(bytes(feed()))
check(imported.count == 1, "valid published approach can load")
check(imported.sourceURL.absoluteString == "https://example.org/official-test-notice", "provenance retained")
check(imported.valid(at: now), "effective feed")
check(!imported.valid(at: imported.validUntil), "expiry is exclusive")
check(!imported.valid(at: imported.validFrom.addingTimeInterval(-1)), "future feed not active")

var invalid = feed(); invalid["coordinateSystem"] = "GCJ02"
check(rejects(invalid), "different datum must not silently shift an enforcement point")
invalid = feed(); invalid["sourceURL"] = "http://example.org/notice"
check(rejects(invalid), "source requires HTTPS")
invalid = feed(); invalid["sourceURL"] = "https://user:secret@example.org/notice"
check(rejects(invalid), "embedded credentials rejected")
invalid = feed(); invalid["sourceName"] = ""
check(rejects(invalid), "missing provenance is not a verified restriction")
invalid = feed(); invalid["scope"] = ""
check(rejects(invalid), "coverage scope required")
invalid = feed(); invalid["validUntil"] = "2019-12-31T00:00:00Z"
check(rejects(invalid), "reversed dates fail")
invalid = feed(); invalid["features"] = []
check(rejects(invalid), "empty feed not reported as coverage")
invalid = feed(); invalid["features"] = [feature(), feature()]
check(rejects(invalid), "duplicate identifiers fail atomically")
var badFeature = feature()
badFeature["geometry"] = ["type": "Point", "coordinates": [121, 31]]
invalid = feed(); invalid["features"] = [badFeature]
check(rejects(invalid), "bare camera point is not a signed restricted road")
badFeature = feature()
badFeature["properties"] = ["id": "x", "name": "x", "vehicle": "motorcycle", "schedule": "weekdays", "kind": "restriction"]
invalid = feed(); invalid["features"] = [badFeature]
check(rejects(invalid), "unimplemented scheduled restrictions not guessed")
badFeature = feature()
badFeature["properties"] = ["id": "x", "name": "x", "vehicle": "car", "schedule": "always", "kind": "restriction"]
invalid = feed(); invalid["features"] = [badFeature]
check(rejects(invalid), "car-only restriction not relabelled for motorcycles")
badFeature = feature()
badFeature["geometry"] = ["type": "LineString", "coordinates": [[31, 121], [31.0009, 121]]]
invalid = feed(); invalid["features"] = [badFeature]
check(rejects(invalid), "GeoJSON longitude-latitude order enforced")
badFeature = feature()
badFeature["geometry"] = ["type": "LineString", "coordinates": [[121, 31], [121, 32]]]
invalid = feed(); invalid["features"] = [badFeature]
check(rejects(invalid), "long sparse geometry cannot mark unrelated streets")
do {
    _ = try MotorcycleRestrictions.load(Data(repeating: 0, count: MotorcycleRestrictions.maximumBytes+1))
    check(false, "oversized input accepted")
} catch { check(true, "input bounded before parsing") }

var gate = MotorcycleRestrictions.Gate()
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0001), now: now) == nil, "one fix is not a warning")
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0003, 1), now: now.addingTimeInterval(1))?.id == "synthetic-boundary",
      "second consistent fresh fix warns")
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0005, 2), now: now.addingTimeInterval(2))?.kind == .enforcedRestriction,
      "enforcement remains an annotation on a restriction")
check(gate.evaluate(imported, session: "motor-2", fix: fix(31.0007, 3), now: now.addingTimeInterval(3)) == nil,
      "new navigation owner cannot inherit observation")
gate.reset()
_ = gate.evaluate(imported, session: "motor-1", fix: fix(31.0001), now: now)
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0003, 1, course: 180), now: now.addingTimeInterval(1)) == nil,
      "opposite direction never warns")
gate.reset()
_ = gate.evaluate(imported, session: "motor-1", fix: fix(31.0001), now: now)
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0003, 1, lng: 121.001), now: now.addingTimeInterval(1)) == nil,
      "parallel road not matched")
gate.reset()
_ = gate.evaluate(imported, session: "motor-1", fix: fix(31.0003), now: now)
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0001, 1), now: now.addingTimeInterval(1)) == nil,
      "moving away not approaching")
gate.reset()
_ = gate.evaluate(imported, session: "motor-1", fix: fix(31.0001), now: now)
check(gate.evaluate(imported, session: nil, fix: fix(31.0003, 1), now: now.addingTimeInterval(1)) == nil,
      "only a real motor session can warn")
gate.reset()
_ = gate.evaluate(imported, session: "motor-1", fix: fix(31.0001), now: now)
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0003, 1, accuracy: 50), now: now.addingTimeInterval(1)) == nil,
      "coarse fixes clear")
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0003, 1), now: now.addingTimeInterval(10)) == nil,
      "old fixes clear")
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0003, 100), now: now) == nil,
      "future timestamps rejected")
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0003, 1, course: -1), now: now.addingTimeInterval(1)) == nil,
      "missing course never guessed")
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0003, 1, speed: 0), now: now.addingTimeInterval(1)) == nil,
      "stationary random bearing not an approach")
gate.reset()
_ = gate.evaluate(imported, session: "motor-1", fix: fix(31.0001), now: now)
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0003, 1), now: imported.validUntil) == nil,
      "expired data cannot warn")
invalid = feed(); invalid["features"] = [feature(), feature("overlap", 121.00003)]
let ambiguous = try MotorcycleRestrictions.load(bytes(invalid))
gate.reset()
_ = gate.evaluate(ambiguous, session: "motor-1", fix: fix(31.0001), now: now)
check(gate.evaluate(ambiguous, session: "motor-1", fix: fix(31.0003, 1), now: now.addingTimeInterval(1)) == nil,
      "ambiguous approaches clear")
gate.reset()
_ = gate.evaluate(imported, session: "motor-1", fix: fix(31.0001), now: now)
check(gate.evaluate(imported, session: "motor-1", fix: fix(31.0001), now: now) == nil, "duplicate fix cannot confirm")
print("Motorcycle restriction checks passed: \(checks)")

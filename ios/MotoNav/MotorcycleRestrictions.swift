import Foundation

/// Imported GeoJSON describes signed restrictions, including approaches with verified enforcement.
/// A camera point by itself never creates a restriction.
struct MotorcycleRestrictions: Sendable {
    static let maximumBytes = 1_048_576

    struct Point: Equatable, Sendable {
        let lat: Double
        let lng: Double
        var valid: Bool { lat.isFinite && lng.isFinite && abs(lat) < 85 && abs(lng) <= 180 }
    }

    struct Fix: Sendable {
        let point: Point
        let accuracy, course, speed: Double
        let date: Date

        func valid(at now: Date) -> Bool {
            point.valid && (0...18).contains(accuracy) && (0..<360).contains(course) &&
                speed.isFinite && speed >= 2 && (-0.5...3).contains(now.timeIntervalSince(date))
        }
    }

    enum Kind: String, Decodable, Sendable {
        case restriction, enforcedRestriction
    }

    struct Notice: Equatable, Sendable {
        let id: String
        let name: String
        let kind: Kind
    }

    private struct Feed: Decodable {
        let type, schema, coordinateSystem, sourceName, scope: String
        let sourceURL: URL
        let validFrom, validUntil: Date
        let features: [Feature]
    }

    private struct Feature: Decodable {
        struct Properties: Decodable {
            let id, name, vehicle, schedule: String
            let kind: Kind
        }
        struct Geometry: Decodable {
            let type: String
            let coordinates: [[Double]]
        }
        let type: String
        let properties: Properties
        let geometry: Geometry
    }

    private struct Approach: Sendable {
        struct XY: Sendable {
            let x, y: Double
            static func - (a: Self, b: Self) -> Self { .init(x: a.x-b.x, y: a.y-b.y) }
            func dot(_ other: Self) -> Double { x*other.x + y*other.y }
        }

        let notice: Notice
        let origin: Point
        let longitudeScale: Double
        let nodes: [XY]
        let distance: [Double]
        let headings: [Double]
        let minLat, maxLat, minLng, maxLng: Double

        init?(feature: Feature) {
            let p = feature.properties
            guard feature.type == "Feature", p.vehicle == "motorcycle", p.schedule == "always",
                  (1...64).contains(p.id.count), (1...80).contains(p.name.count),
                  !p.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !p.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  feature.geometry.type == "LineString", (2...24).contains(feature.geometry.coordinates.count)
            else { return nil }
            let points = feature.geometry.coordinates.compactMap { position -> Point? in
                guard position.count == 2 else { return nil }
                let point = Point(lat: position[1], lng: position[0])
                return point.valid ? point : nil
            }
            guard points.count == feature.geometry.coordinates.count, let origin = points.first else { return nil }
            let scale = 111_320.0 * cos(origin.lat * .pi / 180)
            let nodes = points.map { XY(x: ($0.lng-origin.lng)*scale, y: ($0.lat-origin.lat)*111_320) }
            var distance = [0.0]
            var headings: [Double] = []
            for (a, b) in zip(nodes, nodes.dropFirst()) {
                let delta = b-a
                let metres = hypot(delta.x, delta.y)
                guard (3...250).contains(metres) else { return nil }
                distance.append(distance[distance.count-1] + metres)
                headings.append((atan2(delta.x, delta.y)*180 / .pi + 360).truncatingRemainder(dividingBy: 360))
            }
            guard let total = distance.last, (35...500).contains(total) else { return nil }
            notice = .init(id: p.id, name: p.name, kind: p.kind)
            self.origin = origin; longitudeScale = scale
            self.nodes = nodes; self.distance = distance; self.headings = headings
            let ys = points.map(\.lat), xs = points.map(\.lng)
            minLat = ys.min()! - 12/111_320; maxLat = ys.max()! + 12/111_320
            minLng = xs.min()! - 12/scale; maxLng = xs.max()! + 12/scale
        }

        func remaining(for fix: Fix) -> Double? {
            guard (minLat...maxLat).contains(fix.point.lat), (minLng...maxLng).contains(fix.point.lng)
            else { return nil }
            let point = XY(x: (fix.point.lng-origin.lng)*longitudeScale, y: (fix.point.lat-origin.lat)*111_320)
            let tolerance = min(12, max(6, fix.accuracy))
            var candidates: [(remaining: Double, error: Double)] = []
            for i in headings.indices {
                let angle = abs(headings[i] - fix.course)
                guard min(angle, 360-angle) <= 35 else { continue }
                let delta = nodes[i+1]-nodes[i], from = point-nodes[i]
                let t = from.dot(delta) / delta.dot(delta)
                guard (0...1).contains(t) else { continue }
                let error = hypot(from.x-delta.x*t, from.y-delta.y*t)
                guard error <= tolerance else { continue }
                let along = distance[i] + (distance[i+1]-distance[i])*t
                candidates.append((distance[distance.count-1]-along, error))
            }
            guard let best = candidates.min(by: { $0.error < $1.error }),
                  !candidates.contains(where: { abs($0.remaining-best.remaining) > 28 }),
                  best.remaining >= 2 else { return nil }
            return best.remaining
        }
    }

    enum Invalid: Error, Equatable {
        case size, format, provenance, effectiveDates, approach
    }

    let sourceName, scope: String
    let sourceURL: URL
    let validFrom, validUntil: Date
    private let approaches: [Approach]
    var count: Int { approaches.count }
    func valid(at now: Date) -> Bool { now >= validFrom && now < validUntil }

    static func load(_ data: Data) throws -> Self {
        guard (1...maximumBytes).contains(data.count) else { throw Invalid.size }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let feed = try? decoder.decode(Feed.self, from: data), feed.type == "FeatureCollection",
              feed.schema == "motonav-motorcycle-restrictions-1", feed.coordinateSystem == "WGS84"
        else { throw Invalid.format }
        guard (1...100).contains(feed.sourceName.trimmingCharacters(in: .whitespacesAndNewlines).count),
              (1...80).contains(feed.scope.trimmingCharacters(in: .whitespacesAndNewlines).count),
              let components = URLComponents(url: feed.sourceURL, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https", let domain = components.host, domain.contains("."),
              components.user == nil, components.password == nil
        else { throw Invalid.provenance }
        guard feed.validFrom < feed.validUntil else { throw Invalid.effectiveDates }
        guard (1...1500).contains(feed.features.count) else { throw Invalid.size }
        let approaches = feed.features.compactMap(Approach.init(feature:))
        guard approaches.count == feed.features.count,
              Set(approaches.map(\.notice.id)).count == approaches.count
        else { throw Invalid.approach }
        return Self(sourceName: feed.sourceName, scope: feed.scope, sourceURL: feed.sourceURL,
                    validFrom: feed.validFrom, validUntil: feed.validUntil, approaches: approaches)
    }

    struct Gate {
        private var previous: (id: String, remaining: Double, date: Date, session: String)?
        private(set) var notice: Notice?

        mutating func reset() { previous = nil; notice = nil }

        mutating func evaluate(_ feed: MotorcycleRestrictions?, session: String?, fix: Fix, now: Date) -> Notice? {
            guard let feed, feed.valid(at: now), let session, fix.valid(at: now) else { reset(); return nil }
            if let previous, fix.date <= previous.date { reset(); return nil }
            var candidate: (notice: Notice, remaining: Double)?
            for approach in feed.approaches {
                guard let remaining = approach.remaining(for: fix),
                      remaining <= min(350, max(110, fix.speed * 12)) else { continue }
                // Two unrelated close approaches do not prove which one the rider is taking.
                guard candidate == nil else { reset(); return nil }
                candidate = (approach.notice, remaining)
            }
            guard let candidate else { reset(); return nil }
            defer { previous = (candidate.notice.id, candidate.remaining, fix.date, session) }
            guard let previous, previous.id == candidate.notice.id, previous.session == session,
                  (0.15...4).contains(fix.date.timeIntervalSince(previous.date)),
                  (0.5...160).contains(previous.remaining - candidate.remaining)
            else { notice = nil; return nil }
            notice = candidate.notice
            return notice
        }
    }
}

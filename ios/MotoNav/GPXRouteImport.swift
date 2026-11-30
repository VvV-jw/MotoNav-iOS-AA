import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

enum GPXRouteImport {
    static let maxBytes = 8 * 1024 * 1024
    static let maxPoints = 20_000
    static let maxGapMeters = 500.0
    static let maxTrackMeters = 5_000_000.0

    struct Point: Equatable, Sendable {
        let latitude: Double
        let longitude: Double

        func distance(to other: Self) -> Double {
            let radians = Double.pi / 180
            let dLat = (other.latitude - latitude) * radians
            let dLon = (other.longitude - longitude) * radians
            let a = pow(sin(dLat / 2), 2) + cos(latitude * radians)
                * cos(other.latitude * radians) * pow(sin(dLon / 2), 2)
            return 12_742_000 * asin(sqrt(min(1, max(0, a))))
        }
    }

    struct Track: Identifiable, Sendable {
        let id = UUID()
        let name: String
        let points: [Point]
        let meters: Double
    }

    enum Failure: LocalizedError, Equatable {
        case notGPX, unreadable, tooLarge, tooManyPoints, malformed, invalidCoordinate
        case disconnected, pointGap, antimeridian, emptyRoute, routeTooLong

        var errorDescription: String? {
            switch self {
            case .notGPX: return "请选择 UTF-8 编码的 GPX 文件。"
            case .unreadable: return "无法读取文件，请先下载到「文件」再试。"
            case .tooLarge: return "GPX 文件不能超过 8 MB。"
            case .tooManyPoints: return "这条轨迹超过 20,000 个轨迹点，请分段导出后分别导入。"
            case .malformed: return "GPX 文件损坏，或包含不支持的 XML 结构。"
            case .invalidCoordinate: return "GPX 中有无效的 WGS84 坐标。"
            case .disconnected: return "请选择只含一条连续轨迹的 GPX，不会自动连接多段轨迹。"
            case .pointGap: return "相邻轨迹点相距超过 500 米。请导出完整轨迹，不要仅导出途经点。"
            case .antimeridian: return "暂不支持跨越 180° 经线的轨迹。"
            case .emptyRoute: return "找不到可跟随的路线，GPX 至少需要两个有效轨迹点。"
            case .routeTooLong: return "轨迹长度不能超过 5,000 公里，请分段导出。"
            }
        }
    }

    static func readFile(_ url: URL) throws -> Track {
        guard url.isFileURL, url.pathExtension.lowercased() == "gpx" else { throw Failure.notGPX }
        #if os(iOS)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Track, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { file in
            result = Result { try readBoundedFile(file, name: url.deletingPathExtension().lastPathComponent) }
        }
        guard coordinationError == nil, let result else { throw Failure.unreadable }
        return try result.get()
        #else
        return try readBoundedFile(url, name: url.deletingPathExtension().lastPathComponent)
        #endif
    }

    private static func readBoundedFile(_ url: URL, name: String) throws -> Track {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let handle = try? FileHandle(forReadingFrom: url)
        else { throw Failure.unreadable }
        defer { try? handle.close() }
        if let size = values.fileSize, size > maxBytes { throw Failure.tooLarge }
        var data = Data()
        do {
            while data.count <= maxBytes {
                guard let chunk = try handle.read(upToCount: min(64 * 1024, maxBytes + 1 - data.count)),
                      !chunk.isEmpty else { break }
                data.append(chunk)
            }
        } catch {
            throw Failure.unreadable
        }
        return try parse(data, fileName: name)
    }

    static func parse(_ data: Data, fileName: String = "") throws -> Track {
        guard data.count <= maxBytes else { throw Failure.tooLarge }
        guard !data.contains(0), String(data: data, encoding: .utf8) != nil else { throw Failure.notGPX }
        // Disallow DTDs before invoking the XML parser, even when the declaration is not used by a point.
        guard data.range(of: Data("<!DOCTYPE".utf8)) == nil else { throw Failure.malformed }

        let collector = Collector()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = collector
        let parsed = parser.parse()
        if let failure = collector.failure { throw failure }
        guard parsed, parser.parserError == nil else { throw Failure.malformed }
        guard collector.points.count >= 2, collector.meters >= 3 else { throw Failure.emptyRoute }
        let name = cleanName(collector.name)
        let fallback = cleanName(fileName)
        return Track(name: name.isEmpty ? (fallback.isEmpty ? "GPX 骑行轨迹" : fallback) : name,
                     points: collector.points, meters: collector.meters)
    }

    private static func cleanName(_ value: String) -> String {
        String(value.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ").filter { !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }
            .prefix(80))
    }

    private final class Collector: NSObject, XMLParserDelegate {
        private enum Kind: String { case trk, rte }
        private var kind: Kind?
        private var stack: [String] = []
        private var gpxNamespace = ""
        private var segmentSeen = false
        private var readingName = false
        private var pointCount = 0
        private(set) var points: [Point] = []
        private(set) var meters = 0.0
        private(set) var name = ""
        private(set) var failure: Failure?

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes attributes: [String: String]) {
            let ns = namespaceURI ?? ""
            if stack.isEmpty {
                let supported = ["", "http://www.topografix.com/GPX/1/0", "http://www.topografix.com/GPX/1/1"]
                guard elementName == "gpx", supported.contains(ns) else { fail(.notGPX, parser); return }
                gpxNamespace = ns
            }
            // Namespace mismatches do not get to contribute a point, even inside a GPX extension.
            stack.append(ns == gpxNamespace ? elementName : "")
            guard stack.count <= 64 else { fail(.malformed, parser); return }
            if stack.count == 2, let branch = Kind(rawValue: stack[1]) {
                guard kind == nil else { fail(.disconnected, parser); return }
                kind = branch
            } else if stack == ["gpx", "trk", "trkseg"] {
                guard !segmentSeen else { fail(.disconnected, parser); return }
                segmentSeen = true
            } else if stack == ["gpx", "trk", "trkseg", "trkpt"] || stack == ["gpx", "rte", "rtept"] {
                addPoint(attributes, parser: parser)
            } else if stack.count == 3, stack[1] == kind?.rawValue, stack[2] == "name", name.isEmpty {
                readingName = true
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName: String?) {
            if stack.count == 3 { readingName = false }
            _ = stack.popLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if readingName, stack.count == 3 {
                let available = 320 - name.unicodeScalars.count
                if available > 0 { name.unicodeScalars.append(contentsOf: string.unicodeScalars.prefix(available)) }
            }
        }

        private func addPoint(_ attributes: [String: String], parser: XMLParser) {
            pointCount += 1
            guard pointCount <= maxPoints else { fail(.tooManyPoints, parser); return }
            guard let lat = decimal(attributes["lat"], bound: 90),
                  let lon = decimal(attributes["lon"], bound: 180)
            else { fail(.invalidCoordinate, parser); return }
            let next = Point(latitude: lat, longitude: lon)
            if let previous = points.last {
                if previous == next { return }
                guard abs(next.longitude - previous.longitude) <= 180 else { fail(.antimeridian, parser); return }
                let gap = previous.distance(to: next)
                guard gap <= maxGapMeters else { fail(.pointGap, parser); return }
                meters += gap
                guard meters <= maxTrackMeters else { fail(.routeTooLong, parser); return }
            }
            points.append(next)
        }

        private func decimal(_ raw: String?, bound: Double) -> Double? {
            guard let raw else { return nil }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.utf8.count <= 32 else { return nil }
            let body = (value.first == "+" || value.first == "-") ? value.dropFirst() : value[...]
            var digits = 0
            var dots = 0
            for byte in body.utf8 {
                switch byte {
                case 48...57: digits += 1
                case 46: dots += 1
                default: return nil
                }
            }
            guard digits > 0, dots <= 1, let result = Double(value), result.isFinite, abs(result) <= bound else { return nil }
            return result
        }

        private func fail(_ reason: Failure, _ parser: XMLParser) {
            failure = reason
            parser.abortParsing()
        }
    }
}

struct GPXFollowPolicy {
    struct Fix {
        let point: GPXRouteImport.Point
        let accuracy: Double
        let uptime: TimeInterval
    }

    private struct Observation {
        let fix: Fix
        let progress: Double
    }

    private static let maxSpeed = 60.0
    private static let backtrack = 20.0
    private var anchor: Observation?
    private var pending: Observation?
    private var lastFix = -Double.infinity
    private var lastProbe = -Double.infinity

    var hasAnchor: Bool { anchor != nil }

    mutating func acceptsFix(at uptime: TimeInterval) -> Bool {
        guard uptime.isFinite, uptime - lastFix >= 0.4 else { return false }
        lastFix = uptime
        return true
    }

    func needsRejoin(at uptime: TimeInterval) -> Bool {
        guard let anchor else { return true }
        return !(0...8).contains(uptime - anchor.fix.uptime)
    }

    mutating func follow(_ fix: Fix, progress: Double) {
        anchor = Observation(fix: fix, progress: max(anchor?.progress ?? 0, progress))
        pending = nil
    }

    mutating func beginProbe(_ fix: Fix) -> Bool {
        guard (0...25).contains(fix.accuracy), fix.uptime.isFinite else {
            pending = nil
            return false
        }
        guard fix.uptime - lastProbe >= 0.8 else { return false }
        lastProbe = fix.uptime
        return true
    }

    mutating func rejectProbe() { pending = nil }

    mutating func confirmProbe(_ fix: Fix, progress: Double, offset: Double, cumulative: [Double],
                               pointAt: (Int) -> GPXRouteImport.Point) -> Bool {
        guard cumulative.count >= 2, let total = cumulative.last, total.isFinite, total >= 0,
              let corridor = corridor(for: fix, total: total, origin: pointAt(0)),
              corridor.contains(progress), (0...30).contains(offset),
              !Self.hasCompetingProjection(fix, at: progress, offset: offset, corridor: corridor,
                                           cumulative: cumulative, pointAt: pointAt) else {
            pending = nil
            return false
        }
        let previous = pending
        pending = Observation(fix: fix, progress: progress)
        guard let previous else { return false }
        let elapsed = fix.uptime - previous.fix.uptime
        let delta = progress - previous.progress
        let travel = previous.fix.point.distance(to: fix.point)
        let noise = max(10, fix.accuracy + previous.fix.accuracy)
        let reach = Self.maxSpeed * elapsed + noise
        guard (0.4...4).contains(elapsed), travel <= reach, delta >= -Self.backtrack,
              delta <= min(reach, max(35, travel * 2 + noise)) else { return false }
        follow(fix, progress: progress)
        return true
    }

    private func corridor(for fix: Fix, total: Double, origin: GPXRouteImport.Point) -> ClosedRange<Double>? {
        guard (0...25).contains(fix.accuracy), fix.uptime.isFinite else { return nil }
        // A rider close to the file's start can depart on a loop that ends there.
        guard let anchor else { return 0...(fix.point.distance(to: origin) <= 25 ? min(300, total) : total) }
        let elapsed = fix.uptime - anchor.fix.uptime
        let allowance = anchor.fix.accuracy + fix.accuracy + 30
        let reach = Self.maxSpeed * elapsed + allowance
        guard elapsed > 0, anchor.fix.point.distance(to: fix.point) <= reach else { return nil }
        let lower = max(0, anchor.progress - Self.backtrack)
        let upper = min(total, anchor.progress + min(1_000, reach))
        return lower <= upper ? lower...upper : nil
    }

    private static func hasCompetingProjection(_ fix: Fix, at progress: Double, offset: Double,
                                               corridor: ClosedRange<Double>, cumulative: [Double],
                                               pointAt: (Int) -> GPXRouteImport.Point) -> Bool {
        guard cumulative.count >= 2 else { return true }
        let latScale = 111_320.0
        let lngScale = latScale * cos(fix.point.latitude * .pi / 180)
        let tolerance = min(40, max(12, offset + min(15, fix.accuracy)))
        // Check both sides of the matched portion for a distinct nearby branch of the same file.
        for i in 1..<cumulative.count where cumulative[i] >= corridor.lowerBound && cumulative[i - 1] <= corridor.upperBound {
            let length = cumulative[i] - cumulative[i - 1]
            guard length >= 0.01 else { continue }
            let a = pointAt(i - 1), b = pointAt(i)
            let x = (a.longitude - fix.point.longitude) * lngScale, y = (a.latitude - fix.point.latitude) * latScale
            let dx = (b.longitude - a.longitude) * lngScale, dy = (b.latitude - a.latitude) * latScale
            let t = -(x * dx + y * dy) / max(0.001, dx * dx + dy * dy)
            let lower = max(0, (corridor.lowerBound - cumulative[i - 1]) / length)
            let upper = min(1, (corridor.upperBound - cumulative[i - 1]) / length)
            let fraction = min(upper, max(lower, t))
            let alternative = cumulative[i - 1] + fraction * length
            if abs(alternative - progress) > 75, hypot(x + fraction * dx, y + fraction * dy) <= tolerance {
                return true
            }
        }
        return false
    }
}

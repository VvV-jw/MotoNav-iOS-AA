import Foundation

typealias Import = GPXRouteImport

func parse(_ xml: String, fallback: String = "") throws -> Import.Track {
    try Import.parse(Data(xml.utf8), fileName: fallback)
}

func reject(_ expected: Import.Failure, _ name: String, body: () throws -> Import.Track) {
    do {
        _ = try body()
        preconditionFailure("Accepted \(name)")
    } catch let error as Import.Failure {
        precondition(error == expected, "\(name): expected \(expected), got \(error)")
    } catch {
        preconditionFailure("\(name): unexpected error \(error)")
    }
}

func track(_ points: String) -> String {
    "<gpx><trk><trkseg>\(points)</trkseg></trk></gpx>"
}

let a = #"<trkpt lat="30.0" lon="120.0"/>"#
let b = #"<trkpt lat="30.001" lon="120.001"/>"#
let gpx = """
<?xml version="1.0" encoding="UTF-8"?>
<gpx xmlns="http://www.topografix.com/GPX/1/1" xmlns:app="urn:example:extension" creator="Test" version="1.1">
  <wpt lat="0" lon="0"/>
  <trk>
    <name>   Coastal   road  &amp; loop </name>
    <trkseg>\(a)\(a)\(b)<extensions><app:trkpt lat="91" lon="0"/></extensions></trkseg>
  </trk>
</gpx>
"""
let accepted = try parse(gpx)
precondition(accepted.name == "Coastal road & loop")
precondition(accepted.points == [
    .init(latitude: 30, longitude: 120), .init(latitude: 30.001, longitude: 120.001)
])
precondition((146...148).contains(accepted.meters))
let prefixed = try parse("""
<g:gpx xmlns:g="http://www.topografix.com/GPX/1/0" xmlns:x="urn:other">
  <g:rte><x:rtept lat="0" lon="0"/><g:rtept lat="-.012" lon="+1.0"/><g:rtept lat="-0.011" lon="1.0"/></g:rte>
</g:gpx>
""", fallback: "My route")
precondition(prefixed.points.count == 2 && prefixed.name == "My route")
precondition(prefixed.points.first?.latitude == -0.012)

reject(.notGPX, "wrong root") { try parse("<kml/>") }
reject(.notGPX, "unrelated namespace") { try parse(#"<gpx xmlns="urn:unrelated"/>"#) }
reject(.notGPX, "non-UTF8 with NUL") { try Import.parse(Data([0xFE, 0xFF, 0, 60])) }
reject(.emptyRoute, "only waypoints") { try parse(#"<gpx><wpt lat="30" lon="120"/></gpx>"#) }
reject(.emptyRoute, "duplicates only") { try parse(track(a + a)) }
reject(.emptyRoute, "less than three meters") { try parse(track(a + #"<trkpt lat="30.000001" lon="120"/>"#)) }
reject(.malformed, "truncated XML") { try parse("<gpx><trk>") }
reject(.malformed, "DOCTYPE and custom entity") {
    try parse(#"<!DOCTYPE gpx [<!ENTITY point "<trkpt lat='30' lon='120'/>">]>"# + track("&point;" + b))
}
reject(.malformed, "external entity") {
    try parse(#"<!DOCTYPE gpx SYSTEM "file:///not-a-route">"# + track(a + b))
}
reject(.malformed, "unbounded nesting") {
    try parse("<gpx>" + String(repeating: "<e>", count: 65) + String(repeating: "</e>", count: 65) + "</gpx>")
}
for latitude in ["NaN", "inf", "0x10", "1e-1", "90.0001", "-90.0001", ".", "", "30 0", "٣٠", "--30"] {
    reject(.invalidCoordinate, "latitude '\(latitude)'") {
        try parse(track(a + #"<trkpt lat="\#(latitude)" lon="120"/>"#))
    }
}
reject(.invalidCoordinate, "missing longitude") { try parse(track(a + #"<trkpt lat="30.001"/>"#)) }
reject(.invalidCoordinate, "longitude outside WGS84") { try parse(track(a + #"<trkpt lat="30" lon="181"/>"#)) }
reject(.disconnected, "two nonempty segments") {
    try parse("<gpx><trk><trkseg>\(a)</trkseg><trkseg>\(b)</trkseg></trk></gpx>")
}
reject(.disconnected, "empty segment before real line") {
    try parse("<gpx><trk><trkseg/><trkseg>\(a)\(b)</trkseg></trk></gpx>")
}
reject(.disconnected, "mixed route and track") {
    try parse("<gpx><rte/><trk><trkseg>\(a)\(b)</trkseg></trk></gpx>")
}
reject(.disconnected, "two tracks") {
    try parse("<gpx><trk><trkseg>\(a)\(b)</trkseg></trk><trk/></gpx>")
}
reject(.pointGap, "sparse route waypoints") {
    try parse(#"<gpx><rte><rtept lat="30" lon="120"/><rtept lat="30.1" lon="120"/></rte></gpx>"#)
}
reject(.antimeridian, "date-line crossing") {
    try parse(track(#"<trkpt lat="0" lon="179.999"/><trkpt lat="0" lon="-179.999"/>"#))
}
let veryLongTrack = String(repeating: #"<trkpt lat="30.0043" lon="120"/>"# + a, count: 6000)
reject(.routeTooLong, "5,000 km distance budget") { try parse(track(veryLongTrack)) }
let atPointLimit = try parse(track(String(repeating: a, count: Import.maxPoints - 1) + b))
precondition(atPointLimit.points.count == 2)
reject(.tooManyPoints, "duplicates still count toward raw point cap") {
    try parse(track(String(repeating: a, count: Import.maxPoints) + b))
}
reject(.tooLarge, "byte limit before parsing") {
    try Import.parse(Data(repeating: 0, count: Import.maxBytes + 1))
}

let lastFix = Import.Point(latitude: 30, longitude: 120)
let rejoinFix = Import.Point(latitude: 30.001, longitude: 120.001)
precondition(GPXFollowPolicy.canRejoin(from: lastFix, to: rejoinFix, elapsed: 10,
    accuracy: 10, offset: 5, oldProgress: 100, newProgress: 250))
precondition(!GPXFollowPolicy.canRejoin(from: lastFix, to: rejoinFix, elapsed: 10,
    accuracy: 26, offset: 5, oldProgress: 100, newProgress: 250))
precondition(!GPXFollowPolicy.canRejoin(from: lastFix, to: rejoinFix, elapsed: 10,
    accuracy: 10, offset: 31, oldProgress: 100, newProgress: 250))
precondition(!GPXFollowPolicy.canRejoin(from: lastFix, to: rejoinFix, elapsed: 10,
    accuracy: 10, offset: 5, oldProgress: 1000, newProgress: 250))
precondition(!GPXFollowPolicy.canRejoin(from: lastFix, to: .init(latitude: 31, longitude: 120), elapsed: 10,
    accuracy: 10, offset: 5, oldProgress: 100, newProgress: 110_000))
for seconds in [0.0, -1, Double.nan, .infinity] {
    precondition(!GPXFollowPolicy.canRejoin(from: lastFix, to: rejoinFix, elapsed: seconds,
        accuracy: 10, offset: 5, oldProgress: 100, newProgress: 250))
}

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: directory) }
let file = directory.appendingPathComponent("Local route.GPX")
try Data(track(a + b).utf8).write(to: file)
let importedFile = try Import.readFile(file)
precondition(importedFile.name == "Local route" && importedFile.points.count == 2)
reject(.notGPX, "file extension") { try Import.readFile(directory.appendingPathComponent("bad.xml")) }
reject(.unreadable, "missing file") { try Import.readFile(directory.appendingPathComponent("unavailable.gpx")) }

print("PASS GPX UTF-8 namespaces, WGS84 coordinates, continuity, UTF-8 XML safety, file/track limits and same-track reacquisition")

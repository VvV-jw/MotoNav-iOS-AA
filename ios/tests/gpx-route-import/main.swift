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

func point(_ x: Double, _ y: Double = 0) -> Import.Point {
    .init(latitude: y / 111_320, longitude: x / 111_320)
}

func fix(_ x: Double, _ time: Double, accuracy: Double = 10) -> GPXFollowPolicy.Fix {
    .init(point: point(x), accuracy: accuracy, uptime: time)
}

let straight = [point(0), point(400), point(800), point(1_200), point(1_600)]
let straightCum: [Double] = [0, 400, 800, 1_200, 1_600]
func probe(_ policy: inout GPXFollowPolicy, _ fix: GPXFollowPolicy.Fix, progress: Double, offset: Double = 0,
           points: [Import.Point] = straight, cumulative: [Double] = straightCum) -> Bool {
    guard policy.acceptsFix(at: fix.uptime), policy.beginProbe(fix) else { return false }
    return policy.confirmProbe(fix, progress: progress, offset: offset, cumulative: cumulative, pointAt: { points[$0] })
}

var follow = GPXFollowPolicy()
precondition(follow.needsRejoin(at: 100))
precondition(!probe(&follow, fix(140, 100), progress: 140), "one fix cannot arm a mid-track start")
precondition(!probe(&follow, fix(143, 100.2), progress: 143), "callbacks from a single acquisition burst do not count")
precondition(probe(&follow, fix(150, 101), progress: 150))
precondition(follow.hasAnchor && !follow.needsRejoin(at: 102))
precondition(follow.needsRejoin(at: 110))
precondition(!probe(&follow, fix(520, 110), progress: 520))
precondition(probe(&follow, fix(535, 111), progress: 535), "two reachable fixes resume the same route")
precondition(!probe(&follow, fix(510, 120), progress: 510))
precondition(!probe(&follow, fix(514, 121), progress: 514), "do not jump backward along the file")
precondition(!probe(&follow, fix(630, 125), progress: 630, offset: 31))
precondition(!probe(&follow, fix(640, 126, accuracy: 26), progress: 640))
precondition(!probe(&follow, fix(650, 127), progress: 650), "poor fix clears the previously pending probe")
precondition(!probe(&follow, fix(660, 132), progress: 660), "two fixes must arrive no more than four seconds apart")
precondition(probe(&follow, fix(665, 133), progress: 665))
precondition(!probe(&follow, fix(666, 132), progress: 666), "wall-clock reordering cannot revive an older observation")
precondition(!probe(&follow, fix(666, .infinity), progress: 666))

var jump = GPXFollowPolicy()
jump.follow(fix(100, 200), progress: 100)
precondition(!probe(&jump, fix(100, 201), progress: 1_000))
precondition(!probe(&jump, fix(103, 202), progress: 1_003), "a short GPS movement cannot skip a kilometer of track")
precondition(!probe(&jump, fix(1_140, 240), progress: 1_140))
precondition(!probe(&jump, fix(1_145, 241), progress: 1_145), "hard rejoin corridor remains bounded after long GPS loss")

let outAndBack = [point(0), point(400), point(400, 5), point(0, 5)]
let outAndBackCum: [Double] = [0, 400, 405, 805]
var ambiguous = GPXFollowPolicy()
precondition(!probe(&ambiguous, fix(200, 300), progress: 200, points: outAndBack, cumulative: outAndBackCum))
precondition(!probe(&ambiguous, fix(209, 301), progress: 209, points: outAndBack, cumulative: outAndBackCum),
             "overlapping outward and return legs must not silently pick a branch")
precondition(!ambiguous.hasAnchor)
precondition(!probe(&ambiguous, fix(2, 302), progress: 2, points: outAndBack, cumulative: outAndBackCum))
precondition(probe(&ambiguous, fix(11, 303), progress: 11, points: outAndBack, cumulative: outAndBackCum),
             "the start of a loop remains usable when a return leg is nearby")

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: directory) }
let file = directory.appendingPathComponent("Local route.GPX")
try Data(track(a + b).utf8).write(to: file)
let importedFile = try Import.readFile(file)
precondition(importedFile.name == "Local route" && importedFile.points.count == 2)
reject(.notGPX, "file extension") { try Import.readFile(directory.appendingPathComponent("bad.xml")) }
reject(.unreadable, "missing file") { try Import.readFile(directory.appendingPathComponent("unavailable.gpx")) }

print("PASS GPX UTF-8 namespaces, WGS84 coordinates, continuity, file limits and bounded two-fix track reacquisition")

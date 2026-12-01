import Foundation

var checks = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    precondition(value(), label); checks += 1
}
func waitFor(_ label: String, timeout: TimeInterval = 4, _ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        precondition(Date() < deadline, "Timed out: \(label)")
        _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005))
    }
}
func drain(for seconds: TimeInterval = 0.06) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        _ = RunLoop.current.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.005)))
    }
}

final class Clock {
    private let lock = NSLock()
    private var value = Date()
    var date: Date { lock.lock(); defer { lock.unlock() }; return value }
    func advance(_ seconds: TimeInterval) {
        lock.lock(); value.addTimeInterval(seconds); lock.unlock()
    }
}
final class Builder {
    struct Request {
        let frame: MapGeo.Frame, node: RouteMapPlan.Node
        let satellite: Bool, buildings: Bool
        let style: Int
    }
    private let lock = NSLock()
    private var recorded: [Request] = []
    var action: ((Int, Request, MapWorkToken) throws -> Data)?
    var requests: [Request] { lock.lock(); defer { lock.unlock() }; return recorded }
    func build(_ frame: MapGeo.Frame, _ node: RouteMapPlan.Node, _ satellite: Bool,
               _ buildings: Bool, _ style: Int, _ token: MapWorkToken) throws -> Data {
        let request = Request(frame: frame, node: node, satellite: satellite, buildings: buildings, style: style)
        lock.lock(); recorded.append(request); let index = recorded.count; lock.unlock()
        return try action?(index, request, token) ?? packet(request)
    }
}
func packet(_ request: Builder.Request) -> Data {
    let x = request.node.x, y = request.node.y
    return MapGeo.encodeChunk(frameId: request.frame.id, cx: x, cy: y, half: 2400,
        feats: [.init(cls: 2, poly: false, pts: [x - 500, y, x + 500, y]),
                .init(cls: 4, poly: false, pts: [x, y - 500, x, y + 500])],
        maxBytes: MapFeeder.MAX_BYTES, maxFeat: MapFeeder.MAX_FEAT)
}
func packetWithNewPOI(_ request: Builder.Request) -> Data {
    var data = packet(request)
    let count = Int(data[10]) | Int(data[11]) << 8
    data[10] = UInt8(count + 8); data[11] = 0
    for cls in Array(20...26) + [47] {
        data.append(contentsOf: [UInt8(cls), 1, 0, UInt8(cls), 0, 40, 0])
    }
    return data
}
func featureClasses(_ data: Data) -> [Int] {
    precondition(data.count >= 12)
    let count = Int(data[10]) | Int(data[11]) << 8
    var cursor = 12, classes: [Int] = []
    for _ in 0..<count {
        precondition(cursor + 3 <= data.count)
        classes.append(Int(data[cursor]))
        let points = Int(data[cursor + 1]) | Int(data[cursor + 2]) << 8
        cursor += 3 + points * 4
        precondition(cursor <= data.count)
    }
    precondition(cursor == data.count)
    return classes
}
func newCache(_ suffix: String, clock: Clock) -> RouteMapCache {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("motonav-cruise-\(suffix)-\(UUID().uuidString)", isDirectory: true)
    directories.append(directory)
    return RouteMapCache(root: directory, minimumFreeBytes: 0, now: { clock.date })
}
func resetBoundaries() {
    BleLink.shared.reset()
    MapPipelineTrace.reset()
    Settings.shared.theme = MapStylePolicy.gta5
    Settings.shared.mapSource = MapFeeder.SRC_AMAP
    Settings.shared.mapOn = true
    Settings.shared.buildings = false
    UIApplication.shared.applicationState = .active
}
func locate(_ feeder: MapFeeder, frame: MapGeo.Frame, x: Double, y: Double = 0,
            bearing: Double = 90, kmh: Int = 60) {
    feeder.onLocation(lat: frame.lat(y), lng: frame.lng(x), bearing: bearing, kmh: kmh)
}
var directories: [URL] = []
defer { for directory in directories { try? FileManager.default.removeItem(at: directory) } }
let reference = MapGeo.Frame(refLat: 31, refLng: 121, id: 1)
let ble = BleLink.shared

// Exercise the real position packet boundary as well as the SDK policy. A new
// coordinate with unknown course must remain usable without poisoning low speed.
do {
    resetBoundaries()
    Settings.shared.mapOn = false
    let clock = Clock(), builder = Builder()
    let feeder = MapFeeder(cache: newCache("pose-validation", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    MapPipelineTrace.onEvent = { name in
        if name == "pose-accepted" {
            check(ble.commands.last?.hasPrefix("#p,") == true,
                  "Validated position is queued before map status publishing or preparation")
        }
    }
    defer { MapPipelineTrace.onEvent = nil }
    var policy = NavigationPosePolicy()
    func sdkPosition(x: Double, heading: Double, uptime: TimeInterval) -> Bool {
        var next = policy
        guard let pose = next.sdkFix(lat: reference.lat(0), lng: reference.lng(x),
            heading: heading, kmh: 36, uptime: uptime),
              feeder.onLocation(lat: pose.lat, lng: pose.lng, bearing: pose.heading, kmh: pose.kmh) else { return false }
        policy = next
        return true
    }
    func latestPosition() -> [String] {
        ble.commands.last(where: { $0.hasPrefix("#p,") })!.split(separator: ",").map(String.init)
    }
    check(sdkPosition(x: 0, heading: 90, uptime: 100), "Initial SDK pose reaches the wire")
    var lastX = Int(latestPosition()[2])!
    for (index, heading) in [Double.nan, .infinity, -.infinity, -1, 361].enumerated() {
        check(sdkPosition(x: Double(index + 1) * 10, heading: heading, uptime: 101 + Double(index)),
              "Unknown SDK heading still transmits the genuinely new coordinate")
        let position = latestPosition(), x = Int(position[2])!
        check(position.count == 6 && position[4] == "90" && x > lastX,
              "The real wire packet has the held legal course and an advancing position")
        lastX = x
    }
    let beforeInvalid = ble.commands.count
    for heading in [Double.nan, .infinity, -.infinity, -1, 361] {
        check(!feeder.onLocation(lat: 31, lng: 121, bearing: heading, kmh: 60),
              "The final boundary rejects an unsanitized caller")
    }
    for (lat, lng) in [(Double.nan, 121.0), (31.0, Double.infinity), (91.0, 121.0), (31.0, -181.0)] {
        check(!feeder.onLocation(lat: lat, lng: lng, bearing: 90, kmh: 60),
              "Invalid coordinates never enter frame creation or integer packing")
    }
    check(ble.commands.count == beforeInvalid, "Rejected fixes cannot send any partial position packet")
    check(feeder.onLocation(lat: 31, lng: 121, bearing: 180, kmh: 0) && latestPosition()[4] == "90",
          "Invalid moving courses cannot poison the direction held at low speed")
    var stoppedPolicy = policy
    let stopped = stoppedPolicy.sdkFix(lat: 31, lng: 121, heading: 180, kmh: 0, uptime: 107)!
    check(feeder.onLocation(lat: stopped.lat, lng: stopped.lng, bearing: stopped.heading, kmh: stopped.kmh) &&
          latestPosition()[4] == "90", "A stopped SDK course does not rotate the actual packet")
    let resumed = stoppedPolicy.sdkFix(lat: 31, lng: reference.lng(70), heading: .nan, kmh: 36, uptime: 108)!
    check(feeder.onLocation(lat: resumed.lat, lng: resumed.lng, bearing: resumed.heading, kmh: resumed.kmh) &&
          latestPosition()[4] == "90", "Resuming with unknown SDK course retains the last moving direction")
    check(feeder.onLocation(lat: 31, lng: 121, bearing: 360, kmh: 60) && latestPosition()[4] == "0",
          "360 degrees is canonical north on the wire")
    check(feeder.onLocation(lat: 31, lng: 121, bearing: 359.8, kmh: Int.max) &&
          latestPosition()[4] == "0" && latestPosition()[5] == "500",
          "Rounding at north and excessive speed cannot produce an invalid protocol value")
}

// Retained map/track data may be resent; an old position must remain old.
for trackOnly in [false, true] {
    resetBoundaries()
    Settings.shared.mapOn = false
    let clock = Clock(), builder = Builder()
    let feeder = MapFeeder(cache: newCache("no-position-replay-\(trackOnly)", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart(trackOnly: trackOnly)
    locate(feeder, frame: reference, x: 0, bearing: 90)
    let before = ble.commands.filter { $0.hasPrefix("#p,") }.count
    clock.advance(45)
    feeder.resendAll()
    feeder.retryPendingTransfers()
    drain()
    check(before == 1 && ble.commands.filter({ $0.hasPrefix("#p,") }).count == before,
          "Map/track reconnect retries never turn a 45-second-old coordinate into a new position")
    feeder.onNaviEnd()
}
// Replay the preceding Settings flow against the same production controller:
// resetChunk discards the complete packet while its replacement provider waits.
var legacyStyleResetDroppedHandoff = false
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    builder.action = { index, request, token in
        if index > 1 {
            while !token.isCancelled { Thread.sleep(forTimeInterval: 0.005) }
            throw GtaVectorMaps.MapError.cancelled
        }
        return packet(request)
    }
    let feeder = MapFeeder(cache: newCache("legacy-style-reset", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    locate(feeder, frame: reference, x: 0, bearing: 90)
    waitFor("legacy flow initial geometry") { ble.maps.count == 1 }
    ble.deliverAck(ble.maps[0], to: feeder)
    let current = ble.maps.count, frameID = feeder.frame!.id
    Settings.shared.theme = MapStylePolicy.gta6
    feeder.resetChunk()
    clock.advance(1)
    locate(feeder, frame: reference, x: 10, bearing: 90)
    waitFor("legacy flow replacement provider waits") { builder.requests.count == 2 }
    drain()
    legacyStyleResetDroppedHandoff = ble.maps.count == current && !feeder.chunkAcked
    check(legacyStyleResetDroppedHandoff,
          "Baseline reproduction: destructive style reset supplies no complete geometry while replacement waits")
    check(feeder.frame?.id == frameID && ble.commands.filter({ $0.hasPrefix("#p,") }).count == 2,
          "Baseline isolates lost geometry handoff rather than claiming that new position callbacks stopped")
    feeder.onNaviEnd()
    drain()
}

// Switching vector palettes can hand off the already complete geometry without
// waiting for a style-specific provider/cache worker. True fixes stay independent.
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    let releaseReplacement = DispatchSemaphore(value: 0)
    builder.action = { index, request, token in
        if index > 1 {
            while releaseReplacement.wait(timeout: .now() + 0.01) == .timedOut {
                if token.isCancelled { throw GtaVectorMaps.MapError.cancelled }
            }
        }
        return packet(request)
    }
    let feeder = MapFeeder(cache: newCache("style-handoff", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    locate(feeder, frame: reference, x: 0, bearing: 90)
    waitFor("current geometry before palette change") { ble.maps.count == 1 }
    let original = ble.maps[0], frame = feeder.frame!
    ble.deliverAck(original, to: feeder)
    let positionsBefore = ble.commands.filter { $0.hasPrefix("#p,") }.count
    Settings.shared.theme = MapStylePolicy.gta6
    feeder.changeStyle(from: MapStylePolicy.gta5)
    waitFor("complete retained geometry delivered before provider replacement") { ble.maps.count >= 2 }
    let retained = ble.maps[1]
    check(legacyStyleResetDroppedHandoff && retained.bytes == original.bytes,
          "The new style handoff supplies complete geometry under the identical blocked-provider condition")
    check(retained.bytes == original.bytes && retained.id != original.id,
          "Palette handoff reuses exact complete geometry under a fresh transfer identity")
    check(feeder.frame?.id == frame.id, "Style change retains the navigation coordinate frame")
    check(!feeder.chunkAcked, "Retained geometry still requires its own receipt acknowledgement")
    var issuedPositionsAt: [Date] = []
    ble.onSend = { message in
        if message.hasPrefix("#p,") { issuedPositionsAt.append(clock.date) }
    }
    for second in 1...12 {
        clock.advance(1)
        locate(feeder, frame: frame, x: Double(second) * 10, bearing: 90)
    }
    let positions = ble.commands.filter { $0.hasPrefix("#p,") }
    check(positions.count == positionsBefore + 12,
          "A replacement delayed longer than the watchdog cannot suppress genuinely new fixes")
    check(issuedPositionsAt.count == 12 &&
          zip(issuedPositionsAt.dropFirst(), issuedPositionsAt).allSatisfy { $0.timeIntervalSince($1) == 1 },
          "The production position boundary issues each new fix at its replay time while map preparation waits")
    check(!ble.commands.contains("C") && !ble.commands.contains("#z,0"),
          "Changing a palette never emits an end-navigation or end-cruise command")
    check(positions.suffix(12).allSatisfy { $0.split(separator: ",")[1] == Substring(String(frame.id)) },
          "Every fresh fix retains its session coordinate frame throughout style handoff")
    ble.deliverAck(original, to: feeder)
    check(!feeder.chunkAcked, "A previous palette's late receipt cannot confirm the new identity")
    ble.deliverAck(retained, to: feeder)
    check(feeder.chunkAcked, "The retained geometry can complete without waiting for the provider")
    releaseReplacement.signal()
    ble.onSend = nil
    feeder.onNaviEnd()
    drain()
}

// Use the real controller for every theme, including the previously map-free
// radar. Background state must not force vector data back through an SDK capture.
for style in (0...14).filter({ $0 != MapStylePolicy.satellite }) {
    resetBoundaries()
    Settings.shared.theme = style
    Settings.shared.buildings = true
    UIApplication.shared.applicationState = .background
    let clock = Clock(), builder = Builder()
    let feeder = MapFeeder(cache: newCache("all-vector-\(style)", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    locate(feeder, frame: reference, x: 0)
    waitFor("theme \(style) vector map queued in background") { ble.maps.count == 1 }
    let request = builder.requests[0], transfer = ble.maps[0]
    check(request.style == style && !request.satellite && !request.buildings,
          "Every vector theme retains its ID and bypasses snapshot/building work")
    check(transfer.type == MapFeeder.TYPE_CHUNK && transfer.bytes == packet(request),
          "Every palette uses the unchanged complete TYPE 1 packet")
    check(feeder.readiness.phase == .transferring, "Radar and all other themes require actual display confirmation")
    ble.deliverAck(transfer, to: feeder)
    check(feeder.chunkAcked && feeder.readiness.coverage == .covered,
          "Every vector theme confirms received road coverage")
    feeder.refreshCurrentMap()
    waitFor("theme \(style) manual vector refresh") { ble.maps.count >= 2 }
    check(ble.maps.last!.type == MapFeeder.TYPE_CHUNK,
          "Manual refresh retains vector transport for every palette")
    feeder.onNaviEnd()
}

do {
    resetBoundaries()
    Settings.shared.theme = MapStylePolicy.satellite
    let clock = Clock(), builder = Builder()
    builder.action = { _, request, _ in
        return MapGeo.encodeRaster(frameId: request.frame.id,
            x0: Int((request.node.x - 700).rounded()), y0: Int((request.node.y + 700).rounded()),
            w: 400, h: 400, mmPerPx: 3500, idx: [UInt8](repeating: 1, count: 400 * 400),
            pal: Array(repeating: 0x4c6b, count: 16))
    }
    let feeder = MapFeeder(cache: newCache("photograph", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    locate(feeder, frame: reference, x: 0, bearing: 0, kmh: 0)
    waitFor("photograph transport") { ble.maps.count == 1 }
    let request = builder.requests[0], transfer = ble.maps[0]
    check(request.satellite && request.style == 10 && !request.buildings,
          "Satellite requests keep the real photo branch")
    check(transfer.type == MapFeeder.TYPE_RASTER && RasterPacket.hasPalette(transfer.bytes),
          "Satellite retains photographic raster transport instead of TYPE 1 geometry")
    feeder.onNaviEnd()
}

// Keep A genuinely pending in the production BLE queue. A newer map B must replace
// it once the car leaves A, even if no application K ever arrives for A.
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    let cache = newCache("handoff", clock: clock)
    let feeder = MapFeeder(cache: cache, now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0)
    waitFor("first cruise map queued") { ble.maps.count == 1 }
    let old = ble.maps[0]
    check(!feeder.chunkAcked && feeder.readiness.phase == .transferring,
          "Queueing a map cannot claim round-screen receipt")
    check(ble.writer.next()?.id == old.id, "A real ATT queue slot retains map A")
    clock.advance(1)
    locate(feeder, frame: reference, x: 4000)
    waitFor("covering map B supersedes unacknowledged A") { ble.maps.count >= 2 }
    let replacement = ble.maps.last!
    check(replacement.id != old.id, "Coverage recovery assigns B a new transfer identity")
    check(ble.cancellations > 0, "Moving out of A cancels its pending map fragments")
    check(!feeder.chunkAcked, "B still needs its own application acknowledgement")
    check(ble.writer.complete(success: false) == .obsolete,
          "An old outstanding ATT failure cannot resurrect A after replacement")
    ble.deliverAck(old, to: feeder)
    check(!feeder.chunkAcked && feeder.readiness.coverage == .unconfirmed,
          "A delayed K for A cannot confirm B")
    ble.deliverAck(replacement, to: feeder)
    check(feeder.chunkAcked && feeder.readiness.coverage == .covered,
          "Only B's K confirms coverage at the current cruise position")
    let request = builder.requests.last!
    let cached = cache.lookup(frame: request.frame, source: 3, buildings: false, node: request.node, style: 2)
    check(cached?.data == replacement.bytes, "Cruise stores a validated finished packet at its selected node")
    check(GtaVectorCodec.valid(replacement.bytes, frame: request.frame.id,
        cx: GtaVectorCodec.roundMeters(request.node.x), cy: GtaVectorCodec.roundMeters(request.node.y)),
          "The integration replay transfers a protocol-valid GTA vector packet")
}

// Refresh enters through the real controller while an ordinary navigation route
// is queued. Only map fragments may be cancelled, and no reconnect is necessary.
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    let feeder = MapFeeder(cache: newCache("manual", clock: clock), now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0)
    waitFor("manual test map") { ble.maps.count == 1 }
    let old = ble.maps[0]
    let route = [(lat: reference.lat(0), lng: reference.lng(0)),
                 (lat: reference.lat(0), lng: reference.lng(5000))]
    check(feeder.onRoute(key: "cruise-refresh-route", coords: route, lights: []),
          "Route is encoded through production MapFeeder")
    waitFor("route queue") { ble.transfers.contains { $0.type == MapFeeder.TYPE_ROUTE } }
    let routeTransfer = ble.transfers.first { $0.type == MapFeeder.TYPE_ROUTE }!
    let before = ble.maps.count, cancellations = ble.cancellations
    feeder.refreshCurrentMap()
    waitFor("manual refresh replacement") { ble.maps.count > before }
    let replacement = ble.maps.last!
    check(ble.isReady && ble.cancellations > cancellations, "Manual refresh resets a pending map without reconnecting")
    check(replacement.id != old.id, "Manual refresh cannot reuse the pending transfer identity")
    check(ble.writer.contains(type: MapFeeder.TYPE_ROUTE, id: routeTransfer.id),
          "Map refresh preserves queued navigation-route fragments")
    check(!ble.writer.contains(type: old.type, id: old.id), "Manual refresh removes obsolete map fragments")
    check(!feeder.currentMapMessage.isEmpty, "Manual refresh supplies a visible result or progress message")
    waitFor("manual refresh acknowledged") {
        if !feeder.chunkAcked, let pending = ble.maps.last { ble.deliverAck(pending, to: feeder) }
        return feeder.chunkAcked
    }
    check(feeder.chunkAcked, "Manual refresh can finish with the existing BLE connection")
}

// A network failure must recover from the heartbeat without another location fix.
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    builder.action = { index, request, _ in
        if index == 1 { throw MapServiceError.timeout }
        return packet(request)
    }
    let feeder = MapFeeder(cache: newCache("retry", clock: clock), now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0)
    waitFor("network failure published") { feeder.readiness.phase == .retrying }
    check(builder.requests.count == 1 && ble.maps.isEmpty, "Failed preparation queues no partial map")
    clock.advance(2)
    feeder.retryPendingTransfers()
    drain()
    check(builder.requests.count == 1, "Heartbeat does not bypass the failed-request backoff")
    clock.advance(1.1)
    feeder.retryPendingTransfers()
    waitFor("heartbeat retries with fresh retained pose") { ble.maps.count == 1 }
    check(builder.requests.count == 2, "Heartbeat re-evaluates cruise fetch after backoff without another GPS callback")
    check(!feeder.chunkAcked, "Successful retry is still pending round-screen confirmation")
    ble.deliverAck(ble.maps[0], to: feeder)
    check(feeder.chunkAcked, "Recovered fetch and application receipt complete independently")
}

// A stale pose must never create a new download after a long pause.
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    builder.action = { _, _, _ in throw MapServiceError.timeout }
    let feeder = MapFeeder(cache: newCache("stale", clock: clock), now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0)
    waitFor("stale pose failure") { feeder.readiness.phase == .retrying }
    clock.advance(16)
    check(!feeder.onLocation(lat: .nan, lng: 121, bearing: 90, kmh: 60) &&
          !feeder.onLocation(lat: 31, lng: 121, bearing: .nan, kmh: 60),
          "Invalid callbacks do not make the retained map pose fresh again")
    feeder.retryPendingTransfers()
    drain()
    check(builder.requests.count == 1 && ble.maps.isEmpty, "A pose older than 15 seconds cannot start a heartbeat download")
    feeder.refreshCurrentMap()
    drain()
    check(builder.requests.count == 1, "Manual refresh also refuses a stale current location")
    check(!feeder.currentMapMessage.isEmpty, "Stale-location refresh gives visible feedback")
}

// A manual current-area refresh delivers the retained roads immediately but
// must still enter the provider, even when the finished packet is fresh on disk.
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    builder.action = { index, request, _ in
        if index == 1 { return packet(request) }
        let x = request.node.x, y = request.node.y
        return MapGeo.encodeChunk(frameId: request.frame.id, cx: x, cy: y, half: 2400,
            feats: [.init(cls: 2, poly: false, pts: [x - 500, y + 40, x + 500, y + 40])],
            maxBytes: MapFeeder.MAX_BYTES, maxFeat: MapFeeder.MAX_FEAT)
    }
    let feeder = MapFeeder(cache: newCache("manual-provider", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0)
    waitFor("fresh packet before explicit refresh") { ble.maps.count == 1 }
    let first = ble.maps[0]
    ble.deliverAck(first, to: feeder)
    feeder.refreshCurrentMap()
    waitFor("manual refresh reaches the provider despite fresh finished cache") { builder.requests.count == 2 }
    waitFor("refreshed provider result sent") {
        if let pending = ble.maps.last, pending.bytes == first.bytes { ble.deliverAck(pending, to: feeder) }
        return ble.maps.contains { $0.bytes != first.bytes }
    }
    check(builder.requests.count == 2, "One explicit refresh requests exactly one provider update")
    check(ble.maps.contains { $0.bytes == first.bytes } && ble.maps.last!.bytes != first.bytes,
          "The old map remains usable until the updated provider geometry is valid")
}

// Network/foreground recovery can wake a transient retry early, while the same
// environment notification never bypasses a real provider cooldown.
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    builder.action = { index, request, _ in
        if index == 2 { throw MapServiceError.timeout }
        return packet(request)
    }
    let feeder = MapFeeder(cache: newCache("manual-provider-retry", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0)
    waitFor("retained roads before failed explicit refresh") { ble.maps.count == 1 }
    ble.deliverAck(ble.maps[0], to: feeder)
    feeder.refreshCurrentMap()
    waitFor("explicit refresh fails") { feeder.readiness.phase == .retrying }
    if let pending = ble.maps.last { ble.deliverAck(pending, to: feeder) }
    clock.advance(3.1)
    feeder.retryPendingTransfers()
    waitFor("explicit refresh retry reaches provider again") { builder.requests.count == 3 }
    waitFor("explicit refresh retry completes") { feeder.readiness.phase != .preparing && feeder.readiness.phase != .retrying }
    check(builder.requests.count == 3, "A failed explicit refresh cannot claim success by rereading the old fresh cache")
    let builds = builder.requests.count
    clock.advance(1)
    feeder.retryPendingTransfers()
    drain()
    check(builder.requests.count == builds, "A completed explicit refresh clears its pending request and stops rebuilding the same area")
}
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    builder.action = { index, request, _ in
        if index == 1 { throw NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost) }
        return packet(request)
    }
    let feeder = MapFeeder(cache: newCache("network-wake", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    locate(feeder, frame: reference, x: 0)
    waitFor("network failure before restoration") { feeder.readiness.phase == .retrying }
    clock.advance(0.5)
    feeder.recoverCurrentMapAfterEnvironmentChange()
    waitFor("restored network wakes current map") { ble.maps.count == 1 }
    check(builder.requests.count == 2 && ble.isReady, "A restored path retries a fresh retained pose without reconnecting")
    ble.deliverAck(ble.maps[0], to: feeder)
    check(feeder.chunkAcked && feeder.readiness.coverage == .covered, "Network wake still requires the actual map acknowledgement")
    feeder.onNaviEnd()
    let count = builder.requests.count
    clock.advance(1)
    feeder.recoverCurrentMapAfterEnvironmentChange()
    drain()
    check(builder.requests.count == count, "Environment changes cannot revive an ended map session")
}
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    builder.action = { index, request, _ in
        if index == 1 { throw MapServiceError.http(status: 429, retryAfter: 60) }
        return packet(request)
    }
    let feeder = MapFeeder(cache: newCache("cooldown-wake", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0)
    waitFor("provider cooldown recorded") { feeder.readiness.phase == .retrying }
    let deadline = feeder.readiness.retryAt
    clock.advance(5)
    feeder.recoverCurrentMapAfterEnvironmentChange()
    drain()
    check(builder.requests.count == 1 && feeder.readiness.retryAt == deadline,
          "Network or foreground wake cannot shorten or extend Retry-After")
    clock.advance(55.1)
    locate(feeder, frame: reference, x: 0)
    waitFor("provider resumes after its real cooldown") { ble.maps.count == 1 }
    check(builder.requests.count == 2, "The first fresh fix after cooldown resumes the pending map automatically")
}

// A provider that never completes must not keep fetching=true indefinitely.
// Cancelling its token releases the worker; the late result cannot replace the
// retained confirmed map before the bounded retry has produced a new packet.
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    let providerExited = DispatchSemaphore(value: 0)
    builder.action = { index, request, token in
        if index == 2 {
            let deadline = Date().addingTimeInterval(3)
            while !token.isCancelled, Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
            precondition(token.isCancelled, "Controller watchdog must cancel the stalled provider")
            providerExited.signal()
        }
        return packet(request)
    }
    let feeder = MapFeeder(cache: newCache("stalled-provider", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0)
    waitFor("confirmed map before a stalled update") { ble.maps.count == 1 }
    let retained = ble.maps[0]
    ble.deliverAck(retained, to: feeder)
    clock.advance(1)
    locate(feeder, frame: reference, x: 1800)
    waitFor("next provider update stalled") { builder.requests.count == 2 }
    clock.advance(121)
    locate(feeder, frame: reference, x: 1800)
    check(providerExited.wait(timeout: .now() + 1) == .success, "The fetch watchdog interrupts the obsolete provider token")
    drain()
    check(MapPipelineTrace.count("map-preparation-timeout") == 1 &&
          feeder.readiness.phase == .retrying && ble.maps.count == 1 && feeder.chunkAcked,
          "A stuck update retains the acknowledged map and enters bounded retry once")
    clock.advance(3.1)
    feeder.retryPendingTransfers()
    waitFor("stalled provider recovered without reconnect") { ble.maps.count == 2 }
    check(builder.requests.count == 3 && ble.maps.last!.id != retained.id,
          "Only the new provider attempt can replace the map after watchdog recovery")
}

// A blocked provider result may finish after a newer request starts. A cancelled
// old callback must not replace the current position's packet.
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    let gate = DispatchSemaphore(value: 0)
    builder.action = { index, request, _ in
        if index == 1 {
            precondition(gate.wait(timeout: .now() + 3) == .success, "Blocked provider must be released")
        }
        return packet(request)
    }
    let feeder = MapFeeder(cache: newCache("late-provider", clock: clock), now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0)
    waitFor("provider A started") { builder.requests.count == 1 }
    clock.advance(1)
    // Still inside A's square, but beyond the area that can fill the viewport.
    locate(feeder, frame: reference, x: 2700)
    gate.signal()
    waitFor("provider B queued") { !ble.maps.isEmpty }
    drain()
    check(ble.maps.count == 1, "Late completion of cancelled map A cannot reach the display queue")
    let request = builder.requests.last!
    check(request.node.x > 3000, "Replacement provider work follows the new cruise position")
    check(ble.maps[0].bytes == packet(request), "Only the new position's packet survives provider cancellation")
}

// Reconstruct both the cache and controller as after an app restart. A provider
// that would fail must never run when the finished current-area packet is on disk.
do {
    resetBoundaries()
    let clock = Clock(), firstBuilder = Builder()
    let cache = newCache("offline-reopen", clock: clock), directory = directories.last!
    let first = MapFeeder(cache: cache, now: { clock.date }, buildPacket: firstBuilder.build)
    first.onNaviStart()
    locate(first, frame: reference, x: 0)
    waitFor("persistent cruise packet") { ble.maps.count == 1 }
    let saved = ble.maps[0]
    ble.deliverAck(saved, to: first)
    first.onNaviEnd()
    ble.reset()
    let offlineBuilder = Builder()
    offlineBuilder.action = { _, _, _ in throw MapServiceError.timeout }
    let reopened = RouteMapCache(root: directory, minimumFreeBytes: 0, now: { clock.date })
    let second = MapFeeder(cache: reopened, now: { clock.date }, buildPacket: offlineBuilder.build)
    second.onNaviStart()
    defer { second.onNaviEnd() }
    locate(second, frame: reference, x: 0)
    waitFor("offline cruise packet replayed") { ble.maps.count == 1 }
    check(offlineBuilder.requests.isEmpty, "A reconstructed cruise controller reuses disk cache before a failing provider")
    check(ble.maps[0].bytes == saved.bytes, "Offline reconstruction replays the exact validated finished packet")
    check(!second.chunkAcked, "Restoring a cached map still requires a new screen acknowledgement")
    ble.deliverAck(ble.maps[0], to: second)
    check(second.chunkAcked && second.readiness.coverage == .covered,
          "Cached roads become confirmed only after the current display receives them")
}

// Memory pressure pauses expensive preparation, not delivery of the retained
// packet. Once a lost receipt expires, the normal heartbeat still retries it.
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    let feeder = MapFeeder(cache: newCache("memory-receipt", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0)
    waitFor("retained packet before memory pause") { ble.maps.count == 1 }
    let first = ble.maps[0]
    feeder.pauseForMemoryPressure()
    ble.expireMapWithoutAck()
    check(feeder.memoryPaused && !feeder.chunkAcked && !ble.bulkPending,
          "Expired BLE receipt leaves an unconfirmed retained packet during memory pause")
    clock.advance(3)
    feeder.retryPendingTransfers()
    waitFor("memory-paused heartbeat retransmission") { ble.maps.count == 2 }
    let retry = ble.maps[1]
    check(retry.id == first.id && retry.bytes == first.bytes,
          "Heartbeat resends the exact retained identity and bytes despite a preparation pause")
    check(builder.requests.count == 1 && feeder.memoryPaused,
          "Retrying a receipt neither rebuilds the map nor clears the memory pause")
    ble.deliverAck(retry, to: feeder)
    check(feeder.chunkAcked && ble.isReady,
          "A paused controller can confirm a retransmitted map without reconnecting")
}

// Slow delivery expands the preparation horizon. At high speed it can extend
// beyond a current block even while the last pose and desired center stay fixed.
for speed in [180, 200] {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    let feeder = MapFeeder(cache: newCache("fixed-fast-\(speed)", clock: clock),
        now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0, kmh: speed)
    waitFor("initial high-speed packet") { ble.maps.count == 1 }
    let first = ble.maps[0], request = builder.requests[0]
    clock.advance(40)
    locate(feeder, frame: reference, x: 0, kmh: speed)
    ble.deliverAck(first, to: feeder)
    check(feeder.chunkAcked, "High-speed baseline is acknowledged before heartbeat replay")
    check(MapCoveragePolicy.needsRefresh(x: 0, y: 0, cx: request.node.x, cy: request.node.y,
        bearing: 90, kmh: speed, preparationSeconds: 60, half: 2400),
          "High-speed replay exercises an early-preparation horizon beyond the unchanged map")
    let builds = builder.requests.count, sends = ble.maps.count
    let fetches = MapPipelineTrace.count("fetch-start")
    for _ in 0..<10 {
        clock.advance(1)
        feeder.retryPendingTransfers()
        drain(for: 0.01)
    }
    check(builder.requests.count == builds && MapPipelineTrace.count("fetch-start") == fetches,
          "A fixed \(speed) km/h pose cannot repeatedly prepare the same cruise center")
    check(ble.maps.count == sends && feeder.chunkAcked,
          "A fixed \(speed) km/h pose cannot retransmit an already confirmed same-center map")
}

// Delivered AA13 firmware rejects a whole map containing a POI class above 26.
// Wire compatibility must not mutate the richer, validated packet saved on disk.
do {
    resetBoundaries()
    let clock = Clock(), builder = Builder()
    builder.action = { _, request, _ in packetWithNewPOI(request) }
    let cache = newCache("legacy-display", clock: clock)
    let feeder = MapFeeder(cache: cache, now: { clock.date }, buildPacket: builder.build)
    feeder.onNaviStart()
    defer { feeder.onNaviEnd() }
    locate(feeder, frame: reference, x: 0)
    waitFor("legacy-compatible controller transfer") { ble.maps.count == 1 }
    let request = builder.requests[0], full = packetWithNewPOI(request), wire = ble.maps[0]
    check(GtaVectorCodec.valid(full, frame: request.frame.id,
        cx: GtaVectorCodec.roundMeters(request.node.x), cy: GtaVectorCodec.roundMeters(request.node.y)),
          "Compatibility replay starts with a valid rich packet containing POI 47")
    let cached = cache.lookup(frame: request.frame, source: 3, buildings: false, node: request.node, style: 2)
    check(cached?.data == full && featureClasses(cached!.data).contains(47),
          "The finished-packet cache preserves POI 47 without downgrading its contents")
    check(wire.bytes == GtaVectorCodec.legacyDisplayPacket(full) && wire.bytes != full,
          "The real controller applies compatibility conversion only at the wire boundary")
    let classes = featureClasses(wire.bytes)
    check(classes.filter { $0 < 20 } == featureClasses(full).filter { $0 < 20 },
          "Legacy conversion keeps the complete road geometry")
    check(classes.filter { (20...26).contains($0) } == Array(20...26),
          "Every original AA13 POI category survives the wire conversion")
    check(!classes.contains { (27...47).contains($0) },
          "The controller never sends unsupported newer POI categories to legacy firmware")
    ble.deliverAck(wire, to: feeder)
    check(feeder.chunkAcked && feeder.readiness.coverage == .covered,
          "A legacy-compatible wire packet confirms normal cruise coverage")
    feeder.refreshCurrentMap()
    waitFor("compatible manual replay") { ble.maps.count >= 2 }
    let replay = ble.maps.last!
    ble.expireMapWithoutAck()
    clock.advance(3)
    feeder.retryPendingTransfers()
    waitFor("compatible receipt recovery") { ble.maps.count >= 3 }
    let retry = ble.maps.last!
    check(retry.id == replay.id && retry.bytes == replay.bytes && retry.bytes == wire.bytes,
          "Lost-receipt recovery retains the exact legacy-compatible wire encoding")
    ble.deliverAck(retry, to: feeder)
    check(feeder.chunkAcked, "Receipt recovery confirms the compatible packet without reconnecting")
    check(cache.lookup(frame: request.frame, source: 3, buildings: false, node: request.node, style: 2)?.data == full,
          "Manual replay and retries leave the richer disk cache unchanged")
}

print("Cruise map recovery: \(checks) checks passed")

import SwiftUI
import CoreLocation

final class Favorites: ObservableObject {
    static let shared = Favorites()
    struct Place: Codable, Identifiable {
        var id = UUID(); var name: String; var address: String; var lat: Double; var lng: Double
        var searchPlace: SearchService.Place { .init(name: name, address: address, lat: lat, lng: lng) }
    }
    @Published private(set) var places: [Place] = []
    private init() {
        if let data = UserDefaults.standard.data(forKey: "favorite_places") { places = (try? JSONDecoder().decode([Place].self, from: data)) ?? [] }
    }
    func add(_ p: SearchService.Place) {
        guard !places.contains(where: { NaviBridge.distM($0.lat, $0.lng, p.lat, p.lng) < 50 }) else { return }
        places.insert(Place(name: p.name, address: p.address, lat: p.lat, lng: p.lng), at: 0); save()
    }
    func remove(_ p: Place) { places.removeAll { $0.id == p.id }; save() }
    private func save() { if let data = try? JSONEncoder().encode(places) { UserDefaults.standard.set(data, forKey: "favorite_places") } }
}

/// WGS84 only. The controller retains one accepted fix and a page of summaries;
/// all filesystem work, legacy conversion and complete GPX generation is off main.
final class RideRecorder: ObservableObject {
    static let shared = RideRecorder()
    typealias Fix = RideFix
    typealias Ride = RideSummary
    @Published private(set) var rides: [Ride] = []
    @Published private(set) var active: Ride?
    @Published private(set) var loading = false
    @Published private(set) var migrating = false
    @Published private(set) var retainedLegacy = 0
    @Published private(set) var legacyWarning = ""
    @Published private(set) var hasOlder = false
    @Published private(set) var hasNewer = false
    @Published private(set) var exportingID: UUID?
    @Published private(set) var deleting = Set<UUID>()
    @Published var error = ""
    private let store: RideStore
    private var sessionID: UUID?
    private var policy = RideRecordingPolicy()
    private var cursor: RideStore.Cursor?
    private var nextCursor: RideStore.Cursor?
    private var back: [RideStore.Cursor?] = []
    private var reloadPending = false
    private var historyRevision: UInt64 = 0
    private init() {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Rides", isDirectory: true)
        store = RideStore(root: root)
        store.observeFailures { [weak self] id, failure in
            guard let self = self else { return }
            self.error = failure.message
            if failure != .busy, let id = id, self.sessionID == id {
                self.active = nil; self.policy.noteGap()
            }
        }
        store.observeCatalog { [weak self] in self?.refreshHistory() }
        refreshHistory()
    }
    func start(_ mode: String) {
        finish()
        let ride = Ride(started: Date(), mode: String(mode.prefix(64)))
        sessionID = ride.id; active = ride; policy = RideRecordingPolicy(); error = ""
        store.begin(ride) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.sessionID == ride.id else { return }
                if case .failure(let failure) = result { self.active = nil; self.error = failure.message }
            }
        }
    }
    func fix(_ location: CLLocation) {
        guard let id = sessionID, var ride = active, ride.id == id else { return }
        let previous = policy.last
        let input = Fix(lat: location.coordinate.latitude, lng: location.coordinate.longitude,
            time: location.timestamp, speed: location.speed < 0 ? 0 : location.speed)
        guard let point = policy.accept(input, accuracy: location.horizontalAccuracy, now: Date()) else { return }
        guard store.append(point, to: id) else { policy.noteGap(); return }
        ride.pointCount += 1
        if point.startsSegment || previous == nil { ride.segments += 1 }
        else if let previous = previous { ride.meters += Fix.distance(previous, point) }
        active = ride
    }
    func finish() {
        guard let id = sessionID else { return }
        sessionID = nil; active = nil; policy = RideRecordingPolicy()
        store.finish(id, at: Date()) { [weak self] result in
            DispatchQueue.main.async {
                if case .failure(let failure) = result { self?.error = failure.message }
                self?.refreshHistory()
            }
        }
    }
    func remove(_ ride: Ride) {
        guard !deleting.contains(ride.id) else { return }
        deleting.insert(ride.id)
        store.remove(ride.id) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.deleting.remove(ride.id)
                switch result {
                case .success: self.rides.removeAll { $0.id == ride.id }; self.refreshHistory()
                case .failure(let failure): self.error = failure.message
                }
            }
        }
    }
    func export(_ ride: Ride, completion: @escaping (Result<URL, RideStoreFailure>) -> Void) {
        guard exportingID == nil else { return }
        exportingID = ride.id
        let exports = FileManager.default.temporaryDirectory.appendingPathComponent("MotoNav-GPX", isDirectory: true)
        store.export(ride.id, to: exports) { [weak self] result in
            DispatchQueue.main.async {
                self?.exportingID = nil
                if case .failure(let failure) = result { self?.error = failure.message }
                completion(result)
            }
        }
    }
    func refreshHistory() {
        guard !loading else { reloadPending = true; return }
        loading = true; historyRevision &+= 1; let expected = historyRevision
        store.page(before: cursor) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.historyRevision == expected else { return }
                self.loading = false
                switch result {
                case .success(let page):
                    self.rides = page.rides; self.nextCursor = page.next
                    self.hasOlder = page.next != nil; self.hasNewer = !self.back.isEmpty
                    self.migrating = page.isMigrating
                    self.retainedLegacy = page.retainedLegacy
                    self.legacyWarning = page.legacyFailures.map(\.message).joined(separator: "\n")
                case .failure(let failure): self.error = failure.message
                }
                if self.reloadPending { self.reloadPending = false; self.refreshHistory() }
            }
        }
    }
    func older() {
        guard !loading, let next = nextCursor else { return }
        back.append(cursor); if back.count > 64 { back.removeFirst() }
        cursor = next; refreshHistory()
    }
    func newer() {
        guard !loading, !back.isEmpty else { return }
        cursor = back.removeLast(); refreshHistory()
    }
    func latest() {
        guard !loading else { return }
        back.removeAll(); cursor = nil; refreshHistory()
    }
}

struct RideHistoryView: View {
    @ObservedObject private var recorder = RideRecorder.shared
    @State private var exportURL: URL?
    var body: some View {
        List {
            if let ride = recorder.active {
                Section {
                    Label("正在记录", systemImage: "record.circle.fill")
                        .foregroundStyle(AppPalette.success)
                    Text("\(ride.mode) · \(NaviBridge.distText(Int(ride.meters)))")
                        .font(.headline)
                    Text("已接收 \(ride.pointCount) 个轨迹点")
                        .font(.footnote).foregroundStyle(AppPalette.secondary)
                }
            }
            if recorder.loading || recorder.migrating || recorder.retainedLegacy > 0 || !recorder.error.isEmpty {
                Section {
                    if recorder.loading { ProgressView("正在读取轨迹目录…") }
                    if recorder.migrating {
                        Label("正在整理旧版轨迹", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline).foregroundStyle(AppPalette.secondary)
                    }
                    if recorder.retainedLegacy > 0 {
                        DisclosureGroup {
                            Text(recorder.legacyWarning).font(.footnote).foregroundStyle(AppPalette.secondary)
                        } label: {
                            Label("\(recorder.retainedLegacy) 份旧轨迹待整理", systemImage: "exclamationmark.circle")
                                .foregroundStyle(AppPalette.warning)
                        }
                    }
                    if !recorder.error.isEmpty {
                        Label(recorder.error, systemImage: "exclamationmark.circle")
                            .font(.footnote).foregroundStyle(AppPalette.error)
                    }
                }
            }
            ForEach(recorder.rides) { ride in
                RideHistoryRow(ride: ride, exporting: recorder.exportingID == ride.id,
                    deleting: recorder.deleting.contains(ride.id),
                    canExport: recorder.exportingID == nil && !recorder.deleting.contains(ride.id) && !ride.readProblem,
                    canDelete: !recorder.deleting.contains(ride.id) && recorder.exportingID != ride.id,
                    export: { recorder.export(ride) { result in if case .success(let url) = result { exportURL = url } } },
                    delete: { recorder.remove(ride) })
                    .listRowBackground(AppPalette.surface)
            }
            if recorder.hasOlder || recorder.hasNewer {
                Section {
                    HStack {
                        Button {
                            recorder.newer()
                        } label: {
                            Label("上一页", systemImage: "chevron.left").frame(minHeight: 44)
                        }
                        .disabled(!recorder.hasNewer || recorder.loading)
                        Spacer()
                        Button {
                            recorder.older()
                        } label: {
                            Label("下一页", systemImage: "chevron.right").frame(minHeight: 44)
                        }
                        .disabled(!recorder.hasOlder || recorder.loading)
                    }
                    .buttonStyle(.borderless)
                    Button {
                        recorder.latest()
                    } label: {
                        Label("回到最新记录", systemImage: "arrow.up.to.line")
                    }
                    .disabled(recorder.loading)
                }
            }
            if recorder.rides.isEmpty && recorder.active == nil && !recorder.loading && !recorder.migrating {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "map").font(.largeTitle).foregroundStyle(AppPalette.accent)
                            .accessibilityHidden(true)
                        Text("暂无骑行轨迹").font(.title3.weight(.semibold))
                        Text("真实导航或巡航开始时自动记录；模拟导航不记录。")
                            .font(.subheadline).foregroundStyle(AppPalette.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped).appListSurface()
        .navigationTitle("骑行轨迹").navigationBarTitleDisplayMode(.inline)
        .appScreen()
        .onAppear { recorder.refreshHistory() }
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { exportURL = nil } })) {
            if let url = exportURL { ExportSheet(url: url) }
        }
    }
}

private struct RideHistoryRow: View {
    let ride: RideRecorder.Ride
    let exporting: Bool
    let deleting: Bool
    let canExport: Bool
    let canDelete: Bool
    let export: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(ride.started, style: .date).font(.headline)
            Label("\(ride.mode) · \(NaviBridge.distText(Int(ride.meters)))", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                .font(.subheadline)
            Text("\(ride.pointCount) 个轨迹点 · \(ride.segments) 段")
                .font(.footnote).foregroundStyle(AppPalette.secondary)
            if ride.recovered {
                Label("已恢复上次中断前的记录", systemImage: "arrow.counterclockwise")
                    .font(.footnote).foregroundStyle(AppPalette.secondary)
            }
            if ride.readProblem {
                Label("记录暂时无法完整读取，原文件保留。", systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(AppPalette.warning)
            }
            HStack {
                Button(action: export) {
                    Label(exporting ? "正在导出…" : "导出 GPX", systemImage: "square.and.arrow.up")
                        .frame(minHeight: 44)
                }
                .disabled(!canExport)
                Spacer()
                Button(role: .destructive, action: delete) {
                    if deleting {
                        ProgressView().accessibilityLabel("正在删除…")
                    } else {
                        Image(systemName: "trash").frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel("删除")
                    }
                }
                .disabled(!canDelete)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 6)
    }
}

struct ExportSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

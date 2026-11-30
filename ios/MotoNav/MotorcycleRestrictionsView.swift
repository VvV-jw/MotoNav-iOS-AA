import CoreLocation
import SwiftUI
import UniformTypeIdentifiers

final class MotorcycleRestrictionStore: ObservableObject {
    static let shared = MotorcycleRestrictionStore()

    @Published private(set) var feed: MotorcycleRestrictions?
    @Published private(set) var notice: MotorcycleRestrictions.Notice?
    private var gate = MotorcycleRestrictions.Gate()
    private var expiry: Timer?
    private var relayedAt = Date.distantPast
    private var session: String?
    private let path: URL

    private init() {
        path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MotoNav/MotorcycleRestrictions.geojson")
        if let bytes = try? Self.read(path) { feed = try? MotorcycleRestrictions.load(bytes) }
    }

    private static func read(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try file.read(upToCount: MotorcycleRestrictions.maximumBytes + 1) ?? Data()
    }

    func loadFile(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let bytes = try Self.read(url)
        let newFeed = try MotorcycleRestrictions.load(bytes)
        guard newFeed.validUntil > Date() else { throw MotorcycleRestrictions.Invalid.effectiveDates }
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: path, options: [.atomic])
        feed = newFeed
        clear()
    }

    func remove() throws {
        if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
        feed = nil
        clear()
    }

    func receive(_ location: CLLocation, session: String?) {
        guard let feed, let session else { clear(); return }
        if self.session != session {
            clear()
            self.session = session
        }
        let now = Date()
        let fix = MotorcycleRestrictions.Fix(
            point: .init(lat: location.coordinate.latitude, lng: location.coordinate.longitude),
            accuracy: location.horizontalAccuracy, course: location.course, speed: location.speed, date: location.timestamp
        )
        guard let match = gate.evaluate(feed, session: session, fix: fix, now: now) else {
            hide()
            return
        }
        if notice != match { notice = match }
        if now.timeIntervalSince(relayedAt) >= 1.8 {
            relay("#MR,1")
            relayedAt = now
        }
        expiry?.invalidate()
        let timer = Timer(timeInterval: 3.25, repeats: false) { [weak self] _ in self?.clear() }
        expiry = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func clear() {
        gate.reset()
        hide()
        session = nil
    }

    private func hide() {
        expiry?.invalidate(); expiry = nil
        if notice != nil { notice = nil; relay("#MR,0") }
        relayedAt = .distantPast
    }

    private func relay(_ message: String) {
        #if !MOTONAV_SCREENSHOTS
        // A restriction is a short-lived observation, never replayed from the BLE state cache.
        if BleLink.shared.isReady { BleLink.shared.sendOnce(message) }
        #endif
    }
}

struct MotorcycleRestrictionBanner: View {
    @ObservedObject private var store = MotorcycleRestrictionStore.shared

    var body: some View {
        if let notice = store.notice {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text("前方禁行提醒").font(.subheadline.bold())
                    Text(notice.name + (notice.kind == .enforcedRestriction ? " · 有执法监控" : ""))
                        .font(.caption).foregroundStyle(NavigationPalette.text)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .foregroundStyle(NavigationPalette.warning)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("navigation.motorcycleRestriction")
        }
    }
}

struct MotorcycleRestrictionsView: View {
    @ObservedObject private var store = MotorcycleRestrictionStore.shared
    @State private var importing = false
    @State private var remove = false
    @State private var error: String?

    var body: some View {
        Form {
            Section("数据来源") {
                if let feed = store.feed {
                    Link(destination: feed.sourceURL) {
                        Label(feed.sourceName, systemImage: "doc.text")
                            .foregroundStyle(AppPalette.accent)
                    }
                    LabeledContentCompat(title: "覆盖地区", value: feed.scope)
                    LabeledContentCompat(title: "路段", value: "\(feed.count)")
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        if !feed.valid(at: context.date) {
                            Label(context.date >= feed.validUntil ? "数据已过期" : "数据尚未生效", systemImage: "clock")
                                .foregroundStyle(AppPalette.warning)
                        }
                    }
                    LabeledContentCompat(title: "有效期至", value: feed.validUntil.formatted(.dateTime.year().month().day().hour().minute()))
                } else {
                    Label("未导入禁行数据", systemImage: "doc.badge.ellipsis")
                        .foregroundStyle(AppPalette.secondary)
                }
            }
            Section {
                Button { importing = true } label: {
                    Label(store.feed == nil ? "导入 GeoJSON" : "替换 GeoJSON", systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("restrictions.import")
                if store.feed != nil {
                    Button(role: .destructive) { remove = true } label: {
                        Label("移除数据", systemImage: "trash")
                    }
                }
            } footer: {
                Text("仅使用交警公告或有授权的数据。没有提示不代表允许通行，以现场标志为准。")
            }
        }
        .navigationTitle("摩托车禁行提醒")
        .navigationBarTitleDisplayMode(.inline)
        .appListSurface()
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "geojson") ?? .json, .json]) { result in
            do { try store.loadFile(result.get()) }
            catch { self.error = Self.describe(error) }
        }
        .confirmationDialog("移除本地禁行数据？", isPresented: $remove, titleVisibility: .visible) {
            Button("移除数据", role: .destructive) {
                do { try store.remove() } catch { self.error = Self.describe(error) }
            }
            Button("取消", role: .cancel) {}
        }
        .alert("禁行数据", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private static func describe(_ error: Error) -> String {
        switch error as? MotorcycleRestrictions.Invalid {
        case .size: return "文件或路段数量超出上限。"
        case .format: return "无法识别此禁行数据格式。"
        case .provenance: return "缺少有效的来源名称、网址或覆盖地区。"
        case .effectiveDates: return "数据已过期或有效期无效。"
        case .approach: return "路段方向、坐标或禁行规则无效。"
        case nil: return "无法读取或保存本地禁行数据。"
        }
    }
}

private struct LabeledContentCompat: View {
    let title, value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 10)
            Text(value).foregroundStyle(AppPalette.secondary).multilineTextAlignment(.trailing)
        }
    }
}

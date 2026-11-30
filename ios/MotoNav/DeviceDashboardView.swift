import SwiftUI
import UIKit

struct DeviceDashboardView: View {
    @ObservedObject var ble: BleLink
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        Form {
            Section {
                DeviceIdentityRow(state: ble.device)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            Section {
                NavigationLink {
                    DeviceConnectionDetailsView(ble: ble)
                } label: {
                    HStack {
                        AppSettingsLabel(title: ble.isReady ? "连接详情" : "连接圆屏",
                            systemImage: "antenna.radiowaves.left.and.right", tint: AppPalette.accent)
                        Spacer(minLength: 8)
                        Text(ble.device.connection.title).font(.subheadline).foregroundStyle(AppPalette.secondary)
                    }
                }
                .accessibilityIdentifier("device.connection.open")
            }
            Section("画面") {
                NavigationStyleControls(settings: settings)
                Picker("昼夜配色", selection: $settings.nightMode) {
                    Text("自动").tag(0)
                    Text("白天").tag(1)
                    Text("夜间").tag(2)
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("palette.mode")
                NavigationLink {
                    DeviceDisplayAdjustmentView(settings: settings)
                } label: {
                    AppSettingsLabel(title: "方向与亮度", systemImage: "sun.max.fill", tint: .orange)
                }
                .accessibilityIdentifier("device.adjustments.open")
                NavigationLink {
                    DeviceNavigationElementsView(ble: ble, settings: settings)
                } label: {
                    AppSettingsLabel(title: "导航元素", systemImage: "map.fill", tint: AppPalette.success)
                }
                .accessibilityIdentifier("device.elements.open")
            }
            Section("骑行") {
                CurrentMapStatusView(title: "路网", refreshIdentifier: "map.current.refresh")
                NavigationLink {
                    DeviceMediaSettingsView(ble: ble, settings: settings)
                } label: {
                    AppSettingsLabel(title: "音乐与按键", systemImage: "music.note", tint: .pink)
                }
                .accessibilityIdentifier("device.music.open")
                NavigationLink {
                    NotificationSettingsView(connected: ble.isReady, state: ble.notificationLink,
                        test: ble.testNotification, refresh: ble.retryNotificationCapability)
                } label: {
                    HStack {
                        AppSettingsLabel(title: "iPhone 通知", systemImage: "bell.badge.fill", tint: .red)
                        Spacer(minLength: 8)
                        Text(ble.isReady && ble.notificationLink.ready ? "已连接" : "检查连接")
                            .font(.subheadline).foregroundStyle(AppPalette.secondary)
                    }
                }
                .accessibilityIdentifier("device.notifications.open")
            }
            Section("设备") {
                Picker("开机画面", selection: $settings.bootBrand) {
                    ForEach(Settings.bootBrands.indices, id: \.self) { index in
                        Text(Settings.bootBrands[index]).tag(index)
                    }
                }
                if !settings.bootStatus.isEmpty {
                    Text(settings.bootStatus).font(.caption).foregroundStyle(AppPalette.secondary)
                }
                NavigationLink {
                    DeviceRefreshSettingsView(ble: ble)
                } label: {
                    AppSettingsLabel(title: "屏幕刷新", systemImage: "speedometer", tint: .indigo)
                }
                .accessibilityIdentifier("device.refresh.open")
            }
        }
        .navigationTitle("圆屏")
        .tint(AppPalette.accent)
        .appListSurface()
        .accessibilityIdentifier("device.workspace")
    }
}

private struct DeviceIdentityRow: View {
    let state: RoundDeviceState

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            DeviceProductImage()
                .frame(width: 88, height: 96)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(state.name).font(.title3.bold()).lineLimit(2)
                    .accessibilityIdentifier("device.name")
                DeviceConnectionLabel(connection: state.connection)
                HStack(spacing: 5) {
                    Image(systemName: state.charging ? "battery.100.bolt" : "battery.100")
                        .foregroundStyle(state.batteryPercent.map { $0 <= 20 ? AppPalette.warning : AppPalette.success } ?? AppPalette.secondary)
                        .accessibilityHidden(true)
                    Text(state.batteryText).monospacedDigit()
                }
                .font(.subheadline).foregroundStyle(AppPalette.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("圆屏电量")
                .accessibilityValue(state.batteryText)
                .accessibilityIdentifier("device.battery")
            }
            Spacer(minLength: 8)
        }
        .padding(.vertical, 8)
    }
}

private struct DeviceDisplayAdjustmentView: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            AppPageHeader(title: "方向与亮度", subtitle: "", systemImage: "display")
            Section("方向") {
                DeviceOrientationControl(degrees: $settings.rotationDeg)
                    .accessibilityIdentifier("display.rotation")
            }
            Section("亮度") {
                Toggle(isOn: $settings.brightAuto) {
                    Label("随昼夜自动调整", systemImage: "sun.max.circle.fill")
                }
                    .accessibilityIdentifier("display.brightness.auto")
                if settings.brightAuto {
                    DeviceBrightnessSlider(title: "白天", value: $settings.brightDay)
                    DeviceBrightnessSlider(title: "夜间", value: $settings.brightNight)
                } else {
                    DeviceBrightnessSlider(title: "亮度", value: $settings.brightness)
                }
                if !settings.brightDesc.isEmpty {
                    Text(settings.brightDesc).font(.caption).foregroundStyle(AppPalette.secondary)
                }
            }
        }
        .navigationTitle("方向与亮度").navigationBarTitleDisplayMode(.inline)
        .tint(AppPalette.control).appListSurface()
    }
}

private struct DeviceBrightnessSlider: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int((value / 255 * 100).rounded()))%")
                    .monospacedDigit().foregroundStyle(AppPalette.secondary)
            }
            Slider(value: $value, in: 5...255, step: 5) {
                Text(title + "亮度")
            } minimumValueLabel: {
                Image(systemName: "sun.min.fill").font(.caption).foregroundStyle(AppPalette.secondary)
            } maximumValueLabel: {
                Image(systemName: "sun.max.fill").font(.subheadline).foregroundStyle(AppPalette.secondary)
            }
                .tint(AppPalette.accent).accessibilityLabel(title + "亮度")
        }
        .padding(.vertical, 6)
    }
}

private struct DeviceOrientationControl: View {
    @Binding var degrees: Int
    private let angles = [0, 90, 180, 270]

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "location.north.fill")
                .font(.system(size: 45, weight: .medium))
                .foregroundStyle(AppPalette.accent)
                .rotationEffect(.degrees(Double(degrees)))
                .frame(width: 102, height: 102)
                .background(AppPalette.raised, in: Circle())
                .overlay(Circle().stroke(AppPalette.border.opacity(0.5), lineWidth: 1))
                .accessibilityHidden(true)
            HStack {
                Text("画面角度").font(.subheadline)
                Spacer()
                Text("\(degrees)°").font(.headline).monospacedDigit()
                    .foregroundStyle(AppPalette.accent)
            }
            Slider(value: Binding(get: { Double(degrees) }, set: { degrees = Int($0.rounded()) }),
                in: 0...359, step: 1)
                .accessibilityLabel("圆屏方向")
                .accessibilityValue("\(degrees) 度")
            HStack(spacing: 12) {
                ForEach(angles, id: \.self) { angle in
                    Button { degrees = angle } label: {
                        Image(systemName: "arrow.up")
                            .rotationEffect(.degrees(Double(angle)))
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .foregroundStyle(degrees == angle ? Color.white : AppPalette.accent)
                            .background(degrees == angle ? AppPalette.accent : AppPalette.raised,
                                in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("转到 \(angle) 度")
                    .help("转到 \(angle) 度")
                }
            }
        }
        .padding(.vertical, 12)
    }
}

private struct DeviceNavigationElementsView: View {
    @ObservedObject var ble: BleLink
    @ObservedObject var settings: Settings
    @ObservedObject private var map = MapFeeder.shared

    var body: some View {
        Form {
            AppPageHeader(title: "导航元素", subtitle: "", systemImage: "map.fill")
            Section("导航提示") {
                Toggle(isOn: $settings.progressRing) { Label("路程进度环", systemImage: "circle.dashed") }
                Picker("转向预判", selection: $settings.leadMs) {
                    Text("关闭").tag(0)
                    Text("0.3 秒").tag(300)
                    Text("0.6 秒").tag(600)
                }
                Toggle(isOn: $settings.curve) { Label("弯道急缓上色", systemImage: "arrow.triangle.turn.up.right.diamond") }
            }
            Section("地图") {
                Toggle(isOn: $settings.mapOn) { Label("显示地图", systemImage: "map") }
                if settings.mapOn {
                    Picker("已走路线", selection: $settings.trail) {
                        Text("变灰").tag(1)
                        Text("擦除").tag(2)
                    }
                    Toggle(isOn: $settings.clean) { Label("精简信息", systemImage: "line.3.horizontal.decrease.circle") }
                    if settings.clean {
                        Text("已隐藏红绿灯、电子眼、安全提示、测速牌和行程信息。")
                            .font(.footnote).foregroundStyle(AppPalette.secondary)
                    }
                    if settings.mapSource == MapFeeder.SRC_AMAP &&
                        MapStylePolicy.usesBuildings(settings.theme, enabled: true) {
                        Toggle("建筑轮廓", isOn: $settings.buildings)
                        if ble.isReady && !ble.buildingsSupported {
                            Button("重新检查建筑支持") { ble.retryBuildingCapability() }
                        }
                        if !map.buildingInfo.isEmpty {
                            Text(map.buildingInfo).font(.caption).foregroundStyle(AppPalette.secondary)
                        }
                    }
                }
            }
            if !map.offlineStatus.isEmpty {
                Section("离线状态") {
                    Label(map.offlineStatus, systemImage: "arrow.down.circle")
                        .font(.subheadline).foregroundStyle(AppPalette.secondary)
                }
            }
        }
        .navigationTitle("导航元素").navigationBarTitleDisplayMode(.inline)
        .tint(AppPalette.control).appListSurface()
    }
}

private struct DeviceMediaSettingsView: View {
    @ObservedObject var ble: BleLink
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            AppPageHeader(title: "音乐与按键", subtitle: "", systemImage: "music.note")
            if settings.musicHID {
                Section {
                    DeviceSongMetadataRow(summary: ble.mediaSongInfo,
                        connected: ble.mediaHIDReady || ble.mediaAMSControls > 0)
                    Button { MusicBridge.shared.recoverMetadata() } label: {
                        Label("重新读取歌曲", systemImage: "arrow.clockwise")
                    }
                    .disabled(!ble.isReady)
                    .accessibilityIdentifier("media.metadata.refresh")
                }
            }
            Section("播放控制") {
                Toggle(isOn: $settings.musicHID) { Label("蓝牙音乐控制", systemImage: "waveform") }
                Toggle(isOn: $settings.swapMediaButtons) { Label("互换两个实体按键", systemImage: "arrow.left.arrow.right") }
                    .disabled(!ble.mediaButtonsSupported)
                    .accessibilityIdentifier("media.buttons.swap")
                if ble.mediaButtonsSupported {
                    Label(ble.mediaButtonsSwapped == settings.swapMediaButtons ?
                        "按键已同步" : "等待圆屏确认按键设置",
                        systemImage: ble.mediaButtonsSwapped == settings.swapMediaButtons ? "checkmark.circle" : "clock")
                        .font(.caption).foregroundStyle(AppPalette.secondary)
                }
                if settings.musicHID {
                    Text(mediaStatus).font(.caption).foregroundStyle(AppPalette.secondary)
                } else {
                    Button("授权 Apple Music") { MusicBridge.shared.authorize() }
                }
            }
            if settings.musicHID {
                Section("歌词") {
                    Toggle(isOn: $settings.musicLyrics) { Label("逐句歌词", systemImage: "text.bubble") }
                    if settings.musicLyrics {
                        Text(ble.mediaLyricsSupported ? ble.mediaLyricsStatus : "圆屏固件需要更新")
                            .font(.caption).foregroundStyle(AppPalette.secondary)
                    } else if ble.mediaLyricsActive {
                        Text("正在关闭圆屏歌词…").font(.caption).foregroundStyle(AppPalette.secondary)
                    }
                }
            }
        }
        .navigationTitle("音乐与按键").navigationBarTitleDisplayMode(.inline)
        .tint(AppPalette.control).appListSurface()
    }

    private var mediaStatus: String {
        if !ble.mediaHIDSupported { return "当前圆屏尚不支持蓝牙音乐控制。" }
        if ble.mediaHIDReady && ble.mediaHIDMode { return "音乐控制已连接" }
        if ble.mediaAMSControls > 0 && ble.mediaHIDMode { return "音乐控制已连接，部分播放器按键可能不可用。" }
        return "请在 iPhone 蓝牙设置中配对 MotoNav，并确认圆屏上的配对码。"
    }
}

private struct DeviceSongMetadataRow: View {
    let summary: String
    let connected: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "music.note")
                .font(.system(size: 25, weight: .medium)).foregroundStyle(.pink)
                .frame(width: 58, height: 58)
                .background(Color.pink.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(summary.isEmpty ? "暂无歌曲信息" : summary)
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
                Text(connected ? "音乐已连接" : "等待音乐连接")
                    .font(.caption).foregroundStyle(AppPalette.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }
}

private struct DeviceRefreshSettingsView: View {
    @ObservedObject var ble: BleLink

    var body: some View {
        Form {
            AppPageHeader(title: "屏幕刷新", subtitle: "", systemImage: "speedometer")
            Section {
                Picker("刷新速度", selection: Binding(get: { ble.screenMHz }, set: { ble.setScreenMHz($0) })) {
                    Text("40 MHz").tag(40)
                    Text("60 MHz").tag(60)
                    Text("80 MHz").tag(80)
                }
                .pickerStyle(.segmented)
                .disabled(!ble.isReady)
                Toggle(isOn: Binding(get: { ble.screenFast == 1 }, set: { ble.setScreenFast($0) })) {
                    Label("快速刷屏", systemImage: "bolt.fill")
                }
                    .disabled(!ble.isReady)
            } footer: {
                Text("更改后圆屏会重启。若出现花屏，请恢复 40 MHz 并关闭快速刷屏。")
            }
            if ble.screenMHz < 0 {
                Section {
                    Text("圆屏显示过地图后，才能读取当前刷新设置。")
                        .font(.subheadline).foregroundStyle(AppPalette.secondary)
                }
            }
        }
        .navigationTitle("屏幕刷新").navigationBarTitleDisplayMode(.inline)
        .tint(AppPalette.control).appListSurface()
    }
}

struct DeviceConnectionDetailsView: View {
    @ObservedObject var ble: BleLink
    @ObservedObject private var location = LocationService.shared

    var body: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    DeviceProductImage().frame(width: 130, height: 142).accessibilityHidden(true)
                    Text(ble.device.name).font(.title2.bold()).multilineTextAlignment(.center)
                    DeviceConnectionLabel(connection: ble.device.connection)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section {
                LabeledContentRow(symbol: "antenna.radiowaves.left.and.right",
                    title: "连接状态", value: ble.device.connection.title)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("device.sheet.connection")
                Button(action: connectionAction) {
                    Label(ble.isReady ? "断开连接" : ble.device.connection.busy ? "停止搜索" : "搜索圆屏",
                        systemImage: ble.isReady ? "link" : "antenna.radiowaves.left.and.right")
                }
                .foregroundStyle(ble.isReady ? AppPalette.error : AppPalette.accent)
                .accessibilityIdentifier("device.sheet.search")
            } footer: {
                if !ble.isReady {
                    Text("请将已开机的圆屏放在 iPhone 附近。")
                }
            }
            Section("定位") {
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    let result = location.readiness(at: context.date)
                    Button { location.start() } label: {
                        LabeledContentRow(symbol: "location", title: "当前位置",
                            value: result.usable ? "已获取" : result.title)
                    }
                    .accessibilityIdentifier("device.sheet.location")
                }
            }
            if !ble.status.isEmpty {
                Section("连接信息") {
                    Text(ble.status).font(.caption).foregroundStyle(AppPalette.secondary)
                }
            }
        }
        .navigationTitle("连接圆屏").navigationBarTitleDisplayMode(.inline)
        .appListSurface()
    }

    private func connectionAction() {
        if ble.isReady || ble.device.connection.busy { ble.disconnect() }
        else { ble.connect() }
    }
}

struct AppNavigationContainer<Content: View>: View {
    @ViewBuilder let content: Content

    @ViewBuilder var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack { content }
        } else {
            NavigationView { content }.navigationViewStyle(.stack)
        }
    }
}

private struct LabeledContentRow: View {
    let symbol: String
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AppSettingsLabel(title: title, systemImage: symbol)
            Spacer(minLength: 8)
            Text(value).font(.subheadline).foregroundStyle(AppPalette.secondary)
                .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct DeviceProductImage: View {
    var body: some View {
        Image("RoundDevice")
            .resizable().scaledToFit()
            .accessibilityLabel("MotoNav 圆屏导航设备")
    }
}

struct NavigationStyleControls: View {
    @ObservedObject var settings: Settings
    @State private var previewSheet: NavigationStylePreviewSheet.Target?

    var body: some View {
        VStack(spacing: 14) {
            Picker("导航风格", selection: $settings.theme) {
                ForEach(Settings.themeOrder, id: \.self) { theme in
                    Text(Settings.themeName(theme)).tag(theme)
                }
            }
            .pickerStyle(.menu)
            .tint(AppPalette.accent)
            .accessibilityIdentifier("display.style")
            Button { previewSheet = .current } label: {
                NavigationStylePreview(theme: settings.theme, night: settings.paletteNight)
                    .frame(width: 176, height: 176)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(AppPalette.accent)
                            .frame(width: 36, height: 36)
                            .background(AppPalette.raised, in: Circle())
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NavigationStyleArtwork.label(theme: settings.theme, night: settings.paletteNight))
            .accessibilityHint("放大预览")
            .accessibilityIdentifier("display.style.preview")
        }
        .padding(.vertical, 8)
        .sheet(item: $previewSheet) { _ in
            NavigationStylePreviewSheet(settings: settings)
        }
    }
}

private enum NavigationStyleArtwork {
    static func name(theme: Int, night: Bool) -> String? {
        let prefix: String
        switch theme {
        case MapStylePolicy.original: prefix = "NavigationOriginal"
        case MapStylePolicy.viceCity: prefix = "NavigationViceCity"
        case MapStylePolicy.gta5: prefix = "NavigationGTA5"
        case MapStylePolicy.neon: prefix = "NavigationNeon"
        case MapStylePolicy.paper: prefix = "NavigationPaper"
        case MapStylePolicy.minimal: prefix = "NavigationMinimal"
        case MapStylePolicy.blueprint: prefix = "NavigationBlueprint"
        case MapStylePolicy.pixel: prefix = "NavigationPixel"
        case MapStylePolicy.radar: prefix = "NavigationRadar"
        case MapStylePolicy.compass: prefix = "NavigationCompass"
        case MapStylePolicy.dragonRadar: prefix = "NavigationDragonRadar"
        case MapStylePolicy.floating: prefix = "NavigationFloating"
        case MapStylePolicy.coast: prefix = "NavigationCoast"
        case MapStylePolicy.gta6: prefix = "NavigationGTA6"
        default: return nil
        }
        return prefix + (night ? "Night" : "Day")
    }

    static func label(theme: Int, night: Bool) -> String {
        Settings.themeName(theme) + (night ? " 夜间预览" : " 白天预览")
    }
}

private struct NavigationStylePreview: View {
    let theme: Int
    let night: Bool

    var body: some View {
        Group {
            if let name = NavigationStyleArtwork.name(theme: theme, night: night),
               let image = UIImage(named: name) {
                Image(uiImage: image)
                    .resizable().interpolation(.high).scaledToFit()
            } else {
                Circle().fill(AppPalette.raised)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: theme == MapStylePolicy.satellite ? "globe.asia.australia" : "map")
                                .font(.system(size: 26, weight: .regular))
                                .foregroundStyle(AppPalette.accent)
                            Text(theme == MapStylePolicy.satellite ? "暂无静态预览" : "预览暂不可用")
                                .font(.caption).foregroundStyle(AppPalette.secondary)
                        }
                        .padding(12)
                    }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .compositingGroup()
        .clipShape(Circle())
        .accessibilityLabel(NavigationStyleArtwork.label(theme: theme, night: night))
    }
}

private struct NavigationStylePreviewSheet: View {
    enum Target: String, Identifiable {
        case current
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: Settings

    var body: some View {
        AppNavigationContainer {
            Form {
                Section {
                    NavigationStylePreview(theme: settings.theme, night: settings.paletteNight)
                        .frame(maxWidth: 466)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .accessibilityIdentifier("display.style.preview.large")
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                Section {
                    Picker("导航风格", selection: $settings.theme) {
                        ForEach(Settings.themeOrder, id: \.self) { theme in
                            Text(Settings.themeName(theme)).tag(theme)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("display.style.preview.selection")
                    Picker("昼夜配色", selection: $settings.nightMode) {
                        Text("自动").tag(0)
                        Text("白天").tag(1)
                        Text("夜间").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("display.style.preview.palette")
                }
            }
            .navigationTitle("导航风格")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("display.style.preview.close")
                }
            }
            .tint(AppPalette.accent)
            .appListSurface()
        }
        .appScreen().deviceSheetStyle()
    }
}

private struct DeviceConnectionLabel: View {
    let connection: RoundDeviceState.Connection
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(connection == .ready ? Color.green : connection.busy ? Color.orange : Color.secondary)
                .frame(width: 7, height: 7).accessibilityHidden(true)
            Text(connection.title).font(.subheadline).foregroundStyle(.secondary)
                .accessibilityIdentifier("device.connection.status")
        }.accessibilityElement(children: .combine)
    }
}

struct MyRoundDeviceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var ble: BleLink

    var body: some View {
        AppNavigationContainer {
            DeviceConnectionDetailsView(ble: ble)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }.accessibilityIdentifier("device.sheet.done")
                    }
                }
        }
        .appScreen().deviceSheetStyle()
    }
}

struct DeviceDetailSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        AppNavigationContainer {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) { content }
                    .padding(16).frame(maxWidth: 680).frame(maxWidth: .infinity)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("device.detail.close")
                }
            }
        }
        .appScreen().deviceSheetStyle()
    }
}

struct DeviceGroup<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct DeviceSheetStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content.presentationDetents([.large]).presentationDragIndicator(.visible)
        } else { content }
    }
}

private extension View {
    func deviceSheetStyle() -> some View { modifier(DeviceSheetStyle()) }
}

import SwiftUI

struct DeviceDashboardView: View {
    @ObservedObject var ble: BleLink
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        Form {
            Section {
                DeviceIdentityRow(state: ble.device)
                NavigationLink {
                    DeviceConnectionDetailsView(ble: ble)
                } label: {
                    Label(ble.isReady ? "连接详情" : "连接圆屏", systemImage: "antenna.radiowaves.left.and.right")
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
                    Label("方向与亮度", systemImage: "sun.max")
                }
                .accessibilityIdentifier("device.adjustments.open")
                NavigationLink {
                    DeviceNavigationElementsView(ble: ble, settings: settings)
                } label: {
                    Label("导航元素", systemImage: "map")
                }
                .accessibilityIdentifier("device.elements.open")
            }
            Section("骑行") {
                CurrentMapStatusView(title: "路网", refreshIdentifier: "map.current.refresh")
                NavigationLink {
                    DeviceMediaSettingsView(ble: ble, settings: settings)
                } label: {
                    Label("音乐与按键", systemImage: "music.note")
                }
                .accessibilityIdentifier("device.music.open")
                NavigationLink {
                    ScrollView {
                        NotificationSettingsView(connected: ble.isReady, state: ble.notificationLink,
                            test: ble.testNotification, refresh: ble.retryNotificationCapability)
                            .padding(16)
                    }
                    .navigationTitle("iPhone 通知")
                    .navigationBarTitleDisplayMode(.inline)
                    .appScreen()
                } label: {
                    LabeledContentRow(symbol: "bell", title: "iPhone 通知",
                        value: ble.isReady && ble.notificationLink.ready ? "已连接" : "检查连接")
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
                    Label("屏幕刷新", systemImage: "speedometer")
                }
                .accessibilityIdentifier("device.refresh.open")
            }
        }
        .navigationTitle("圆屏")
        .appListSurface()
        .accessibilityIdentifier("device.workspace")
    }
}

private struct DeviceIdentityRow: View {
    let state: RoundDeviceState

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "circle.circle")
                .font(.title2).foregroundStyle(AppPalette.accent)
                .frame(width: 36, height: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(state.name).font(.headline).lineLimit(2)
                    .accessibilityIdentifier("device.name")
                DeviceConnectionLabel(connection: state.connection)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                Image(systemName: state.charging ? "battery.100.bolt" : "battery.100")
                    .accessibilityHidden(true)
                Text(state.batteryText).monospacedDigit()
            }
            .font(.subheadline).foregroundStyle(AppPalette.secondary)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("圆屏电量")
            .accessibilityValue(state.batteryText)
            .accessibilityIdentifier("device.battery")
        }
        .padding(.vertical, 4)
    }
}

private struct DeviceDisplayAdjustmentView: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section("方向") {
                RotationDial(degrees: $settings.rotationDeg)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("display.rotation")
            }
            Section("亮度") {
                Toggle("随昼夜自动调整", isOn: $settings.brightAuto)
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
                Text("\(Int(value))").monospacedDigit().foregroundStyle(AppPalette.secondary)
            }
            Slider(value: $value, in: 5...255, step: 5)
                .tint(AppPalette.accent).accessibilityLabel(title + "亮度")
        }
    }
}

private struct DeviceNavigationElementsView: View {
    @ObservedObject var ble: BleLink
    @ObservedObject var settings: Settings
    @ObservedObject private var map = MapFeeder.shared

    var body: some View {
        Form {
            Section("导航提示") {
                Toggle("路程进度环", isOn: $settings.progressRing)
                Picker("转向预判", selection: $settings.leadMs) {
                    Text("关闭").tag(0)
                    Text("0.3 秒").tag(300)
                    Text("0.6 秒").tag(600)
                }
                Toggle("弯道急缓上色", isOn: $settings.curve)
            }
            Section("地图") {
                Toggle("显示地图", isOn: $settings.mapOn)
                if settings.mapOn {
                    Picker("已走路线", selection: $settings.trail) {
                        Text("变灰").tag(1)
                        Text("擦除").tag(2)
                    }
                    Toggle("精简信息", isOn: $settings.clean)
                    if settings.clean {
                        Text("已隐藏红绿灯、电子眼、安全提示、测速牌和行程信息。")
                            .font(.caption).foregroundStyle(AppPalette.secondary)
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
                    Text(map.offlineStatus).font(.subheadline).foregroundStyle(AppPalette.secondary)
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
            Section("播放控制") {
                Toggle("蓝牙音乐控制", isOn: $settings.musicHID)
                Toggle("互换两个实体按键", isOn: $settings.swapMediaButtons)
                    .disabled(!ble.mediaButtonsSupported)
                    .accessibilityIdentifier("media.buttons.swap")
                if ble.mediaButtonsSupported {
                    Text(ble.mediaButtonsSwapped == settings.swapMediaButtons ?
                        "按键已同步" : "等待圆屏确认按键设置")
                        .font(.caption).foregroundStyle(AppPalette.secondary)
                }
                if settings.musicHID {
                    Text(mediaStatus).font(.caption).foregroundStyle(AppPalette.secondary)
                } else {
                    Button("授权 Apple Music") { MusicBridge.shared.authorize() }
                }
            }
            if settings.musicHID {
                Section("歌曲信息") {
                    if !ble.mediaSongInfo.isEmpty {
                        Text(ble.mediaSongInfo).font(.subheadline)
                    }
                    Toggle("逐句歌词", isOn: $settings.musicLyrics)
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

private struct DeviceRefreshSettingsView: View {
    @ObservedObject var ble: BleLink

    var body: some View {
        Form {
            Section {
                Picker("刷新速度", selection: Binding(get: { ble.screenMHz }, set: { ble.setScreenMHz($0) })) {
                    Text("40 MHz").tag(40)
                    Text("60 MHz").tag(60)
                    Text("80 MHz").tag(80)
                }
                .disabled(!ble.isReady)
                Toggle("快速刷屏", isOn: Binding(get: { ble.screenFast == 1 }, set: { ble.setScreenFast($0) }))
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
                LabeledContentRow(symbol: "antenna.radiowaves.left.and.right",
                    title: "连接状态", value: ble.device.connection.title)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("device.sheet.connection")
                Button(action: connectionAction) {
                    Label(ble.isReady ? "断开连接" : ble.device.connection.busy ? "停止搜索" : "搜索圆屏",
                        systemImage: ble.isReady ? "link.badge.plus" : "antenna.radiowaves.left.and.right")
                }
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
        HStack(spacing: 12) {
            Label(title, systemImage: symbol)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(AppPalette.secondary)
                .multilineTextAlignment(.trailing)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("导航风格", selection: $settings.theme) {
                ForEach(Settings.themeOrder, id: \.self) { theme in
                    Text(Settings.themeName(theme)).tag(theme)
                }
            }
            .pickerStyle(.menu)
            .tint(AppPalette.accent)
            .accessibilityIdentifier("display.style")
            if MapStylePolicy.usesAreaDetails(settings.theme) {
                NavigationStylePreview(theme: settings.theme, night: settings.paletteNight)
            }
        }
    }
}

private struct NavigationStylePreview: View {
    let theme: Int
    let night: Bool

    var body: some View {
        Image((theme == MapStylePolicy.gta6 ? "NavigationGTA6" : "NavigationCoast") + (night ? "Night" : "Day"))
            .interpolation(.high)
            .resizable().scaledToFit()
            .frame(maxWidth: 156)
            .clipShape(Circle())
            .frame(maxWidth: .infinity)
            .accessibilityLabel(Settings.themeName(theme) + (night ? " 夜间预览" : " 白天预览"))
            .accessibilityIdentifier("display.style.preview")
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

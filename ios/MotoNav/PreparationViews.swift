import SwiftUI

/// These sections share the parent Form. Opening them never starts navigation.
struct DepartureReadinessView: View {
    @ObservedObject private var ble = BleLink.shared
    @ObservedObject private var location = LocationService.shared
    @ObservedObject private var map = MapFeeder.shared
    @ObservedObject private var settings = Settings.shared
    let configureKey: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 2)) { context in
                let fix = location.readiness(at: context.date)
                VStack(alignment: .leading, spacing: 14) {
                    PreparationStatusRow(title: "圆屏连接", value: ble.isReady ? "已连接" : "等待连接",
                        detail: ble.isReady ? "" : ble.status, symbol: "antenna.radiowaves.left.and.right",
                        color: ble.isReady ? AppPalette.success : AppPalette.warning)
                    Divider()
                    PreparationStatusRow(title: "手机定位", value: fix.title, detail: fix.usable ? "" : fix.detail,
                        symbol: "location", color: fix.usable ? AppPalette.success : AppPalette.warning)
                    if !location.locationError.isEmpty && !fix.usable {
                        Text(location.locationError).font(.footnote).foregroundStyle(AppPalette.warning)
                    }
                    if location.authorization == .denied || location.authorization == .restricted {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        } label: {
                            Label("打开定位设置", systemImage: "gearshape")
                        }
                    }
                    if settings.mapOn {
                        let needsFix = !fix.usable && map.readiness.coverage == .covered
                        Divider()
                        PreparationStatusRow(title: "当前地图",
                            value: needsFix && map.readiness.phase == .confirmed ? "等待定位核对" : map.readiness.title,
                            detail: needsFix ? "定位恢复后核对地图范围" : map.readiness.detail,
                            symbol: "map", color: needsFix ? AppPalette.warning : mapColor)
                    }
                }
                .padding(.vertical, 4)
            }
            if settings.keysMissing {
                Button(action: configureKey) {
                    Label("填写地图 Key", systemImage: "key")
                }
            }
        } header: {
            Text("出发准备")
        } footer: {
            if !settings.mapOn { Text("小地图已关闭。") }
        }
    }

    private var mapColor: Color {
        switch map.readiness.severity {
        case .good: return AppPalette.success
        case .attention: return AppPalette.warning
        case .progress: return AppPalette.accent
        case .neutral: return AppPalette.secondary
        }
    }
}

private struct PreparationStatusRow: View {
    let title: String
    let value: String
    let detail: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline).foregroundStyle(AppPalette.text)
                Text(value).font(.subheadline).foregroundStyle(color)
                if !detail.isEmpty {
                    Text(detail).font(.footnote).foregroundStyle(AppPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }
}

struct MapCacheManagementView: View {
    @ObservedObject private var map = MapFeeder.shared

    var body: some View {
        Group {
            if let saved = map.recoverablePreparation {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(saved.styleName, systemImage: "arrow.counterclockwise")
                            .font(.headline)
                        Text(saved.rangeKm == 0 ? "上次准备范围：全程" : "上次准备范围：前方 \(saved.rangeKm) 公里")
                            .font(.footnote).foregroundStyle(AppPalette.secondary)
                    }
                    Button {
                        map.continueSavedPreparation()
                    } label: {
                        Label("继续上次准备", systemImage: "play")
                    }
                    .accessibilityIdentifier("preparation-continue")
                    Button(role: .destructive) {
                        map.discardSavedPreparation()
                    } label: {
                        Label("放弃上次任务", systemImage: "trash")
                    }
                    .accessibilityIdentifier("preparation-discard")
                } header: {
                    Text("未完成的任务")
                } footer: {
                    Text("继续准备地图，不会开始导航。")
                }
            }
            MapPreparationProgressSection()
                .onAppear { map.refreshCacheInfo() }
            MapPreparationPolicySection()
            MapCacheActionsSection()
            MapCacheDetailsSection()
        }
    }
}

private struct MapPreparationProgressSection: View {
    @ObservedObject private var map = MapFeeder.shared
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        Section {
            PreparationSaveStatusView(state: map.preparationSaveState)
            if settings.mapOn && MapStylePolicy.usesBasemap(settings.theme) {
                PreparationStatusRow(title: "沿线地图", value: map.offlineProgress.title,
                    detail: map.offlineProgress.detail, symbol: "arrow.down.circle",
                    color: map.offlineProgress.isComplete ? AppPalette.success : AppPalette.accent)
                if map.offlineProgress.total > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(value: map.offlineProgress.fraction).tint(AppPalette.accent)
                        Text("\(map.offlineProgress.ready) / \(map.offlineProgress.total) 块地图可用")
                            .font(.footnote).foregroundStyle(AppPalette.secondary)
                        if map.offlineProgress.failedCount > 0 {
                            Text("\(map.offlineProgress.failedCount) 块待重试")
                                .font(.footnote).foregroundStyle(AppPalette.warning)
                        }
                    }
                }
                if map.offlineProgress.hasPlan {
                    RouteCoverageSummaryView(result: map.routeCoverage, fromCurrentPosition: map.routeCoverageFromPosition)
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let hint = map.offlineProgress.waitHint(at: context.date) {
                        Text(hint).font(.footnote).foregroundStyle(AppPalette.accent)
                    }
                }
            }
        } header: {
            Text("准备进度")
        }
    }
}

private struct MapPreparationPolicySection: View {
    @ObservedObject private var map = MapFeeder.shared

    var body: some View {
        Section {
            Picker(selection: Binding(get: { map.preparationRangeKm }, set: { map.setPreparationRangeKm($0) })) {
                Text("全程").tag(0)
                Text("前方 5 公里").tag(5)
                Text("前方 20 公里").tag(20)
                Text("前方 50 公里").tag(50)
            } label: {
                Label("提前准备范围", systemImage: "map")
            }
            .accessibilityIdentifier("preparation-range")
            Toggle(isOn: Binding(get: { map.prefetchWiFiOnly }, set: { map.setPrefetchWiFiOnly($0) })) {
                Label("仅 Wi-Fi 下载", systemImage: "wifi")
            }
            .tint(AppPalette.control)
            Toggle(isOn: Binding(get: { map.prefetchChargingOnly }, set: { map.setPrefetchChargingOnly($0) })) {
                Label("仅充电时下载", systemImage: "bolt")
            }
            .tint(AppPalette.control)
            if map.offlineProgress.hasPlan, map.offlineProgress.rangeKm != map.preparationRangeKm {
                Text(map.offlineProgress.rangeKm == 0 ? "当前任务范围：全程" : "当前任务范围：前方 \(map.offlineProgress.rangeKm) 公里")
                    .font(.footnote).foregroundStyle(AppPalette.accent)
            }
        } header: {
            Text("下载偏好")
        } footer: {
            Text("仅限制提前下载，当前屏地图照常更新。有限范围会随行程向前补充。")
        }
    }
}

private struct MapCacheActionsSection: View {
    @ObservedObject private var map = MapFeeder.shared

    var body: some View {
        Section {
            Button {
                map.updatePreparedRoute()
            } label: {
                Label("更新沿线地图", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(!map.offlineProgress.hasPlan || map.cacheBusy)
            Button {
                map.retryFailedMapSections()
            } label: {
                Label("重试失败路段（\(map.offlineProgress.failedCount)）", systemImage: "arrow.clockwise")
            }
            .disabled(map.offlineProgress.failedCount == 0 || map.cacheBusy || map.memoryPaused || map.configurationPaused ||
                [.storageBlocked, .memoryBlocked, .configurationBlocked, .rateLimited].contains(map.offlineProgress.phase))
            Button {
                map.clearUnusedMaps()
            } label: {
                Label(map.cacheBusy ? "正在处理缓存…" : "清理准备范围外缓存", systemImage: "trash")
            }
            .disabled(map.cacheBusy)
            if map.offlineProgress.phase == .storageBlocked {
                Button("已清理空间，继续准备") { map.resumeMapPreparation() }
            }
            if map.memoryPaused || map.offlineProgress.phase == .memoryBlocked {
                Button("释放内存后，继续准备") { map.resumeMapPreparation() }
            }
            if map.configurationPaused || map.offlineProgress.phase == .configurationBlocked {
                Button("修正配置后，继续准备") { map.resumeMapPreparation() }
            }
            if !map.cacheMessage.isEmpty {
                Text(map.cacheMessage).font(.footnote).foregroundStyle(AppPalette.secondary)
            }
        } header: {
            Text("地图维护")
        }
    }
}

private struct MapCacheDetailsSection: View {
    @ObservedObject private var map = MapFeeder.shared

    var body: some View {
        Section {
            DisclosureGroup {
                Text(map.cacheInfo).font(.footnote).foregroundStyle(AppPalette.secondary)
                if map.offlineProgress.total > 0 {
                    Text(map.offlineProgress.rangeKm == 0 ? "准备范围：全程" : "准备范围：前方 \(map.offlineProgress.rangeKm) 公里")
                        .font(.footnote).foregroundStyle(AppPalette.secondary)
                    Text("细节完成 \(map.offlineProgress.detailedReady)/\(map.offlineProgress.total)")
                        .font(.footnote).foregroundStyle(AppPalette.secondary)
                    Text("有效期内底图 \(map.offlineProgress.freshReady)/\(map.offlineProgress.total)")
                        .font(.footnote)
                        .foregroundStyle(map.offlineProgress.isFreshComplete ? AppPalette.secondary : AppPalette.warning)
                }
                if let saved = map.recoverablePreparation {
                    Text(saved.buildingPreference ? "上次任务：显示建筑" : "上次任务：隐藏建筑")
                        .font(.footnote).foregroundStyle(AppPalette.secondary)
                }
                if let date = map.offlineProgress.oldestGeneratedAt {
                    if date.timeIntervalSince1970 > 0 {
                        Text("最早缓存：\(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote).foregroundStyle(AppPalette.secondary)
                    } else {
                        Text("包含较早版本缓存，正在检查更新")
                            .font(.footnote).foregroundStyle(AppPalette.warning)
                    }
                }
                Text("底图包上限 512 MB，原始瓦片上限 256 MB。每 7 天检查更新；失败时保留旧图。")
                    .font(.footnote).foregroundStyle(AppPalette.secondary)
                Button {
                    map.refreshCacheInfo()
                } label: {
                    Label("刷新缓存统计", systemImage: "arrow.clockwise")
                }
                .disabled(map.cacheBusy)
            } label: {
                Label("缓存详情", systemImage: "internaldrive")
            }
        }
    }
}

struct PerformanceRecordingView: View {
    @ObservedObject private var ble = BleLink.shared
    @State private var recording = MapPipelineTrace.isEnabled
    @State private var exporting = false
    @State private var exportURL: URL?
    @State private var sharing = false
    @State private var error = ""

    var body: some View {
        Group {
            Section {
                Toggle(isOn: $recording) {
                    Label("记录本次运行", systemImage: "waveform.path.ecg")
                }
                .tint(AppPalette.control)
                .onChange(of: recording) { enabled in
                    MapPipelineTrace.setEnabled(enabled)
                    exportURL = nil; error = ""
                }
                TimelineView(.periodic(from: .now, by: 2)) { context in
                    if ble.isReady && context.date.timeIntervalSince(ble.statAt) < 10 && !ble.screenFps.isEmpty {
                        HStack {
                            Label("圆屏帧率", systemImage: "speedometer")
                            Spacer()
                            Text("\(ble.screenFps) 帧/秒").monospacedDigit().foregroundStyle(AppPalette.accent)
                        }
                    } else {
                        Label("等待圆屏回报实测帧率", systemImage: "speedometer")
                            .foregroundStyle(AppPalette.secondary)
                    }
                }
            } header: {
                Text("性能记录")
            } footer: {
                Text("只保留最近的运行片段，不保存 Key、地图图片和位置坐标。")
            }
            Section {
                Button(action: export) {
                    Label(exporting ? "正在整理记录…" : "导出性能记录", systemImage: "square.and.arrow.up")
                }
                .disabled(exporting)
                if exportURL != nil {
                    Button { sharing = true } label: {
                        Label("分享诊断文件", systemImage: "square.and.arrow.up")
                    }
                }
                if !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(AppPalette.warning)
                }
            } header: {
                Text("导出与分享")
            }
            .sheet(isPresented: $sharing) { if let url = exportURL { ExportSheet(url: url) } }
            Section {
                DisclosureGroup {
                    TimelineView(.periodic(from: .now, by: 2)) { _ in
                        PipelineSummaryView(summary: PipelineDiagnostics.shared.summary())
                    }
                } label: {
                    Label("绘制与传输详情", systemImage: "chart.bar.xaxis")
                }
            }
        }
    }

    private func export() {
        exporting = true; error = ""; exportURL = nil
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try MapPipelineTrace.export(appVersion: APP_VERSION) }
            DispatchQueue.main.async {
                exporting = false
                switch result {
                case .success(let url): exportURL = url
                case .failure: error = "记录导出失败，请稍后重试"
                }
            }
        }
    }
}

/// Passive maintenance information; never gates a route or opens an alert.
struct PreparationSaveStatusView: View {
    let state: PreparationRecoveryStore.SaveState
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.title).font(.subheadline)
                    .foregroundStyle(state.isFailure ? AppPalette.warning : AppPalette.text)
                Text(state.detail).font(.footnote).foregroundStyle(AppPalette.secondary)
            }
        } icon: {
            Image(systemName: state.isFailure ? "exclamationmark.circle" : "tray.and.arrow.down")
                .foregroundStyle(state.isFailure ? AppPalette.warning : AppPalette.accent)
        }
    }
}

struct PipelineSummaryView: View {
    let summary: PipelineSummary
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(summary.title).font(.subheadline.weight(.semibold))
                .foregroundStyle(summary.assessment == "unknown" ? AppPalette.secondary : AppPalette.text)
            ForEach(summary.stages, id: \.stage) { stage in
                VStack(alignment: .leading, spacing: 4) {
                    Text(stage.label).font(.subheadline).foregroundStyle(AppPalette.text)
                    Text(stage.detail).font(.footnote).foregroundStyle(AppPalette.secondary)
                }
            }
            Text(summary.detail).font(.footnote)
                .foregroundStyle(summary.droppedSamples > 0 ? AppPalette.warning : AppPalette.secondary)
        }
        .padding(.vertical, 5)
    }
}

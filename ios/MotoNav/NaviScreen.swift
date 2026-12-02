import SwiftUI
import ObjectiveC
import UIKit

/// 版本：跟随 App 版本（见 Config.swift）
///
/// 导航时手机上显示的高德原版导航界面（地图、路线、转向提示都由高德画）。
/// 我们的 NaviBridge 同时在旁边“旁听”导航数据发给圆屏。
/// iOS v0.5.2：
/// - 高德界面自带的“关闭”按钮 = 退出导航；“更多”按钮弹出菜单（看全程 / 回到跟随、路况开关、退出导航）
/// - 地图跟着夜间配色切换白天 / 夜间样式
/// - 到达目的地后显示 4 秒“已到达”，然后自动关掉（圆屏同时显示到达，4 秒后回到待机）
/// The SDK keeps its maneuver, lane and route controls. MotoNav adds a compact
/// accessory toolbar without taking over the map or the SDK's bottom bar.

/// 接住高德导航界面的按钮回调（和 NaviBridge 一样在运行时登记协议，见 CLAUDE.md 高德坑第 1 条）
final class DriveViewController: NSObject, ObservableObject {
    weak var view: AMapNaviDriveView?
    var onClose: (() -> Void)?
    @Published var showMore = false

    var asDelegate: AMapNaviDriveViewDelegate? {
        class_addProtocol(DriveViewController.self, AMapNaviDriveViewDelegate.self)
        return (self as AnyObject) as? AMapNaviDriveViewDelegate
    }

    @objc(driveViewCloseButtonClicked:)
    func closeTapped(_ v: AMapNaviDriveView) { onClose?() }

    @objc(driveViewMoreButtonClicked:)
    func moreTapped(_ v: AMapNaviDriveView) { showMore = true }

    var isOverview: Bool { view?.showMode == .overview }
    func showOverview() { view?.showMode = .overview }
    func toggleOverview() {
        guard let v = view else { return }
        v.showMode = v.showMode == .overview ? .carPositionLocked : .overview
    }
    var trafficOn: Bool { view?.mapShowTraffic ?? true }
    func toggleTraffic() { view?.mapShowTraffic.toggle() }
}

struct AMapDriveViewRep: UIViewRepresentable {
    let controller: DriveViewController
    let night: Bool
    let surface: SDKDrivingSurface
    let owner: UInt64?

    final class Coordinator {
        let surface: SDKDrivingSurface
        let owner: UInt64?
        let presentation = UUID()
        weak var view: AMapNaviDriveView?
        init(surface: SDKDrivingSurface, owner: UInt64?) {
            self.surface = surface
            self.owner = owner
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(surface: surface, owner: owner) }

    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: .zero)
        let lease = context.coordinator
        if let v = surface.present(owner: lease.owner, currentOwner: NaviBridge.shared.navigationOwner,
            presentation: lease.presentation, manager: AMapNaviDriveManager.sharedInstance(),
            delegate: controller.asDelegate, night: night) {
            v.frame = container.bounds
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(v)
            lease.view = v
            controller.view = v
        }
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        guard let v = context.coordinator.view else { return }
        let mode: AMapNaviViewMapModeType = night ? .night : .day
        if v.mapViewModeType != mode { v.mapViewModeType = mode }
    }

    static func dismantleUIView(_ container: UIView, coordinator: Coordinator) {
        guard let view = coordinator.view else { return }
        coordinator.surface.detach(view, owner: coordinator.owner, presentation: coordinator.presentation)
        if view.superview === container { view.removeFromSuperview() }
    }
}

struct NaviScreen: View {
    @ObservedObject var navi = NaviBridge.shared
    @ObservedObject var settings = Settings.shared
    @StateObject private var drive = DriveViewController()
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClose = false
    @State private var closeOwner: UInt64?
    @State private var menuOwner: UInt64?
    @State private var showSkipNotice = false

    var body: some View { navigationOptions }

    private var navigationSurface: some View {
        ZStack(alignment: .bottom) {
            AMapDriveViewRep(controller: drive, night: settings.paletteNight,
                surface: navi.drivingSurface, owner: navi.navigationOwner)
                .id(navi.navigationOwner)
                .ignoresSafeArea()
            bottomGuidance
            if navi.showArrived { arrivedCard }
        }
    }

    private var bottomGuidance: some View {
        VStack(alignment: .trailing, spacing: 8) {
            suggestionBanner
            activeNavigationControls
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 72)
    }

    @ViewBuilder
    private var suggestionBanner: some View {
        if navi.uiSuggestMin > 0 {
            HStack {
                Text("发现更快路线，能省约 \(navi.uiSuggestMin) 分钟")
                    .font(.subheadline).foregroundColor(NavigationPalette.text)
                Spacer()
                Button("查看备选路线") { drive.showOverview(); navi.clearSuggest() }
                    .font(.headline).foregroundColor(NavigationPalette.driveAccent)
                Button("不用") { navi.clearSuggest() }
                    .font(.subheadline).foregroundColor(NavigationPalette.secondary)
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private var activeNavigationControls: some View {
        if !navi.showArrived {
            if navi.travelMode == .motorcycle && !navi.emulating {
                MotorcycleRestrictionBanner()
            }
            if navi.simulationInterrupted {
                Label("模拟已中断，重新模拟将从起点开始", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundColor(AppPalette.warning)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("navigation.simulate.interrupted")
            }
            laneStatusBanner
            trafficLightBanner
            controlRow
        }
    }

    @ViewBuilder
    private var laneStatusBanner: some View {
        if let image = navi.uiLaneImage, navi.uiLaneCount > 0 {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 320, maxHeight: 52)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityLabel("高德车道推荐，共 \(navi.uiLaneCount) 条车道")
                .accessibilityIdentifier("navigation.sdk.lanes")
        } else if let laneStatus = navi.motorcycleLaneNavigationStatus {
            Text(laneStatus)
                .font(.caption.weight(.medium))
                .foregroundColor(NavigationPalette.text)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("navigation.motorcycle.lane-status")
        }
    }

    @ViewBuilder
    private var trafficLightBanner: some View {
        if navi.uiLightDist >= 0 && !settings.clean {
            Label("前方红绿灯 \(navi.uiLightDist) 米", systemImage: "trafficlight")
                .font(.caption.weight(.semibold)).foregroundColor(NavigationPalette.text)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityIdentifier("navigation.trafficLightDistance")
        }
    }

    private var lifecycleScreen: some View {
        navigationSurface
        .navigationScreen()
        .onAppear { drive.onClose = { requestExit(for: navi.navigationOwner) } }
        .onDisappear { drive.onClose = nil }
        .onChange(of: drive.showMore) { if $0 { menuOwner = navi.navigationOwner } }
        .onChange(of: navi.navigating) { now in
            if !now && !navi.showArrived { dismiss() }          // 退出导航：马上关；到达：等“已到达”显示完
        }
        .onChange(of: navi.showArrived) { now in
            if !now && !navi.navigating { dismiss() }           // “已到达”显示完了
        }
    }

    private var exitConfirmation: some View {
        lifecycleScreen
        .confirmationDialog("驾车途中调整途经点", isPresented: $showSkipNotice) {
            Button("继续原导航", role: .cancel) {}
        } message: {
            Text("当前驾车引擎无法保证途中换站失败时继续原路线。请停车后结束导航，再编辑途经点并重新规划。")
        }
        .alert("退出导航？", isPresented: $confirmClose) {
            Button("退出导航", role: .destructive) { exitNavi(expectedOwner: closeOwner) }
            Button("继续导航", role: .cancel) {}
        }
    }

    private var navigationOptions: some View {
        exitConfirmation
        .confirmationDialog("导航选项", isPresented: $drive.showMore, titleVisibility: .hidden) {
            Button(drive.isOverview ? "回到车头跟随" : "看全程") { drive.toggleOverview() }
            Button(drive.trafficOn ? "关掉路况颜色" : "显示路况颜色") { drive.toggleTraffic() }
            if navi.canSkipVia {
                Button("下一站：\(navi.nextViaName)") { navi.explainDriveSkip(); showSkipNotice = true }
            }
            Button("返回首页") { dismiss() }
            Button("退出导航", role: .destructive) { requestExit(for: menuOwner) }
            Button("取消", role: .cancel) {}
        }
    }

    private func exitNavi(expectedOwner: UInt64?) {
        if navi.stop(ifOwner: expectedOwner) { dismiss() }
    }

    private func requestExit(for owner: UInt64?) {
        closeOwner = owner
        confirmClose = closeOwner != nil
    }

    private var controlRow: some View {
        HStack(spacing: 0) {
            tool(settings.voiceMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                 settings.voiceMuted ? "恢复播报" : "静音", identifier: "navigation.resumeVoice") {
                settings.voiceMuted.toggle()
                if settings.voiceMuted { Speech.shared.stopNow() }
            }
            if navi.emulating {
                if navi.simulationInterrupted {
                    tool("arrow.counterclockwise", "从起点重新模拟", identifier: "navigation.simulate.restart") {
                        navi.restartSimulation(ifOwner: navi.navigationOwner)
                    }
                } else {
                    tool(navi.emuPaused ? "play.fill" : "pause.fill",
                         navi.emuPaused ? "继续模拟" : "暂停模拟", identifier: "navigation.simulate.pause") {
                        navi.toggleEmuPause()
                    }
                }
                tool("speedometer", "\(navi.emuSpeed) km/h", identifier: "navigation.simulate.speed") {
                    navi.cycleEmuSpeed()
                }.accessibilityValue("\(navi.emuSpeed) km/h")
            }
            tool("house.fill", "返回首页", identifier: "navigation.home") { dismiss() }
            tool("ellipsis", "导航选项", identifier: "navigation.options") { drive.showMore = true }
        }
        .padding(.horizontal, 3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }

    private func tool(_ icon: String, _ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(NavigationPalette.text)
                .frame(width: 46, height: 46).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel(title).accessibilityIdentifier(identifier).help(title)
    }

    /// 到达目的地：显示 4 秒后自动关掉（点一下马上关）
    private var arrivedCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "flag.checkered").font(.system(size: 40, weight: .bold)).foregroundColor(NavigationPalette.text)
            Text(navi.info).font(.title2.bold()).foregroundColor(NavigationPalette.text)
            Text("马上回到主界面").font(.footnote).foregroundColor(NavigationPalette.secondary)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .padding(24)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { if !navi.navigating { dismiss() } }
    }
}

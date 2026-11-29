import SwiftUI
import CoreLocation
import AVFoundation

/// 版本：跟随 App 版本（见 Config.swift）
///
/// Navigation starts on the map. Accessory controls and app preferences each
/// have one destination, while route ownership stays with the existing bridges.
struct ContentView: View {
    @ObservedObject var ble = BleLink.shared
    @ObservedObject var navi = NaviBridge.shared
    @ObservedObject var independent = WebMotorSession.shared
    @ObservedObject var search = SearchService.shared
    @ObservedObject var settings = Settings.shared
    @ObservedObject var weather = Weather.shared
    @ObservedObject var map = MapFeeder.shared
    @ObservedObject var history = History.shared
    @ObservedObject var favorites = Favorites.shared
    @State private var page = 0
    @State private var homeTravelMode = 2 // 0 motorcycle SDK, 2 driving SDK; the selected mode is explicit.
    @State private var homePanelExpanded = false
    @State private var homeCenterRequest = UUID()
    @ObservedObject private var homeLocation = LocationService.shared
    @State private var showRides = false
    @State private var showJourneyList = false
    @State private var showViaEditor = false
    @State private var viaEditTicket: RoutePlanningGeneration.Ticket?

    @State private var query = ""
    @State private var dest: SearchService.Place?
    @State private var showNavi = false
    @State private var showDebug = false
    @State private var showKeys = false                 // iOS v0.7 填写地图 Key 页面
    private static var keyPrompted = false              // 这次打开 App 已经提醒过填 key 了
    @State private var shareBusy = false
    @State private var shareIntent = UUID()
    @State private var shareStatus = ""
    @State private var cruiseNote = ""
    @State private var showCruiseNavigationAlert = false
    @State private var addingVia = false               // 正在搜途经点

    #if MOTONAV_SCREENSHOTS
    @State private var previewVoice = false
    /// Only the disposable simulator host can select an initial tab. The shipping
    /// target never defines this compilation flag or reads screenshot arguments.
    init(previewPage: Int = 0, previewDestination: SearchService.Place? = nil, previewTravelMode: Int = 0, previewExpanded: Bool = false) {
        _page = State(initialValue: previewPage == 1 ? 3 : previewPage == 2 ? 4 : min(4, max(0, previewPage)))
        _previewVoice = State(initialValue: previewPage == 2)
        _dest = State(initialValue: previewDestination)
        _query = State(initialValue: previewDestination?.name ?? "")
        _homePanelExpanded = State(initialValue: previewDestination != nil || previewExpanded)
        _homeTravelMode = State(initialValue: previewTravelMode)
        ContentView.keyPrompted = true
    }
    #endif

    static let bg = AppPalette.background
    static let card = AppPalette.surface
    static let stroke = AppPalette.border
    // Kept as source-compatible aliases for existing view hosts.
    static let pink = AppPalette.text
    static let cyan = AppPalette.accent
    static let sub = AppPalette.secondary

    var body: some View {
        VStack(spacing: 0) {
            activeNavigationBanner
            if navi.cruising {
                CurrentMapStatusView(title: "巡航中 · \(navi.uiSpeed) km/h", refreshIdentifier: "cruise.map.refresh")
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Self.card)
                    .overlay(alignment: .bottom) { Rectangle().fill(Self.stroke).frame(height: 1) }
            }
            TabView(selection: $page) {
                mapHome
                    .tabItem { Label("导航", systemImage: "location.north.line").accessibilityIdentifier("tab.map") }
                    .tag(0).accessibilityIdentifier("tab.map")
                AppNavigationContainer {
                    DeviceDashboardView(ble: ble)
                }
                .tabItem { Label("圆屏", systemImage: "circle.circle").accessibilityIdentifier("tab.device") }
                .tag(3).accessibilityIdentifier("tab.device")
                AppNavigationContainer {
                    settingsHome
                }
                .tabItem { Label("设置", systemImage: "gearshape").accessibilityIdentifier("tab.settings") }
                .tag(4).accessibilityIdentifier("tab.settings")
            }
            .onChange(of: page) { _ in hideKeyboard() }
        }
        .background(ContentView.bg.ignoresSafeArea())
        .appScreen()
        .sheet(isPresented: $showJourneyList) {
            JourneyListView { journey in useSavedJourney(journey) }
        }
        .sheet(isPresented: $showViaEditor, onDismiss: { navi.cancelViaEditing(ticket: viaEditTicket) }) {
            ViaDraftEditor(points: navi.vias.map { .init(name: $0.name, lat: $0.lat, lng: $0.lng) }, limit: JourneyMode.drive.maximumVias,
                onApply: { navi.applyVias($0, ticket: viaEditTicket) }, onCancel: { navi.cancelViaEditing(ticket: viaEditTicket) })
        }
        .sheet(isPresented: $showRides) { AppNavigationContainer { RideHistoryView() } }
        .fullScreenCover(isPresented: $showNavi) { NaviScreen() }
        .sheet(isPresented: $showKeys) { KeySetupView() }
        .cruiseNavigationAlert(isPresented: $showCruiseNavigationAlert)
        .onAppear {                                    // iOS v0.7 打开 App 时，高德或高德 key 没填就提醒一次
            homeLocation.start()
            if !ContentView.keyPrompted && settings.keysMissing {
                ContentView.keyPrompted = true
                showKeys = true
            }
        }
        .onOpenURL { url in                            // iOS v0.4 高德里“分享到 MotoNav”：motonav://share?t=分享的文字
            guard url.scheme == "motonav",
                  let t = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "t" })?.value
            else { return }
            importShare(t)
        }
    }

    @ViewBuilder
    private var settingsHome: some View {
        #if MOTONAV_SCREENSHOTS
        if previewVoice { AppVoiceSettingsView() }
        else { appSettings }
        #else
        appSettings
        #endif
    }

    private var appSettings: some View {
        Form {
            Section("骑行") {
                NavigationLink {
                    AppVoiceSettingsView()
                } label: {
                    Label("导航语音", systemImage: "speaker.wave.2")
                }
                .accessibilityIdentifier("settings.voice")
                NavigationLink {
                    ScrollView {
                        VStack(spacing: 16) {
                            DepartureReadinessView { showKeys = true }
                            MapCacheManagementView()
                        }.padding(16).frame(maxWidth: 680).frame(maxWidth: .infinity)
                    }
                        .navigationTitle("离线地图").navigationBarTitleDisplayMode(.inline)
                        .appScreen()
                } label: {
                    Label("离线地图", systemImage: "arrow.down.circle")
                }
                .accessibilityIdentifier("settings.offline")
                NavigationLink {
                    KeySetupView(embedded: true)
                } label: {
                    HStack {
                        Label("地图与天气", systemImage: "map")
                        Spacer()
                        if settings.keysMissing {
                            Text("待配置").font(.caption).foregroundStyle(AppPalette.warning)
                        }
                    }
                }
                .accessibilityIdentifier("settings.maps")
            }
            Section("应用") {
                NavigationLink {
                    AppAppearanceSettingsView()
                } label: {
                    Label("外观", systemImage: "circle.lefthalf.filled")
                }
                .accessibilityIdentifier("settings.appearance")
                NavigationLink {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            PerformanceRecordingView()
                            debugCard
                        }
                        .padding(16).frame(maxWidth: 680).frame(maxWidth: .infinity)
                    }
                    .navigationTitle("诊断与性能").navigationBarTitleDisplayMode(.inline)
                    .appScreen()
                } label: {
                    Label("诊断与性能", systemImage: "waveform.path.ecg")
                }
                .accessibilityIdentifier("settings.diagnostics")
                HStack {
                    Text("版本")
                    Spacer()
                    Text(APP_VERSION).foregroundStyle(AppPalette.secondary)
                }
            }
        }
        .navigationTitle("设置")
        .appListSurface()
        .accessibilityIdentifier("settings.workspace")
    }

    private var mapHome: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                HomeMapView(destination: dest, centerRequest: homeCenterRequest, active: page == 0 && !showNavi) { place in choose(place) }
                    .ignoresSafeArea(edges: .top)
                VStack(spacing: 10) {
                    homeSearchBar
                    HStack(spacing: 8) {
                        Button { page = 3 } label: {
                            Label(ble.isReady ? "圆屏已连接" : "连接圆屏", systemImage: ble.isReady ? "link" : "link.badge.plus")
                                .font(.caption.bold()).padding(.horizontal, 12).frame(minHeight: 44)
                        }.buttonStyle(.plain).background(Capsule().fill(Self.card))
                            .accessibilityIdentifier("home.device")
                        Spacer()
                        Button { homeLocation.start(); homeCenterRequest = UUID() } label: {
                            Image(systemName: "location.fill").frame(width: 44, height: 44)
                        }.buttonStyle(.plain).background(Circle().fill(Self.card))
                            .accessibilityLabel("回到当前位置").accessibilityIdentifier("home.locate")
                    }
                    Spacer(minLength: 8)
                    homeBottomPanel(maxHeight: geometry.size.height * 0.66)
                }.padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 8)
            }
        }
    }

    private var homeSearchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundColor(Self.sub)
            TextField(addingVia ? "搜索途经点" : "搜索地点、地址", text: $query)
                .textFieldStyle(.plain).submitLabel(.search)
                .onSubmit { performHomeSearch() }
                .onChange(of: query) { search.queryChanged($0) }
                .onTapGesture { homePanelExpanded = true }
                .accessibilityIdentifier("home.search")
            if !query.isEmpty {
                Button { query = ""; search.clear() } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44) }
                    .buttonStyle(.plain).foregroundColor(Self.sub).accessibilityLabel("清除搜索文字")
            }
            Button("搜索") { performHomeSearch() }.font(.subheadline.bold()).frame(minHeight: 44)
        }.padding(.horizontal, 14).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 18).fill(Self.card))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Self.stroke, lineWidth: 1))
            .foregroundColor(AppPalette.text)
    }

    private func performHomeSearch() {
        hideKeyboard(); homePanelExpanded = true
        if !needAmapKey() { search.search(query) }
    }

    private func homeBottomPanel(maxHeight: CGFloat) -> some View {
        VStack(spacing: 10) {
            Button { hideKeyboard(); withAnimation(.easeInOut(duration: 0.2)) { homePanelExpanded.toggle() } } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(dest?.name ?? "去哪儿？").font(.headline).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: homePanelExpanded ? "chevron.down" : "chevron.up").frame(width: 32)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("home.panel.toggle")
                .accessibilityLabel(homePanelExpanded ? "收起地点与路线面板" : "展开地点与路线面板")
            Picker("出行方式", selection: Binding(get: { homeTravelMode }, set: { mode in
                guard !routeSwitchBlocked, mode != homeTravelMode else { return }
                homeTravelMode = mode; navi.clearPlan(); addingVia = false
                if let point = dest, !needAmapKey() { navi.plan(toLat: point.lat, lng: point.lng, name: point.name, mode: sdkTravelMode) }
            })) {
                Text("摩托车").tag(0); Text("汽车").tag(2)
            }.pickerStyle(.segmented).disabled(routeSwitchBlocked)
                .accessibilityIdentifier("home.travelMode")
            if !homePanelExpanded {
                if let place = dest {
                    Button("查看路线") {
                        guard !navigationBlockedByCruise() else { return }
                        homePanelExpanded = true
                        if !navi.routeReady, !needAmapKey() { navi.plan(toLat: place.lat, lng: place.lng, name: place.name, mode: sdkTravelMode) }
                    }.buttonStyle(AppSecondaryButtonStyle()).accessibilityIdentifier("home.plan")
                } else {
                    HStack(spacing: 8) {
                        Button("常用行程") { showJourneyList = true }.frame(maxWidth: .infinity).accessibilityIdentifier("journeys.open")
                        Button(navi.cruising ? "结束巡航" : "开始巡航", action: toggleCruise)
                            .frame(maxWidth: .infinity)
                            .disabled(!canToggleCruise)
                            .accessibilityIdentifier("cruise.toggle")
                        Menu {
                            Button { homePanelExpanded = true; pasteShare() } label: {
                                Label("导入高德路线", systemImage: "doc.on.clipboard")
                            }
                            Button { showRides = true } label: {
                                Label("骑行轨迹", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                            }
                        } label: {
                            Image(systemName: "ellipsis").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("更多骑行选项")
                    }.buttonStyle(AppSecondaryButtonStyle())
                }
                if let checkpoint = navi.pendingRecovery {
                    Button("继续上次路线 · \(checkpoint.destination.name)") { homePanelExpanded = true; restoreRoute(checkpoint) }
                        .font(.caption).frame(minHeight: 44)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        destCard
                        recoveryCard
                        favoritesCard
                        HStack(spacing: 10) {
                            Button("常用行程") { showJourneyList = true }.frame(maxWidth: .infinity).accessibilityIdentifier("journeys.open")
                            Button("骑行轨迹") { showRides = true }.frame(maxWidth: .infinity)
                        }.buttonStyle(AppSecondaryButtonStyle())
                        cruiseCard
                    }.padding(.bottom, 6)
                }.frame(maxHeight: max(180, maxHeight - 110))
            }
        }.padding(14).foregroundColor(AppPalette.text)
            .background(RoundedRectangle(cornerRadius: 8).fill(Self.card.opacity(0.98)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Self.stroke, lineWidth: 1))
    }

    private var activeNavigationBanner: some View {
        Group {
            if navi.navigating || independent.running {
                HStack {
                    VStack(alignment:.leading,spacing:3) {
                        Text("导航中").font(.caption).foregroundStyle(AppPalette.secondary)
                        Text(independent.running ? (independent.route?.request.end.name ?? "当前目的地") : (navi.journeyDestination?.name ?? "当前目的地"))
                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    Spacer()
                    if settings.voiceMuted {
                        Button { settings.voiceMuted = false } label: {
                            Image(systemName: "speaker.slash").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("恢复导航播报")
                        .accessibilityIdentifier("navigation.resumeVoice")
                    }
                    Button("回到导航") {
                        if independent.running { shareStatus = "请结束旧导航后重新规划路线"; page = 0; homePanelExpanded = true }
                        else { showNavi=true }
                    }.foregroundColor(AppPalette.text).accessibilityIdentifier("navigation.continue")
                }.padding(12).background(Self.card).foregroundColor(AppPalette.text)
            }
        }
    }

    private var recoveryCard: some View {
        Group {
            if let checkpoint = navi.pendingRecovery {
                VStack(alignment: .leading, spacing: 10) {
                    Text("继续上次路线").foregroundColor(AppPalette.text).bold()
                    Text(checkpoint.destination.name.isEmpty ? "上次选择的目的地" : checkpoint.destination.name)
                        .foregroundColor(AppPalette.accent)
                    Text("将从当前位置重新规划，确认路线后再开始导航。")
                        .font(.caption).foregroundColor(ContentView.sub)
                    if !navi.recoveryStatus.isEmpty {
                        Text(navi.recoveryStatus).font(.caption).foregroundColor(AppPalette.warning)
                    }
                    Button(navi.recoveryBusy ? "正在重新规划…" : "重新规划上次路线") {
                        restoreRoute(checkpoint)
                    }
                    .foregroundColor(AppPalette.text)
                    .disabled(navi.recoveryBusy || navi.calculating || navi.navigating || independent.running)
                    Button("放弃上次路线") { cancelPendingImport(); navi.discardPendingRecovery() }
                        .font(.caption).foregroundColor(ContentView.sub)
                }
            } else if !navi.recoveryStatus.isEmpty {
                Text(navi.recoveryStatus).font(.caption).foregroundColor(AppPalette.warning)
            }
        }
    }

    private func useSavedJourney(_ journey: SavedJourney) {
        guard !navigationBlockedByCruise() else { return }
        homePanelExpanded = true; page = 0
        guard journey.mode != .bicycle else {
            shareStatus = "暂不支持这条自行车行程，请选择摩托车或汽车重新规划"
            return
        }
        guard !needAmapKey() else { shareStatus = "请先填写地图 Key，尚未切换行程"; return }
        guard navi.planJourney(journey) else {
            let reason = navi.recoveryStatus.isEmpty ? "请等待有效定位后重试" : navi.recoveryStatus
            shareStatus = "尚未切换行程：\(reason)"
            return
        }
        // Publish the new selection only after the SDK owner accepted this intent.
        homeTravelMode = navi.travelMode == .motorcycle ? 0 : 2
        dest = SearchService.Place(name: journey.destination.name, address: "", lat: journey.destination.lat, lng: journey.destination.lng)
        query = journey.destination.name; addingVia = false; search.clear(); shareStatus = ""
    }

    private func restoreRoute(_ checkpoint: NavigationRecoveryCheckpoint) {
        guard !navigationBlockedByCruise() else { return }
        cancelPendingImport()
        guard !needAmapKey() else { return }
        if checkpoint.mode == .drive || (checkpoint.mode == .motorcycle && checkpoint.engine == .nativeSDK) {
            homePanelExpanded = true
            guard navi.restorePendingRecovery() else {
                shareStatus = navi.recoveryStatus.isEmpty ? "尚未恢复路线，请等待有效定位后重试" : navi.recoveryStatus
                return
            }
            homeTravelMode = navi.travelMode == .motorcycle ? 0 : 2
            let point = checkpoint.destination
            dest = SearchService.Place(name: point.name.isEmpty ? "恢复的目的地" : point.name,
                address: "", lat: point.lat, lng: point.lng)
            query = dest?.name ?? ""; addingVia = false; search.clear()
            shareStatus = "" // Existing route status displays planning, success or failure as it arrives.
        } else {
            homePanelExpanded = true
            shareStatus = "上次路线使用旧版导航，请重新选择目的地并规划"
        }
    }

    // MARK: 去哪儿
    private var destCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            // iOS v0.3 导入高德 App 分享的路线（比如高德里规划好的摩托车路线）
            if !addingVia {
            Button { pasteShare() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard")
                    Text(shareBusy ? "正在读取分享的路线…" : "粘贴高德分享的路线")
                }
                .font(.subheadline).foregroundColor(AppPalette.warning)
            }
            .disabled(shareBusy)
            Text("在高德里规划好路线 → 分享 → 选 MotoNav；或者复制链接后点上面这行").font(.caption2).foregroundColor(ContentView.sub)
            }
            if !shareStatus.isEmpty { Text(shareStatus).font(.footnote).foregroundColor(ContentView.sub) }
            if !search.status.isEmpty { Text(search.status).font(.footnote).foregroundColor(ContentView.sub) }
            ForEach(search.results.prefix(8)) { p in
                Button { choose(p) } label: {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).foregroundColor(AppPalette.text)
                            Text(p.address).font(.caption).foregroundColor(ContentView.sub).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if let d = distanceTo(p) { Text(d).font(.caption).foregroundColor(AppPalette.accent) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 44).padding(.vertical, 6)
                }
                Divider().background(ContentView.stroke)
            }
            // iOS v0.4 最近去过（还没选目的地、或者正在选途经点时显示）
            if search.results.isEmpty && (dest == nil || addingVia) && !history.places.isEmpty {
                Text(addingVia ? "从最近去过里选途经点" : "最近去过").font(.caption).foregroundColor(ContentView.sub).padding(.top, 4)
                ForEach(history.places.prefix(8)) { p in
                    Button { choose(p) } label: {
                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).foregroundColor(AppPalette.text)
                                if !p.address.isEmpty { Text(p.address).font(.caption).foregroundColor(ContentView.sub).lineLimit(1) }
                            }
                            Spacer(minLength: 4)
                            if let d = distanceTo(p) { Text(d).font(.caption).foregroundColor(AppPalette.accent) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: 44).padding(.vertical, 4)
                    }
                    Divider().background(ContentView.stroke)
                }
                Button("清除记录") { history.clear() }.font(.caption).foregroundColor(ContentView.sub)
            }
            if let d = dest {
                HStack {
                    Text("目的地：\(d.name)").font(.footnote).foregroundColor(AppPalette.text)
                    Button("收藏") { favorites.add(d) }.foregroundColor(AppPalette.accent)
                    Spacer()
                    if !navi.navigating && !navi.cruising {
                        Button("换目的地") {
                            cancelPendingImport()
                            dest = nil; query = ""; addingVia = false; shareStatus = ""
                            search.clear()
                            navi.clearPlan()
                        }
                        .font(.caption).foregroundColor(AppPalette.accent)
                    }
                }
                if homeTravelMode == 0 { motorcycleConfiguration }
                if let sr = navi.shareRoute {
                    Text("按高德分享的\(sr.kind)路线走（原路线 \(NaviBridge.distText(Int(sr.total)))）").font(.caption).foregroundColor(AppPalette.warning)
                    if !navi.shareMatch.isEmpty { Text(navi.shareMatch).font(.caption).foregroundColor(ContentView.sub) }
                }
                if navi.shareRoute == nil {
                    Text(navi.vias.isEmpty ? "途经：无" : "途经：" + navi.vias.map { $0.name }.joined(separator: " → "))
                        .font(.caption).foregroundColor(ContentView.sub).lineLimit(3)
                    Button("编辑途经点（添加／删除／排序）") {
                        viaEditTicket = navi.beginViaEditing(); showViaEditor = viaEditTicket != nil
                    }.font(.caption).foregroundColor(AppPalette.accent).disabled(navi.navigating || navi.cruising)
                }
                Toggle("不走高速", isOn: $settings.avoidHighway)
                    .foregroundColor(AppPalette.text).tint(AppPalette.control)
                    .disabled(navi.navigating || navi.cruising || navi.calculating)
                    .onChange(of: settings.avoidHighway) { _ in navi.replanForPreferenceChange() }
                if navi.calculating || navi.routeOptions.isEmpty {
                    Text(navi.calculating ? "正在规划路线…" : navi.info).font(.footnote).foregroundColor(ContentView.sub)
                }
                if navi.planFailed && !navi.calculating {   // iOS v0.6 规划失败 / 超时
                    Text(navi.info).font(.caption).foregroundColor(AppPalette.warning)
                    Button {
                        guard !navigationBlockedByCruise() else { return }
                        navi.replan()
                    } label: {
                        Label("重新规划", systemImage: "arrow.clockwise").font(.subheadline.bold()).foregroundColor(AppPalette.accent)
                    }
                }
                if !navi.routeOptions.isEmpty {
                    RouteMapView(routes: navi.routeOptions, selected: navi.selectedRouteID,
                                 ghost: navi.shareRoute?.pts.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) } ?? [],
                                 dest: navi.destCoord,
                                 vias: navi.vias.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) },
                                 night: settings.paletteNight)
                        .frame(height: 230)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    HStack(spacing: 8) {
                        ForEach(navi.routeOptions) { o in
                            RouteCard(option: o, selected: o.id == navi.selectedRouteID)
                                .onTapGesture {
                                    guard !navigationBlockedByCruise() else { return }
                                    navi.select(routeID: o.id)
                                }
                        }
                    }
                }
                if navi.routeReady, navi.shareRoute == nil, let destination = navi.journeyDestination {
                    SaveJourneyButton(mode: navi.travelMode, destination: destination,
                        vias: navi.vias.map { .init(name: $0.name, lat: $0.lat, lng: $0.lng) }, avoidHighway: settings.avoidHighway)
                        .foregroundColor(AppPalette.accent)
                }
                HStack(spacing: 12) {
                    PillButton(title: "开始导航", color: AppPalette.action,
                               enabled: navi.cruising || (navi.routeReady && !navi.editingVias)) {
                        startNavigation(emulate: false)
                    }.accessibilityIdentifier("navigation.start")
                    PillButton(title: "模拟", color: AppPalette.raised, secondary: true,
                               enabled: navi.cruising || (navi.routeReady && !navi.editingVias)) {
                        startNavigation(emulate: true)
                    }.accessibilityIdentifier("navigation.simulate")
                }
                if navi.cruising {
                    Text("巡航进行中，请先结束巡航，再开始导航")
                        .font(.caption).foregroundColor(AppPalette.warning)
                }
            }
        }
    }

    private func navigationBlockedByCruise() -> Bool {
        guard navi.cruising else { return false }
        hideKeyboard()
        showCruiseNavigationAlert = true
        return true
    }

    private func startNavigation(emulate: Bool) {
        guard !navigationBlockedByCruise() else { return }
        navi.start(emulate: emulate)
        showNavi = navi.navigating
    }

    /// 离现在位置的直线距离（搜索结果、最近去过右边显示）
    private func distanceTo(_ p: SearchService.Place) -> String? {
        guard let me = navi.myPosition() else { return nil }
        let d = Int(NaviBridge.distM(me.lat, me.lng, p.lat, p.lng))
        return d >= 1000 ? String(format: "%.1f 公里", Double(d) / 1000) : "\(d) 米"
    }

    /// 剩余秒数 → 到达时间“18:52”
    static func etaText(_ remainS: Int) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return f.string(from: Date().addingTimeInterval(TimeInterval(remainS)))
    }

    /// 点了搜索结果或最近去过：选目的地，或者（正在选途经点时）加一个途经点
    private func choose(_ p: SearchService.Place) {
        guard !navigationBlockedByCruise() else { return }
        guard !navi.navigating else {shareStatus="导航仍在运行；如需更换目的地，请先结束导航";return}
        guard !WebMotorSession.shared.running else { shareStatus = "请先结束网页导航"; return }
        cancelPendingImport()
        search.clear()
        hideKeyboard()
        if addingVia {
            addingVia = false
            query = dest?.name ?? ""
            navi.addVia(name: p.name, lat: p.lat, lng: p.lng)
            return
        }
        dest = p
        query = p.name                                  // 只改文字，不会再触发搜索
        homePanelExpanded = true
        shareStatus = ""
        History.shared.add(p)
        if needAmapKey() { return }
        navi.plan(toLat: p.lat, lng: p.lng, name: p.name, mode: sdkTravelMode)
    }

    /// 读剪贴板里的高德分享链接，还原路线后按它规划
    private func pasteShare() {
        guard !navigationBlockedByCruise() else { return }
        guard let t = UIPasteboard.general.string, AmapShare.findUrl(t) != nil else {
            cancelPendingImport()
            shareStatus = "剪贴板里没有高德的分享链接：先在高德里打开路线 → 分享 → 复制链接"
            return
        }
        importShare(t)
    }

    /// 导入高德分享的路线（剪贴板粘贴，或者从高德“分享到 MotoNav”过来）
    private func importShare(_ t: String) {
        guard !navigationBlockedByCruise() else { return }
        guard !routeSwitchBlocked else { shareStatus = "请先完成或取消途经点编辑，并等待当前导航、巡航或规划结束"; return }
        page = 0
        cancelPendingImport()
        guard AmapShare.findUrl(t) != nil else { shareStatus = "分享的内容里没有高德链接"; return }
        addingVia = false
        hideKeyboard()
        shareBusy = true
        let intent = shareIntent
        shareStatus = "正在读取高德分享的路线…"
        DispatchQueue.global(qos: .userInitiated).async {
            let res = Result { try AmapShare.load(t) }
            DispatchQueue.main.async {
                guard intent == shareIntent else { return }
                shareBusy = false
                guard !routeSwitchBlocked else { shareStatus = "当前会话已变化，请结束导航或巡航后重新导入"; return }
                switch res {
                case .success(let r):
                    guard !needAmapKey() else { shareStatus = "路线已读取；填写地图 Key 后请重新导入"; return }
                    guard r.kind != "自行车" else { shareStatus = "暂不支持自行车分享路线，请选择摩托车或汽车重新规划"; return }
                    shareStatus = "已读取：\(r.kind)路线 \(NaviBridge.distText(r.distance > 0 ? r.distance : Int(r.total)))" +
                        (r.timeS > 0 ? "，约 \(NaviBridge.durText(r.timeS))" : "") +
                        (r.restored ? "" : "（高德没能原样还原，可能和分享的稍有不同）")
                    let name = r.endName.isEmpty ? "分享的目的地" : r.endName
                    dest = SearchService.Place(name: name, address: "高德分享的\(r.kind)路线", lat: r.endLat, lng: r.endLng)
                    History.shared.add(SearchService.Place(name: name, address: "", lat: r.endLat, lng: r.endLng))
                    query = name
                    search.clear()
                    homeTravelMode = r.kind == "摩托车" ? 0 : 2; homePanelExpanded = true
                    navi.plan(toLat: r.endLat, lng: r.endLng, share: r, name: name, mode: sdkTravelMode)
                case .failure(let e):
                    shareStatus = "读取失败：\(e.localizedDescription)"
                }
            }
        }
    }

    private func cancelPendingImport() {
        shareIntent = UUID()
        shareBusy = false
        navi.cancelRecoveryAttempt()
    }

    private var routeSwitchBlocked: Bool {
        navi.navigating || navi.cruising || navi.calculating || navi.recoveryBusy || navi.editingVias || independent.running || RoutePlanningGeneration.shared.isBusy
    }

    private var sdkTravelMode: JourneyMode { homeTravelMode == 0 ? .motorcycle : .drive }

    private var motorcycleConfiguration: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("摩托车信息").font(.subheadline.bold()).foregroundColor(AppPalette.text)
            TextField("车牌号", text: $settings.motorcyclePlate)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("sdk.motorcycle.plate")
            TextField("真实排量（cc）", text: Binding(get: { settings.motorcycleCC > 0 ? String(settings.motorcycleCC) : "" },
                set: { value in if value.isEmpty { settings.motorcycleCC = 0 } else if let cc = Int(value), (1...10000).contains(cc) { settings.motorcycleCC = cc } }))
                .keyboardType(.numberPad).textFieldStyle(.roundedBorder).accessibilityIdentifier("sdk.motorcycle.cc")
            Text("保存在本机，仅提交给高德算路。摩托车算路需为此 Key 单独开通权限；失败时会显示错误，不切换到网页或驾车。")
                .font(.caption).foregroundColor(ContentView.sub)
            Button("按车辆信息重新规划") {
                guard !navigationBlockedByCruise() else { return }
                hideKeyboard()
                if !routeSwitchBlocked, !needAmapKey(), !navi.applyVehicleAndReplan() {
                    shareStatus = "请先选择目的地并规划摩托车路线"
                }
            }.buttonStyle(AppSecondaryButtonStyle()).disabled(routeSwitchBlocked && !navi.cruising)
        }.disabled(navi.navigating)
    }

    // MARK: 巡航
    private var canToggleCruise: Bool {
        navi.cruising || (!navi.navigating && !navi.calculating && !navi.editingVias &&
            !RoutePlanningGeneration.shared.isBusy && !independent.running)
    }

    private func toggleCruise() {
        cruiseNote = ""
        if navi.cruising { navi.stopCruise() }
        else if !needAmapKey(), let error = navi.startCruise() { cruiseNote = error; homePanelExpanded = true }
    }

    private var cruiseCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("巡航模式").foregroundColor(AppPalette.text).bold()
                Spacer()
                if navi.cruising { Text("进行中 · \(navi.uiSpeed) km/h").font(.caption).foregroundColor(AppPalette.accent) }
            }
            if navi.cruising { Text(navi.info).font(.footnote).foregroundColor(ContentView.sub) }
            PillButton(title: navi.cruising ? "结束巡航" : "开始巡航", color: navi.cruising ? AppPalette.raised : AppPalette.action, secondary: navi.cruising,
                       enabled: canToggleCruise, action: toggleCruise)
                .accessibilityIdentifier("cruise.toggle")
            if !cruiseNote.isEmpty { Text(cruiseNote).font(.caption).foregroundColor(AppPalette.warning) }
        }
    }

    private var favoritesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("常用目的地").foregroundColor(AppPalette.text).bold()
            if favorites.places.isEmpty { Text("选择目的地后点收藏").foregroundColor(Self.sub) }
            ForEach(favorites.places) { place in
                HStack {
                    Button(place.name) { choose(place.searchPlace) }.foregroundColor(AppPalette.accent)
                    Spacer()
                    Button("移除") { favorites.remove(place) }.foregroundColor(Self.sub)
                }
            }
        }
    }
    /// 没填高德 key：弹出填写页，返回 true（调用的地方就不往下做了）
    private func needAmapKey() -> Bool {
        if settings.amapKeyInUse.isEmpty { hideKeyboard(); showKeys = true; return true }
        return false
    }

    // MARK: 调试信息
    private var debugCard: some View {
        CardView {
            Button(showDebug ? "收起调试信息" : "调试信息") { showDebug.toggle() }.foregroundColor(AppPalette.accent)
            if showDebug {
                Text("""
                圆屏：\(ble.status)
                已发送 \(ble.sentCount) 条，最近：\(ble.lastSent)
                \(ble.screenStats)
                导航：\(navi.info)
                路名：\(navi.uiRoad)
                \(navi.laneRaw)
                电子眼：\(navi.camRaw)
                巡航：\(navi.cruiseRaw)
                \(navi.extraInfo)
                小地图：\(map.infoText)
                地图数据累计发送 \(ble.bulkKB) KB
                天气：\(weather.info)
                """)
                .font(.caption.monospaced())
                .foregroundColor(ContentView.sub)
                .textSelection(.enabled)
            }
        }
    }
}

private struct AppVoiceSettingsView: View {
    @ObservedObject private var settings = Settings.shared
    @AppStorage("voice_rate") private var voiceRate = Double(AVSpeechUtteranceDefaultSpeechRate)
    @AppStorage("voice_pitch") private var voicePitch = 1.0
    @AppStorage("voice_id") private var voiceID = ""
    private static let chineseVoices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("zh") }

    var body: some View {
        Form {
            Section("播报") {
                Toggle("导航静音", isOn: $settings.voiceMuted)
                AudioControlsView()
                Toggle("播报时压低音乐", isOn: $settings.duck)
            }
            Section("音色") {
                Picker("声音", selection: $voiceID) {
                    Text("自动优选中文").tag("")
                    ForEach(Self.chineseVoices, id: \.identifier) { voice in
                        Text(voice.name).tag(voice.identifier)
                    }
                }
                VStack(alignment: .leading) {
                    Text("语速")
                    Slider(value: $voiceRate, in: 0.3...0.6)
                        .tint(AppPalette.accent).accessibilityLabel("语速")
                }
                VStack(alignment: .leading) {
                    Text("音调")
                    Slider(value: $voicePitch, in: 0.7...1.4)
                        .tint(AppPalette.accent).accessibilityLabel("音调")
                }
                Button { Speech.shared.test() } label: {
                    Label("试听播报", systemImage: "play.circle")
                }
            }
        }
        .navigationTitle("导航语音").navigationBarTitleDisplayMode(.inline)
        .tint(AppPalette.control).appListSurface()
        .accessibilityIdentifier("settings.voice.workspace")
    }
}

private struct AppAppearanceSettingsView: View {
    @AppStorage("phone_appearance") private var phoneAppearance = 0

    var body: some View {
        Form {
            Picker("手机外观", selection: $phoneAppearance) {
                Text("跟随系统").tag(0)
                Text("浅色").tag(1)
                Text("深色").tag(2)
            }
            .pickerStyle(.inline)
            .accessibilityIdentifier("device.appearance")
        }
        .navigationTitle("外观").navigationBarTitleDisplayMode(.inline)
        .appListSurface()
    }
}

// MARK: - 小组件

struct CurrentMapStatusView: View {
    let title: String
    let refreshIdentifier: String
    @ObservedObject private var map = MapFeeder.shared
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).monospacedDigit()
                    .accessibilityIdentifier(refreshIdentifier + ".title")
                Text(map.readiness.title).font(.caption.weight(.semibold)).foregroundColor(statusColor)
                    .accessibilityIdentifier(refreshIdentifier + ".status")
                Text(map.readiness.detail).font(.caption2).foregroundColor(AppPalette.secondary)
                    .accessibilityIdentifier(refreshIdentifier + ".detail")
                if !map.currentMapMessage.isEmpty {
                    Text(map.currentMapMessage).font(.caption2).foregroundColor(AppPalette.secondary)
                        .accessibilityIdentifier(refreshIdentifier + ".message")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button(action: map.refreshCurrentMap) {
                Label("刷新路网", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundColor(refreshEnabled ? AppPalette.accent : AppPalette.secondary)
            .background(RoundedRectangle(cornerRadius: 8).fill(AppPalette.raised))
            .disabled(!refreshEnabled)
            .accessibilityLabel("刷新路网")
            .accessibilityHint("重新获取并发送当前位置的路网")
            .accessibilityIdentifier(refreshIdentifier)
            .help("刷新路网")
        }
        .foregroundColor(AppPalette.text)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var refreshEnabled: Bool { settings.mapOn && MapStylePolicy.usesBasemap(settings.theme) }
    private var statusColor: Color {
        switch map.readiness.severity {
        case .good: return AppPalette.success
        case .attention: return AppPalette.warning
        case .progress: return AppPalette.accent
        case .neutral: return AppPalette.secondary
        }
    }
}

struct CardView<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18).fill(ContentView.card))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(ContentView.stroke, lineWidth: 1))
            .foregroundColor(AppPalette.text)
    }
}

/// 一条路线的对比卡片：标签、时间、距离 · 红绿灯 · 收费
struct RouteCard: View {
    let option: NaviBridge.RouteOption
    let selected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(option.label).font(.caption).foregroundColor(selected ? AppPalette.text : ContentView.sub).lineLimit(1)
            Text(NaviBridge.durText(option.timeS)).font(.headline).foregroundColor(AppPalette.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(NaviBridge.distText(option.length) + (option.lights > 0 ? " · \(option.lights)灯" : "") + (option.toll > 0 ? " · ¥\(option.toll)" : ""))
                .font(.caption2).foregroundColor(ContentView.sub).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(selected ? AppPalette.raised : AppPalette.background))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? AppPalette.accent : AppPalette.border, lineWidth: selected ? 1.5 : 1))
        .contentShape(Rectangle())
    }
}

struct PillButton: View {
    let title: String
    let color: Color
    var secondary = false
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.headline)
                .foregroundColor(enabled ? (secondary ? AppPalette.text : AppPalette.actionText) : AppPalette.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 13)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 14).fill(enabled ? color : AppPalette.raised))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(secondary || !enabled ? AppPalette.border : .clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

extension View {
    func cruiseNavigationAlert(isPresented: Binding<Bool>) -> some View {
        alert("请先关闭巡航", isPresented: isPresented) {
            Button("继续巡航", role: .cancel) {}
            Button("结束巡航") { NaviBridge.shared.stopCruise() }
        } message: {
            Text("巡航中无法规划路线或开始导航。请先结束巡航，再使用导航。")
        }
    }
}

/// 收起键盘
func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

import SwiftUI
import CoreLocation
import AVFoundation
import UniformTypeIdentifiers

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
    @State private var homeMapOblique = false
    @State private var pickedPlace: SearchService.Place?
    @State private var routePreferencesExpanded = false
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
    @State private var shareBusy = false
    @State private var shareIntent = UUID()
    @State private var shareStatus = ""
    @State private var cruiseNote = ""
    @State private var showCruiseNavigationAlert = false
    @State private var addingVia = false               // 正在搜途经点

    #if !MOTONAV_SCREENSHOTS
    @State private var showGPXImporter = false
    @State private var gpxCandidate: GPXRouteImport.Track?
    @State private var showIndependentNavigation = false
    @State private var openGPXAfterReview = false
    #endif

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
                    .tabItem { Label("导航", systemImage: "location.north.line") }
                    .tag(0)
                AppNavigationContainer {
                    DeviceDashboardView(ble: ble)
                }
                .tabItem { Label("圆屏", systemImage: "circle.circle") }
                .tag(3)
                AppNavigationContainer {
                    settingsHome
                }
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(4)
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
        #if !MOTONAV_SCREENSHOTS
        .fileImporter(isPresented: $showGPXImporter,
                      allowedContentTypes: [UTType(importedAs: "com.topografix.gpx", conformingTo: .xml)],
                      onCompletion: loadGPX)
        .sheet(item: $gpxCandidate, onDismiss: openGPXNavigation) { track in
            GPXRouteReview(track: track) { startGPX(track) }
        }
        .fullScreenCover(isPresented: $showIndependentNavigation) { IndependentNavigationView() }
        #endif
        .sheet(isPresented: $showKeys) { KeySetupView() }
        .cruiseNavigationAlert(isPresented: $showCruiseNavigationAlert)
        .onAppear { homeLocation.start() }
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
            Section {
                AppPageHeader(title: "MotoNav", subtitle: "地图、声音与骑行偏好", systemImage: "location.north.circle")
            }
            Section("骑行") {
                NavigationLink {
                    AppVoiceSettingsView()
                } label: {
                    AppSettingsLabel(title: "导航语音", systemImage: "speaker.wave.2.fill", tint: .orange)
                }
                .accessibilityIdentifier("settings.voice")
                NavigationLink {
                    MotorcycleRestrictionsView()
                } label: {
                    AppSettingsLabel(title: "摩托车禁行提醒", systemImage: "exclamationmark.triangle.fill", tint: AppPalette.warning)
                }
                .accessibilityIdentifier("settings.motorcycleRestrictions")
                NavigationLink {
                    Form {
                        DepartureReadinessView { showKeys = true }
                        MapCacheManagementView()
                    }
                        .navigationTitle("离线地图").navigationBarTitleDisplayMode(.inline)
                        .appListSurface().appScreen()
                } label: {
                    AppSettingsLabel(title: "离线地图", systemImage: "arrow.down.circle.fill", tint: AppPalette.success)
                }
                .accessibilityIdentifier("settings.offline")
                NavigationLink {
                    KeySetupView(embedded: true)
                } label: {
                    HStack {
                        AppSettingsLabel(title: "地图与天气", systemImage: "map.fill")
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
                    AppSettingsLabel(title: "外观", systemImage: "circle.lefthalf.filled", tint: .gray)
                }
                .accessibilityIdentifier("settings.appearance")
                NavigationLink {
                    Form {
                        PerformanceRecordingView()
                        Section("连接与导航") { debugCard }
                    }
                    .navigationTitle("诊断与性能").navigationBarTitleDisplayMode(.inline)
                    .appListSurface().appScreen()
                } label: {
                    AppSettingsLabel(title: "诊断与性能", systemImage: "waveform.path.ecg", tint: .gray)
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
                HomeMapView(destination: pickedPlace ?? dest, centerRequest: homeCenterRequest,
                    active: page == 0 && !showNavi, oblique: homeMapOblique,
                    routes: pickedPlace == nil ? navi.routeOptions : [],
                    sharedRoute: pickedPlace == nil ? navi.shareRoute : nil,
                    selectedRoute: navi.selectedRouteID,
                    viaPoints: pickedPlace == nil ? navi.vias.map { .init(name: $0.name, lat: $0.lat, lng: $0.lng) } : [],
                    bottomInset: homePanelExpanded ? geometry.size.height * 0.53 : 240,
                    selectRoute: { id in
                        guard !navigationBlockedByCruise(), !routeSwitchBlocked else { return }
                        navi.select(routeID: id)
                    }) { place in pickOnMap(place) }
                    .ignoresSafeArea(edges: .top)
                VStack(spacing: 12) {
                    homeSearchBar
                    HStack(alignment: .top) {
                        Button { page = 3 } label: {
                            Label(ble.isReady ? "圆屏已连接" : "连接圆屏", systemImage: ble.isReady ? "link" : "antenna.radiowaves.left.and.right")
                                .font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 44)
                                .foregroundStyle(ble.isReady ? AppPalette.success : AppPalette.accent)
                        }.buttonStyle(.plain)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                            .accessibilityIdentifier("home.device")
                        Spacer()
                        VStack(spacing: 8) {
                            Button { homeLocation.start(); homeCenterRequest = UUID() } label: {
                                Image(systemName: "location.fill")
                            }.accessibilityLabel("回到当前位置").accessibilityIdentifier("home.locate")
                            Button { homeMapOblique.toggle() } label: {
                                Image(systemName: homeMapOblique ? "square.3.layers.3d" : "square.2.layers.3d")
                            }
                            .accessibilityLabel(homeMapOblique ? "切换二维地图" : "切换三维地图")
                            .accessibilityValue(homeMapOblique ? "三维" : "二维")
                            .accessibilityIdentifier("home.perspective")
                        }.buttonStyle(AppMapToolStyle())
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
            Button { performHomeSearch() } label: {
                Image(systemName: "magnifyingglass.circle.fill").font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel("搜索").accessibilityIdentifier("home.search.submit")
        }.padding(.horizontal, 14).padding(.vertical, 3)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
            .foregroundColor(AppPalette.text)
    }

    private func performHomeSearch() {
        hideKeyboard(); homePanelExpanded = true; pickedPlace = nil
        if !needAmapKey() { search.search(query) }
    }

    private func homeBottomPanel(maxHeight: CGFloat) -> some View {
        VStack(spacing: 10) {
            Capsule().fill(AppPalette.secondary.opacity(0.3)).frame(width: 36, height: 4)
                .frame(maxWidth: .infinity, minHeight: 12).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                    withAnimation(.easeInOut(duration: 0.2)) { homePanelExpanded = value.translation.height < 0 }
                })
                .accessibilityHidden(true)
            Button { hideKeyboard(); withAnimation(.easeInOut(duration: 0.2)) { homePanelExpanded.toggle() } } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pickedPlace?.name ?? dest?.name ?? "你想去哪儿").font(.title3.bold()).lineLimit(2)
                    }
                    Spacer()
                    Image(systemName: homePanelExpanded ? "chevron.down" : "chevron.up").frame(width: 32)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("home.panel.toggle")
                .accessibilityLabel(homePanelExpanded ? "收起地点与路线面板" : "展开地点与路线面板")
            if let point = pickedPlace {
                VStack(alignment: .leading, spacing: 12) {
                    Text(point.address).font(.subheadline).foregroundStyle(AppPalette.secondary)
                    HStack(spacing: 12) {
                        Button { pickedPlace = nil } label: {
                            Image(systemName: "xmark").frame(width: 48, height: 48)
                        }.buttonStyle(.plain).background(AppPalette.raised, in: RoundedRectangle(cornerRadius: 8))
                            .accessibilityLabel("取消地图选点").accessibilityIdentifier("home.map.cancel")
                        PillButton(title: addingVia ? "加入途经点" : "到这里去", color: AppPalette.action) { choose(point) }
                            .accessibilityIdentifier("home.map.confirm")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
            Picker("出行方式", selection: Binding(get: { homeTravelMode }, set: { mode in
                guard !routeSwitchBlocked, mode != homeTravelMode else { return }
                cancelPendingImport()
                homeTravelMode = mode; navi.clearPlan(); addingVia = false
                if let point = dest, !needAmapKey() { navi.plan(toLat: point.lat, lng: point.lng, name: point.name, mode: sdkTravelMode) }
            })) {
                Text("摩托车").tag(0); Text("汽车").tag(2)
            }.pickerStyle(.segmented).disabled(routeSwitchBlocked)
                .accessibilityIdentifier("home.travelMode")
            if !homePanelExpanded {
                if dest != nil {
                    routeChoices
                    navigationActions
                    if navi.planFailed && !navi.calculating {
                        Button("重新规划") {
                            guard !navigationBlockedByCruise() else { return }
                            navi.replan()
                        }.accessibilityIdentifier("home.plan")
                        #if !MOTONAV_SCREENSHOTS
                        if homeTravelMode == 0 { gpxImportAction }
                        #endif
                    }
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
                            #if !MOTONAV_SCREENSHOTS
                            gpxImportAction
                            #endif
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
                        if dest == nil { favoritesCard }
                        HStack(spacing: 10) {
                            Button("常用行程") { showJourneyList = true }.frame(maxWidth: .infinity).accessibilityIdentifier("journeys.open")
                            Button("骑行轨迹") { showRides = true }.frame(maxWidth: .infinity)
                        }.buttonStyle(AppSecondaryButtonStyle())
                        cruiseCard
                    }.padding(.bottom, 6)
                }.frame(maxHeight: max(180, maxHeight - 110))
            }
            }
        }.padding(.horizontal, 16).padding(.bottom, 16).foregroundColor(AppPalette.text)
            .background(Self.card, in: RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.1), radius: 12, y: -3)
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
                        if independent.running {
                            #if !MOTONAV_SCREENSHOTS
                            showIndependentNavigation = true
                            #else
                            page = 0
                            #endif
                        }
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
            #if !MOTONAV_SCREENSHOTS
            gpxImportAction.font(.subheadline).foregroundStyle(AppPalette.accent)
            #endif
            if homeTravelMode == 0 {
                Text("高德摩托车算路为收费接口，需通过工单开通权限。未开通时，可在高德地图规划摩托车路线后复制分享链接回此处导入。GPX 仅跟随轨迹，偏航不会自动重算。")
                    .font(.caption).foregroundColor(ContentView.sub)
            }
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
                    Label(d.name, systemImage: "mappin.circle.fill").font(.subheadline.weight(.semibold))
                    Spacer()
                    Button { favorites.add(d) } label: {
                        Image(systemName: "star").frame(width: 44, height: 44)
                    }.accessibilityLabel("收藏目的地")
                    if !navi.navigating && !navi.cruising {
                        Button {
                            cancelPendingImport()
                            dest = nil; query = ""; addingVia = false; shareStatus = ""
                            search.clear()
                            navi.clearPlan()
                        } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }.foregroundColor(AppPalette.secondary).accessibilityLabel("更换目的地")
                    }
                }
                if !d.address.isEmpty {
                    Text(d.address).font(.caption).foregroundStyle(AppPalette.secondary)
                }
                if let sr = navi.shareRoute {
                    Text("按高德分享的\(sr.kind)路线走（原路线 \(NaviBridge.distText(Int(sr.total)))）").font(.caption).foregroundColor(AppPalette.warning)
                    if !navi.shareMatch.isEmpty { Text(navi.shareMatch).font(.caption).foregroundColor(ContentView.sub) }
                }
                if navi.shareRoute == nil {
                    Button {
                        viaEditTicket = navi.beginViaEditing(); showViaEditor = viaEditTicket != nil
                    } label: {
                        HStack {
                            Label(navi.vias.isEmpty ? "添加途经点" : "\(navi.vias.count) 个途经点", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }.frame(minHeight: 44)
                    }.font(.subheadline).foregroundColor(AppPalette.accent).disabled(navi.navigating || navi.cruising)
                }
                DisclosureGroup(isExpanded: $routePreferencesExpanded) {
                    VStack(alignment: .leading, spacing: 14) {
                        Toggle("不走高速", isOn: $settings.avoidHighway)
                            .foregroundColor(AppPalette.text).tint(AppPalette.control)
                            .disabled(navi.navigating || navi.cruising || navi.calculating)
                            .onChange(of: settings.avoidHighway) { _ in navi.replanForPreferenceChange() }
                        if homeTravelMode == 0 { motorcycleConfiguration }
                    }.padding(.vertical, 10)
                } label: {
                    Label("路线与车辆偏好", systemImage: "slider.horizontal.3").font(.subheadline)
                        .accessibilityIdentifier("home.route.preferences")
                }
                if navi.planFailed && !navi.calculating {   // iOS v0.6 规划失败 / 超时
                    Button {
                        guard !navigationBlockedByCruise() else { return }
                        navi.replan()
                    } label: {
                        Label("重新规划", systemImage: "arrow.clockwise").font(.subheadline.bold()).foregroundColor(AppPalette.accent)
                    }
                }
                routeChoices
                navigationActions
                if navi.routeReady, navi.shareRoute == nil, let destination = navi.journeyDestination {
                    SaveJourneyButton(mode: navi.travelMode, destination: destination,
                        vias: navi.vias.map { .init(name: $0.name, lat: $0.lat, lng: $0.lng) }, avoidHighway: settings.avoidHighway)
                        .foregroundColor(AppPalette.accent)
                }
                if navi.cruising {
                    Text("巡航进行中，请先结束巡航，再开始导航")
                        .font(.caption).foregroundColor(AppPalette.warning)
                }
            }
        }
    }

    private var routeChoices: some View {
        Group {
            if navi.calculating {
                HStack(spacing: 10) { ProgressView(); Text("正在规划路线").font(.subheadline) }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
            } else if !navi.routeOptions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(navi.routeOptions) { option in
                            Button {
                                guard !navigationBlockedByCruise(), !routeSwitchBlocked else { return }
                                navi.select(routeID: option.id)
                            } label: {
                                RouteCard(option: option, selected: option.id == navi.selectedRouteID).frame(width: 154)
                            }.buttonStyle(.plain)
                                .accessibilityIdentifier("home.route.\(option.id)")
                                .accessibilityAddTraits(option.id == navi.selectedRouteID ? .isSelected : [])
                        }
                    }.padding(.vertical, 2)
                }
            } else if navi.planFailed {
                Label(navi.info, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(AppPalette.warning)
            }
        }
    }

    private var navigationActions: some View {
        HStack(spacing: 10) {
            PillButton(title: "模拟", color: AppPalette.raised, secondary: true,
                       enabled: navi.cruising || (navi.routeReady && !navi.editingVias)) {
                startNavigation(emulate: true)
            }.frame(maxWidth: 90).accessibilityIdentifier("navigation.simulate")
            PillButton(title: "开始导航", color: AppPalette.action,
                       enabled: navi.cruising || (navi.routeReady && !navi.editingVias)) {
                startNavigation(emulate: false)
            }.accessibilityIdentifier("navigation.start")
        }
    }

    private func pickOnMap(_ point: SearchService.Place) {
        guard !navigationBlockedByCruise(), !routeSwitchBlocked else { return }
        hideKeyboard()
        search.clear()
        pickedPlace = point
        homePanelExpanded = false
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
        pickedPlace = nil
        if addingVia {
            addingVia = false
            query = dest?.name ?? ""
            navi.addVia(name: p.name, lat: p.lat, lng: p.lng)
            return
        }
        dest = p
        query = p.name                                  // 只改文字，不会再触发搜索
        homePanelExpanded = false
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
                    pickedPlace = nil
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

    #if !MOTONAV_SCREENSHOTS
    private var gpxImportAction: some View {
        Button(action: openGPXImporter) {
            Label("导入 GPX 轨迹", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
        }
        .disabled(shareBusy || routeSwitchBlocked)
        .accessibilityIdentifier("home.gpx.import")
    }

    private func openGPXImporter() {
        guard !routeSwitchBlocked else { return }
        page = 0
        homePanelExpanded = true
        hideKeyboard()
        shareStatus = ""
        showGPXImporter = true
    }

    private func loadGPX(_ file: Result<URL, Error>) {
        guard !routeSwitchBlocked else { return }
        switch file {
        case .success(let url):
            cancelPendingImport()
            shareBusy = true; shareStatus = "正在检查 GPX 轨迹…"
            let intent = shareIntent
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try GPXRouteImport.readFile(url) }
                DispatchQueue.main.async {
                    guard intent == shareIntent else { return }
                    shareBusy = false
                    guard !routeSwitchBlocked else { shareStatus = "请结束当前行程后重新导入。"; return }
                    switch result {
                    case .success(let track): shareStatus = ""; gpxCandidate = track
                    case .failure(let error): shareStatus = error.localizedDescription
                    }
                }
            }
        case .failure(let error):
            guard (error as NSError).code != NSUserCancelledError else { return }
            shareStatus = GPXRouteImport.Failure.unreadable.localizedDescription
        }
    }

    private func startGPX(_ track: GPXRouteImport.Track) -> Bool {
        guard gpxCandidate?.id == track.id, !routeSwitchBlocked,
              homeLocation.authorization != .denied, homeLocation.authorization != .restricted,
              independent.startFollowingGPX(track) else { return false }
        homeLocation.start()
        pickedPlace = nil; dest = nil; query = ""; homePanelExpanded = false
        search.clear()
        openGPXAfterReview = true
        gpxCandidate = nil
        return true
    }

    private func openGPXNavigation() {
        guard openGPXAfterReview else { return }
        openGPXAfterReview = false
        showIndependentNavigation = independent.running || independent.arrived
    }
    #endif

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
            Text("车牌与排量仅用于高德摩托车算路。")
                .font(.caption).foregroundColor(ContentView.sub)
            if let laneStatus = navi.motorcycleLaneNavigationStatus {
                Text(laneStatus)
                    .font(.caption).foregroundColor(ContentView.sub)
                    .accessibilityIdentifier("sdk.motorcycle.lane-status")
            }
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
        VStack(alignment: .leading, spacing: 10) {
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
            Section {
                AppPageHeader(title: "导航语音", subtitle: settings.voiceMuted ? "当前播报已静音" : "播报已开启", systemImage: "speaker.wave.2.fill")
            }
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
            Section {
                AppPageHeader(title: "外观", subtitle: "导航与设置使用同一套配色", systemImage: "circle.lefthalf.filled")
            }
            Section("手机外观") {
                ForEach(0..<3) { appearance in
                    Button { phoneAppearance = appearance } label: {
                        HStack {
                            Label(["跟随系统", "浅色", "深色"][appearance],
                                  systemImage: ["circle.lefthalf.filled", "sun.max", "moon"][appearance])
                                .foregroundStyle(AppPalette.text)
                            Spacer()
                            if phoneAppearance == appearance { Image(systemName: "checkmark").font(.body.bold()) }
                        }.frame(minHeight: 36)
                    }.accessibilityAddTraits(phoneAppearance == appearance ? .isSelected : [])
                        .accessibilityIdentifier(appearance == 0 ? "device.appearance" : "device.appearance.\(appearance)")
                }
            }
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
            .background(RoundedRectangle(cornerRadius: 8).fill(ContentView.card))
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
        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? AppPalette.accent.opacity(0.08) : AppPalette.background))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? AppPalette.accent : .clear, lineWidth: 1.5))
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
                .background(RoundedRectangle(cornerRadius: 8).fill(enabled ? color : AppPalette.raised))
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

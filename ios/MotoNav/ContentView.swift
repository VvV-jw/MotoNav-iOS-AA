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
    private let search = SearchService.shared
    @ObservedObject var settings = Settings.shared
    @ObservedObject var weather = Weather.shared
    @ObservedObject var map = MapFeeder.shared
    private let favorites = Favorites.shared
    @State private var page = 0
    @State private var homeTravelMode = 2 // 0 motorcycle SDK, 2 driving SDK; the selected mode is explicit.
    @State private var homePanelExpanded = false
    @State private var homeCenterRequest = UUID()
    @State private var homeMapOblique = false
    @State private var pickedPlace: SearchService.Place?
    @State private var routePreferencesExpanded = false
    @State private var showSearch = false
    @State private var searchSeed = ""
    @State private var searchNearby: SearchService.Place?
    @State private var homeOverviewRequest = UUID()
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
    init(previewPage: Int = 0, previewDestination: SearchService.Place? = nil, previewTravelMode: Int = 0,
         previewExpanded: Bool = false, previewPlace: SearchService.Place? = nil) {
        _page = State(initialValue: previewPage == 1 ? 3 : previewPage == 2 ? 4 : min(4, max(0, previewPage)))
        _previewVoice = State(initialValue: previewPage == 2)
        _dest = State(initialValue: previewDestination)
        _query = State(initialValue: previewDestination?.name ?? "")
        _homePanelExpanded = State(initialValue: previewDestination != nil || previewExpanded)
        _homeTravelMode = State(initialValue: previewTravelMode)
        _pickedPlace = State(initialValue: previewPlace)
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
        .fullScreenCover(isPresented: $showSearch) {
            HomeSearchWorkspace(initialQuery: searchSeed, nearby: searchNearby,
                routeEnabled: !routeSwitchBlocked,
                onSelect: { point in previewPlace(point) },
                onRoute: { point in choose(point) })
        }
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
                    active: page == 0 && !showNavi && !showSearch, oblique: homeMapOblique,
                    routes: pickedPlace == nil ? navi.routeOptions : [],
                    sharedRoute: pickedPlace == nil ? navi.shareRoute : nil,
                    selectedRoute: navi.selectedRouteID,
                    viaPoints: pickedPlace == nil ? navi.vias.map { .init(name: $0.name, lat: $0.lat, lng: $0.lng) } : [],
                    topInset: dest != nil && pickedPlace == nil ? 210 : 190,
                    bottomInset: mapPanelHeight(in: geometry.size.height),
                    overviewRequest: homeOverviewRequest,
                    selectRoute: { id in
                        guard !navigationBlockedByCruise(), !routeSwitchBlocked else { return }
                        navi.select(routeID: id)
                    }) { place in pickOnMap(place) }
                    .ignoresSafeArea(edges: .top)
                VStack(spacing: 10) {
                    if dest != nil && pickedPlace == nil { routeEndpointHeader }
                    else { homeSearchBar }
                    HStack(alignment: .top) {
                        if pickedPlace == nil && dest == nil {
                            Button { page = 3 } label: {
                                Label(ble.isReady ? "圆屏已连接" : "连接圆屏", systemImage: ble.isReady ? "link" : "antenna.radiowaves.left.and.right")
                                    .font(.subheadline.weight(.medium)).padding(.horizontal, 12).frame(minHeight: 40)
                                    .foregroundStyle(ble.isReady ? AppPalette.success : AppPalette.accent)
                            }.buttonStyle(.plain)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                                .accessibilityIdentifier("home.device")
                        } else if pickedPlace == nil {
                            Button { routePreferencesExpanded = true } label: {
                                Label("偏好", systemImage: "slider.horizontal.3")
                                    .font(.subheadline.weight(.medium)).padding(.horizontal, 12).frame(minHeight: 40)
                            }.buttonStyle(.plain)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                                .accessibilityIdentifier("home.route.preferences")
                        }
                        Spacer()
                        VStack(spacing: 8) {
                            if dest != nil && pickedPlace == nil {
                                Button { homeOverviewRequest = UUID() } label: {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                }.accessibilityLabel("查看完整路线").accessibilityIdentifier("home.route.overview")
                            }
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
        .sheet(isPresented: $routePreferencesExpanded) {
            AppNavigationContainer {
                Form {
                    Section("路线偏好") {
                        Toggle("不走高速", isOn: $settings.avoidHighway)
                            .tint(AppPalette.control)
                            .disabled(routeSwitchBlocked)
                            .onChange(of: settings.avoidHighway) { _ in navi.replanForPreferenceChange() }
                    }
                    if homeTravelMode == 0 {
                        Section("摩托车") { motorcycleConfiguration }
                    }
                    if navi.shareRoute == nil {
                        Section {
                            if navi.routeReady, let destination = navi.journeyDestination {
                                SaveJourneyButton(mode: navi.travelMode, destination: destination,
                                    vias: navi.vias.map { .init(name: $0.name, lat: $0.lat, lng: $0.lng) },
                                    avoidHighway: settings.avoidHighway)
                            }
                        }
                    }
                    if homeTravelMode == 0 {
                        Section {
                            Text("摩托车算路需高德账号开通权限；未开通可导入高德分享路线或 GPX。")
                                .font(.footnote).foregroundStyle(AppPalette.secondary)
                        }
                    }
                }
                .navigationTitle("路线偏好").navigationBarTitleDisplayMode(.inline)
                .appListSurface()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { routePreferencesExpanded = false }
                    }
                }
            }
        }
    }

    private var homeSearchBar: some View {
        Button { openSearch() } label: {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 20, weight: .medium))
                Text("搜索地点、地址").font(.body)
                Spacer()
                Image(systemName: "arrow.up.right").font(.system(size: 15, weight: .semibold))
            }.foregroundStyle(AppPalette.secondary).padding(.horizontal, 16).frame(minHeight: 54)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
            .accessibilityIdentifier("home.search.open")
    }

    private var routeEndpointHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button { clearDestination() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).frame(width: 34, height: 48)
                }.buttonStyle(.plain).accessibilityLabel("返回地图").accessibilityIdentifier("home.route.back")
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Circle().fill(AppPalette.success).frame(width: 7, height: 7)
                        Text("我的位置").font(.subheadline).foregroundStyle(AppPalette.secondary)
                    }
                    Button { openSearch() } label: {
                        HStack(spacing: 10) {
                            Circle().fill(AppPalette.error).frame(width: 7, height: 7)
                            Text(dest?.name ?? "选择目的地").font(.subheadline.weight(.semibold)).lineLimit(2)
                            Spacer(minLength: 0)
                        }.frame(minHeight: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("home.route.destination")
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    viaEditTicket = navi.beginViaEditing(); showViaEditor = viaEditTicket != nil
                } label: {
                    Image(systemName: "plus").font(.system(size: 23, weight: .regular)).frame(width: 44, height: 48)
                }.buttonStyle(.plain).disabled(routeSwitchBlocked || navi.shareRoute != nil)
                    .accessibilityLabel("编辑途经点").accessibilityIdentifier("home.route.vias")
            }
            travelModePicker
        }.padding(.horizontal, 10).padding(.vertical, 12)
            .background(Self.card, in: RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }

    private var travelModePicker: some View {
        Picker("出行方式", selection: Binding(get: { homeTravelMode }, set: { mode in
            guard !routeSwitchBlocked, mode != homeTravelMode else { return }
            cancelPendingImport()
            homeTravelMode = mode; navi.clearPlan()
            if let point = dest, !needAmapKey() { navi.plan(toLat: point.lat, lng: point.lng, name: point.name, mode: sdkTravelMode) }
        })) {
            Text("摩托车").tag(0); Text("汽车").tag(2)
        }.pickerStyle(.segmented).disabled(routeSwitchBlocked)
            .accessibilityIdentifier("home.travelMode")
    }

    private func openSearch(_ keyword: String = "", near point: SearchService.Place? = nil) {
        searchSeed = keyword
        searchNearby = point
        search.clear()
        showSearch = true
    }

    private func mapPanelHeight(in height: CGFloat) -> CGFloat {
        if pickedPlace != nil { return min(height * 0.5, 310) }
        if dest != nil { return homePanelExpanded ? min(height * 0.56, 400) : 224 }
        return homePanelExpanded ? min(height * 0.55, 370) : 188
    }

    private func homeBottomPanel(maxHeight: CGFloat) -> some View {
        VStack(spacing: 12) {
            if let point = pickedPlace {
                HomePlaceDetails(place: point, distance: distanceTo(point),
                    routeEnabled: !routeSwitchBlocked, onClose: { pickedPlace = nil },
                    onNearby: { openSearch("", near: point) },
                    onRoute: { choose(point) })
            } else if dest != nil {
                panelHandle(title: navi.calculating ? "正在规划路线" : "选择路线")
                routeChoices
                if homePanelExpanded {
                    ScrollView {
                        routePlanDetails.padding(.bottom, 4)
                    }.frame(maxHeight: max(100, maxHeight - 210))
                }
                if !shareStatus.isEmpty {
                    Text(shareStatus).font(.caption).foregroundStyle(AppPalette.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                navigationActions
            } else {
                panelHandle(title: navi.cruising ? "正在巡航" : "出发")
                HStack(spacing: 12) {
                    Button { showJourneyList = true } label: {
                        Label("常用行程", systemImage: "star")
                    }.buttonStyle(AppSecondaryButtonStyle()).accessibilityIdentifier("journeys.open")
                    Button(action: toggleCruise) {
                        Label(navi.cruising ? "结束巡航" : "开始巡航",
                              systemImage: navi.cruising ? "stop.fill" : "location.north")
                    }.buttonStyle(AppSecondaryButtonStyle()).disabled(!canToggleCruise)
                        .accessibilityIdentifier("cruise.toggle")
                    ridingMenu
                }
                if homePanelExpanded {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            recoveryCard
                            HStack {
                                Button { pasteShare() } label: { Label("导入高德路线", systemImage: "doc.on.clipboard") }
                                    .disabled(shareBusy || routeSwitchBlocked)
                                Spacer()
                                Button { showRides = true } label: { Label("骑行轨迹", systemImage: "point.topleft.down.curvedto.point.bottomright.up") }
                            }.font(.subheadline).buttonStyle(.plain).frame(minHeight: 44)
                            #if !MOTONAV_SCREENSHOTS
                            gpxImportAction
                            #endif
                        }
                    }.frame(maxHeight: max(120, maxHeight - 140))
                } else if let checkpoint = navi.pendingRecovery {
                    Button("继续上次路线 · \(checkpoint.destination.name)") { homePanelExpanded = true; restoreRoute(checkpoint) }
                        .font(.caption).frame(minHeight: 30)
                }
                if !shareStatus.isEmpty || !cruiseNote.isEmpty {
                    Text(cruiseNote.isEmpty ? shareStatus : cruiseNote)
                        .font(.caption).foregroundStyle(AppPalette.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.padding(.horizontal, 16).padding(.bottom, 16).foregroundColor(AppPalette.text)
            .background(Self.card, in: RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.1), radius: 12, y: -3)
    }

    private func panelHandle(title: String) -> some View {
        Button {
            hideKeyboard()
            withAnimation(.easeInOut(duration: 0.2)) { homePanelExpanded.toggle() }
        } label: {
            VStack(spacing: 10) {
                Capsule().fill(AppPalette.secondary.opacity(0.3)).frame(width: 32, height: 4).padding(.top, 9)
                HStack {
                    Text(title).font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: homePanelExpanded ? "chevron.down" : "chevron.up").font(.caption.weight(.semibold))
                }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("home.panel.toggle")
            .accessibilityLabel(homePanelExpanded ? "收起路线详情" : "展开路线详情")
    }

    private var ridingMenu: some View {
        Menu {
            Button { homePanelExpanded = true; pasteShare() } label: {
                Label("导入高德路线", systemImage: "doc.on.clipboard")
            }.disabled(shareBusy || routeSwitchBlocked)
            #if !MOTONAV_SCREENSHOTS
            gpxImportAction
            #endif
            Button { showRides = true } label: {
                Label("骑行轨迹", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44).background(AppPalette.raised, in: RoundedRectangle(cornerRadius: 8))
        }.accessibilityLabel("更多骑行选项").accessibilityIdentifier("home.riding.more")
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
        query = journey.destination.name; search.clear(); shareStatus = ""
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
            query = dest?.name ?? ""; search.clear()
            shareStatus = "" // Existing route status displays planning, success or failure as it arrives.
        } else {
            homePanelExpanded = true
            shareStatus = "上次路线使用旧版导航，请重新选择目的地并规划"
        }
    }

    private var routePlanDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let d = dest {
                HStack {
                    Label(d.name, systemImage: "mappin.circle.fill").font(.subheadline.weight(.medium)).lineLimit(2)
                    Spacer()
                    Button { favorites.add(d) } label: {
                        Image(systemName: "star").frame(width: 40, height: 40)
                    }.accessibilityLabel("收藏目的地")
                }
                if !d.address.isEmpty {
                    Text(d.address).font(.caption).foregroundStyle(AppPalette.secondary)
                }
                if let sr = navi.shareRoute {
                    Text("按高德分享的\(sr.kind)路线走（原路线 \(NaviBridge.distText(Int(sr.total)))）").font(.caption).foregroundColor(AppPalette.warning)
                    if !navi.shareMatch.isEmpty { Text(navi.shareMatch).font(.caption).foregroundColor(ContentView.sub) }
                }
                if navi.planFailed && !navi.calculating {
                    Button {
                        guard !navigationBlockedByCruise() else { return }
                        navi.replan()
                    } label: {
                        Label("重新规划", systemImage: "arrow.clockwise").font(.subheadline.bold()).foregroundColor(AppPalette.accent)
                    }
                }
                HStack {
                    Button { pasteShare() } label: {
                        Label(shareBusy ? "正在导入" : "导入高德路线", systemImage: "doc.on.clipboard")
                    }.disabled(shareBusy || routeSwitchBlocked)
                    Spacer()
                    Button { showJourneyList = true } label: { Label("常用行程", systemImage: "star") }
                }
                .font(.subheadline).buttonStyle(.plain).frame(minHeight: 44)
                #if !MOTONAV_SCREENSHOTS
                if homeTravelMode == 0 { gpxImportAction }
                #endif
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
                VStack(alignment: .leading, spacing: 8) {
                    Label(navi.info, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(AppPalette.warning)
                    Button {
                        guard !navigationBlockedByCruise(), !routeSwitchBlocked else { return }
                        navi.replan()
                    } label: {
                        Label("重新规划", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold))
                    }.accessibilityIdentifier("home.plan")
                }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Button {
                    if let point = dest { choose(point) }
                } label: {
                    Label("规划路线", systemImage: "arrow.triangle.turn.up.right.diamond")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                }.disabled(routeSwitchBlocked).accessibilityIdentifier("home.plan")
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
        previewPlace(point)
    }

    private func previewPlace(_ point: SearchService.Place) {
        guard !navigationBlockedByCruise(), !routeSwitchBlocked else {
            showSearch = false
            return
        }
        hideKeyboard()
        showSearch = false
        search.clear()
        pickedPlace = point
        homePanelExpanded = false
    }

    private func clearDestination() {
        guard !navi.navigating, !navi.cruising, !independent.running, !navi.editingVias else { return }
        cancelPendingImport()
        pickedPlace = nil; dest = nil; query = ""; shareStatus = ""
        homePanelExpanded = false
        search.clear()
        navi.clearPlan()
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
        guard !routeSwitchBlocked else { shareStatus = "请等待路线规划或途经点编辑结束"; return }
        cancelPendingImport()
        search.clear()
        hideKeyboard()
        showSearch = false
        pickedPlace = nil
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

/// Search owns text and focus independently from live navigation/BLE updates.
struct HomeSearchWorkspace: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var search = SearchService.shared
    @ObservedObject private var history = History.shared
    @ObservedObject private var favorites = Favorites.shared
    @ObservedObject private var shortcuts = HomeSavedLocations.shared
    @State private var text: String
    @State private var submittedQuery = ""
    @State private var favoritesOnly = false
    @State private var settingShortcut: HomeSavedLocations.Kind?
    @State private var savedHint = ""
    @State private var showKeys = false
    @State private var confirmClearHistory = false
    @FocusState private var inputFocused: Bool
    let nearby: SearchService.Place?
    let routeEnabled: Bool
    let autofocus: Bool
    let onSelect: (SearchService.Place) -> Void
    let onRoute: (SearchService.Place) -> Void

    init(initialQuery: String = "", nearby: SearchService.Place? = nil,
         routeEnabled: Bool = true, autofocus: Bool = true, initialSubmission: Bool = false,
         onSelect: @escaping (SearchService.Place) -> Void,
         onRoute: @escaping (SearchService.Place) -> Void) {
        _text = State(initialValue: initialQuery)
        _submittedQuery = State(initialValue: initialSubmission ? initialQuery.trimmingCharacters(in: .whitespacesAndNewlines) : "")
        self.nearby = nearby; self.routeEnabled = routeEnabled
        self.autofocus = autofocus
        self.onSelect = onSelect; self.onRoute = onRoute
    }

    private static let categories: [HomeSearchCategory] = [
        .init(id: "food", title: "餐饮", keyword: "美食", symbol: "fork.knife", tint: .orange),
        .init(id: "hotel", title: "酒店", keyword: "酒店", symbol: "bed.double.fill", tint: .blue),
        .init(id: "sights", title: "景点", keyword: "景点", symbol: "leaf.fill", tint: .green),
        .init(id: "fuel", title: "加油", keyword: "加油站", symbol: "fuelpump.fill", tint: .pink),
        .init(id: "parking", title: "停车", keyword: "停车场", symbol: "parkingsign", tint: .purple),
        .init(id: "repair", title: "维修", keyword: "摩托车维修", symbol: "wrench.and.screwdriver.fill", tint: .teal)
    ]

    private var showingResults: Bool {
        !submittedQuery.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines) == submittedQuery
    }

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let target = settingShortcut {
                        HStack {
                            Text("为“\(target.title)”选择地点").font(.subheadline.weight(.semibold))
                            Spacer()
                            Button("取消") { settingShortcut = nil }.font(.subheadline)
                        }.padding(.horizontal, 20).padding(.vertical, 12)
                            .background(AppPalette.accent.opacity(0.08))
                    } else if let nearby = nearby {
                        Label("在 \(nearby.name) 附近搜索", systemImage: "mappin.circle")
                            .font(.caption).foregroundStyle(AppPalette.secondary)
                            .padding(.horizontal, 20).padding(.vertical, 12)
                    }
                    categoryStrip
                    shortcutStrip
                    if !savedHint.isEmpty {
                        Text(savedHint).font(.caption).foregroundStyle(AppPalette.success)
                            .padding(.horizontal, 20).padding(.bottom, 12)
                            .accessibilityIdentifier("home.search.savedHint")
                    }
                    Divider().padding(.bottom, 18)
                    if showingResults {
                        resultsSection
                    } else if favoritesOnly {
                        favoritesSection
                    } else {
                        historySection
                    }
                }.padding(.bottom, 24)
            }
            .background(AppPalette.surface)
            .onTapGesture { inputFocused = false }
        }
        .background(AppPalette.surface.ignoresSafeArea())
        .foregroundStyle(AppPalette.text).tint(AppPalette.accent)
        .sheet(isPresented: $showKeys) { KeySetupView() }
        .confirmationDialog("清除最近搜索的地点？", isPresented: $confirmClearHistory, titleVisibility: .visible) {
            Button("清除记录", role: .destructive) { history.clear() }
            Button("取消", role: .cancel) {}
        }
        .onAppear {
            if autofocus { DispatchQueue.main.async { inputFocused = true } }
        }
        .onDisappear { search.clear() }
    }

    private var searchHeader: some View {
        HStack(spacing: 8) {
            Button {
                inputFocused = false
                dismiss()
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 20, weight: .medium)).frame(width: 38, height: 48)
            }.buttonStyle(.plain).accessibilityLabel("返回地图").accessibilityIdentifier("home.search.close")
            HStack(spacing: 8) {
                TextField(settingShortcut.map { "搜索\($0.title)的位置" } ?? "搜索地点、地址", text: $text)
                    .textFieldStyle(.plain).submitLabel(.search)
                    .autocorrectionDisabled().focused($inputFocused)
                    .onSubmit { submitSearch() }
                    .onChange(of: text) { search.queryChanged($0) }
                    .accessibilityIdentifier("home.search")
                if !text.isEmpty {
                    Button { text = ""; submittedQuery = ""; search.clear(); inputFocused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(AppPalette.secondary).frame(width: 32, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel("清除搜索文字")
                }
            }.padding(.horizontal, 12).background(AppPalette.background, in: RoundedRectangle(cornerRadius: 8))
            Button("搜索", action: submitSearch)
                .font(.body.weight(.semibold)).frame(minWidth: 48, minHeight: 48)
                .accessibilityIdentifier("home.search.submit")
        }.padding(.horizontal, 10).padding(.vertical, 10)
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                ForEach(Self.categories) { category in
                    Button {
                        text = category.keyword
                        submitSearch()
                    } label: {
                        VStack(spacing: 7) {
                            Image(systemName: category.symbol).font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(.white).frame(width: 46, height: 46)
                                .background(category.tint, in: Circle())
                            Text(category.title).font(.caption).foregroundStyle(AppPalette.text)
                        }.frame(width: 46, height: 78)
                    }.buttonStyle(.plain).accessibilityIdentifier("home.search.category.\(category.id)")
                }
            }.padding(.horizontal, 20).padding(.vertical, 12)
        }
    }

    private var shortcutStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(HomeSavedLocations.Kind.allCases) { kind in
                    Button {
                        inputFocused = false
                        if let place = shortcuts.place(for: kind) { select(place, route: false) }
                        else { settingShortcut = kind; favoritesOnly = false; inputFocused = true }
                    } label: {
                        Label(kind.title, systemImage: kind.symbol).font(.subheadline.weight(.medium))
                            .padding(.horizontal, 16).frame(height: 42)
                            .background(AppPalette.background, in: Capsule())
                    }.buttonStyle(.plain)
                        .contextMenu {
                            Button("重新设置\(kind.title)") { settingShortcut = kind; favoritesOnly = false; inputFocused = true }
                            if shortcuts.place(for: kind) != nil {
                                Button("移除\(kind.title)", role: .destructive) { shortcuts.save(nil, for: kind) }
                            }
                        }
                        .accessibilityIdentifier("home.search.shortcut.\(kind.rawValue)")
                }
                Button {
                    inputFocused = false; favoritesOnly.toggle(); settingShortcut = nil
                    text = ""; submittedQuery = ""; search.clear()
                } label: {
                    Label("收藏夹", systemImage: favoritesOnly ? "star.fill" : "star")
                        .font(.subheadline.weight(.medium)).padding(.horizontal, 16).frame(height: 42)
                        .foregroundStyle(favoritesOnly ? AppPalette.accent : AppPalette.text)
                        .background(AppPalette.background, in: Capsule())
                }.buttonStyle(.plain).accessibilityIdentifier("home.search.favorites")
            }.padding(.horizontal, 20).padding(.bottom, 18)
        }
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("搜索结果").font(.subheadline).foregroundStyle(AppPalette.secondary)
                .padding(.horizontal, 20).padding(.bottom, 10)
            if !search.status.isEmpty {
                HStack(spacing: 8) {
                    if search.status == "搜索中…" { ProgressView() }
                    Text(search.status).font(.subheadline).foregroundStyle(AppPalette.secondary)
                }.padding(.horizontal, 20).padding(.vertical, 12)
            }
            ForEach(search.results) { place in
                HomeSearchPlaceRow(place: place, symbol: "mappin.and.ellipse",
                    routeEnabled: routeEnabled && settingShortcut == nil,
                    onSelect: { select(place, route: false) }, onRoute: { select(place, route: true) })
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("历史记录").font(.subheadline).foregroundStyle(AppPalette.secondary)
                Spacer()
                if !history.places.isEmpty {
                    Button { inputFocused = false; confirmClearHistory = true } label: {
                        Image(systemName: "trash").frame(width: 38, height: 36)
                    }.buttonStyle(.plain).foregroundStyle(AppPalette.secondary)
                        .accessibilityLabel("清除历史记录").accessibilityIdentifier("home.search.history.clear")
                }
            }.padding(.horizontal, 20).padding(.bottom, 4)
            if history.places.isEmpty {
                Text("搜索地点，或在地图上选择目的地。")
                    .font(.subheadline).foregroundStyle(AppPalette.secondary).padding(20)
            }
            ForEach(history.places) { place in
                HomeSearchPlaceRow(place: place, symbol: "clock",
                    routeEnabled: routeEnabled && settingShortcut == nil,
                    onSelect: { select(place, route: false) }, onRoute: { select(place, route: true) })
            }
        }
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("收藏夹").font(.subheadline).foregroundStyle(AppPalette.secondary)
                .padding(.horizontal, 20).padding(.bottom, 10)
            if favorites.places.isEmpty {
                Text("在地点详情中收藏常去的地点。").font(.subheadline)
                    .foregroundStyle(AppPalette.secondary).padding(20)
            }
            ForEach(favorites.places) { saved in
                HomeSearchPlaceRow(place: saved.searchPlace, symbol: "star",
                    routeEnabled: routeEnabled && settingShortcut == nil,
                    onSelect: { select(saved.searchPlace, route: false) },
                    onRoute: { select(saved.searchPlace, route: true) })
                    .contextMenu {
                        Button("移除收藏", role: .destructive) { favorites.remove(saved) }
                    }
            }
        }
    }

    private func submitSearch() {
        inputFocused = false
        let keyword = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        guard !Settings.shared.amapKeyInUse.isEmpty else { showKeys = true; return }
        favoritesOnly = false
        submittedQuery = keyword
        search.search(keyword, around: nearby)
    }

    private func select(_ place: SearchService.Place, route: Bool) {
        inputFocused = false
        if let kind = settingShortcut {
            shortcuts.save(place, for: kind)
            settingShortcut = nil
            savedHint = "已设置\(kind.title)：\(place.name)"
            return
        }
        if route { onRoute(place) }
        else { onSelect(place) }
    }
}

private struct HomeSearchCategory: Identifiable {
    let id: String
    let title: String
    let keyword: String
    let symbol: String
    let tint: Color
}

private struct HomeSearchPlaceRow: View {
    let place: SearchService.Place
    let symbol: String
    let routeEnabled: Bool
    let onSelect: () -> Void
    let onRoute: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onSelect) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(AppPalette.secondary)
                        .frame(width: 24).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(place.name).font(.body).foregroundStyle(AppPalette.text).lineLimit(2)
                        if !place.address.isEmpty {
                            Text(place.address).font(.caption).foregroundStyle(AppPalette.secondary).lineLimit(2)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("home.search.place.\(place.id.uuidString)")
            if routeEnabled {
                Button(action: onRoute) {
                    VStack(spacing: 3) {
                        Image(systemName: "arrow.turn.up.right").font(.system(size: 19, weight: .medium))
                        Text("路线").font(.caption2)
                    }.frame(width: 48, height: 48)
                }.buttonStyle(.plain).accessibilityLabel("规划到\(place.name)的路线")
            }
        }.padding(.horizontal, 20).padding(.vertical, 12)
            .overlay(alignment: .bottom) { Divider().padding(.leading, 56) }
    }
}

private struct HomePlaceDetails: View {
    @ObservedObject private var favorites = Favorites.shared
    @ObservedObject private var shortcuts = HomeSavedLocations.shared
    let place: SearchService.Place
    let distance: String?
    let routeEnabled: Bool
    let onClose: () -> Void
    let onNearby: () -> Void
    let onRoute: () -> Void

    private var savedFavorite: Favorites.Place? {
        favorites.places.first { NaviBridge.distM($0.lat, $0.lng, place.lat, place.lng) < 50 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(place.name).font(.title3.weight(.semibold)).lineLimit(2)
                    if let distance = distance {
                        Text("直线 \(distance)").font(.caption).foregroundStyle(AppPalette.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                        .frame(width: 32, height: 32).background(AppPalette.raised, in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("关闭地点详情").accessibilityIdentifier("home.map.cancel")
            }
            if !place.address.isEmpty {
                Label(place.address, systemImage: "mappin").font(.subheadline)
                    .foregroundStyle(AppPalette.secondary).lineLimit(3)
            }
            Divider()
            HStack(spacing: 16) {
                Button(action: onNearby) {
                    VStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").font(.system(size: 18))
                        Text("搜周边").font(.caption2)
                    }.frame(minWidth: 44, minHeight: 48)
                }.buttonStyle(.plain).accessibilityIdentifier("home.place.nearby")
                Button {
                    if let saved = savedFavorite { favorites.remove(saved) }
                    else { favorites.add(place) }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: savedFavorite == nil ? "star" : "star.fill").font(.system(size: 18))
                        Text(savedFavorite == nil ? "收藏" : "已收藏").font(.caption2)
                    }.frame(minWidth: 44, minHeight: 48)
                }.buttonStyle(.plain).accessibilityIdentifier("home.place.favorite")
                Menu {
                    ForEach(HomeSavedLocations.Kind.allCases) { kind in
                        Button("设为\(kind.title)") { shortcuts.save(place, for: kind) }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 18)).frame(width: 36, height: 48)
                }.accessibilityLabel("地点选项")
                PillButton(title: "路线", color: AppPalette.action,
                    enabled: routeEnabled, action: onRoute)
                    .accessibilityIdentifier("home.map.confirm")
            }
        }.padding(.top, 18)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.place.details")
    }
}

/// Two user-selected GCJ-02 anchors are stored separately from search history.
private final class HomeSavedLocations: ObservableObject {
    static let shared = HomeSavedLocations()
    enum Kind: String, CaseIterable, Identifiable {
        case home, work
        var id: String { rawValue }
        var title: String { self == .home ? "家" : "公司" }
        var symbol: String { self == .home ? "house.fill" : "briefcase.fill" }
    }
    @Published private var points: [String: SearchService.Place] = [:]
    private let key = "home_search_shortcuts_v1"

    private init() {
        let values = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: Any]] ?? [:]
        for kind in Kind.allCases {
            guard let item = values[kind.rawValue], let name = item["name"] as? String,
                  let lat = item["lat"] as? Double, let lng = item["lng"] as? Double,
                  lat.isFinite, lng.isFinite, (-90...90).contains(lat), (-180...180).contains(lng) else { continue }
            points[kind.rawValue] = .init(name: String(name.prefix(120)),
                address: String((item["address"] as? String ?? "").prefix(300)), lat: lat, lng: lng)
        }
    }

    func place(for kind: Kind) -> SearchService.Place? { points[kind.rawValue] }

    func save(_ place: SearchService.Place?, for kind: Kind) {
        if let place = place {
            guard place.lat.isFinite, place.lng.isFinite, (-90...90).contains(place.lat), (-180...180).contains(place.lng) else { return }
            points[kind.rawValue] = .init(name: String(place.name.prefix(120)),
                address: String(place.address.prefix(300)), lat: place.lat, lng: place.lng)
        } else { points.removeValue(forKey: kind.rawValue) }
        UserDefaults.standard.set(points.mapValues {
            ["name": $0.name, "address": $0.address, "lat": $0.lat, "lng": $0.lng] as [String: Any]
        }, forKey: key)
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

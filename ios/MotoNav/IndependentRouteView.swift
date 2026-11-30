import SwiftUI
import CoreLocation
#if !MOTONAV_SCREENSHOTS
import MapKit
#endif

enum IndependentMode: String, CaseIterable, Identifiable {
    case motorcycle="摩托车", bicycle="自行车"
    var id: String { rawValue }
}

final class IndependentPlanner: ObservableObject {
    @Published private var origin = RouteOriginSelection<MotorPoint>()
    var start: MotorPoint? {
        get { origin.selectedPlace }
        set { origin.selectedPlace = newValue }
    }
    @Published var end: MotorPoint?
    @Published var vias: [MotorPoint]=[]
    @Published var routes: [MotorRoute]=[]
    @Published var selected=0
    @Published var busy=false
    @Published var editingVias=false
    @Published var message=""
    private var generation=UUID()
    private var task: Task<Void,Never>?
    private var planningTicket: RoutePlanningGeneration.Ticket?
    private let viaDraftLease = RouteDraftLease()
    private var viaEditTicket: RoutePlanningGeneration.Ticket?
    func invalidate() {
        if let ticket = viaEditTicket { viaDraftLease.cancel(ticket) }
        viaEditTicket = nil; editingVias = false
        generation=UUID()
        if let ticket=planningTicket { RoutePlanningGeneration.shared.cancel(ticket) }
        planningTicket=nil;task?.cancel();task=nil;routes=[];selected=0;busy=false
    }
    func beginViaEditing() -> RoutePlanningGeneration.Ticket {
        if busy { message = "已暂停本次规划；取消草稿后可重新规划" }
        generation = UUID()
        if let ticket = planningTicket { RoutePlanningGeneration.shared.cancel(ticket) }
        planningTicket = nil; task?.cancel(); task = nil; busy = false; editingVias = true
        let ticket = viaDraftLease.begin(); viaEditTicket = ticket; return ticket
    }
    func cancelViaEditing(_ ticket: RoutePlanningGeneration.Ticket?) {
        guard let ticket = ticket, viaDraftLease.cancel(ticket) else { return }
        editingVias = false; viaEditTicket = nil
    }
    func applyVias(_ points: [JourneyPoint], ticket: RoutePlanningGeneration.Ticket?, mode: IndependentMode) {
        guard let ticket = ticket, editingVias else { return }
        guard viaDraftLease.apply(ticket, commit: {
            editingVias = false; viaEditTicket = nil
            vias = points.map { MotorPoint(lat: $0.lat, lng: $0.lng, name: $0.name) }
            plan(mode)
        }) else {
            cancelViaEditing(ticket); routes = []; message = "行程已变化，旧草稿未应用，请重新核对路线"; return
        }
    }
    func plan(_ mode: IndependentMode) {
        guard !editingVias else { return }
        guard vias.count <= (mode == .bicycle ? 0 : JourneyMode.motorcycle.maximumVias) else { message = "此出行方式不支持当前途经点数量"; return }
        guard WebMotorSession.shared.candidateAvailability.canInstallCandidate() else { message="请先结束当前导航、巡航或路线规划";return }
        guard !Settings.shared.keysMissing else { message="请先在地图 Key 页面填写自己的高德 iOS Key";return }
        let source = origin.source
        guard let startPoint = origin.resolve(current: {
            guard LocationService.shared.readiness(at: Date()).usable,
                  let fix=LocationService.shared.location,
                  NavigationRecoveryCheckpoint.acceptsFix(lat:fix.coordinate.latitude,lng:fix.coordinate.longitude,
                    accuracy:fix.horizontalAccuracy,timestamp:fix.timestamp) else { return nil }
            let g=MapGeo.wgsToGcj(fix.coordinate.latitude,fix.coordinate.longitude)
            return MotorPoint(lat:g.lat,lng:g.lng,name:"我的位置")
        }) else { message="当前位置尚未就绪，请等待定位或手动选择起点";LocationService.shared.start();return }
        guard let end=end else { message="请选择目的地";return }
        invalidate();let token=generation;let planTicket=RoutePlanningGeneration.shared.begin()
        planningTicket=planTicket
        let request=MotorRequest(start:startPoint,end:end,vias:mode == .bicycle ? [] : vias,bicycle:mode == .bicycle,originSource:source)
        busy=true;message="正在规划\(mode.rawValue)路线…"
        task=Task { @MainActor [weak self] in
            do {
                let result=try await MotorRoutes.load(request)
                guard let self=self,self.generation==token,!Task.isCancelled else { return }
                guard RoutePlanningGeneration.shared.finish(planTicket), WebMotorSession.shared.candidateAvailability.canInstallCandidate() else {
                    self.busy=false;self.message="当前导航已开始，本次规划已取消";return
                }
                guard let first = result.first, WebMotorSession.shared.selectCandidate(first) else {
                    self.busy=false;self.message="当前会话无法接收路线，请稍后重试";return
                }
                self.routes=result;self.selected=0;self.busy=false
                self.message="已找到 \(result.count) 条路线，请选择方案"
            } catch {
                guard let self=self,self.generation==token,!Task.isCancelled else { return }
                guard RoutePlanningGeneration.shared.finish(planTicket) else {
                    self.busy=false;self.message="当前会话已变化，本次规划已取消";return
                }
                self.busy=false;self.message=error.localizedDescription
            }
        }
    }
}

struct PlacePickerView: View {
    let title: String
    let choose: (MotorPoint)->Void
    @StateObject private var search=SearchService()
    @State private var query=""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationView {
            List {
                HStack {
                    TextField("搜索地点或地址",text:$query).submitLabel(.search).onSubmit{search.search(query)}
                        .onChange(of:query){search.queryChanged($0)}
                    Button("搜索"){search.search(query)}
                }
                if !search.status.isEmpty { Text(search.status).font(.caption) }
                ForEach(search.results) { p in
                    Button {
                        search.clear();choose(MotorPoint(lat:p.lat,lng:p.lng,name:p.name));dismiss()
                    } label: {
                        VStack(alignment:.leading,spacing:4){Text(p.name);Text(p.address).font(.caption).foregroundColor(AppPalette.secondary)}
                    }
                }
                if search.results.isEmpty && query.isEmpty {
                    ForEach(History.shared.places) { p in
                        Button(p.name){search.clear();choose(MotorPoint(lat:p.lat,lng:p.lng,name:p.name));dismiss()}
                    }
                }
            }.appListSurface().navigationTitle(title).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){search.clear();dismiss()}}}
        }.appScreen()
            .onDisappear{search.clear()}
    }
}

struct MotorLoginView: View {
    @StateObject private var browser=MotorBrowser()
    let page: URL?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationView {
            VStack {
                Text("仅在登录或验证时打开网页。登录保存在本机，正常规划可直接在 App 完成。").font(.caption).padding()
                MotorBrowserView(browser:browser)
                Text(browser.status).font(.caption)
            }.navigationTitle("高德登录／验证").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }.onAppear{if let page=page {browser.web.load(URLRequest(url:page))}}
    }
}

struct IndependentPlannerView: View {
    @StateObject private var model=IndependentPlanner()
    @ObservedObject var guide=WebMotorSession.shared
    @ObservedObject private var navi=NaviBridge.shared
    @State private var mode: IndependentMode
    @State private var pick: Int? // 0 origin, 1 destination, 2 via
    @State private var login=false
    @State private var showViaEditor=false
    @State private var viaEditorTicket: RoutePlanningGeneration.Ticket?
    @State private var loaded=false
    @State private var showCruiseNavigationAlert=false
    private let initialDestination: MotorPoint?
    @Environment(\.dismiss) private var dismiss
    init(mode: IndependentMode, initialDestination: MotorPoint? = nil) {
        _mode=State(initialValue:mode)
        self.initialDestination=initialDestination
    }
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    Picker("出行方式",selection:$mode){ForEach(IndependentMode.allCases){Text($0.rawValue).tag($0)}}.pickerStyle(.segmented)
                        .onChange(of:mode){_ in model.invalidate();model.message="";if mode == .bicycle { model.vias=[] }}
                    CardView {
                        Button{pick=0}label:{Label(model.start?.name.isEmpty == false ? model.start!.name : "我的位置（点此更改起点）",systemImage:"location")}
                        if model.start != nil {Button("使用当前位置"){model.start=nil;model.invalidate()}.font(.caption)}
                        Divider()
                        Button{pick=1}label:{Label(model.end?.name.isEmpty == false ? model.end!.name : "输入目的地",systemImage:"mappin.and.ellipse")}
                        if mode == .motorcycle {
                            Text(model.vias.isEmpty ? "途经：无" : model.vias.map { $0.name }.joined(separator: " → "))
                                .font(.caption).foregroundColor(ContentView.sub)
                            Button("编辑途经点（添加／删除／排序）") { viaEditorTicket = model.beginViaEditing(); showViaEditor = true }
                        }
                        PillButton(title:model.busy ? "正在规划…" : "规划\(mode.rawValue)路线",color:AppPalette.action,enabled:navi.cruising || (!model.busy && model.end != nil)){
                            guard !navi.cruising else { showCruiseNavigationAlert=true; return }
                            model.plan(mode)
                        }.accessibilityIdentifier("independent.plan")
                    }
                    if !model.message.isEmpty {Text(model.message).font(.footnote).foregroundColor(ContentView.sub)}
                    if mode == .motorcycle {Button("高德登录／验证"){login=true}.font(.footnote).foregroundColor(AppPalette.accent)}
                    if let route=model.routes.indices.contains(model.selected) ? model.routes[model.selected] : nil {
                        MotorMap(route:route,position:nil,overview:true).frame(height:260).clipShape(RoundedRectangle(cornerRadius:18))
                        ForEach(Array(model.routes.enumerated()),id:\.offset){i,r in
                            Button{
                                guard !navi.cruising else { showCruiseNavigationAlert=true; return }
                                if guide.selectCandidate(r){model.selected=i}else{model.message="请先结束当前导航、巡航或路线规划"}
                            }label:{
                                HStack{
                                    Image(systemName:model.selected==i ? "checkmark.circle.fill" : "circle")
                                    VStack(alignment:.leading,spacing:4){Text("方案 \(i+1) · \(NaviBridge.durText(r.seconds))").bold();Text(NaviBridge.distText(r.totalMeters)).font(.subheadline)}
                                    Spacer()
                                }.padding(14).background(RoundedRectangle(cornerRadius:16).fill(model.selected == i ? AppPalette.raised : AppPalette.surface))
                                    .overlay(RoundedRectangle(cornerRadius:16).stroke(model.selected == i ? AppPalette.accent : AppPalette.border, lineWidth:1))
                            }
                        }
                        SaveJourneyButton(mode: mode == .bicycle ? .bicycle : .motorcycle,
                            destination: .init(name: route.request.end.name, lat: route.request.end.lat, lng: route.request.end.lng),
                            vias: route.request.vias.map { .init(name: $0.name, lat: $0.lat, lng: $0.lng) })
                        HStack {
                            PillButton(title:"开始导航",color:AppPalette.action,enabled:navi.cruising || (!model.busy && !model.editingVias)){begin(route,false)}
                                .accessibilityIdentifier("independent.start")
                            PillButton(title:"模拟导航",color:AppPalette.raised,secondary:true,enabled:navi.cruising || (!model.busy && !model.editingVias)){begin(route,true)}
                                .accessibilityIdentifier("independent.simulate")
                        }
                    }
                    Text(mode == .motorcycle ? "路线由高德摩托车网页服务规划；登录或验证过期时按上方入口处理。" : "使用高德 iOS SDK 自行车规划，路线不会交给驾车导航引擎。").font(.caption).foregroundColor(ContentView.sub)
                    if mode == .motorcycle { Text("摩托车规划采用默认道路规则，暂不提供自定义不走高速选项。").font(.caption).foregroundColor(ContentView.sub) }
                }.padding(16)
            }.background(ContentView.bg).navigationTitle("\(mode.rawValue)路线")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("返回首页"){dismiss()}}}
        }.appScreen()
        .cruiseNavigationAlert(isPresented:$showCruiseNavigationAlert)
        .sheet(isPresented:Binding(get:{pick != nil},set:{if !$0{pick=nil}})){
            PlacePickerView(title:pick==0 ? "选择起点" : pick==2 ? "选择途经点" : "选择目的地"){point in
                if pick==0{model.start=point}else if pick==2{model.vias.append(point)}else{model.end=point}
                model.invalidate();pick=nil
            }
        }
        .sheet(isPresented:$showViaEditor, onDismiss:{ model.cancelViaEditing(viaEditorTicket) }) {
            ViaDraftEditor(points:model.vias.map { .init(name:$0.name,lat:$0.lat,lng:$0.lng) }, limit:JourneyMode.motorcycle.maximumVias,
                onApply: { model.applyVias($0, ticket: viaEditorTicket, mode: mode) },
                onCancel:{ model.cancelViaEditing(viaEditorTicket) })
        }
        .sheet(isPresented:$login){MotorLoginView(page:nil)}
        .onAppear{
            guard !loaded else{return};loaded=true
            if let destination = initialDestination {
                model.end = destination
                guard !navi.cruising else { showCruiseNavigationAlert=true; return }
                model.plan(mode)
                return
            }
            if let route=guide.route,route.request.bicycle == (mode == .bicycle),!guide.running {
                model.start=RouteOriginSelection(source:route.request.originSource,plannedStart:route.request.start).selectedPlace
                model.end=route.request.end;model.vias=route.request.vias;model.routes=[route]
            }
        }
        .onDisappear{model.invalidate()}
    }
    private func begin(_ route:MotorRoute,_ simulate:Bool){
        guard !navi.cruising else { showCruiseNavigationAlert=true; return }
        guard !model.editingVias, guide.candidateAvailability.canInstallCandidate() else{model.message="请先结束当前导航、巡航或路线规划";return}
        if !simulate, route.request.originSource == .currentLocation {
            guard let fresh = JourneyLibrary.freshPosition(), NaviBridge.distM(route.request.start.lat, route.request.start.lng, fresh.lat, fresh.lng) <= 100 else {
                model.invalidate(); model.message = "定位已过期或位置已变化，请重新规划后再开始导航"; return
            }
        }
        History.shared.add(SearchService.Place(name:route.request.end.name,address:"",lat:route.request.end.lat,lng:route.request.end.lng))
        guide.start(route,simulate:simulate)
    }
}

struct IndependentNavigationView: View {
    @ObservedObject var guide=WebMotorSession.shared
    @ObservedObject var settings=Settings.shared
    @ObservedObject var metadata=WebRouteMetadata.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var confirmExit=false
    @State private var confirmSkip=false
    @State private var pendingSkip: JourneySkipIntent?
    @State private var pendingExit: UUID?
    @State private var detailsExpanded=false
    var body: some View {
        GeometryReader { geometry in
        ZStack(alignment:.top){
            navigationMap
            VStack(spacing:10){
                guidanceHeader(maxHeight: geometry.size.height * 0.33)
                    .background(RoundedRectangle(cornerRadius:18).fill(NavigationPalette.surface.opacity(0.97)))
                    .overlay(RoundedRectangle(cornerRadius:18).stroke(NavigationPalette.border,lineWidth:1))
                Spacer(minLength:16)
                VStack(spacing:8){
                    HStack(alignment:.firstTextBaseline){
                        Text("\(guide.speed)").font(.system(size:28,weight:.bold))+Text(" km/h").font(.caption)
                        Spacer()
                        VStack(alignment:.trailing,spacing:2){
                            if hasRemainingDistance {
                                Text("剩余 \(NaviBridge.distText(guide.remaining))").font(.subheadline.bold())
                            }
                            if !followingGPX {
                                Text("约 \(NaviBridge.durText(guide.remainingSeconds))").font(.caption)
                            }
                        }
                    }
                    if let distance = metadata.lightDistance {
                        Label("前方红绿灯 \(NaviBridge.distText(distance))", systemImage:"trafficlight")
                            .font(.caption).frame(maxWidth:.infinity,alignment:.leading)
                    }
                    if !guide.skipStatus.isEmpty {Text(guide.skipStatus).font(.caption).foregroundColor(NavigationPalette.warning)}
                    MotorcycleRestrictionBanner()
                    if dynamicTypeSize >= .xxLarge {
                        voiceAction
                        HStack(spacing:8) { overviewAction; moreAction }
                    } else {
                        HStack(spacing:8) { voiceAction; overviewAction; moreAction }
                    }
                    if detailsExpanded {
                        ScrollView {
                            VStack(alignment:.leading,spacing:10) {
                                Text(settings.voiceMuted ? "导航语音已静音" : "导航语音播报已开启").font(.caption).foregroundColor(settings.voiceMuted ? NavigationPalette.warning : NavigationPalette.accent)
                                TimelineView(.periodic(from: .now, by: 1)) { context in
                                    if let notice = guide.recalculationNotice.snapshot(at: context.date) {
                                        Text(notice.detail + "\n" + notice.retryHint)
                                            .font(.caption).foregroundColor(NavigationPalette.secondary)
                                    }
                                }
                                if !metadata.trafficLightStatus.isEmpty {Text(metadata.trafficLightStatus).font(.caption).foregroundColor(NavigationPalette.secondary)}
                                if !metadata.status.isEmpty {Text(metadata.status).font(.caption).foregroundColor(NavigationPalette.secondary)}
                                if let name = guide.nextViaName {
                                    Text("下一站：\(name)").font(.caption)
                                    Button(guide.skipBusy ? "正在规划跳过…" : "跳过下一站") {pendingSkip=guide.skipIntent;confirmSkip=pendingSkip != nil}
                                        .frame(minHeight:44).disabled(!guide.canSkipVia)
                                    if guide.simulation {Text("手动跳过需要真实的新鲜定位，模拟导航不支持").font(.caption)}
                                }
                                homeAction
                                if guide.simulation {
                                    HStack(spacing:10) {
                                        Button(guide.paused ? "继续" : "暂停") {guide.paused.toggle()}.frame(maxWidth:.infinity,minHeight:44)
                                        Button("\(guide.speed) km/h") {guide.speed=guide.speed==60 ? 120 : guide.speed==120 ? 180 : 60}.frame(maxWidth:.infinity,minHeight:44)
                                    }.buttonStyle(NavigationButtonStyle())
                                }
                                Button("结束导航") {pendingExit=guide.navigationOwner;confirmExit=pendingExit != nil}
                                    .foregroundColor(NavigationPalette.error).frame(maxWidth:.infinity,minHeight:44).accessibilityIdentifier("navigation.end")
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,4)
                        }.frame(maxHeight:geometry.size.height * 0.29)
                    }
                }.padding(12).background(RoundedRectangle(cornerRadius:18).fill(NavigationPalette.surface.opacity(0.97)))
                    .overlay(RoundedRectangle(cornerRadius:18).stroke(NavigationPalette.border,lineWidth:1))
            }.padding(12)
            if guide.arrived {
                VStack(spacing:18){Text("已到达目的地").font(.title.bold());Button("返回首页"){guide.arrived=false;dismiss()}}
                    .padding(30).background(RoundedRectangle(cornerRadius:22).fill(NavigationPalette.background)).frame(maxHeight:.infinity)
            }
        }
        }.navigationScreen()
        .confirmationDialog("跳过下一站？",isPresented:$confirmSkip){Button("跳过并重新规划"){guide.skipNextVia(expected:pendingSkip)};Button("继续原路线",role:.cancel){}}message:{Text("新路线成功且位置、行程仍匹配后才替换；失败继续原导航。")}
        .alert("结束导航？",isPresented:$confirmExit){Button("结束",role:.destructive){if guide.stop(ifOwner:pendingExit){guide.arrived=false;dismiss()}};Button("继续导航",role:.cancel){}}
    }
    private var followingGPX: Bool {
        #if MOTONAV_SCREENSHOTS
        false
        #else
        guide.route?.isGPX == true
        #endif
    }
    private var hasRemainingDistance: Bool {
        #if MOTONAV_SCREENSHOTS
        true
        #else
        !followingGPX || (guide.gpxPosition != nil && !guide.gpxOffRoute)
        #endif
    }
    @ViewBuilder private var navigationMap: some View {
        #if !MOTONAV_SCREENSHOTS
        if let track = guide.gpxTrack {
            GPXTrackMap(track: track, position: guide.gpxPosition, overview: guide.overview, inNavigation: true)
                .ignoresSafeArea()
        } else if let route = guide.route {
            MotorMap(route:route,position:guide.position,overview:guide.overview,bearing:guide.bearing).ignoresSafeArea()
        }
        #else
        if let route = guide.route {
            MotorMap(route:route,position:guide.position,overview:guide.overview,bearing:guide.bearing).ignoresSafeArea()
        }
        #endif
    }
    @ViewBuilder private func guidanceHeader(maxHeight: CGFloat) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView { guidanceText }.frame(maxHeight: maxHeight)
        } else {
            guidanceText.fixedSize(horizontal: false, vertical: true)
        }
    }
    private var guidanceText: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: followingGPX ? "point.topleft.down.curvedto.point.bottomright.up" : arrow)
                    .font(.system(size: 32, weight: .bold)).frame(width: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    if followingGPX {
                        Text(guide.route?.request.end.name ?? "GPX 轨迹").font(.headline)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    } else {
                        Text(NaviBridge.distText(guide.turnMetres)).font(.system(size: 27, weight: .heavy))
                        Text(guide.instruction).font(.headline)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    }
                }
                Spacer(minLength: 0)
            }
            Text(guide.status).font(.caption).foregroundColor(NavigationPalette.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let notice = guide.recalculationNotice.snapshot(at: context.date) {
                    Text(notice.title).font(.caption)
                        .foregroundColor(notice.phase == .failed ? NavigationPalette.warning : NavigationPalette.accent)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
    }
    private var overviewAction: some View {
        Button(guide.overview ? "跟随" : "全览") {guide.overview.toggle()}
            .buttonStyle(NavigationButtonStyle()).accessibilityIdentifier("navigation.overview")
    }
    private var moreAction: some View {
        Button(detailsExpanded ? "收起" : "更多") {withAnimation(.easeInOut(duration:0.2)){detailsExpanded.toggle()}}
            .buttonStyle(NavigationButtonStyle()).accessibilityIdentifier("navigation.more")
    }
    private var voiceAction: some View {
        Button(settings.voiceMuted ? "恢复播报" : "静音") {
            settings.voiceMuted.toggle(); if settings.voiceMuted { Speech.shared.stopNow() }
        }.buttonStyle(NavigationButtonStyle()).accessibilityIdentifier("navigation.resumeVoice")
    }
    private var homeAction: some View {
        Button("返回首页") { dismiss() }.buttonStyle(NavigationButtonStyle()).accessibilityIdentifier("navigation.home")
    }
    private var arrow:String {
        switch guide.turnDirection {case "L":return "arrow.turn.up.left";case "R":return "arrow.turn.up.right";case "SL":return "arrow.up.left";case "SR":return "arrow.up.right";case "U":return "arrow.uturn.down";default:return "arrow.up"}
    }
}

#if !MOTONAV_SCREENSHOTS
struct GPXRouteReview: View {
    let track: GPXRouteImport.Track
    var onStart: () -> Bool
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var location = LocationService.shared
    @ObservedObject private var ble = BleLink.shared
    @ObservedObject private var settings = Settings.shared
    @State private var couldNotStart = false

    private var hasDeniedLocation: Bool {
        location.authorization == .denied || location.authorization == .restricted
    }

    private var roundScreenStatus: String {
        if !ble.isReady { return "仅在手机显示" }
        if !ble.gpxDisplaySupported { return "圆屏尚未就绪，手机可独立跟线" }
        return settings.mapOn ? "圆屏可同步轨迹" : "圆屏地图已关闭"
    }

    var body: some View {
        AppNavigationContainer {
            Form {
                Section {
                    GPXTrackMap(track: track, position: nil, overview: true)
                        .frame(height: 238)
                        .listRowInsets(EdgeInsets())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.name).font(.headline)
                        Text(NaviBridge.distText(Int(track.meters))).font(.subheadline).foregroundStyle(AppPalette.secondary)
                    }
                }
                Section {
                    Label(roundScreenStatus,
                          systemImage: ble.isReady && ble.gpxDisplaySupported && settings.mapOn ? "checkmark.circle" : "info.circle")
                        .foregroundStyle(AppPalette.secondary)
                    if hasDeniedLocation {
                        Label("需要在系统设置中允许定位", systemImage: "location.slash")
                            .foregroundStyle(AppPalette.warning)
                    }
                    if couldNotStart {
                        Text("暂时无法开始，请结束当前行程后重试。").foregroundStyle(AppPalette.warning)
                    }
                } footer: {
                    Text("仅跟随文件中的轨迹，不提供在线算路或偏航重算。请以实际交通标志为准。")
                }
                Section {
                    Button {
                        couldNotStart = !onStart()
                    } label: {
                        Label("开始跟线", systemImage: "location.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .disabled(hasDeniedLocation)
                    .accessibilityIdentifier("home.gpx.start")
                }
            }
            .navigationTitle("确认 GPX 轨迹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .appListSurface().appScreen()
        }
    }
}

/// Uses WGS84 for the phone display and does not ask a map provider to route.
private struct GPXTrackMap: UIViewRepresentable {
    let track: GPXRouteImport.Track
    let position: GPXRouteImport.Point?
    let overview: Bool
    var inNavigation = false

    final class Coordinator: NSObject, MKMapViewDelegate {
        var displayedTrack: UUID?
        var line: MKPolyline?
        var rider: MKPointAnnotation?
        var lastPosition: GPXRouteImport.Point?
        var wasOverview: Bool?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: polyline)
            renderer.strokeColor = .systemBlue
            renderer.lineWidth = 5
            renderer.lineJoin = .round
            renderer.lineCap = .round
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let point = annotation as? MKPointAnnotation else { return nil }
            let isRider = rider === point
            let identifier = isRider ? "gpx.rider" : "gpx.endpoint"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: point, reuseIdentifier: identifier)
            view.annotation = point
            view.glyphImage = UIImage(systemName: isRider ? "location.fill" : (point.title == "起点" ? "circle.fill" : "flag.fill"))
            view.markerTintColor = isRider ? .systemBlue : (point.title == "起点" ? .systemGreen : .systemOrange)
            view.canShowCallout = true
            return view
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.mapType = .mutedStandard
        map.showsBuildings = false
        map.pointOfInterestFilter = .excludingAll
        map.accessibilityIdentifier = "navigation.gpx.map"
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.displayedTrack != track.id {
            let coords = track.points.map { coordinate($0) }
            guard let first = coords.first, let last = coords.last else { return }
            map.removeOverlays(map.overlays)
            map.removeAnnotations(map.annotations)
            let line = MKPolyline(coordinates: coords, count: coords.count)
            coordinator.line = line
            coordinator.displayedTrack = track.id
            coordinator.rider = nil
            coordinator.lastPosition = nil
            coordinator.wasOverview = nil
            map.addOverlay(line, level: .aboveRoads)
            map.addAnnotations([marker("起点", first), marker("终点", last)])
        }
        if position != coordinator.lastPosition {
            if let position {
                let coord = coordinate(position)
                if let rider = coordinator.rider { rider.coordinate = coord }
                else {
                    let rider = marker("当前位置", coord)
                    coordinator.rider = rider
                    map.addAnnotation(rider)
                }
            } else if let rider = coordinator.rider {
                map.removeAnnotation(rider)
                coordinator.rider = nil
            }
        }
        let showWholeTrack = overview || position == nil
        if coordinator.wasOverview != showWholeTrack {
            coordinator.wasOverview = showWholeTrack
            if showWholeTrack, let line = coordinator.line {
                let padding = UIEdgeInsets(top: inNavigation ? 104 : 28, left: 25,
                                           bottom: inNavigation ? 132 : 28, right: 25)
                let bounds = line.boundingMapRect
                let margin = MKMapPointsPerMeterAtLatitude(track.points[0].latitude) * 40
                map.setVisibleMapRect(bounds.insetBy(dx: -margin, dy: -margin), edgePadding: padding, animated: false)
            } else if let position {
                map.setRegion(MKCoordinateRegion(center: coordinate(position), latitudinalMeters: 750,
                                                 longitudinalMeters: 750), animated: false)
            }
        } else if !showWholeTrack, let position, position != coordinator.lastPosition {
            let center = coordinate(position)
            let pixel = map.convert(center, toPointTo: map)
            if !map.bounds.insetBy(dx: map.bounds.width * 0.3, dy: map.bounds.height * 0.3).contains(pixel) {
                map.setCenter(center, animated: false)
            }
        }
        coordinator.lastPosition = position
    }

    private func coordinate(_ point: GPXRouteImport.Point) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
    }

    private func marker(_ title: String, _ coordinate: CLLocationCoordinate2D) -> MKPointAnnotation {
        let pin = MKPointAnnotation()
        pin.title = title
        pin.coordinate = coordinate
        return pin
    }
}
#endif

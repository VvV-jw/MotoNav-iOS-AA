import Foundation
import Combine
import ObjectiveC
import CoreLocation

/// 版本：跟随 App 版本（见 Config.swift）
///
/// 目的地搜索：高德“输入提示”接口，优先显示附近的地方。
/// iOS v0.2.1 起只在按“搜索”时才查（原来边打字边查，拼音输入时每个字母都查一次，太费高德额度）；
/// 同关键词、同附近区域的结果短时复用；每次提交使用独立请求代际，避免旧回调覆盖当前输入。
final class SearchService: NSObject, ObservableObject {
    static let shared = SearchService()

    struct Place: Identifiable {
        let id = UUID()
        let name: String
        let address: String
        let lat: Double
        let lng: Double
    }

    @Published var results: [Place] = []
    @Published var status = ""
    private var api: AMapSearchAPI?
    private var policy = SearchRequestPolicy<Place>()
    private var activeRequest: AMapInputTipsSearchRequest?
    private var activeTicket: SearchRequestPolicy<Place>.Ticket?
    private var query = ""
    private var keyInUse = ""
    private var keyObserver: AnyCancellable?

    override init() {
        super.init()
        // 和 NaviBridge 一样：运行时登记协议，避免 Swift 方法名冲突
        class_addProtocol(SearchService.self, AMapSearchDelegate.self)
        rebuildAPI()
        // PlacePicker owns a separate service. All instances must discard work made with an old key,
        // even though Settings.applyAmapKey() explicitly rebuilds only the shared service.
        keyObserver = Settings.shared.$amapKey
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .removeDuplicates().dropFirst()
            .sink { [weak self] key in
                // @Published emits before its stored value changes. Use the emitted key so
                // A -> B -> A edits still invalidate A's earlier request before callbacks run.
                if Thread.isMainThread { self?.keyChanged(to: key) }
                else { DispatchQueue.main.async { [weak self] in self?.keyChanged(to: key) } }
            }
    }

    /// iOS v0.7 填了（或换了）高德 key 后重建搜索服务，不用重启 App
    func rebuildAPI() {
        api?.delegate = nil
        api = AMapSearchAPI()
        if let d = (self as AnyObject) as? AMapSearchDelegate { api?.delegate = d }
        keyInUse = Settings.shared.amapKeyInUse
        policy.reset()
        clear()
    }

    /// Called for every text edit, without issuing a search while the user is typing.
    func queryChanged(_ text: String) {
        let text = SearchRequestPolicy<Place>.normalized(text)
        guard text != query else { return }
        clear()
        query = text
    }

    private func checkKeyChange() {
        keyChanged(to: Settings.shared.amapKeyInUse)
    }

    private func keyChanged(to key: String) {
        guard keyInUse != key else { return }
        // Rebuild lazily on the next search, after applyAmapKey has updated the SDK's shared key.
        api?.delegate = nil
        api = nil
        keyInUse = key
        policy.reset()
        clear()
    }

    /// 按了“搜索”时调用（每按一次最多查一次高德）
    func search(_ text: String, around place: Place? = nil) {
        checkKeyChange()
        if api == nil { rebuildAPI() }
        let t = SearchRequestPolicy<Place>.normalized(text)
        query = t
        activeRequest = nil
        activeTicket = nil
        let now = Date()
        let location = LocationService.shared
        let authorized = location.authorization == .authorizedAlways || location.authorization == .authorizedWhenInUse
        let fix = location.location.map {
            SearchRequestPolicy<Place>.LocationFix(
                coordinate: .init(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude),
                timestamp: $0.timestamp, accuracy: $0.horizontalAccuracy, authorized: authorized)
        }
        let nearby: SearchRequestPolicy<Place>.Coordinate?
        if let place = place, place.lat.isFinite, place.lng.isFinite,
           (-90...90).contains(place.lat), (-180...180).contains(place.lng) {
            let wgs = MapGeo.gcjToWgs(place.lat, place.lng)
            nearby = .init(latitude: wgs.lat, longitude: wgs.lng)
        } else {
            nearby = SearchRequestPolicy<Place>.nearbyCoordinate(fix, now: now)
        }
        let ticket: SearchRequestPolicy<Place>.Ticket
        switch policy.begin(query: t, nearby: nearby, now: now) {
        case .empty:
            clear()
            return
        case .cached(let r):
            results = r
            status = r.isEmpty ? "没找到，换个说法试试" : ""
            return
        case .request(let next):
            ticket = next
        }
        let req = AMapInputTipsSearchRequest()
        req.keywords = t
        if let nearby = nearby {
            let g = MapGeo.wgsToGcj(nearby.latitude, nearby.longitude)   // 高德要高德坐标
            req.location = String(format: "%.6f,%.6f", g.lng, g.lat)                   // 附近优先
        }
        activeRequest = req
        activeTicket = ticket
        results = []
        status = "搜索中…"
        api?.aMapInputTipsSearch(req)
    }

    func clear() {
        policy.invalidate()
        activeRequest = nil
        activeTicket = nil
        query = ""
        results = []
        status = ""
    }

    @objc(onInputTipsSearchDone:response:)
    func mnTipsDone(_ request: AMapInputTipsSearchRequest?, response: AMapInputTipsSearchResponse?) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.mnTipsDone(request, response: response) }
            return
        }
        checkKeyChange()
        guard let request = request, request === activeRequest, let ticket = activeTicket else { return }
        let tips = response?.tips ?? []
        let places = tips.compactMap { (tip: AMapTip) -> Place? in
            guard let p = tip.location else { return nil }          // 没有坐标的是“搜索建议词”，跳过
            return Place(name: tip.name ?? "", address: (tip.district ?? "") + (tip.address ?? ""),
                         lat: Double(p.latitude), lng: Double(p.longitude))
        }
        guard policy.succeed(ticket, values: places, now: Date()) else { return }
        activeRequest = nil
        activeTicket = nil
        results = places
        status = results.isEmpty ? "没找到，换个说法试试" : ""
    }

    @objc(AMapSearchRequest:didFailWithError:)
    func mnSearchFail(_ request: Any?, error: NSError?) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.mnSearchFail(request, error: error) }
            return
        }
        checkKeyChange()
        guard let request = request as? AMapInputTipsSearchRequest,
              request === activeRequest, let ticket = activeTicket, policy.fail(ticket) else { return }
        activeRequest = nil
        activeTicket = nil
        let code = error?.code ?? 0
        let bid = Bundle.main.bundleIdentifier ?? ""
        switch code {
        case 1008, 1009:    // iOS v0.7.2 key 绑定的 Bundle ID / 平台和这个 App 对不上：说清楚去哪改
            status = "搜索失败（\(code)）：高德 key 和这个 App 对不上。去高德开放平台控制台，把这个 key 的服务平台设为「iOS 平台」、" +
                "安全码（Bundle ID）改成 \(bid)，保存后等一两分钟再搜"
        case 1002, 1013:
            status = "搜索失败（\(code)）：高德 key 不对或已经被删除，到「Key 设置」重新填一个"
        case 1004, 1010:
            status = "搜索失败（\(code)）：这个高德 key 今天的搜索次数用完了，明天再试或换一个 key"
        case 1003, 1012:
            status = "搜索失败（\(code)）：这个高德 key 没有搜索权限，到高德控制台检查这个 key 开通的服务"
        default:
            status = "搜索失败：\(error?.localizedDescription ?? "未知错误")（\(code)）"
        }
    }
}

/// iOS v0.4 最近去过（和安卓版一样：最多 12 个，同名且相距 50 米以内算同一个地方，存在手机上）
final class History: ObservableObject {
    static let shared = History()
    @Published private(set) var places: [SearchService.Place] = []
    private let key = "nav_history"

    private init() {
        let arr = UserDefaults.standard.array(forKey: key) as? [[String: Any]] ?? []
        places = arr.compactMap { o in
            guard let n = o["n"] as? String, let la = o["la"] as? Double, let lo = o["lo"] as? Double else { return nil }
            return SearchService.Place(name: n, address: o["a"] as? String ?? "", lat: la, lng: lo)
        }
    }

    func add(_ p: SearchService.Place) {
        var list = [p]
        for o in places where !(o.name == p.name && NaviBridge.distM(o.lat, o.lng, p.lat, p.lng) < 50) {
            if list.count >= 12 { break }
            list.append(o)
        }
        places = list
        save()
    }

    func clear() { places = []; save() }

    private func save() {
        UserDefaults.standard.set(places.map { ["n": $0.name, "a": $0.address, "la": $0.lat, "lo": $0.lng] as [String: Any] }, forKey: key)
    }
}

/// 手机当前位置（搜索时优先附近、查天气、规划路线起点用）。导航中直接用高德导航的定位。
/// iOS v0.3 巡航模式时切成高精度、锁屏后台也继续定位，位置交给 NaviBridge（小地图、车速、测速牌）。
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationService()
    private let lm = CLLocationManager()
    @Published var location: CLLocation?
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var fullAccuracy = false
    @Published private(set) var locationError = ""

    override init() {
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyHundredMeters
        authorization = lm.authorizationStatus
        fullAccuracy = lm.accuracyAuthorization == .fullAccuracy
    }

    func start() {
        lm.requestWhenInUseAuthorization()
        lm.startUpdatingLocation()
    }

    /// 巡航时打开：高精度、后台也继续
    func setPrecise(_ on: Bool) {
        if !on { MotorcycleRestrictionStore.shared.clear() }
        lm.desiredAccuracy = on ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyHundredMeters
        lm.distanceFilter = kCLDistanceFilterNone
        lm.activityType = on ? (WebMotorSession.shared.running && WebMotorSession.shared.route?.request.bicycle == true ? .fitness : .automotiveNavigation) : .other
        lm.pausesLocationUpdatesAutomatically = !on
        lm.allowsBackgroundLocationUpdates = on
        lm.startUpdatingLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        location = locations.last
        if !locations.isEmpty { locationError = "" }
        guard let fix = locations.last else { return }
        let navi = NaviBridge.shared, guide = WebMotorSession.shared
        RideRecorder.shared.fix(fix); guide.onFix(fix)
        if navi.cruising { navi.onCruiseLocation(fix) }
        else { navi.useLocationFallback(fix) }
        let owner: String?
        if navi.travelMode == .motorcycle, !navi.emulating, let current = navi.navigationOwner {
            owner = "sdk:\(current)"
        } else if guide.route?.request.bicycle == false, !guide.simulation, let current = guide.navigationOwner {
            owner = "independent:\(current)"
        } else {
            owner = nil
        }
        MotorcycleRestrictionStore.shared.receive(fix, session: fullAccuracy ? owner : nil)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        fullAccuracy = manager.accuracyAuthorization == .fullAccuracy
        if !fullAccuracy || (authorization != .authorizedWhenInUse && authorization != .authorizedAlways) {
            MotorcycleRestrictionStore.shared.clear()
        }
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        locationError = "定位暂不可用，请等待位置更新"
        MotorcycleRestrictionStore.shared.clear()
    }

    func readiness(at date: Date) -> LocationReadiness.Result {
        let permission: LocationReadiness.Permission
        switch authorization {
        case .authorizedAlways, .authorizedWhenInUse: permission = .allowed
        case .denied: permission = .denied
        case .restricted: permission = .restricted
        default: permission = .unknown
        }
        return LocationReadiness.evaluate(permission: permission,
            fixAge: location.map { date.timeIntervalSince($0.timestamp) },
            accuracy: location?.horizontalAccuracy,
            validCoordinate: location.map { CLLocationCoordinate2DIsValid($0.coordinate) } ?? false,
            fullAccuracy: fullAccuracy)
    }
}

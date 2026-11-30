import SwiftUI
import CoreLocation

/// Home coordinates are GCJ-02, matching search results and the route planner.
/// CoreLocation's WGS-84 fixes are converted once here, never in the map delegate.
struct HomeMapView: View {
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var location = LocationService.shared
    let destination: SearchService.Place?
    let centerRequest: UUID
    var active: Bool = true
    var oblique = false
    var routes: [NaviBridge.RouteOption] = []
    var sharedRoute: AmapShare.Route?
    var selectedRoute = -1
    var viaPoints: [JourneyPoint] = []
    var topInset: CGFloat = 100
    var bottomInset: CGFloat = 245
    var overviewRequest = UUID()
    var selectRoute: (Int) -> Void = { _ in }
    let choosePoint: (SearchService.Place) -> Void
    @State private var visible = true

    private var current: CLLocationCoordinate2D? {
        guard let fix = location.location,
              NavigationRecoveryCheckpoint.acceptsFix(lat: fix.coordinate.latitude, lng: fix.coordinate.longitude,
                  accuracy: fix.horizontalAccuracy, timestamp: fix.timestamp) else { return nil }
        let point = MapGeo.wgsToGcj(fix.coordinate.latitude, fix.coordinate.longitude)
        return .init(latitude: point.lat, longitude: point.lng)
    }

    var body: some View {
        Group {
            if settings.keysMissing {
                ZStack {
                    AppPalette.background
                    VStack(spacing: 12) {
                        Image(systemName: "map").font(.system(size: 38, weight: .light))
                        Text("设置地图 Key 后显示地图").font(.headline)
                        Text("请前往设置中的“地图与天气”填写地图 Key。")
                            .font(.caption).multilineTextAlignment(.center)
                    }.foregroundColor(AppPalette.secondary).padding(28)
                }
            } else {
                #if MOTONAV_SCREENSHOTS
                SDKBoundaryView(title: "首页地图 SDK 替身 · 不代表真实路网")
                    .overlay {
                        if active && ProcessInfo.processInfo.arguments.contains("page-home-map-point-test") {
                            Button("测试地图选点") {
                                choosePoint(.init(name: "测试地图位置", address: "合成选点", lat: 30.01, lng: 120.02))
                            }.buttonStyle(.borderedProminent).accessibilityIdentifier("preview.map.pick")
                        }
                    }
                #else
                HomeMapSurface(current: current, destination: destination, centerRequest: centerRequest,
                    night: settings.paletteNight, active: active && visible, oblique: oblique,
                    routes: routes, sharedRoute: sharedRoute, selectedRoute: selectedRoute,
                    viaPoints: viaPoints, topInset: topInset, bottomInset: bottomInset,
                    overviewRequest: overviewRequest, selectRoute: selectRoute,
                    choosePoint: choosePoint)
                #endif
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

#if !MOTONAV_SCREENSHOTS
private struct HomeMapSurface: UIViewRepresentable {
    let current: CLLocationCoordinate2D?
    let destination: SearchService.Place?
    let centerRequest: UUID
    let night: Bool
    let active: Bool
    let oblique: Bool
    let routes: [NaviBridge.RouteOption]
    let sharedRoute: AmapShare.Route?
    let selectedRoute: Int
    let viaPoints: [JourneyPoint]
    let topInset: CGFloat
    let bottomInset: CGFloat
    let overviewRequest: UUID
    let selectRoute: (Int) -> Void
    let choosePoint: (SearchService.Place) -> Void

    func makeCoordinator() -> HomeMapDelegate { HomeMapDelegate(choosePoint: choosePoint) }
    func makeUIView(context: Context) -> MAMapView {
        let map = MAMapView(frame: .zero)
        map.delegate = context.coordinator.asDelegate
        map.showsCompass = false
        map.showsScale = true
        map.isRotateCameraEnabled = true
        map.setZoomLevel(15, animated: false)
        return map
    }
    func updateUIView(_ map: MAMapView, context: Context) {
        let delegate = context.coordinator
        delegate.choosePoint = choosePoint
        delegate.selectRoute = selectRoute
        delegate.routes = routes
        delegate.active = active
        // The full-screen SDK navigator owns rendering while it is presented.
        map.renderringDisabled = !active
        map.isAllowDecreaseFrame = true
        guard active else { delegate.pendingTap?.cancel(); return }
        let type: MAMapType = night ? .standardNight : .standard
        if map.mapType != type { map.mapType = type }
        if delegate.oblique != oblique {
            map.setCameraDegree(oblique ? 40 : 0, animated: true, duration: 0.25)
            delegate.oblique = oblique
        }
        if let current = current {
            if delegate.positionPin == nil {
                let pin = MAPointAnnotation(); pin.title = "我的位置"
                pin.coordinate = current; delegate.positionPin = pin; map.addAnnotation(pin)
            } else if let pin = delegate.positionPin,
                      pin.coordinate.latitude != current.latitude || pin.coordinate.longitude != current.longitude {
                pin.coordinate = current
            }
        } else if let pin = delegate.positionPin {
            map.removeAnnotation(pin); delegate.positionPin = nil
        }
        let destinationKey = destination?.id
        let insetChanged = delegate.topInset != topInset || delegate.bottomInset != bottomInset
        delegate.topInset = topInset; delegate.bottomInset = bottomInset
        if destinationKey != delegate.destinationKey, let destination = destination {
            let point = CLLocationCoordinate2D(latitude: destination.lat, longitude: destination.lng)
            if let pin = delegate.destinationPin {
                pin.coordinate = point; pin.title = destination.name
            } else {
                let pin = MAPointAnnotation(); pin.coordinate = point; pin.title = destination.name
                delegate.destinationPin = pin; map.addAnnotation(pin)
            }
        } else if destination == nil, let pin = delegate.destinationPin {
            map.removeAnnotation(pin); delegate.destinationPin = nil
        }
        if viaPoints != delegate.viaPoints {
            map.removeAnnotations(delegate.viaPins)
            delegate.viaPoints = viaPoints
            delegate.viaPins = viaPoints.map { point in
                let pin = MAPointAnnotation(); pin.title = point.name
                pin.coordinate = .init(latitude: point.lat, longitude: point.lng)
                return pin
            }
            map.addAnnotations(delegate.viaPins)
        }
        let geometryKey = routes.map(\.geometryID)
        let geometryChanged = delegate.routeGeometryKey != geometryKey
        if geometryChanged || delegate.selectedRoute != selectedRoute ||
            delegate.destinationKey != destinationKey || delegate.night != night {
            delegate.routeGeometryKey = geometryKey
            delegate.selectedRoute = selectedRoute
            delegate.night = night
            if let old = map.overlays { map.removeOverlays(old) }
            var overlays: [MAPolyline] = []
            if var coords = sharedRoute?.pts.map({ CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) }),
               coords.count >= 2, let line = MAPolyline(coordinates: &coords, count: UInt(coords.count)) {
                line.title = "ghost"
                overlays.append(line)
            }
            for route in routes.sorted(by: { ($0.id == selectedRoute ? 1 : 0) < ($1.id == selectedRoute ? 1 : 0) }) {
                var coords = route.coords
                guard coords.count >= 2,
                      let line = MAPolyline(coordinates: &coords, count: UInt(coords.count)) else { continue }
                line.title = route.id == selectedRoute ? "sel" : "alt"
                overlays.append(line)
            }
            if !overlays.isEmpty {
                map.addOverlays(overlays)
                if geometryChanged {
                    let top = min(topInset, map.bounds.height * 0.3)
                    let bottom = min(bottomInset, map.bounds.height * 0.48)
                    map.showOverlays(overlays, edgePadding: UIEdgeInsets(top: top, left: 26, bottom: bottom, right: 42), animated: true)
                }
            }
        }
        if delegate.overviewRequest != overviewRequest || insetChanged {
            if let overlays = map.overlays, !overlays.isEmpty {
                map.showOverlays(overlays, edgePadding: UIEdgeInsets(
                    top: min(topInset, map.bounds.height * 0.3), left: 26,
                    bottom: min(bottomInset, map.bounds.height * 0.48), right: 42), animated: true)
            }
            delegate.overviewRequest = overviewRequest
        }
        // Do not fight a user panning the map on every GPS fix.
        if destinationKey != delegate.destinationKey, routes.isEmpty, let destination = destination {
            map.setCenter(.init(latitude: destination.lat, longitude: destination.lng), animated: true)
        } else if delegate.centerRequest != centerRequest || (!delegate.centeredOnFix && current != nil && routes.isEmpty) {
            if let current = current { map.setCenter(current, animated: delegate.centeredOnFix); delegate.centeredOnFix = true }
        }
        delegate.destinationKey = destinationKey
        delegate.centerRequest = centerRequest
    }
    static func dismantleUIView(_ map: MAMapView, coordinator: HomeMapDelegate) {
        map.renderringDisabled = true
        map.delegate = nil
        coordinator.pendingTap?.cancel()
    }
}

private final class HomeMapDelegate: NSObject, MAMapViewDelegate {
    var choosePoint: (SearchService.Place) -> Void
    var selectRoute: (Int) -> Void = { _ in }
    var routes: [NaviBridge.RouteOption] = []
    var routeGeometryKey: [UUID] = []
    var selectedRoute = -1
    var destinationKey: UUID?
    var viaPoints: [JourneyPoint] = []
    var viaPins: [MAPointAnnotation] = []
    var positionPin: MAPointAnnotation?
    var destinationPin: MAPointAnnotation?
    var oblique: Bool?
    var night: Bool?
    var active = true
    var pendingTap: DispatchWorkItem?
    private var recentPOI: (coordinate: CLLocationCoordinate2D, at: TimeInterval)?
    var centerRequest: UUID?
    var overviewRequest: UUID?
    var topInset: CGFloat?
    var bottomInset: CGFloat?
    var centeredOnFix = false
    init(choosePoint: @escaping (SearchService.Place) -> Void) { self.choosePoint = choosePoint }
    var asDelegate: MAMapViewDelegate { self }
    func mapView(_ map: MAMapView!, didLongPressedAt coordinate: CLLocationCoordinate2D) {
        guard active, CLLocationCoordinate2DIsValid(coordinate) else { return }
        pendingTap?.cancel()
        choose(coordinate, name: "地图选点")
    }
    func mapView(_ map: MAMapView!, didSingleTappedAt coordinate: CLLocationCoordinate2D) {
        guard let map = map else { return }
        guard active, CLLocationCoordinate2DIsValid(coordinate) else { return }
        if let poi = recentPOI, ProcessInfo.processInfo.systemUptime - poi.at < 0.25 {
            let a = map.convert(coordinate, toPointTo: map)
            let b = map.convert(poi.coordinate, toPointTo: map)
            if abs(a.x - b.x) < 24, abs(a.y - b.y) < 24 { return }
        }
        pendingTap?.cancel()
        // A POI tap also emits a coordinate tap. Give the named POI callback
        // priority so one gesture never plans or selects two destinations.
        let work = DispatchWorkItem { [weak self, weak map] in
            guard let self = self, self.active, let map = map else { return }
            if let route = self.nearestRoute(to: coordinate, on: map) { self.selectRoute(route) }
            else { self.choose(coordinate, name: "地图选点") }
        }
        pendingTap = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }
    func mapView(_ map: MAMapView!, didTouchPois pois: [Any]!) {
        guard active, let poi = pois?.first as? MATouchPoi,
              CLLocationCoordinate2DIsValid(poi.coordinate) else { return }
        pendingTap?.cancel()
        recentPOI = (poi.coordinate, ProcessInfo.processInfo.systemUptime)
        let name = poi.name ?? ""
        choose(poi.coordinate, name: name.isEmpty ? "地图选点" : name)
    }
    private func choose(_ coordinate: CLLocationCoordinate2D, name: String) {
        choosePoint(.init(name: name,
            address: String(format: "地图坐标 · %.5f, %.5f", coordinate.latitude, coordinate.longitude),
            lat: coordinate.latitude, lng: coordinate.longitude))
    }
    private func nearestRoute(to coordinate: CLLocationCoordinate2D, on map: MAMapView) -> Int? {
        let touch = map.convert(coordinate, toPointTo: map)
        var nearest: (id: Int, distance: CGFloat)?
        for route in routes {
            guard route.coords.count >= 2 else { continue }
            var previous = map.convert(route.coords[0], toPointTo: map)
            for coordinate in route.coords.dropFirst() {
                let point = map.convert(coordinate, toPointTo: map)
                let dx = point.x - previous.x, dy = point.y - previous.y
                let length = dx * dx + dy * dy
                let t = length > 0 ? min(1, max(0,
                    ((touch.x - previous.x) * dx + (touch.y - previous.y) * dy) / length)) : 0
                let x = touch.x - previous.x - t * dx, y = touch.y - previous.y - t * dy
                let distance = x * x + y * y
                if distance.isFinite, distance <= 18 * 18,
                   distance < (nearest?.distance ?? .infinity) {
                    nearest = (route.id, distance)
                }
                previous = point
            }
        }
        return nearest?.id
    }
    func mapView(_ map: MAMapView!, rendererFor overlay: MAOverlay!) -> MAOverlayRenderer! {
        guard let line = overlay as? MAPolyline, let renderer = MAPolylineRenderer(polyline: line) else { return nil }
        renderer.lineJoinType = kMALineJoinRound
        renderer.lineCapType = kMALineCapRound
        if line.title == "ghost" {
            renderer.lineWidth = 4
            renderer.lineDashType = kMALineDashTypeSquare
            renderer.strokeColor = .systemOrange
        } else {
            renderer.lineWidth = line.title == "sel" ? 9 : 7
            renderer.strokeColor = line.title == "sel" ? UIColor(AppPalette.accent) :
                UIColor(white: night == true ? 0.55 : 0.65, alpha: 0.85)
        }
        return renderer
    }
    func mapView(_ map: MAMapView!, viewFor annotation: MAAnnotation!) -> MAAnnotationView! {
        guard let pin = annotation as? MAPointAnnotation else { return nil }
        let id = "home-place"
        let view = (map.dequeueReusableAnnotationView(withIdentifier: id) as? MAPinAnnotationView)
            ?? MAPinAnnotationView(annotation: pin, reuseIdentifier: id)
        view?.annotation = pin
        view?.pinColor = pin === destinationPin ? .red : .purple
        view?.canShowCallout = true
        return view
    }
}
#endif

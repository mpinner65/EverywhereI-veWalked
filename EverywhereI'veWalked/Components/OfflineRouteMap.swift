import MapKit
import SwiftUI
import UIKit

struct RouteMapView: View {
    enum TrailStyle: CaseIterable, Hashable {
        case saved, favourite, manual, active, draft

        var color: UIColor {
            switch self {
            case .saved: .systemBlue
            case .favourite: .systemOrange
            case .manual, .draft: .systemPurple
            case .active: UIColor(AppTheme.accent)
            }
        }
    }

    struct Trail: Equatable {
        let points: [OfflineMapCoordinate]
        let style: TrailStyle

        init(_ coordinates: [CLLocationCoordinate2D], style: TrailStyle) {
            points = coordinates.map(OfflineMapCoordinate.init)
            self.style = style
        }

        static func saved(_ walks: [Walk]) -> [Trail] {
            walks.flatMap { walk in
                walk.segments.enumerated().compactMap { index, segment in
                    guard segment.count > 1 else { return nil }
                    let style: TrailStyle = walk.manualSegmentIndices.contains(index)
                        ? .manual : (walk.isFavourite ? .favourite : .saved)
                    return Trail(segment.map(\.coordinate), style: style)
                }
            }
        }
    }

    struct Pin: Equatable {
        let point: OfflineMapCoordinate
        let title: String
        let style: TrailStyle

        init(_ coordinate: CLLocationCoordinate2D, title: String, style: TrailStyle) {
            point = OfflineMapCoordinate(coordinate)
            self.title = title
            self.style = style
        }
    }

    struct Focus {
        let id = UUID()
        var region: MKCoordinateRegion?
    }

    struct Orientation {
        enum Mode { case northUp, followHeading, browse }

        let mode: Mode
        let id = UUID()
    }

    struct Drawing {
        let point: (CGPoint, CLLocationCoordinate2D) -> Void
        let finish: (Bool) -> Void
    }

    enum Interaction {
        case browse
        case move
        case draw(Drawing)
    }

    let area: OfflineMapArea?
    let trails: [Trail]
    let pins: [Pin]
    let showsLocation: Bool
    var satelliteMap = false
    var preview: [CLLocationCoordinate2D] = []
    var focus: Focus?
    var interaction: Interaction = .browse
    var unwalkedPaths: [[OfflineMapCoordinate]] = []
    var orientation: Orientation?
    var onStopFollowingHeading: (() -> Void)?

    static func zoomedDistance(from distance: CLLocationDistance, scale: CGFloat) -> CLLocationDistance? {
        guard distance.isFinite, distance > 0, scale.isFinite, scale > 0, scale != 1 else { return nil }
        return min(40_000_000, max(10, distance / Double(scale)))
    }

    var body: some View {
        Surface(map: self)
            .id(area?.id)
            .overlay(alignment: .topLeading) {
                if area != nil {
                    Text("Offline map")
                        .font(.caption.weight(.semibold))
                        .padding(8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if area != nil {
                    Link(OfflineMapArea.attribution, destination: OfflineMapArea.sourceURL)
                        .font(.caption2)
                        .padding(6)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                        .padding(6)
                }
            }
    }

    private struct Surface: UIViewRepresentable {
        let map: RouteMapView

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeUIView(context: Context) -> Container {
            let view = Container()
            view.map.delegate = context.coordinator
            return view
        }

        func updateUIView(_ view: Container, context: Context) {
            context.coordinator.update(view, with: map)
        }
    }

    private final class Container: UIView, UIGestureRecognizerDelegate {
        let map = MKMapView()
        private let touchView = RouteDrawingTouchView(frame: .zero)
        private let movePan = UIPanGestureRecognizer()
        private let browsePinch = UIPinchGestureRecognizer()
        private var pendingRegion: MKCoordinateRegion?
        private var pendingOrientation: Orientation.Mode?

        init() {
            super.init(frame: .zero)
            map.showsScale = true
            touchView.isHidden = true
            touchView.isUserInteractionEnabled = false
            addSubview(map)
            addSubview(touchView)

            movePan.maximumNumberOfTouches = 1
            movePan.isEnabled = false
            movePan.delegate = self
            movePan.addTarget(self, action: #selector(handleMovePan(_:)))
            addGestureRecognizer(movePan)

            browsePinch.isEnabled = false
            browsePinch.delegate = self
            browsePinch.addTarget(self, action: #selector(handleBrowsePinch(_:)))
            addGestureRecognizer(browsePinch)

            touchView.onPan = { [weak self] start, end in
                self?.panMap(by: CGPoint(x: end.x - start.x, y: end.y - start.y))
            }
            touchView.onPinch = { [weak self] scale in
                self?.zoomMap(by: scale)
            }
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            map.frame = bounds
            touchView.frame = bounds
            if let pendingRegion, !map.bounds.isEmpty {
                self.pendingRegion = nil
                map.setRegion(pendingRegion, animated: false)
            }
            if let pendingOrientation, !map.bounds.isEmpty {
                self.pendingOrientation = nil
                orient(pendingOrientation)
            }
        }

        func show(_ region: MKCoordinateRegion) {
            if map.bounds.isEmpty {
                pendingRegion = region
            } else {
                map.setRegion(region, animated: false)
            }
        }

        func orient(_ mode: Orientation.Mode) {
            if map.bounds.isEmpty {
                pendingOrientation = mode
                return
            }
            if mode == .followHeading && map.showsUserLocation {
                map.setUserTrackingMode(.followWithHeading, animated: true)
            } else {
                if map.userTrackingMode == .followWithHeading {
                    map.setUserTrackingMode(.none, animated: false)
                }
                if mode == .northUp && map.camera.heading != 0 {
                    let camera = map.camera
                    camera.heading = 0
                    map.setCamera(camera, animated: true)
                }
            }
        }

        func setInteraction(_ interaction: Interaction) {
            let usesMovePan: Bool
            let usesBrowsePinch: Bool
            let drawing: Drawing?
            switch interaction {
            case .browse:
                usesMovePan = false
                usesBrowsePinch = true
                drawing = nil
            case .move:
                usesMovePan = true
                usesBrowsePinch = false
                drawing = nil
            case .draw(let callbacks):
                usesMovePan = false
                usesBrowsePinch = false
                drawing = callbacks
            }

            if movePan.isEnabled != usesMovePan {
                // In Move Map, use our pan gesture without competing with MapKit's.
                map.isScrollEnabled = !usesMovePan
                movePan.isEnabled = usesMovePan
            }
            if browsePinch.isEnabled != usesBrowsePinch {
                map.isZoomEnabled = !usesBrowsePinch
                browsePinch.isEnabled = usesBrowsePinch
            }
            if drawing != nil && map.userTrackingMode != .none {
                map.setUserTrackingMode(.none, animated: false)
            }
            touchView.isHidden = drawing == nil
            touchView.isUserInteractionEnabled = drawing != nil
            touchView.onPoint = { [weak map] point in
                guard let map, let drawing else { return }
                drawing.point(point, map.convert(point, toCoordinateFrom: map))
            }
            touchView.onStrokeFinished = drawing?.finish
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === browsePinch {
                return otherGestureRecognizer is UIPanGestureRecognizer || otherGestureRecognizer is UIRotationGestureRecognizer
            }
            return gestureRecognizer === movePan && otherGestureRecognizer is UIPinchGestureRecognizer
        }

        @objc private func handleBrowsePinch(_ pinch: UIPinchGestureRecognizer) {
            guard pinch.state == .began || pinch.state == .changed else { return }
            let scale = pinch.scale
            pinch.scale = 1
            zoomMap(by: scale)
        }

        private func zoomMap(by scale: CGFloat) {
            let camera = map.camera
            guard let distance = RouteMapView.zoomedDistance(from: camera.centerCoordinateDistance, scale: scale) else { return }
            if map.userTrackingMode != .none {
                map.setUserTrackingMode(.none, animated: false)
            }
            camera.centerCoordinateDistance = distance
            map.setCamera(camera, animated: false)
        }

        @objc private func handleMovePan(_ pan: UIPanGestureRecognizer) {
            guard pan.state == .began || pan.state == .changed else { return }
            panMap(by: pan.translation(in: map))
            pan.setTranslation(.zero, in: map)
        }

        private func panMap(by translation: CGPoint) {
            guard translation != .zero else { return }
            if map.userTrackingMode != .none {
                map.setUserTrackingMode(.none, animated: false)
            }
            let screenCenter = map.convert(map.centerCoordinate, toPointTo: map)
            let newCenter = CGPoint(x: screenCenter.x - translation.x, y: screenCenter.y - translation.y)
            let coordinate = map.convert(newCenter, toCoordinateFrom: map)
            if CLLocationCoordinate2DIsValid(coordinate) {
                map.setCenter(coordinate, animated: false)
            }
        }
    }

    private final class Coordinator: NSObject, MKMapViewDelegate {
        private var hasOpened = false
        private var isImagery: Bool?
        private var focusID: UUID?
        private var orientation: Orientation?
        private var onStopFollowingHeading: (() -> Void)?
        private var trailOverlays: [any MKOverlay] = []
        private var previewOverlay: StyledLines?
        private var pins: [Pin] = []
        private var annotations: [PinAnnotation] = []
        private var trails: [Trail] = []
        private var preview: [OfflineMapCoordinate] = []
        private var unwalkedPaths: [[OfflineMapCoordinate]] = []
        private var unwalkedOverlay: StyledLines?
        func update(_ view: Container, with config: RouteMapView) {
            let map = view.map
            let useImagery = config.area == nil && config.satelliteMap
            if isImagery != useImagery {
                if useImagery {
                    map.preferredConfiguration = MKImageryMapConfiguration()
                } else {
                    let standard = MKStandardMapConfiguration()
                    if config.area != nil { standard.pointOfInterestFilter = .excludingAll }
                    map.preferredConfiguration = standard
                }
                isImagery = useImagery
            }
            if !hasOpened, let area = config.area {
                map.isPitchEnabled = false
                map.isRotateEnabled = config.orientation != nil
                map.addOverlay(BackgroundTiles(), level: .aboveRoads)
                map.addOverlays(makeBasemap(area), level: .aboveRoads)
                view.show(area.bounds.region)
            }

            if unwalkedPaths != config.unwalkedPaths {
                if let unwalkedOverlay { map.removeOverlay(unwalkedOverlay) }
                unwalkedPaths = config.unwalkedPaths
                unwalkedOverlay = unwalkedPaths.isEmpty
                    ? nil : StyledLines(unwalkedPaths.map(polyline), style: .unwalked)
                if let unwalkedOverlay { map.addOverlay(unwalkedOverlay, level: .aboveRoads) }
            }

            if trails != config.trails {
                map.removeOverlays(trailOverlays)
                let groups = Dictionary(grouping: config.trails, by: \.style)
                trailOverlays = TrailStyle.allCases.compactMap { style in
                    guard let trails = groups[style] else { return nil }
                    return StyledLines(trails.map { polyline($0.points) }, style: .route(style))
                }
                map.addOverlays(trailOverlays, level: .aboveLabels)
                if let previewOverlay {
                    map.removeOverlay(previewOverlay)
                    map.addOverlay(previewOverlay, level: .aboveLabels)
                }
                trails = config.trails
            }

            let draft = config.preview.map(OfflineMapCoordinate.init)
            if preview != draft {
                if let previewOverlay { map.removeOverlay(previewOverlay) }
                previewOverlay = draft.count > 1 ? StyledLines([polyline(draft)], style: .route(.draft)) : nil
                if let previewOverlay { map.addOverlay(previewOverlay, level: .aboveLabels) }
                preview = draft
            }

            if pins != config.pins {
                map.removeAnnotations(annotations)
                annotations = config.pins.map { PinAnnotation($0) }
                map.addAnnotations(annotations)
                pins = config.pins
            }

            if map.showsUserLocation != config.showsLocation {
                map.showsUserLocation = config.showsLocation
            }
            if !hasOpened {
                if config.area == nil && config.focus == nil { openAtRouteOrLocation(view) }
                hasOpened = true
            }
            if let focus = config.focus, focusID != focus.id {
                focusID = focus.id
                if let region = focus.region {
                    view.show(region)
                } else if focus.region == nil, let fix = map.userLocation.location,
                          config.area?.bounds.contains(fix.coordinate) != false {
                    map.setCenter(fix.coordinate, animated: false)
                } else if let area = config.area {
                    view.show(area.bounds.region)
                }
            }

            onStopFollowingHeading = config.onStopFollowingHeading
            if let request = config.orientation, request.id != orientation?.id {
                orientation = request
                view.orient(request.mode)
            }
            view.setInteraction(config.interaction)
        }

        func mapView(_ mapView: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool) {
            guard mode == .none, let request = orientation, request.mode == .followHeading else { return }
            Task { @MainActor [weak self, weak mapView] in
                guard let self, self.orientation?.id == request.id,
                      mapView?.userTrackingMode == MKUserTrackingMode.none else { return }
                self.onStopFollowingHeading?()
            }
        }

        private func openAtRouteOrLocation(_ view: Container) {
            var rect = trailOverlays.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
            for pin in pins {
                let point = MKMapPoint(pin.point.coordinate)
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
            }
            if !rect.isNull {
                let padded = rect.insetBy(dx: -max(600, rect.width * 0.2), dy: -max(600, rect.height * 0.2))
                view.show(MKCoordinateRegion(padded))
            } else if view.map.showsUserLocation {
                view.map.setUserTrackingMode(.follow, animated: false)
            }
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            // Centre once when opening a new route. Later GPS fixes leave the camera alone.
            guard mapView.userTrackingMode == .follow, let fix = userLocation.location else { return }
            mapView.setUserTrackingMode(.none, animated: false)
            let region = MKCoordinateRegion(center: fix.coordinate, latitudinalMeters: 1_000, longitudinalMeters: 1_000)
            mapView.setRegion(region, animated: false)
        }

        private func makeBasemap(_ area: OfflineMapArea) -> [any MKOverlay] {
            let grouped = Dictionary(grouping: area.ways, by: \.isTrail)
            let corners = area.bounds.corners
            var overlays: [any MKOverlay] = [MKPolygon(coordinates: corners, count: corners.count)]
            for isTrail in [false, true] {
                if let ways = grouped[isTrail] {
                    overlays.append(StyledLines(ways.map { polyline($0.points) }, style: isTrail ? .path : .road))
                }
            }
            return overlays
        }

        private func polyline(_ points: [OfflineMapCoordinate]) -> MKPolyline {
            MKPolyline(coordinates: points.map(\.coordinate), count: points.count)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            if let tileOverlay = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tileOverlay) }
            if let polygon = overlay as? MKPolygon {
                let renderer = MKPolygonRenderer(polygon: polygon)
                renderer.strokeColor = UIColor.systemTeal
                renderer.lineWidth = 2
                renderer.lineDashPattern = [5, 4]
                return renderer
            }
            guard let lines = overlay as? StyledLines else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKMultiPolylineRenderer(multiPolyline: lines)
            renderer.lineCap = .round
            renderer.lineJoin = .round
            switch lines.style {
            case .road:
                renderer.strokeColor = UIColor(red: 0.42, green: 0.43, blue: 0.41, alpha: 1)
                renderer.lineWidth = 2.5
            case .path:
                renderer.strokeColor = UIColor(red: 0.48, green: 0.29, blue: 0.13, alpha: 1)
                renderer.lineWidth = 2
                renderer.lineDashPattern = [5, 4]
            case .unwalked:
                renderer.strokeColor = .systemTeal
                renderer.lineWidth = 4
                renderer.lineDashPattern = [4, 4]
            case .route(let style):
                renderer.strokeColor = style.color
                renderer.lineWidth = style == .draft || style == .active ? 5 : 4
                if style == .draft || style == .manual { renderer.lineDashPattern = [8, 5] }
            }
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? PinAnnotation else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: "OfflinePin") as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: "OfflinePin")
            view.annotation = pin
            view.markerTintColor = pin.style.color
            return view
        }
    }

    private final class StyledLines: MKMultiPolyline {
        enum Style { case road, path, unwalked, route(TrailStyle) }
        var style: Style = .road

        convenience init(_ polylines: [MKPolyline], style: Style) {
            self.init(polylines)
            self.style = style
        }
    }

    private final class PinAnnotation: MKPointAnnotation {
        let style: TrailStyle

        init(_ pin: Pin) {
            style = pin.style
            super.init()
            coordinate = pin.point.coordinate
            title = pin.title
        }
    }

    private final class BackgroundTiles: MKTileOverlay {
        private let png: Data?

        init() {
            let size = CGSize(width: 256, height: 256)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                UIColor(red: 0.96, green: 0.96, blue: 0.93, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
            super.init(urlTemplate: nil)
            canReplaceMapContent = true
        }

        nonisolated override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, (any Error)?) -> Void) {
            result(png, nil)
        }
    }
}

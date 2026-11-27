import SwiftUI
import MapKit
import UIKit

struct ExplorationMapView: View {
    @Environment(LocationTrackingService.self) private var location
    @Environment(WalkRecordingService.self) private var recording
    @Environment(OfflineMapStore.self) private var offlineMaps
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("satelliteMap") private var satelliteMap = false
    @AppStorage("useOfflineMap") private var useOfflineMap = false
    @AppStorage("savedTrailVisibility") private var trailVisibility = SavedTrailVisibility.all
    @State private var offlineFocus: RouteMapView.Focus?
    @State private var camera: MapCameraPosition = .automatic
    @State private var visibleCamera: MapCamera?
    @State private var showsTrailColours = false
    @State private var panelHeight: CGFloat?
    @State private var recapWalkID: UUID?
    @State private var showsUnwalkedPaths = false
    @State private var unwalkedResult: UnwalkedResult?
    @State private var orientation = RouteMapView.Orientation(mode: .northUp)
    @State private var isMapVisible = false

    private struct UnwalkedRequest: Equatable {
        struct WalkRevision: Equatable {
            let id: UUID
            let segmentCount: Int
        }
        let areaID: UUID
        let walks: [WalkRevision]
    }

    private struct UnwalkedResult {
        let request: UnwalkedRequest
        let paths: [[OfflineMapCoordinate]]
    }

    private enum SavedTrailVisibility: String, CaseIterable {
        case all, latest, hidden

        var title: LocalizedStringKey {
            switch self {
            case .all: "All Trails"
            case .latest: "Latest Walk"
            case .hidden: "Hide Trails"
            }
        }

        func visibleWalks(in walks: [Walk]) -> [Walk] {
            switch self {
            case .all:
                return walks
            case .latest:
                let latest = walks.lazy
                    .filter { $0.segments.contains { $0.count > 1 } }
                    .max { $0.startedAt < $1.startedAt }
                return latest.map { [$0] } ?? []
            case .hidden:
                return []
            }
        }
    }

    var body: some View {
        let walks = trailVisibility.visibleWalks(in: recording.completedWalks)
        GeometryReader { geometry in
            let maximumPanelHeight = geometry.size.height * 0.45

            VStack(spacing: 0) {
                trailMap(walks: walks)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .contentShape(Rectangle())

                ScrollView {
                    mapPanel(hasSavedTrails: !walks.isEmpty)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) {
                            panelHeight = $0
                        }
                }
                .frame(height: min(panelHeight ?? maximumPanelHeight, maximumPanelHeight))
                .scrollBounceBehavior(.basedOnSize)
                .background(.background)
            }
        }
        .navigationTitle("Exploration Map")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $recapWalkID) { walkID in
            if let walk = recording.completedWalks.first(where: { $0.id == walkID }) {
                WalkDetailView(walk: walk)
            } else {
                ContentUnavailableView("Walk unavailable", systemImage: "figure.walk")
            }
        }
        .toolbar {
            if offlineMaps.area != nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        useOfflineMap.toggle()
                    } label: {
                        Label(useOfflineMap ? "Switch to Online Map" : "Switch to Offline Map",
                              systemImage: useOfflineMap ? "map.fill" : "map")
                    }
                }
            }
            if location.isAuthorized {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    MapOrientationMenu(mode: orientation.mode, select: selectOrientation)
                    Button(action: centreOnLocation) {
                        Label("Centre map on my location", systemImage: "location.fill")
                    }
                }
            }
        }
        .onAppear {
            isMapVisible = true
            location.refreshAuthorization()
            if location.isAuthorized && camera == .automatic {
                camera = .userLocation(fallback: .automatic)
            }
        }
        .onDisappear {
            isMapVisible = false
            location.setHeadingMonitoring(false)
        }
        .onChange(of: location.isAuthorized) { _, authorized in
            if !authorized { orientation = .init(mode: .northUp) }
            camera = authorized ? .userLocation(fallback: .automatic) : .automatic
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { location.refreshAuthorization() }
        }
        .onChange(of: isMapVisible && scenePhase == .active && location.canShowHeading, initial: true) { _, active in
            location.setHeadingMonitoring(active)
        }
        .task(id: unwalkedRequest) {
            unwalkedResult = nil
            guard let request = unwalkedRequest, let area = offlineMaps.area else { return }
            let paths = await WalkRecap.unwalkedPaths(in: area, walked: recording.completedWalks)
            if !Task.isCancelled { unwalkedResult = .init(request: request, paths: paths) }
        }
    }

    @ViewBuilder
    private func trailMap(walks: [Walk]) -> some View {
        if useOfflineMap && offlineMaps.isLoading {
            ProgressView("Opening offline map…")
        } else if useOfflineMap, let area = offlineMaps.area {
            RouteMapView(
                area: area,
                trails: RouteMapView.Trail.saved(walks) + recording.segments.compactMap { segment in
                    guard segment.count > 1 else { return nil }
                    return .init(segment.map(\.coordinate), style: .active)
                },
                pins: offlinePins(for: walks),
                showsLocation: location.isAuthorized,
                focus: offlineFocus,
                unwalkedPaths: currentUnwalkedPaths ?? [],
                orientation: orientation,
                onStopFollowingHeading: stopFollowingHeading
            )
        } else {
            onlineMap(walks: walks)
                .overlay(alignment: .topLeading) {
                    NavigationLink {
                        OfflineMapsView()
                    } label: {
                        Label(offlineMaps.area == nil ? "Offline Maps" : "Offline map ready",
                              systemImage: offlineMaps.area == nil ? "arrow.down.circle" : "checkmark.circle")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(8)
                }
        }
    }

    private var unwalkedRequest: UnwalkedRequest? {
        guard useOfflineMap, showsUnwalkedPaths, let area = offlineMaps.area else { return nil }
        return UnwalkedRequest(
            areaID: area.id,
            walks: recording.completedWalks.map { .init(id: $0.id, segmentCount: $0.segments.count) }
        )
    }

    private var currentUnwalkedPaths: [[OfflineMapCoordinate]]? {
        guard let unwalkedResult, unwalkedResult.request == unwalkedRequest else { return nil }
        return unwalkedResult.paths
    }

    private func offlinePins(for walks: [Walk]) -> [RouteMapView.Pin] {
        walks.flatMap { walk in
            walk.manualSegmentIndices.compactMap { index in
                guard walk.segments.indices.contains(index), walk.segments[index].count == 1,
                      let point = walk.segments[index].first else { return nil }
                return .init(point.coordinate, title: "Saved location", style: .manual)
            }
        }
    }

    private func onlineMap(walks: [Walk]) -> some View {
        Map(position: $camera, interactionModes: [.pan, .pitch, .rotate]) {
            if location.isAuthorized { UserAnnotation() }
            if let area = offlineMaps.area {
                MapPolygon(coordinates: area.bounds.corners)
                    .foregroundStyle(.teal.opacity(0.08))
                    .stroke(.teal, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
            ForEach(walks) { walk in
                ForEach(walk.segments.indices, id: \.self) { index in
                    let segment = walk.segments[index]
                    if walk.manualSegmentIndices.contains(index) {
                        if segment.count > 1 {
                            MapPolyline(coordinates: segment.map(\.coordinate))
                                .stroke(.purple, style: StrokeStyle(lineWidth: 4, dash: [8, 5]))
                        } else if let point = segment.first {
                            Marker("Saved location", coordinate: point.coordinate).tint(.purple)
                        }
                    } else if segment.count > 1 {
                        MapPolyline(coordinates: segment.map(\.coordinate))
                            .stroke(walk.isFavourite ? AppTheme.favouriteTrail : AppTheme.savedTrail, lineWidth: 4)
                    }
                }
            }
            ForEach(recording.segments.indices, id: \.self) { index in
                MapPolyline(coordinates: recording.segments[index].map(\.coordinate))
                    .stroke(AppTheme.accent, lineWidth: 6)
            }
        }
        .mapStyle(satelliteMap ? .imagery : .standard)
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .onMapCameraChange(frequency: .continuous) { visibleCamera = $0.camera }
        .onChange(of: camera) { _, position in
            if position.positionedByUser { stopFollowingHeading() }
        }
        .gesture(ExplorationPinch(zoom: zoomOnlineMap(by:)))
    }

    private func zoomOnlineMap(by scale: CGFloat) {
        guard var current = camera.camera ?? visibleCamera,
              let distance = RouteMapView.zoomedDistance(from: current.distance, scale: scale) else { return }
        stopFollowingHeading()
        current.distance = distance
        camera = .camera(current)
    }

    private func centreOnLocation() {
        if orientation.mode == .followHeading {
            selectOrientation(.followHeading)
        } else if useOfflineMap && offlineMaps.area != nil {
            offlineFocus = RouteMapView.Focus()
        } else {
            camera = .userLocation(fallback: .automatic)
        }
    }

    private func selectOrientation(_ mode: RouteMapView.Orientation.Mode) {
        switch mode {
        case .followHeading:
            guard location.canShowHeading else { return }
            let fallback = visibleCamera.map { MapCameraPosition.camera($0) } ?? .automatic
            camera = .userLocation(followsHeading: true, fallback: fallback)
        case .northUp:
            if var current = camera.camera ?? visibleCamera {
                current.heading = 0
                camera = .camera(current)
            } else if camera.followsUserHeading {
                camera = .userLocation(fallback: .automatic)
            }
        case .browse:
            if camera.followsUserHeading {
                camera = visibleCamera.map { MapCameraPosition.camera($0) } ?? .automatic
            }
        }
        orientation = .init(mode: mode)
    }

    private func stopFollowingHeading() {
        if orientation.mode == .followHeading { selectOrientation(.browse) }
    }

    private func mapPanel(hasSavedTrails: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !location.isAuthorized || location.accuracyAuthorization == .reducedAccuracy {
                LocationPermissionView()
            }

            WalkingControlsView { recapWalkID = $0.id }
                .frame(maxWidth: 320)
                .frame(maxWidth: .infinity)

            LabeledContent("Saved trails") {
                Picker("Saved trails", selection: $trailVisibility) {
                    ForEach(SavedTrailVisibility.allCases, id: \.self) { visibility in
                        Text(visibility.title).tag(visibility)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            .font(.subheadline)

            if recording.state == .idle, let latestWalk = recording.completedWalks.first {
                Button {
                    recapWalkID = latestWalk.id
                } label: {
                    Label(latestWalk.isSavedLocation ? "View Latest Saved Location" : "View Latest Walk Recap", systemImage: "map")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .frame(maxWidth: 320)
                .frame(maxWidth: .infinity)
            }

            if offlineMaps.area != nil {
                Toggle("Show unwalked roads and trails", isOn: Binding(
                    get: { useOfflineMap && showsUnwalkedPaths },
                    set: { enabled in
                        showsUnwalkedPaths = enabled
                        if enabled { useOfflineMap = true }
                    }
                ))
                .font(.subheadline)

                if useOfflineMap && showsUnwalkedPaths {
                    if let paths = currentUnwalkedPaths {
                        Text(paths.isEmpty ? "No unwalked sections found in this area."
                             : "Teal dashes show estimated unwalked sections in your downloaded area.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView("Checking saved walks…")
                            .font(.caption)
                    }
                }
            }

            if hasSavedTrails || !recording.segments.isEmpty {
                DisclosureGroup("Trail colours", isExpanded: $showsTrailColours) {
                    Text("Green for your current walk. Blue for saved walks. Orange for favourites. Purple for manual sections and locations.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
                .font(.footnote)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: 480, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}

private struct MapOrientationMenu: View {
    @Environment(LocationTrackingService.self) private var location
    let mode: RouteMapView.Orientation.Mode
    let select: (RouteMapView.Orientation.Mode) -> Void

    var body: some View {
        Menu {
            Button {
                select(.northUp)
            } label: {
                Label("North Up", systemImage: mode == .northUp ? "checkmark" : "location.north.line")
            }
            Button {
                select(.followHeading)
            } label: {
                Label("Follow Heading", systemImage: mode == .followHeading ? "checkmark" : "location.north.fill")
            }
            .disabled(!location.canShowHeading)
        } label: {
            Image(systemName: mode == .followHeading ? "location.north.circle.fill" : "location.north.circle")
                .rotationEffect(.degrees(location.heading ?? 0))
        }
        .accessibilityLabel("Map orientation")
        .accessibilityValue(accessibilityStatus)
    }

    private var accessibilityStatus: String {
        let orientation = switch mode {
        case .northUp: "North Up"
        case .followHeading: "Follow Heading"
        case .browse: "Browsing"
        }
        guard let heading = location.heading else { return orientation }
        let degrees = Int(heading.rounded()) % 360
        return "\(orientation), facing \(degrees) degrees"
    }
}

private struct ExplorationPinch: UIGestureRecognizerRepresentable {
    let zoom: (CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        UIPinchGestureRecognizer()
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let scale = recognizer.scale
        recognizer.scale = 1
        zoom(scale)
    }
}

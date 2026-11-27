import MapKit
import SwiftUI
import UIKit

struct ManualRouteView: View {
    let walk: Walk?
    private let gaps: [ManualRoute.Gap]

    @Environment(WalkRecordingService.self) private var recording
    @Environment(LocationTrackingService.self) private var location
    @Environment(OfflineMapStore.self) private var offlineMaps
    @Environment(\.dismiss) private var dismiss
    @AppStorage("satelliteMap") private var satelliteMap = false
    @AppStorage("useOfflineMap") private var useOfflineMap = false
    @State private var mapFocus: RouteMapView.Focus?
    @State private var addition: ManualRoute.Addition
    @State private var mode = Mode.move
    @State private var strokes: [[CLLocationCoordinate2D]] = []
    @State private var activeStroke: [CLLocationCoordinate2D] = []
    @State private var lastTouch: CGPoint?
    @State private var visitedAt = Date()
    @State private var enteringCoordinates = false
    @State private var error: String?

    private enum Mode: String, CaseIterable {
        case move = "Move Map"
        case draw = "Draw"
    }

    init(walk: Walk? = nil, gapID: Int? = nil) {
        self.walk = walk
        let gaps = walk.map(ManualRoute.gaps(in:)) ?? []
        self.gaps = gaps
        let initialGap = gapID.flatMap { id in gaps.first { $0.id == id } } ?? gaps.first
        _addition = State(initialValue: initialGap.map { .gap(afterSegment: $0.id) } ?? .extra)
        _mapFocus = State(initialValue: initialGap.map { .init(region: Self.regionForGap($0)) })
    }

    var body: some View {
        VStack(spacing: 0) {
            routeMap
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            controls
        }
        .navigationTitle(walk == nil ? "Add Past Route or Location" : "Edit Route")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if offlineMaps.area != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        finishStroke(keepingPoints: false)
                        useOfflineMap.toggle()
                    } label: {
                        Label(useOfflineMap ? "Switch to Online Map" : "Switch to Offline Map",
                              systemImage: useOfflineMap ? "map.fill" : "map")
                    }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(!recording.storageReady || (selectedGap == nil && strokes.isEmpty) || !activeStroke.isEmpty)
            }
        }
        .sheet(isPresented: $enteringCoordinates) {
            CoordinateEntryView { coordinate in
                guard draftCount < ManualRoute.draftPointLimit else { return }
                strokes.append([coordinate])
                let region = MKCoordinateRegion(center: coordinate, latitudinalMeters: 1_000, longitudinalMeters: 1_000)
                mapFocus = .init(region: region)
            }
        }
        .alert("Could not save route", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
        .onChange(of: addition) { _, _ in
            if let selectedGap {
                mapFocus = .init(region: Self.regionForGap(selectedGap))
            }
        }
        .onChange(of: mode) { _, mode in
            if mode == .move { finishStroke(keepingPoints: false) }
        }
    }

    private var selectedGap: ManualRoute.Gap? {
        guard case .gap(let index) = addition else { return nil }
        return gaps.first { $0.id == index }
    }

    private var draftCount: Int {
        strokes.reduce(activeStroke.count) { $0 + $1.count }
    }

    private var preview: [CLLocationCoordinate2D] {
        let draft = strokes.flatMap { $0 } + activeStroke
        guard let selectedGap else { return draft }
        return [selectedGap.start] + draft + [selectedGap.end]
    }

    @ViewBuilder
    private var routeMap: some View {
        if useOfflineMap && offlineMaps.isLoading {
            ProgressView("Opening offline map…")
        } else {
            RouteMapView(
                area: useOfflineMap ? offlineMaps.area : nil,
                trails: RouteMapView.Trail.saved(walk.map { [$0] } ?? []),
                pins: mapPins,
                showsLocation: location.isAuthorized,
                satelliteMap: satelliteMap,
                preview: preview,
                focus: mapFocus,
                interaction: mode == .move
                    ? .move
                    : .draw(.init(point: appendStrokePoint(at:coordinate:), finish: finishStroke(keepingPoints:)))
            )
        }
    }

    private var mapPins: [RouteMapView.Pin] {
        var pins: [RouteMapView.Pin] = []
        if let walk {
            for (index, segment) in walk.segments.enumerated() where segment.count == 1 {
                let manual = walk.manualSegmentIndices.contains(index)
                pins.append(.init(segment[0].coordinate, title: manual ? "Saved location" : "Recorded point",
                                  style: manual ? .manual : .saved))
            }
        }
        if let selectedGap {
            pins.append(.init(selectedGap.start, title: "Gap start", style: .active))
            pins.append(.init(selectedGap.end, title: "Gap end", style: .favourite))
        } else if let first = preview.first {
            pins.append(.init(first, title: "Added point", style: .draft))
        }
        return pins
    }

    private func appendStrokePoint(at point: CGPoint, coordinate: CLLocationCoordinate2D) {
        if let lastTouch, hypot(lastTouch.x - point.x, lastTouch.y - point.y) < 4 { return }
        guard draftCount < ManualRoute.draftPointLimit,
              CLLocationCoordinate2DIsValid(coordinate) else { return }
        lastTouch = point
        activeStroke.append(coordinate)
    }

    private func finishStroke(keepingPoints: Bool) {
        if keepingPoints && !activeStroke.isEmpty { strokes.append(activeStroke) }
        activeStroke = []
        lastTouch = nil
    }

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if walk == nil {
                    DatePicker("Date visited", selection: $visitedAt, in: ...Date(), displayedComponents: .date)
                } else if !gaps.isEmpty {
                    Picker("Edit", selection: $addition) {
                        ForEach(Array(gaps.enumerated()), id: \.element.id) { number, gap in
                            Text("Fill gap \(number + 1)").tag(ManualRoute.Addition.gap(afterSegment: gap.id))
                        }
                        Text("Add separate section or point").tag(ManualRoute.Addition.extra)
                    }
                    .disabled(draftCount > 0)
                }

                Picker("Map mode", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }
                .pickerStyle(.segmented)

                Text(instructions)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ViewThatFits(in: .horizontal) {
                    HStack { editButtons }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading) { editButtons }
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .frame(maxWidth: 500)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 200)
        .background(.regularMaterial)
    }

    private var instructions: String {
        if draftCount >= ManualRoute.draftPointLimit { return "Point limit reached. Save this section before drawing more." }
        if mode == .move { return "Drag with one finger to move the map. Pinch to zoom. Enter coordinates if the map background is unavailable." }
        if selectedGap != nil { return "Trace the gap with one finger. Drag or pinch with two fingers to move or zoom the map." }
        return "Tap or draw with one finger. Drag or pinch with two fingers to move or zoom the map."
    }

    @ViewBuilder
    private var editButtons: some View {
        Button("Undo", systemImage: "arrow.uturn.backward") {
            if !strokes.isEmpty { strokes.removeLast() }
        }
        .disabled(strokes.isEmpty)
        Button("Enter Coordinates", systemImage: "location") { enteringCoordinates = true }
            .disabled(draftCount >= ManualRoute.draftPointLimit)
    }

    private func save() {
        do {
            try recording.saveManualRoute(editing: walk, addition: addition,
                                          points: strokes.flatMap { $0 }, visitedAt: visitedAt)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private nonisolated static func regionForGap(_ gap: ManualRoute.Gap) -> MKCoordinateRegion {
        let metres = max(400, RouteGeometry.distance(from: gap.start, to: gap.end) * 1.7)
        return MKCoordinateRegion(center: gap.midpoint, latitudinalMeters: metres, longitudinalMeters: metres)
    }
}

final class RouteDrawingTouchView: UIView {
    var onPoint: ((CGPoint) -> Void)?
    var onStrokeFinished: ((Bool) -> Void)?
    var onPinch: ((CGFloat) -> Void)?
    var onPan: ((CGPoint, CGPoint) -> Void)?
    private var fingersDown: Set<UITouch> = []
    private var multiTouchSequence = false
    private var previousMidpoint: CGPoint?

    private var twoFingerMidpoint: CGPoint? {
        guard fingersDown.count == 2 else { return nil }
        let points = fingersDown.map { $0.location(in: self) }
        return CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.cancelsTouchesInView = false
        pinch.delaysTouchesBegan = false
        pinch.delaysTouchesEnded = false
        addGestureRecognizer(pinch)
    }

    required init?(coder: NSCoder) { nil }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        fingersDown.formUnion(touches)
        if fingersDown.count > 1 {
            if !multiTouchSequence { onStrokeFinished?(false) }
            // Keep drawing disabled until every finger in the map gesture has lifted.
            multiTouchSequence = true
            previousMidpoint = twoFingerMidpoint
        } else {
            sample(touches)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if multiTouchSequence {
            if let midpoint = twoFingerMidpoint {
                if let previousMidpoint, previousMidpoint != midpoint {
                    onPan?(previousMidpoint, midpoint)
                }
                previousMidpoint = midpoint
            }
        } else {
            sample(touches)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if !multiTouchSequence && fingersDown.count == 1 {
            sample(touches)
            onStrokeFinished?(true)
        }
        release(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        onStrokeFinished?(false)
        multiTouchSequence = true
        release(touches)
    }

    private func sample(_ touches: Set<UITouch>) {
        guard !multiTouchSequence, fingersDown.count == 1,
              let finger = fingersDown.first, touches.contains(finger) else { return }
        onPoint?(finger.location(in: self))
    }

    private func release(_ touches: Set<UITouch>) {
        fingersDown.subtract(touches)
        previousMidpoint = twoFingerMidpoint
        if fingersDown.isEmpty { multiTouchSequence = false }
    }

    @objc private func handlePinch(_ pinch: UIPinchGestureRecognizer) {
        guard pinch.state == .began || pinch.state == .changed else { return }
        onPinch?(pinch.scale)
        pinch.scale = 1
    }
}

private struct CoordinateEntryView: View {
    let add: (CLLocationCoordinate2D) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var latitude = ""
    @State private var longitude = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Latitude", text: $latitude).keyboardType(.numbersAndPunctuation)
                    TextField("Longitude", text: $longitude).keyboardType(.numbersAndPunctuation)
                } footer: {
                    Text("Use decimal degrees, for example −36.23 and 149.12.")
                }
            }
            .navigationTitle("Enter Coordinates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add Point") {
                        guard let coordinate else { return }
                        add(coordinate)
                        dismiss()
                    }
                    .disabled(coordinate == nil)
                }
            }
        }
    }

    private var coordinate: CLLocationCoordinate2D? {
        guard let lat = decimal(latitude), let lon = decimal(longitude) else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    private func decimal(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "−", with: "-"))
    }
}

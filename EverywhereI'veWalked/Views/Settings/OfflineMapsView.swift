import MapKit
import SwiftUI

struct OfflineMapsView: View {
    @Environment(OfflineMapStore.self) private var maps
    @Environment(LocationTrackingService.self) private var location
    @Environment(WalkRecordingService.self) private var recording
    @AppStorage("useOfflineMap") private var useOfflineMap = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var center = CLLocationCoordinate2D(latitude: -33, longitude: 147)
    @State private var kilometres = 5
    @State private var requestedBounds: OfflineMapBounds?
    @State private var confirmRemove = false
    @State private var hasPositionedMap = false

    private var selection: OfflineMapBounds? {
        OfflineMapBounds(center: center, kilometres: kilometres)
    }

    var body: some View {
        Form {
            Section("Saved area") {
                if maps.isLoading {
                    ProgressView("Opening offline map…")
                } else if let area = maps.area {
                    Label("Ready offline", systemImage: "checkmark.circle")
                    LabeledContent("Storage", value: maps.bytes.formatted(.byteCount(style: .file)))
                    LabeledContent("Downloaded", value: area.downloadedAt.formatted(date: .abbreviated, time: .omitted))
                    Toggle("Use in Map and Edit Route", isOn: $useOfflineMap)
                    Button("Remove Download", role: .destructive) { confirmRemove = true }
                        .disabled(maps.isDownloading)
                } else {
                    Text("No area downloaded")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                selectionMap
                    .frame(height: 245)
                    .listRowInsets(EdgeInsets())
                Picker("Area width", selection: $kilometres) {
                    Text("5 km").tag(5)
                    Text("10 km").tag(10)
                }

                if maps.isDownloading {
                    ProgressView("Downloading roads and trails…")
                    Button("Cancel Download", role: .cancel) { requestedBounds = nil }
                } else {
                    Button(maps.area == nil ? "Download This Area" : "Replace Download",
                           systemImage: "arrow.down.circle") {
                        requestedBounds = selection
                    }
                    .disabled(selection == nil || maps.isLoading || requestedBounds != nil)
                }

                if selection == nil {
                    Text("Choose an area away from the poles or the international date line.")
                        .font(.footnote)
                }
                if let message = maps.message {
                    Text(message)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Choose an area")
            } footer: {
                Text("Move the map until the outlined area covers your walk. One area is saved at a time. A replacement keeps your old download until the new one is ready.")
            }

            Section {
                Link(OfflineMapArea.attribution, destination: OfflineMapArea.sourceURL)
            } footer: {
                Text("The offline map shows mapped roads and trails. Solid grey lines are roads. Dashed brown lines are paths and tracks. The download sends the selected map area to the Overpass service.")
            }
        }
        .navigationTitle("Offline Maps")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { positionSelectionMap() }
        .task(id: requestedBounds) {
            guard let requestedBounds else { return }
            let previousID = maps.area?.id
            await maps.download(requestedBounds)
            guard self.requestedBounds == requestedBounds else { return }
            if let area = maps.area, area.id != previousID {
                useOfflineMap = true
            }
            self.requestedBounds = nil
        }
        .confirmationDialog("Remove the offline map?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove Download", role: .destructive) {
                maps.remove()
                if maps.area == nil { useOfflineMap = false }
            }
        } message: {
            Text("This removes the downloaded roads and trails. Your recorded routes stay saved.")
        }
    }

    private var selectionMap: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom]) {
            if location.isAuthorized { UserAnnotation() }
            if let selection {
                MapPolygon(coordinates: selection.corners)
                    .foregroundStyle(.blue.opacity(0.16))
                    .stroke(.blue, lineWidth: 2)
            }
        }
        .mapControls { MapUserLocationButton() }
        .onMapCameraChange(frequency: .onEnd) { context in
            center = context.region.center
        }
    }

    private func positionSelectionMap() {
        guard !hasPositionedMap else { return }
        hasPositionedMap = true
        if let bounds = maps.area?.bounds {
            center = bounds.region.center
            camera = .region(bounds.region)
        } else if let last = recording.completedWalks.first?.segments.last?.last {
            center = last.coordinate
            camera = .region(MKCoordinateRegion(center: center, latitudinalMeters: 12_000, longitudinalMeters: 12_000))
        } else {
            let region = MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: 6, longitudeDelta: 7))
            camera = location.isAuthorized ? .userLocation(fallback: .region(region)) : .region(region)
        }
    }
}

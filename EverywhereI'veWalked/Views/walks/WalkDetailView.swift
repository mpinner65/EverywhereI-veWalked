import SwiftUI
import MapKit

struct WalkDetailView: View {
    let walk: Walk
    @Environment(WalkRecordingService.self) private var recording
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var updateError: String?
    private var currentWalk: Walk { recording.completedWalks.first { $0.id == walk.id } ?? walk }
    @State private var exporting = false
    @State private var document: WalkExportDocument?
    @State private var exportStatus: String?
    @State private var recap: WalkRecap?
    @State private var gapToEdit: Int?

    var body: some View {
        let gaps = ManualRoute.gaps(in: currentWalk)
        routeMap(gaps: gaps)
            .safeAreaInset(edge: .bottom) {
                recapPanel(gaps: gaps)
            }
            .navigationDestination(item: $gapToEdit) { id in
                ManualRouteView(walk: currentWalk, gapID: id)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    historyActions
                }
            }
            .task(id: "\(walk.id)-\(currentWalk.segments.count)") {
                let updated = currentWalk
                recap = nil
                guard !updated.isSavedLocation else { return }
                let earlierWalks = recording.completedWalks.filter {
                    $0.id != updated.id && $0.startedAt < updated.startedAt
                }
                let result = await WalkRecap.compare(updated, with: earlierWalks)
                if !Task.isCancelled { recap = result }
            }
            .confirmationDialog("Delete this walk?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Walk", role: .destructive) {
                    do { try recording.deleteWalk(id: walk.id); dismiss() }
                    catch { updateError = error.localizedDescription }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes its trail, history entry and contribution to statistics. A previously saved backup can restore it.")
            }
            .alert("Could not update walk", isPresented: Binding(get: { updateError != nil }, set: { if !$0 { updateError = nil } })) {
                Button("OK", role: .cancel) { updateError = nil }
            } message: { Text(updateError ?? "") }
            .fileExporter(isPresented: $exporting, document: document,
                          contentType: WalkExportDocument.gpxType,
                          defaultFilename: "Walk-\(walk.id.uuidString).gpx") { result in
                switch result {
                case .success: exportStatus = "GPX saved to Files."
                case .failure(let error): exportStatus = error.localizedDescription
                }
            }
            .navigationTitle(currentWalk.isSavedLocation ? "Saved Location" : "Walk Recap")
            .navigationBarTitleDisplayMode(.inline)
    }

    private func routeMap(gaps: [ManualRoute.Gap]) -> some View {
        Map {
            if let recap {
                ForEach(recap.lines.indices, id: \.self) { index in
                    let line = recap.lines[index]
                    MapPolyline(coordinates: line.coordinates)
                        .stroke(
                            line.isNew ? Color.green : Color.gray,
                            style: StrokeStyle(
                                lineWidth: line.isNew ? 6 : 4,
                                lineCap: .round,
                                dash: line.isNew ? [] : [6, 5]
                            )
                        )
                }
            } else {
                ForEach(currentWalk.segments.indices, id: \.self) { index in
                    if currentWalk.segments[index].count > 1 {
                        MapPolyline(coordinates: currentWalk.segments[index].map(\.coordinate))
                            .stroke(currentWalk.isFavourite ? AppTheme.favouriteTrail : AppTheme.savedTrail, lineWidth: 5)
                    }
                }
            }

            if !currentWalk.isSavedLocation, let point = currentWalk.segments.first?.first {
                Marker("Start", coordinate: point.coordinate).tint(AppTheme.accent)
            }
            ForEach(Array(gaps.enumerated()), id: \.element.id) { index, gap in
                Annotation("Gap \(index + 1)", coordinate: gap.midpoint) {
                    Button {
                        gapToEdit = gap.id
                    } label: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fix gap \(index + 1)")
                }
            }
            ForEach(currentWalk.segments.indices, id: \.self) { index in
                if currentWalk.manualSegmentIndices.contains(index),
                   currentWalk.segments[index].count == 1,
                   let point = currentWalk.segments[index].first {
                    Marker("Saved location", coordinate: point.coordinate).tint(.purple)
                }
            }
        }
    }

    private func recapPanel(gaps: [ManualRoute.Gap]) -> some View {
        VStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack { walkMetrics }
                    .fixedSize(horizontal: true, vertical: false)
                VStack { walkMetrics }
            }
            .frame(maxWidth: .infinity)

            if let recap, !recap.lines.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { routeLegend }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) { routeLegend }
                }
                .font(.caption)
            }

            Text(recapStatus)
                .font(.caption)
                .foregroundStyle(.secondary)

            if !currentWalk.isSavedLocation {
                ViewThatFits(in: .horizontal) {
                    HStack { routeActions(gaps: gaps) }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack { routeActions(gaps: gaps) }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(.regularMaterial)
    }

    @ViewBuilder
    private func routeActions(gaps: [ManualRoute.Gap]) -> some View {
        NavigationLink {
            ManualRouteView(walk: currentWalk)
        } label: {
            Label("Edit Route", systemImage: "pencil.line")
        }
        if !gaps.isEmpty {
            Menu("Fix Gap", systemImage: "exclamationmark.triangle") {
                ForEach(Array(gaps.enumerated()), id: \.element.id) { index, gap in
                    Button("Gap \(index + 1)") { gapToEdit = gap.id }
                }
            }
        }
    }

    @ViewBuilder
    private var walkMetrics: some View {
        if currentWalk.isSavedLocation {
            Text(currentWalk.startedAt, format: .dateTime.day().month().year())
                .font(.headline)
        } else {
            StatCard(title: "Distance", value: String(format: "%.2f km", currentWalk.distance / 1_000))
            if let recap, !recap.lines.isEmpty {
                StatCard(title: "New ground", value: newDistanceText(recap.newDistance))
            }
            if currentWalk.duration > 0 || currentWalk.manualSegmentIndices.isEmpty {
                StatCard(title: "Walking time", value: durationText(currentWalk.duration))
            }
        }
    }

    @ViewBuilder
    private var routeLegend: some View {
        Label {
            Text("New path")
        } icon: {
            Image(systemName: "minus").foregroundStyle(Color.green)
        }
        Label("Familiar path", systemImage: "ellipsis")
    }

    private var recapStatus: String {
        if let exportStatus { return exportStatus }
        if currentWalk.isSavedLocation { return "Added manually" }
        guard let recap else { return "Comparing with earlier walks…" }
        if recap.lines.isEmpty { return "Too few usable points to show a route." }
        return currentWalk.manualSegmentIndices.isEmpty
            ? "Based on your earlier saved walks" : "Includes manually added points or sections"
    }

    private func newDistanceText(_ metres: Double) -> String {
        if metres >= 1_000 {
            return (metres / 1_000).formatted(.number.precision(.fractionLength(2))) + " km"
        }
        return metres.formatted(.number.precision(.fractionLength(0))) + " m"
    }

    @ViewBuilder
    private var historyActions: some View {
        Button {
            do { try recording.setFavourite(id: walk.id, isFavourite: !currentWalk.isFavourite) }
            catch { updateError = error.localizedDescription }
        } label: {
            Image(systemName: currentWalk.isFavourite ? "star.fill" : "star")
        }
        .accessibilityLabel(currentWalk.isFavourite ? "Remove from favourites" : "Add to favourites")
        .tint(currentWalk.isFavourite ? AppTheme.favouriteTrail : AppTheme.accent)

        Button("Export GPX", systemImage: "square.and.arrow.up") {
            document = WalkExportDocument(data: WalkExport.gpx(currentWalk))
            exporting = true
        }

        Menu {
            Button("Delete Walk", systemImage: "trash", role: .destructive) { confirmDelete = true }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Walk actions")
    }
}

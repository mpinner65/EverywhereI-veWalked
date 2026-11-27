import SwiftUI

struct WalkingControlsView: View {
    let onFinish: (Walk) -> Void

    @Environment(WalkRecordingService.self) private var recording
    @Environment(LocationTrackingService.self) private var location
    @State private var confirmFinish = false

    var body: some View {
        VStack(spacing: 10) {
            if recording.state == .idle {
                Button(action: recording.start) {
                    Label("Start Walking", systemImage: "figure.walk")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canStart)
            } else {
                Text(recording.state == .paused ? "Walk paused" : "Recording your walk")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ViewThatFits(in: .horizontal) {
                    HStack {
                        walkActions
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    VStack {
                        walkActions
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .frame(maxWidth: .infinity, alignment: .leading)

                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let distance = String(format: "%.2f km", recording.distance / 1_000)
                    let time = durationText(recording.elapsed(at: context.date))
                    VStack(alignment: .leading, spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 20) {
                                walkMetrics(distance: distance, time: time)
                            }
                            .fixedSize(horizontal: true, vertical: false)

                            VStack(alignment: .leading, spacing: 8) {
                                walkMetrics(distance: distance, time: time)
                            }
                        }

                        if recording.state == .recording {
                            gpsStatusLabel(recording.gpsStatus(at: context.date))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Text(recording.backgroundModeAvailable
                     ? "Recording can continue while the screen is locked."
                     : "Keep the app open while recording.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error = recording.storageError {
                Text(error).font(.footnote).foregroundStyle(.red)
                Button("Retry Saving", action: recording.retrySaving)
            }
            if let message = recording.message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Finish this walk?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Finish Walk") {
                if let walk = recording.finish() { onFinish(walk) }
            }
            Button("Keep Walking", role: .cancel) {}
        } message: {
            Text("Your completed trail will be saved and remain visible when you reopen the app.")
        }
    }

    @ViewBuilder
    private var walkActions: some View {
        if recording.state == .paused {
            Button("Resume", systemImage: "play.fill", action: recording.resume)
                .disabled(!canStart)
        } else {
            Button("Pause", systemImage: "pause.fill") { recording.pause() }
        }
        Button("Finish", systemImage: "stop.fill") { confirmFinish = true }
    }

    @ViewBuilder
    private func walkMetrics(distance: String, time: String) -> some View {
        StatCard(title: "Distance", value: distance)
        StatCard(title: "Walking time", value: time)
    }

    private func gpsStatusLabel(_ status: WalkRecordingService.GPSStatus) -> some View {
        let title: LocalizedStringKey
        let icon: String
        let colour: Color
        switch status {
        case .waiting:
            title = "Waiting for GPS"
            icon = "location"
            colour = .secondary
        case .recording:
            title = "Recording"
            icon = "location.fill"
            colour = AppTheme.accent
        case .weak:
            title = "Weak GPS"
            icon = "exclamationmark.triangle.fill"
            colour = .orange
        }
        return Label(title, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(colour)
    }

    private var canStart: Bool {
        recording.storageReady && recording.storageError == nil && location.isAuthorized && location.accuracyAuthorization == .fullAccuracy
    }
}

func durationText(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds))
    return String(format: "%02d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
}

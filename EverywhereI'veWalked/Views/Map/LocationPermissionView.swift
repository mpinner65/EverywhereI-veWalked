import SwiftUI

struct LocationPermissionView: View {
    @Environment(LocationTrackingService.self) private var location

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                location.authorizationStatus == .notDetermined
                    ? "Everywhere I've Walked uses your location to record your walks and show your trails on the map."
                    : location.statusMessage,
                systemImage: location.isAuthorized ? "location" : "location.slash"
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if location.authorizationStatus == .notDetermined {
                Button("Continue", action: location.requestAuthorization)
                    .buttonStyle(.borderedProminent)
            } else if location.authorizationStatus == .denied {
                Button("Open Settings", action: location.openSettings)
            } else if location.isAuthorized && location.accuracyAuthorization == .reducedAccuracy {
                Button("Enable Precise Location in Settings", action: location.openSettings)
            }
        }
    }
}

import SwiftUI

@main
struct EverywhereIveWalkedApp: App {
    @State private var location = LocationTrackingService()
    @State private var recording = WalkRecordingService()
    @State private var offlineMaps = OfflineMapStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environment(location)
                .environment(recording)
                .environment(offlineMaps)
                .task { await offlineMaps.restore() }
                .tint(AppTheme.accent)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        recording.enteredBackground()
                    } else if phase == .active {
                        location.refreshAuthorization()
                        recording.refreshAccess()
                    }
                }
        }
    }
}

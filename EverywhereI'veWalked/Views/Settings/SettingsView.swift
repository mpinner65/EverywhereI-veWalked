import SwiftUI

struct SettingsView: View {
    @Environment(LocationTrackingService.self) private var location
    @Environment(WalkRecordingService.self) private var recording
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("satelliteMap") private var satelliteMap = false

    var body: some View {
        Form {
            Section("Map appearance") {
                Toggle("Satellite map", isOn: $satelliteMap)
                NavigationLink("Offline Maps") { OfflineMapsView() }
            }
            Section("Location") {
                LocationPermissionView()
                Text("GPS can record without mobile data or Wi-Fi. A weak satellite signal can leave gaps. Download an offline map to see roads and trails without a connection. Saved routes and manual edits stay on this device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                NavigationLink("Import & Export") { BackupView() }
            } header: {
                Text("Files")
            } footer: {
                Text("Import routes, export GPX files, or make and restore a JSON backup.")
            }
            Section("Privacy & support") {
                NavigationLink("Privacy Policy") { PrivacyPolicyView() }
                Link("Contact Support", destination: URL(string: "mailto:matthew.pinner@hotmail.com")!)
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
            }
            Section("Your walking data") {
                Text(recording.backgroundModeAvailable
                     ? "Start a walk with the app open. Recording continues in the background with a location indicator. Tap Pause or Finish to stop updates."
                     : "Keep the app open while recording. Background recording is unavailable.")
                Text("After a force-quit or restart, reopen the app to recover your walk as paused.")
                Text("Completed trails stay on this device. Use Import & Export to keep a copy before deleting the app.")
            }
        }
        .listSectionSpacing(.compact)
        .navigationTitle("Settings")
        .onAppear { location.refreshAuthorization() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { location.refreshAuthorization() }
        }
    }
}

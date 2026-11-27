import SwiftUI

struct PrivacyPolicyView: View {
    var body: some View {
        List {
            Section("Location and walking data") {
                Text("Everywhere I’ve Walked uses location permission to show your position and record a route after you tap Start Walking or Resume. Recording may continue while the screen is locked or the app is in the background. Pause or Finish stops recording updates. Force-quitting stops recording; an unfinished walk can be recovered as paused.")
            }
            Section("Saved on your device") {
                Text("Walk coordinates, GPS timestamps and accuracy, start dates, distance, walking time and favourites are saved locally on your device. Your map preference is also stored locally. The app does not send your walk history to the developer, and it has no accounts, advertising or third-party analytics SDKs.")
            }
            Section("Apple services") {
                Text("The app uses Apple Maps and Core Location. Apple may process information to provide its mapping and location services under Apple’s privacy policies. Device backups and files you choose to save in iCloud Drive are managed by Apple according to your settings.")
            }
            Section("Offline map downloads") {
                Text("When you download an offline map, the app sends the boundaries of the selected area to the public Overpass API to retrieve OpenStreetMap road and trail data. The service receives the request and your IP address. Your recorded walks are stored separately on your device.")
                Link("OpenStreetMap data licence", destination: OfflineMapArea.sourceURL)
            }
            Section("Export and backup") {
                Text("GPX exports and app backups contain location history. Files leave the app only when you choose an export destination. A service or person you share them with may handle them under its own policies. The app does not automatically upload your walk database or synchronise walks between devices.")
            }
            Section("Retention, deletion and permission") {
                Text("Completed walks remain on your device until you delete them in Walks or remove the app. Unfinished walks are checkpointed for recovery. You can revoke location access in iPhone or iPad Settings. Deleting a walk or the app does not delete copies already exported, device backups or files in cloud storage; manage those copies separately.")
            }
            Section("Support") {
                Text("If you contact matthew.pinner@hotmail.com, the developer receives your email address and any information you choose to send. This information is used to answer your request and is retained only while needed for support or applicable obligations. Do not send route files unless you want to share them. You may email to request deletion of support correspondence.")
            }
            Section("Contact and updates") {
                Text("For privacy questions, contact matthew.pinner@hotmail.com. This policy describes version 1.0. Material changes to data practices will be reflected in an updated policy. Last updated 9 November 2026.")
            }
            Section {
                Link("Apple Privacy Policy", destination: URL(string: "https://www.apple.com/legal/privacy/")!)
            }
        }
        .navigationTitle("Privacy Policy")
    }
}

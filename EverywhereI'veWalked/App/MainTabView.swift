import SwiftUI

struct MainTabView: View {
    var body: some View {
        TabView {
            NavigationStack { ExplorationMapView() }
                .tabItem { Label("Map", systemImage: "map") }
            NavigationStack { WalkHistoryView() }
                .tabItem { Label("Walks", systemImage: "figure.walk") }
            NavigationStack { StatsView() }
                .tabItem { Label("Stats", systemImage: "chart.bar") }
            NavigationStack { SettingsView() }
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

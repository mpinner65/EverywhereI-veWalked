import SwiftUI

struct WalkHistoryView: View {
    @Environment(WalkRecordingService.self) private var recording
    @State private var favouritesOnly = false
    @State private var pendingDelete: Walk?
    @State private var confirmDelete = false
    @State private var updateError: String?

    private var visibleWalks: [Walk] {
        recording.completedWalks.filter { !favouritesOnly || $0.isFavourite }
    }

    var body: some View {
        Group {
            if visibleWalks.isEmpty {
                emptyHistory
            } else {
                walkList
            }
        }
        .navigationTitle("Walks")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    BackupView()
                } label: {
                    Label("Import & Export", systemImage: "arrow.up.arrow.down")
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink {
                    ManualRouteView()
                } label: {
                    Label("Add Past Route or Location", systemImage: "plus")
                }
                Menu {
                    Button("All Walks") { favouritesOnly = false }
                    Button("Favourites Only") { favouritesOnly = true }
                } label: {
                    Label(favouritesOnly ? "Favourites Only" : "Filter Walks", systemImage: "line.3.horizontal.decrease.circle")
                }
            }
        }
        .confirmationDialog("Delete this walk?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Walk", role: .destructive) {
                guard let walk = pendingDelete else { return }
                do { try recording.deleteWalk(id: walk.id) }
                catch { updateError = error.localizedDescription }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("This removes its trail and history entry and updates your statistics. A previously saved backup can restore it.")
        }
        .alert("Could not update walk", isPresented: Binding(get: { updateError != nil }, set: { if !$0 { updateError = nil } })) {
            Button("OK", role: .cancel) { updateError = nil }
        } message: { Text(updateError ?? "") }
    }

    private var emptyHistory: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 8) {
                    Image(systemName: favouritesOnly ? "star" : "figure.walk")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(favouritesOnly ? "No favourite walks yet" : "No completed walks yet")
                        .font(.headline)
                    Text(favouritesOnly ? "Open a walk and tap its star." : "Record a walk or tap + to add a past route or location.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .frame(maxWidth: 360)
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16))
                .accessibilityElement(children: .combine)
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var walkList: some View {
        List {
            Section {
                ForEach(visibleWalks) { walk in
                    NavigationLink { WalkDetailView(walk: walk) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(walk.startedAt, format: .dateTime.day().month().hour().minute())
                                Text(walk.isSavedLocation ? "Saved location"
                                     : String(format: "%.2f km", walk.distance / 1_000) + " · " + durationText(walk.duration))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            if walk.isFavourite {
                                Image(systemName: "star.fill").foregroundStyle(AppTheme.favouriteTrail)
                                    .accessibilityLabel("Favourite walk")
                            }
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            pendingDelete = walk
                            confirmDelete = true
                        }
                        Button(walk.isFavourite ? "Unfavourite" : "Favourite", systemImage: "star") {
                            do { try recording.setFavourite(id: walk.id, isFavourite: !walk.isFavourite) }
                            catch { updateError = error.localizedDescription }
                        }.tint(AppTheme.favouriteTrail)
                    }
                }
            } footer: {
                Text("Tap a saved walk to open its recap. Walks and trails are saved on this device.")
            }
        }
    }
}

import SwiftUI

struct StatsView: View {
    @Environment(WalkRecordingService.self) private var recording
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var lifetimeColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12),
              count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let stats = WalkStatistics(walks: recording.completedWalks, now: context.date)
            List {
                if !recording.storageReady {
                    Section {
                        Label("Saved walks could not be loaded", systemImage: "exclamationmark.triangle")
                        Text(recording.storageError ?? "Try loading your saved walks again.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Retry", action: recording.retrySaving)
                    }
                } else {
                    Section("Lifetime") {
                        LazyVGrid(columns: lifetimeColumns, spacing: 16) {
                            metric("Distance walked", value: kilometres(stats.lifetime.distance), icon: "figure.walk")
                            metric("Walking time", value: durationText(stats.lifetime.duration), icon: "clock")
                            metric("Completed walks", value: stats.lifetime.count.formatted(), icon: "map")
                            metric("Longest walk", value: kilometres(stats.lifetime.longestDistance), icon: "flag")
                        }
                        .frame(maxWidth: 440)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Section("Recent activity") {
                        period("Today", totals: stats.today)
                        period("This week", totals: stats.week)
                        period("This month", totals: stats.month)
                    }
                    Section {
                        if stats.lifetime.count == 0 {
                            Label("Your first walk starts on the Map tab", systemImage: "figure.walk")
                        }
                        Text("Totals include completed, saved walks. Each walk counts toward the day, week and month it started, using your device’s calendar and time zone.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("Your current or paused walk will count after you finish it.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .listSectionSpacing(.compact)
        }
        .navigationTitle("Stats")
    }

    private func kilometres(_ metres: Double) -> String {
        (metres / 1_000).formatted(.number.precision(.fractionLength(2))) + " km"
    }

    private func metric(_ title: String, value: String, icon: String) -> some View {
        VStack(spacing: 4) {
            Label(title, systemImage: icon)
                .labelStyle(.titleAndIcon)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .monospacedDigit()
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func period(_ title: String, totals: WalkTotals) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            let distance = Text(kilometres(totals.distance)).monospacedDigit()
            let time = Text(durationText(totals.duration)).monospacedDigit()
            ViewThatFits(in: .horizontal) {
                Text("\(distance) · \(time)")
                    .fixedSize(horizontal: true, vertical: false)

                VStack(alignment: .leading, spacing: 4) {
                    distance
                    time
                }
            }
            Text(totals.count == 1 ? "1 walk" : "\(totals.count.formatted()) walks")
                .font(.caption).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

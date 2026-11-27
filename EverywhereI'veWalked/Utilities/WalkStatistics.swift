import Foundation

struct WalkTotals {
    let count: Int
    let distance: Double
    let duration: TimeInterval
    let longestDistance: Double

    init(walks: [Walk]) {
        count = walks.count
        distance = walks.reduce(0) { $0 + $1.distance }
        duration = walks.reduce(0) { $0 + $1.duration }
        longestDistance = walks.map(\.distance).max() ?? 0
    }
}

struct WalkStatistics {
    let lifetime: WalkTotals
    let today: WalkTotals
    let week: WalkTotals
    let month: WalkTotals

    init(walks: [Walk], now: Date = Date(), calendar: Calendar = .current) {
        let walks = walks.filter { !$0.isSavedLocation }
        // Group whole walks by start date. Calendar intervals respect time zones and DST.
        func totals(in component: Calendar.Component) -> WalkTotals {
            guard let interval = calendar.dateInterval(of: component, for: now) else {
                return WalkTotals(walks: [])
            }
            return WalkTotals(walks: walks.filter {
                $0.startedAt >= interval.start && $0.startedAt < interval.end && $0.startedAt <= now
            })
        }
        lifetime = WalkTotals(walks: walks.filter { $0.startedAt <= now })
        today = totals(in: .day)
        week = totals(in: .weekOfYear)
        month = totals(in: .month)
    }
}

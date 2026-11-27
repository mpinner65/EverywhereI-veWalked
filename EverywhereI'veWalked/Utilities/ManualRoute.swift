import CoreLocation

nonisolated enum ManualRoute {
    enum Addition: Hashable {
        case extra
        case gap(afterSegment: Int)
    }

    struct Gap: Identifiable {
        let id: Int
        let start: CLLocationCoordinate2D
        let end: CLLocationCoordinate2D

        var midpoint: CLLocationCoordinate2D {
            RouteGeometry.intermediateCoordinate(from: start, to: end, fraction: 0.5)
        }
    }

    static let draftPointLimit = 4_000

    static func gaps(in walk: Walk) -> [Gap] {
        walk.segments.indices.dropLast().compactMap { index in
            guard !walk.manualSegmentIndices.contains(index),
                  !walk.manualSegmentIndices.contains(index + 1),
                  let start = walk.segments[index].last?.coordinate,
                  let end = walk.segments[index + 1].first?.coordinate,
                  RouteGeometry.distance(from: start, to: end) >= 1 else { return nil }
            return Gap(id: index, start: start, end: end)
        }
    }

    static func apply(
        to walk: Walk?, addition: Addition, draft: [CLLocationCoordinate2D], visitedAt: Date
    ) throws -> Walk {
        guard draft.count <= draftPointLimit,
              draft.allSatisfy(CLLocationCoordinate2DIsValid),
              visitedAt.timeIntervalSinceReferenceDate.isFinite else {
            throw EditError.invalid("Some route points or the visit date are invalid.")
        }
        var segments = walk?.segments ?? []
        let insertIndex: Int
        let coordinates: [CLLocationCoordinate2D]
        switch addition {
        case .extra:
            insertIndex = segments.count
            coordinates = draft
        case .gap(let afterSegment):
            guard let walk, let gap = gaps(in: walk).first(where: { $0.id == afterSegment }) else {
                throw EditError.invalid("This gap is unavailable. Reopen the walk and try again.")
            }
            insertIndex = afterSegment + 1
            coordinates = [gap.start] + draft + [gap.end]
        }
        guard let first = coordinates.first else {
            throw EditError.invalid("Add a point on the map or enter coordinates.")
        }

        var points = [manualPoint(first, index: 0)]
        var previous = first
        var addedDistance = 0.0
        for coordinate in coordinates.dropFirst() {
            let distance = RouteGeometry.distance(from: previous, to: coordinate)
            guard distance >= 1 else { continue }
            guard distance <= 100_000 else {
                throw EditError.invalid("Add intermediate points where the route spans more than 100 km.")
            }

            // Keep sparse additions compatible with the recap's short-edge comparison.
            let steps = max(1, Int(ceil(distance / 150)))
            guard points.count + steps <= 100_000 else {
                throw EditError.invalid("This section is too large. Save a shorter section first.")
            }
            for step in 1..<steps {
                let middle = RouteGeometry.intermediateCoordinate(
                    from: previous, to: coordinate, fraction: Double(step) / Double(steps)
                )
                points.append(manualPoint(middle, index: points.count, kind: .interpolated))
            }
            points.append(manualPoint(coordinate, index: points.count))
            addedDistance += distance
            previous = coordinate
        }

        segments.insert(points, at: insertIndex)
        var manualIndices = Set((walk?.manualSegmentIndices ?? []).map {
            $0 >= insertIndex ? $0 + 1 : $0
        })
        manualIndices.insert(insertIndex)
        return Walk(
            id: walk?.id ?? UUID(),
            startedAt: walk?.startedAt ?? visitedAt,
            duration: walk?.duration ?? 0,
            distance: (walk?.distance ?? 0) + addedDistance,
            segments: segments,
            isFavourite: walk?.isFavourite ?? false,
            manualSegmentIndices: manualIndices
        )
    }

    private static func manualPoint(
        _ coordinate: CLLocationCoordinate2D, index: Int,
        kind: WalkPoint.GPXKind = .inferred(recordedTime: nil)
    ) -> WalkPoint {
        WalkPoint(
            latitude: coordinate.latitude, longitude: coordinate.longitude,
            timestamp: Date(timeIntervalSinceReferenceDate: Double(index)), accuracy: 0, gpxKind: kind
        )
    }

    enum EditError: LocalizedError {
        case invalid(String)

        var errorDescription: String? {
            switch self {
            case .invalid(let message): message
            }
        }
    }
}

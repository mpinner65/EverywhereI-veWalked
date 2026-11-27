import CoreLocation
import MapKit
import simd

nonisolated struct WalkRecap {
    struct Line {
        let coordinates: [CLLocationCoordinate2D]
        let isNew: Bool
    }

    let lines: [Line]
    let newDistance: Double

    @concurrent
    static func unwalkedPaths(in area: OfflineMapArea, walked: [Walk]) async -> [[OfflineMapCoordinate]] {
        let bounds = area.bounds
        let centre = bounds.region.center
        // Include recorded edges near the border so GPS drift there can still match.
        let latitudePadding = 0.003
        let longitudePadding = latitudePadding / cos(centre.latitude * .pi / 180)
        var history = TrailIndex()
        for walk in walked {
            for segment in walk.segments {
                for (start, end) in zip(segment, segment.dropFirst()) {
                    if Task.isCancelled { return [] }
                    guard start.latitude >= bounds.south - latitudePadding,
                          start.latitude <= bounds.north + latitudePadding,
                          abs((start.longitude - centre.longitude).remainder(dividingBy: 360))
                            <= (bounds.east - bounds.west) / 2 + longitudePadding,
                          let edge = Edge(start, end) else { continue }
                    history.insert(edge)
                }
            }
        }

        var paths: [[OfflineMapCoordinate]] = []
        for way in area.ways {
            var line: [OfflineMapCoordinate] = []
            for (start, end) in zip(way.points, way.points.dropFirst()) {
                if Task.isCancelled { return [] }
                guard let edge = clippedEdge(from: start, to: end, bounds: bounds) else { continue }
                let steps = max(1, Int(ceil(edge.length / 12)))
                for step in 0..<steps {
                    let midpoint = edge.point(at: (Double(step) + 0.5) / Double(steps))
                    if history.contains(midpoint, direction: edge.direction) {
                        if !line.isEmpty {
                            paths.append(line)
                            line = []
                        }
                        continue
                    }
                    let start = OfflineMapCoordinate(coordinate(at: edge.point(at: Double(step) / Double(steps))))
                    if let last = line.last, last != start {
                        paths.append(line)
                        line = []
                    }
                    if line.isEmpty { line.append(start) }
                    let end = OfflineMapCoordinate(coordinate(at: edge.point(at: Double(step + 1) / Double(steps))))
                    line.append(end)
                }
            }
            if !line.isEmpty { paths.append(line) }
        }
        return paths
    }

    private static func clippedEdge(
        from start: OfflineMapCoordinate, to end: OfflineMapCoordinate, bounds: OfflineMapBounds
    ) -> Edge? {
        guard CLLocationCoordinate2DIsValid(start.coordinate),
              CLLocationCoordinate2DIsValid(end.coordinate) else { return nil }
        let centre = (bounds.east + bounds.west) / 2
        let longitude = centre + (start.lon - centre).remainder(dividingBy: 360)
        let longitudeChange = (end.lon - start.lon).remainder(dividingBy: 360)
        let latitudeChange = end.lat - start.lat
        var first = 0.0
        var last = 1.0
        // Clip each coordinate axis to the downloaded rectangle.
        for (origin, change, limits) in [
            (start.lat, latitudeChange, bounds.south...bounds.north),
            (longitude, longitudeChange, bounds.west...bounds.east),
        ] {
            if change == 0 {
                guard limits.contains(origin) else { return nil }
                continue
            }
            let entry = (limits.lowerBound - origin) / change
            let exit = (limits.upperBound - origin) / change
            first = max(first, min(entry, exit))
            last = min(last, max(entry, exit))
            guard first < last else { return nil }
        }
        return Edge(
            from: .init(latitude: start.lat + first * latitudeChange, longitude: longitude + first * longitudeChange),
            to: .init(latitude: start.lat + last * latitudeChange, longitude: longitude + last * longitudeChange),
            maximumLength: .infinity
        )
    }

    @concurrent
    static func compare(_ walk: Walk, with earlierWalks: [Walk]) async -> WalkRecap? {
        var history = TrailIndex()
        for earlier in earlierWalks {
            for segment in earlier.segments {
                for (start, end) in zip(segment, segment.dropFirst()) {
                    if Task.isCancelled { return nil }
                    if let edge = Edge(start, end) { history.insert(edge) }
                }
            }
        }

        var thisWalk = TrailIndex()
        var lines: [Line] = []
        var newMetres = 0.0
        var totalMetres = 0.0

        for segment in walk.segments {
            var coordinates: [CLLocationCoordinate2D] = []
            var isNew = false
            for (start, end) in zip(segment, segment.dropFirst()) {
                if Task.isCancelled { return nil }
                guard let edge = Edge(start, end) else {
                    if !coordinates.isEmpty {
                        lines.append(Line(coordinates: coordinates, isNew: isNew))
                        coordinates = []
                    }
                    continue
                }

                let steps = max(1, Int(ceil(edge.length / 5)))
                let stepLength = edge.length / Double(steps)
                totalMetres += edge.length
                for step in 0..<steps {
                    let fraction = Double(step) / Double(steps)
                    let midpoint = edge.point(at: (Double(step) + 0.5) / Double(steps))
                    let isNewStep = !history.contains(midpoint)
                        && !thisWalk.contains(midpoint, direction: edge.direction)

                    if isNewStep { newMetres += stepLength }
                    if coordinates.isEmpty || isNew != isNewStep {
                        let boundary = step == 0 ? start.coordinate : coordinate(at: edge.point(at: fraction))
                        if !coordinates.isEmpty {
                            if step > 0 { coordinates.append(boundary) }
                            lines.append(Line(coordinates: coordinates, isNew: isNew))
                        }
                        coordinates = [boundary]
                        isNew = isNewStep
                    }
                }
                coordinates.append(end.coordinate)
                thisWalk.insert(edge)
            }
            if !coordinates.isEmpty {
                lines.append(Line(coordinates: coordinates, isNew: isNew))
            }
        }

        // Match the total shown by the recorder, which uses Core Location's distance model.
        let newFraction = totalMetres > 0 ? min(1, newMetres / totalMetres) : 0
        return WalkRecap(lines: lines, newDistance: newFraction * walk.distance)
    }

    private static func coordinate(at point: SIMD3<Double>) -> CLLocationCoordinate2D {
        let degrees = 180 / Double.pi
        return CLLocationCoordinate2D(
            latitude: atan2(point.z, hypot(point.x, point.y)) * degrees,
            longitude: atan2(point.y, point.x) * degrees
        )
    }

    private struct Edge {
        let start: SIMD3<Double>
        let end: SIMD3<Double>
        let direction: SIMD3<Double>
        let length: Double

        init?(_ start: WalkPoint, _ end: WalkPoint) {
            // Recorded edges are limited by the recorder's speed and GPS gap checks.
            self.init(from: start.coordinate, to: end.coordinate, maximumLength: 212)
        }

        init?(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D, maximumLength: Double) {
            guard CLLocationCoordinate2DIsValid(start),
                  CLLocationCoordinate2DIsValid(end) else { return nil }
            self.start = Self.position(of: start)
            self.end = Self.position(of: end)
            let vector = self.end - self.start
            length = simd_length(vector)
            guard length > 0, length <= maximumLength else { return nil }
            direction = vector / length
        }

        func point(at fraction: Double) -> SIMD3<Double> {
            start + (end - start) * fraction
        }

        private static func position(of point: CLLocationCoordinate2D) -> SIMD3<Double> {
            // Earth-centred metres keep the grid continuous at the date line and poles.
            let latitude = point.latitude * .pi / 180
            let longitude = point.longitude * .pi / 180
            return 6_371_009 * SIMD3(cos(latitude) * cos(longitude), cos(latitude) * sin(longitude), sin(latitude))
        }
    }

    private struct Cell: Hashable {
        let x: Int
        let y: Int
        let z: Int

        init(_ point: SIMD3<Double>) {
            x = Int(floor(point.x / 32))
            y = Int(floor(point.y / 32))
            z = Int(floor(point.z / 32))
        }

        init(x: Int, y: Int, z: Int) {
            self.x = x
            self.y = y
            self.z = z
        }
    }

    private struct TrailIndex {
        // A small corridor absorbs ordinary GPS drift between passes along the same path.
        private let tolerance = SIMD3<Double>(repeating: 15)
        private var edges: [Edge] = []
        private var cells: [Cell: [Int]] = [:]

        mutating func insert(_ edge: Edge) {
            let index = edges.count
            edges.append(edge)
            let lower = Cell(simd_min(edge.start, edge.end) - tolerance)
            let upper = Cell(simd_max(edge.start, edge.end) + tolerance)
            for x in lower.x...upper.x {
                for y in lower.y...upper.y {
                    for z in lower.z...upper.z {
                        cells[Cell(x: x, y: y, z: z), default: []].append(index)
                    }
                }
            }
        }

        func contains(_ point: SIMD3<Double>, direction: SIMD3<Double>? = nil) -> Bool {
            guard let candidates = cells[Cell(point)] else { return false }
            return candidates.contains { index in
                let edge = edges[index]
                let offset = simd_dot(point - edge.start, edge.direction)
                if let direction {
                    // For this walk, match parallel passes in either direction. Do not
                    // extend old edges past their ends into the next bit of the trail.
                    guard offset >= 0, offset <= edge.length,
                          abs(simd_dot(direction, edge.direction)) >= 0.707 else { return false }
                }
                let nearest = edge.start + edge.direction * min(edge.length, max(0, offset))
                return simd_distance_squared(point, nearest) <= tolerance.x * tolerance.x
            }
        }
    }
}

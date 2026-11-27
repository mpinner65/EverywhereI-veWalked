import CoreLocation
import CryptoKit
import Foundation

nonisolated enum WalkGPXImport {
    private static let pointLimit = 100_000

    static func decode(_ data: Data, importedAt: Date = Date()) throws -> [Walk] {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldProcessNamespaces = true
        parser.externalEntityResolvingPolicy = .never
        let parsed = parser.parse()
        try Task.checkCancellation()
        if let error = reader.error { throw error }
        guard parsed else { throw ImportError.invalid("The GPX file is incomplete or malformed.") }
        guard !reader.tracks.isEmpty else {
            throw ImportError.invalid("This GPX file contains no tracks or routes.")
        }

        var pointsRemaining = pointLimit
        return try reader.tracks.map { track in
            try makeWalk(
                from: track,
                ownExport: reader.ownExport,
                fileDate: reader.tracks.count == 1 ? reader.metadataDate : nil,
                importedAt: importedAt,
                pointsRemaining: &pointsRemaining
            )
        }
    }

    private static func makeWalk(
        from track: Track,
        ownExport: Bool,
        fileDate: Date?,
        importedAt: Date,
        pointsRemaining: inout Int
    ) throws -> Walk {
        var distance = 0.0
        var duration = 0.0
        var firstRecordedTime: Date?
        var segments: [[WalkPoint]] = []

        for source in track.segments {
            let times = source.compactMap(\.time)
            let hasTimes = times.count == source.count
                && zip(times, times.dropFirst()).allSatisfy { $0 < $1 }
            if let time = times.min(), firstRecordedTime.map({ time < $0 }) ?? true {
                firstRecordedTime = time
            }
            if hasTimes, let first = times.first, let last = times.last {
                duration += last.timeIntervalSince(first)
            }

            var segment: [WalkPoint] = []
            for (index, point) in source.enumerated() {
                try Task.checkCancellation()
                let time = hasTimes ? times[index] : Date(timeIntervalSinceReferenceDate: Double(index))
                if let previous = segment.last {
                    let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
                    let metres = location.distance(
                        from: CLLocation(latitude: previous.latitude, longitude: previous.longitude)
                    )
                    distance += metres
                    // A normal recorded segment has short edges. Add internal points for
                    // sparse GPX routes so the recap can also compare those edges.
                    guard metres <= 100_000 else {
                        throw ImportError.invalid("A GPX segment jumps more than 100 km between points. Split it at the gap and try again.")
                    }
                    let steps = max(1, Int(ceil(metres / 150)))
                    guard steps <= pointsRemaining else { throw ImportError.tooManyPoints }
                    for step in 1..<steps {
                        let fraction = Double(step) / Double(steps)
                        let coordinate = RouteGeometry.intermediateCoordinate(from: previous.coordinate, to: location.coordinate, fraction: fraction)
                        segment.append(WalkPoint(
                            latitude: coordinate.latitude,
                            longitude: coordinate.longitude,
                            timestamp: previous.timestamp.addingTimeInterval(fraction * time.timeIntervalSince(previous.timestamp)),
                            accuracy: 0,
                            gpxKind: .interpolated
                        ))
                    }
                    pointsRemaining -= steps
                } else {
                    guard pointsRemaining > 0 else { throw ImportError.tooManyPoints }
                    pointsRemaining -= 1
                }

                segment.append(WalkPoint(
                    latitude: point.latitude,
                    longitude: point.longitude,
                    timestamp: time,
                    accuracy: 0,
                    gpxKind: hasTimes ? nil : .inferred(recordedTime: point.time)
                ))
            }
            segments.append(segment)
        }

        // Files exported by this app carry the original walk ID in the track name.
        let originalID = ownExport && track.name.hasPrefix("Walk ")
            ? UUID(uuidString: String(track.name.dropFirst(5))) : nil
        let id = try originalID ?? stableID(for: track)
        let startedAt = (ownExport ? fileDate : nil) ?? firstRecordedTime ?? fileDate ?? importedAt
        return Walk(id: id, startedAt: startedAt, duration: duration, distance: distance, segments: segments)
    }

    private static func stableID(for track: Track) throws -> UUID {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var bytes = Array(SHA256.hash(data: try encoder.encode(track.segments)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    private struct Point: Encodable {
        let latitude: Double
        let longitude: Double
        var time: Date?
    }

    private struct Track {
        var name = ""
        var segments: [[Point]] = []
    }

    private final class Reader: NSObject, XMLParserDelegate {
        private let namespaces = ["", "http://www.topografix.com/GPX/1/0", "http://www.topografix.com/GPX/1/1"]
        private let timeFormatter = ISO8601DateFormatter()
        private let fractionalTimeFormatter: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()
        private var path: [String] = []
        private var track = Track()
        private var segment: [Point] = []
        private var point: Point?
        private var text: String?
        private var pointCount = 0
        private(set) var tracks: [Track] = []
        private(set) var ownExport = false
        private(set) var metadataDate: Date?
        private(set) var error: ImportError?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            if Task.isCancelled { parser.abortParsing(); return }
            guard path.count < 64 else {
                fail(parser, .invalid("The GPX file has too many nested elements."))
                return
            }
            let isGPXElement = namespaces.contains(namespaceURI ?? "")
            if path.isEmpty {
                guard isGPXElement, name == "gpx" else {
                    fail(parser, .invalid("Choose a GPX 1.0 or 1.1 file."))
                    return
                }
                ownExport = attributes["creator"] == WalkExport.gpxCreator
            }
            path.append(isGPXElement ? name : "")
            switch path {
            case ["gpx", "trk"], ["gpx", "rte"]:
                track = Track()
            case ["gpx", "trk", "trkseg"]:
                segment = []
            case ["gpx", "trk", "trkseg", "trkpt"], ["gpx", "rte", "rtept"]:
                pointCount += 1
                guard pointCount <= WalkGPXImport.pointLimit else { fail(parser, .tooManyPoints); return }
                guard let lat = attributes["lat"].flatMap(Double.init), (-90...90).contains(lat),
                      let lon = attributes["lon"].flatMap(Double.init), (-180...180).contains(lon) else {
                    fail(parser, .invalid("The GPX file contains an invalid route coordinate."))
                    return
                }
                point = Point(latitude: lat == 0 ? 0 : lat, longitude: lon == 0 ? 0 : (lon == 180 ? -180 : lon))
            case ["gpx", "trk", "name"], ["gpx", "rte", "name"],
                 ["gpx", "time"], ["gpx", "metadata", "time"],
                 ["gpx", "trk", "trkseg", "trkpt", "time"], ["gpx", "rte", "rtept", "time"]:
                text = ""
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard let current = text, current.utf8.count < 256 else { return }
            text = String((current + string).prefix(256))
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard !path.isEmpty, error == nil else { return }
            switch path {
            case ["gpx", "trk", "name"], ["gpx", "rte", "name"]:
                track.name = readText()
            case ["gpx", "time"], ["gpx", "metadata", "time"]:
                metadataDate = readDate()
            case ["gpx", "trk", "trkseg", "trkpt", "time"], ["gpx", "rte", "rtept", "time"]:
                point?.time = readDate()
            case ["gpx", "trk", "trkseg", "trkpt"], ["gpx", "rte", "rtept"]:
                if let point { segment.append(point) }
                point = nil
            case ["gpx", "trk", "trkseg"]:
                endSegment()
            case ["gpx", "trk"], ["gpx", "rte"]:
                endSegment()
                if !track.segments.isEmpty { tracks.append(track) }
            default:
                break
            }
            path.removeLast()
        }

        func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
            fail(parser, .invalid("GPX files with XML entity declarations are unsupported."))
        }

        private func endSegment() {
            if !segment.isEmpty { track.segments.append(segment) }
            segment = []
        }

        private func readText() -> String {
            defer { text = nil }
            return text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        private func readDate() -> Date? {
            let value = readText()
            return fractionalTimeFormatter.date(from: value) ?? timeFormatter.date(from: value)
        }

        private func fail(_ parser: XMLParser, _ error: ImportError) {
            self.error = error
            parser.abortParsing()
        }
    }

    private enum ImportError: LocalizedError {
        case invalid(String)
        case tooManyPoints

        var errorDescription: String? {
            switch self {
            case .invalid(let message): message
            case .tooManyPoints: "This GPX file contains too many route points. Split it into smaller files and try again."
            }
        }
    }
}

import Foundation

nonisolated struct WalkBackup: Codable {
    let format: String
    let version: Int
    let createdAt: Date
    let walks: [Walk]

    init(walks: [Walk]) {
        format = "EverywhereIveWalkedBackup"
        version = 1
        createdAt = Date()
        self.walks = walks
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(self)
        guard data.count <= 50_000_000 else { throw BackupError.invalid("The backup exceeds the supported 50 MB limit.") }
        return data
    }

    static func decode(_ data: Data) throws -> WalkBackup {
        guard data.count <= 50_000_000 else { throw BackupError.invalid("The backup is larger than the supported 50 MB limit.") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let backup = try decoder.decode(WalkBackup.self, from: data)
        guard backup.format == "EverywhereIveWalkedBackup", backup.version == 1 else {
            throw BackupError.invalid("This is not a supported Everywhere I’ve Walked backup.")
        }
        guard Set(backup.walks.map(\.id)).count == backup.walks.count else {
            throw BackupError.invalid("The backup contains duplicate walk IDs.")
        }
        for walk in backup.walks {
            guard walk.distance.isFinite, walk.distance >= 0, walk.duration.isFinite, walk.duration >= 0,
                  walk.startedAt.timeIntervalSince1970.isFinite,
                  !walk.segments.isEmpty, walk.segments.allSatisfy({ !$0.isEmpty }) else {
                throw BackupError.invalid("The backup contains invalid walk data.")
            }
            for segment in walk.segments {
                var previous: Date?
                for point in segment {
                    guard point.latitude.isFinite, (-90...90).contains(point.latitude),
                          point.longitude.isFinite, (-180...180).contains(point.longitude),
                          point.accuracy.isFinite, point.accuracy >= 0,
                          point.timestamp.timeIntervalSince1970.isFinite,
                          previous.map({ point.timestamp > $0 }) ?? true else {
                        throw BackupError.invalid("The backup contains invalid route points.")
                    }
                    previous = point.timestamp
                }
            }
        }
        return backup
    }

    enum BackupError: LocalizedError {
        case invalid(String)
        var errorDescription: String? {
            switch self { case .invalid(let message): return message }
        }
    }
}

nonisolated enum WalkExport {
    static let gpxCreator = "Everywhere Ive Walked"

    static func gpx(_ walk: Walk) -> Data {
        gpx([walk])
    }

    static func gpx(_ walks: [Walk]) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="\(gpxCreator)" xmlns="http://www.topografix.com/GPX/1/1">
        """
        if walks.count == 1, let walk = walks.first {
            xml += "\n<metadata><time>\(formatter.string(from: walk.startedAt))</time></metadata>"
        }
        for walk in walks {
            xml += "\n<trk><name>Walk \(walk.id.uuidString)</name>"
            for segment in walk.segments where !segment.isEmpty {
                xml += "\n<trkseg>"
                for point in segment where point.gpxKind != .interpolated {
                    let longitude = point.longitude == 180 ? -180 : point.longitude
                    xml += "\n<trkpt lat=\"\(point.latitude)\" lon=\"\(longitude)\">"
                    let time: Date?
                    if case .inferred(let recordedTime) = point.gpxKind {
                        time = recordedTime
                    } else {
                        time = point.timestamp
                    }
                    if let time {
                        xml += "<time>\(formatter.string(from: time))</time>"
                    }
                    xml += "</trkpt>"
                }
                xml += "\n</trkseg>"
            }
            xml += "\n</trk>"
        }
        xml += "\n</gpx>\n"
        return Data(xml.utf8)
    }
}

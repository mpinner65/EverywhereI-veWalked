import Foundation

/// A value snapshot of a completed or unfinished walk.
nonisolated struct Walk: Identifiable, Codable {
    let id: UUID
    let startedAt: Date
    let duration: TimeInterval
    let distance: Double
    let segments: [[WalkPoint]]
    var isFavourite: Bool
    let manualSegmentIndices: Set<Int>

    var isSavedLocation: Bool {
        segments.count == 1 && segments.first?.count == 1 && manualSegmentIndices.contains(0)
    }

    init(id: UUID = UUID(), startedAt: Date, duration: TimeInterval, distance: Double, segments: [[WalkPoint]], isFavourite: Bool = false, manualSegmentIndices: Set<Int> = []) {
        self.id = id
        self.startedAt = startedAt
        self.duration = duration
        self.distance = distance
        self.segments = segments
        self.isFavourite = isFavourite
        self.manualSegmentIndices = manualSegmentIndices
    }
    private enum CodingKeys: String, CodingKey {
        case id, startedAt, duration, distance, segments, isFavourite, manualSegmentIndices
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        startedAt = try values.decode(Date.self, forKey: .startedAt)
        duration = try values.decode(TimeInterval.self, forKey: .duration)
        distance = try values.decode(Double.self, forKey: .distance)
        segments = try values.decode([[WalkPoint]].self, forKey: .segments)
        // Existing stores and version-1 backups predate favourites.
        isFavourite = try values.decodeIfPresent(Bool.self, forKey: .isFavourite) ?? false
        let manualIndices = try values.decodeIfPresent(Set<Int>.self, forKey: .manualSegmentIndices) ?? []
        guard manualIndices.allSatisfy(segments.indices.contains) else {
            throw DecodingError.dataCorruptedError(
                forKey: .manualSegmentIndices, in: values, debugDescription: "Invalid manual section index."
            )
        }
        manualSegmentIndices = manualIndices
    }
}



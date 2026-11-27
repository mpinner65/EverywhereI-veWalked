import Foundation
import SwiftData

@Model
final class StoredWalk {
    @Attribute(.unique) var id: UUID
    var startedAt: Date
    var isDraft: Bool
    var payload: Data

    init(walk: Walk, isDraft: Bool, payload: Data) {
        id = walk.id
        startedAt = walk.startedAt
        self.isDraft = isDraft
        self.payload = payload
    }
}

@MainActor
final class WalkStorageService {
    private let container: ModelContainer
    private let context: ModelContext

    init(configuration: ModelConfiguration? = nil) throws {
        let config = configuration ?? ModelConfiguration("WalkingTrails", cloudKitDatabase: .none)
        container = try ModelContainer(for: StoredWalk.self, configurations: config)
        context = ModelContext(container)
        context.autosaveEnabled = false
    }

    func load() throws -> (completed: [Walk], draft: Walk?) {
        let rows = try context.fetch(FetchDescriptor<StoredWalk>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))
        var completed: [Walk] = []
        var draft: Walk?
        for row in rows {
            let walk = try JSONDecoder().decode(Walk.self, from: row.payload)
            if row.isDraft {
                // Only one unfinished walk is allowed by the recording state machine.
                guard draft == nil else { throw StorageError.multipleDrafts }
                draft = walk
            } else { completed.append(walk) }
        }
        return (completed, draft)
    }

    func save(_ walk: Walk, isDraft: Bool) throws {
        let payload = try JSONEncoder().encode(walk)
        let id = walk.id
        let descriptor = FetchDescriptor<StoredWalk>(predicate: #Predicate { $0.id == id })
        do {
            if let row = try context.fetch(descriptor).first {
                row.payload = payload
                row.isDraft = isDraft
                row.startedAt = walk.startedAt
            } else {
                context.insert(StoredWalk(walk: walk, isDraft: isDraft, payload: payload))
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func removeDraft(id: UUID) throws {
        let descriptor = FetchDescriptor<StoredWalk>(predicate: #Predicate { $0.id == id && $0.isDraft })
        do {
            for row in try context.fetch(descriptor) { context.delete(row) }
            try context.save()
        } catch { context.rollback(); throw error }
    }

    func addMissingWalks(_ walks: [Walk]) throws -> Int {
        do {
            var ids = Set(try context.fetch(FetchDescriptor<StoredWalk>()).map(\.id))
            var added = 0
            for walk in walks where !ids.contains(walk.id) {
                let payload = try JSONEncoder().encode(walk)
                context.insert(StoredWalk(walk: walk, isDraft: false, payload: payload))
                ids.insert(walk.id)
                added += 1
            }
            try context.save()
            return added
        } catch { context.rollback(); throw error }
    }

    func deleteCompletedWalk(id: UUID) throws {
        let descriptor = FetchDescriptor<StoredWalk>(predicate: #Predicate { $0.id == id && !$0.isDraft })
        do {
            for row in try context.fetch(descriptor) { context.delete(row) }
            try context.save()
        } catch { context.rollback(); throw error }
    }

    private enum StorageError: LocalizedError {
        case multipleDrafts
        var errorDescription: String? { "More than one unfinished walk was found. The store has been preserved." }
    }
}

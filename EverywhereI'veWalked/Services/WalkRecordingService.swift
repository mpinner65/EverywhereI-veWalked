import CoreLocation
import Observation

@MainActor
@Observable
final class WalkRecordingService: NSObject, CLLocationManagerDelegate {
    enum State { case idle, recording, paused }
    enum GPSStatus { case waiting, recording, weak }
    private static let gpsTimeout: TimeInterval = 30
    private(set) var state: State = .idle
    private(set) var segments: [[WalkPoint]] = []
    private(set) var completedWalks: [Walk] = []
    private(set) var distance: Double = 0
    private(set) var message: String?
    private(set) var storageError: String?
    private(set) var storageReady = false
    private var walkID = UUID()
    @ObservationIgnored private var storage: WalkStorageService?
    private var startedAt: Date?
    private var activeSince: Date?
    private var accumulatedTime: TimeInterval = 0
    private var lastLocation: CLLocation?
    private var lastAccurateFixAt: Date?
    private var latestGPSReading: (at: Date, accurate: Bool)?
    private var minimumTimestamp = Date.distantFuture
    let backgroundModeAvailable: Bool
    private let manager: CLLocationManager
    @ObservationIgnored private let servicesEnabled: () -> Bool

    init(storage: WalkStorageService? = nil, manager: CLLocationManager = CLLocationManager(),
         backgroundModeAvailable: Bool? = nil,
         servicesEnabled: @escaping () -> Bool = { true }) {
        self.backgroundModeAvailable = backgroundModeAvailable
            ?? ((Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?.contains("location") == true)
        self.storage = storage
        self.manager = manager
        self.servicesEnabled = servicesEnabled
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        // Check signal while stationary. The recorder still saves points at least 5 m apart.
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        restoreWalks()
    }

    var canRecord: Bool {
        let status = manager.authorizationStatus
        #if os(iOS)
        let authorized = status == .authorizedWhenInUse || status == .authorizedAlways
        #else
        let authorized = status == .authorizedAlways
        #endif
        return storageReady && servicesEnabled() && authorized && manager.accuracyAuthorization == .fullAccuracy
    }

    func elapsed(at date: Date = Date()) -> TimeInterval {
        accumulatedTime + (activeSince.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    func gpsStatus(at date: Date) -> GPSStatus {
        guard let reading = latestGPSReading else { return .waiting }
        return reading.accurate && date.timeIntervalSince(reading.at) <= Self.gpsTimeout ? .recording : .weak
    }

    func start() {
        guard state == .idle, canRecord else { return }
        segments = []
        distance = 0
        accumulatedTime = 0
        startedAt = Date()
        walkID = UUID()
        beginSegment()
    }

    func resume() {
        guard state == .paused, canRecord else { return }
        beginSegment()
    }

    private func beginSegment() {
        minimumTimestamp = Date()
        activeSince = minimumTimestamp
        lastLocation = nil
        lastAccurateFixAt = nil
        latestGPSReading = nil
        segments.append([])
        state = .recording
        message = "Waiting for an accurate GPS fix…"
        configureBackgroundUpdates(enabled: true)
        manager.startUpdatingLocation()
        checkpoint()
    }

    func pause(reason: String? = nil) {
        guard state == .recording else { return }
        accumulatedTime = elapsed()
        activeSince = nil
        state = .paused
        manager.stopUpdatingLocation()
        configureBackgroundUpdates(enabled: false)
        lastLocation = nil
        minimumTimestamp = .distantFuture
        message = reason ?? "Paused. Resume when you’re ready."
        checkpoint()
    }

    private func configureBackgroundUpdates(enabled: Bool) {
        #if os(iOS)
        // Enabling this without a matching Info.plist mode would terminate the app.
        manager.allowsBackgroundLocationUpdates = enabled && backgroundModeAvailable
        manager.showsBackgroundLocationIndicator = enabled && backgroundModeAvailable
        #endif
    }

    func enteredBackground() {
        guard state == .recording else { return }
        refreshAccess()
        guard state == .recording else { return }
        if backgroundModeAvailable {
            checkpoint()
        } else {
            pause(reason: "Background recording is unavailable in this build. Tap Resume when you return.")
        }
    }

    private var snapshot: Walk? {
        guard let startedAt else { return nil }
        return Walk(id: walkID, startedAt: startedAt, duration: elapsed(), distance: distance,
                    segments: segments.filter { !$0.isEmpty })
    }

    func restoreWalks() {
        guard state == .idle else { return }
        do {
            if storage == nil { storage = try WalkStorageService() }
            guard let storage else { return }
            let saved = try storage.load()
            completedWalks = saved.completed
            if let draft = saved.draft {
                walkID = draft.id
                startedAt = draft.startedAt
                accumulatedTime = draft.duration
                distance = draft.distance
                segments = draft.segments
                state = .paused
                message = "Recovered your unfinished walk. Resume or Finish when ready."
            }
            storageReady = true
            storageError = nil
        } catch {
            storageReady = false
            storageError = "Your walks could not be loaded: \(error.localizedDescription)"
        }
    }

    private func checkpoint() {
        guard let snapshot, let storage else { return }
        do {
            try storage.save(snapshot, isDraft: true)
            storageError = nil
        } catch {
            // Retain the unsaved points in memory, stop GPS and allow an explicit retry.
            if state == .recording {
                accumulatedTime = elapsed()
                activeSince = nil
                state = .paused
                manager.stopUpdatingLocation()
        configureBackgroundUpdates(enabled: false)
                lastLocation = nil
                minimumTimestamp = .distantFuture
            }
            storageError = "Could not save your walk. Keep the app open and retry: \(error.localizedDescription)"
        }
    }

    func importWalks(_ walks: [Walk]) throws -> Int {
        guard state == .idle, storageReady, let storage else {
            throw WalkBackup.BackupError.invalid("Finish your current walk before importing walks.")
        }
        let count = try storage.addMissingWalks(walks)
        restoreWalks()
        return count
    }

    func saveManualRoute(
        editing original: Walk?, addition: ManualRoute.Addition,
        points: [CLLocationCoordinate2D], visitedAt: Date
    ) throws {
        guard storageReady, let storage else {
            throw ManualRoute.EditError.invalid("Saved walks could not be loaded.")
        }

        let index = original.flatMap { walk in completedWalks.firstIndex { $0.id == walk.id } }
        let current = index.map { completedWalks[$0] }
        if let original, current?.segments.count != original.segments.count {
            throw ManualRoute.EditError.invalid("This walk changed. Reopen it before saving another section.")
        }

        let updated = try ManualRoute.apply(to: current, addition: addition, draft: points, visitedAt: visitedAt)
        try storage.save(updated, isDraft: false)
        if let index {
            completedWalks[index] = updated
        } else {
            let position = completedWalks.firstIndex { $0.startedAt < updated.startedAt } ?? completedWalks.endIndex
            completedWalks.insert(updated, at: position)
        }
    }

    func setFavourite(id: UUID, isFavourite: Bool) throws {
        guard storageReady, let storage, let index = completedWalks.firstIndex(where: { $0.id == id }) else {
            throw WalkBackup.BackupError.invalid("This saved walk is unavailable.")
        }
        var updated = completedWalks[index]
        updated.isFavourite = isFavourite
        try storage.save(updated, isDraft: false)
        completedWalks[index] = updated
    }

    func deleteWalk(id: UUID) throws {
        guard storageReady, let storage else {
            throw WalkBackup.BackupError.invalid("Saved walks could not be loaded.")
        }
        try storage.deleteCompletedWalk(id: id)
        completedWalks.removeAll { $0.id == id }
    }

    func retrySaving() {
        if !storageReady { restoreWalks() }
        else { checkpoint() }
    }

    func finish() -> Walk? {
        guard state != .idle else { return nil }
        pause()
        guard let snapshot, let storage else { return nil }
        do {
            let savedWalk: Walk?
            if snapshot.segments.isEmpty {
                try storage.removeDraft(id: walkID)
                savedWalk = nil
                message = "No usable GPS points were received. No walk was added."
            } else {
                // Promotes the same stable ID from draft to completed in one save.
                try storage.save(snapshot, isDraft: false)
                completedWalks.insert(snapshot, at: 0)
                savedWalk = snapshot
                message = "Walk saved. Your trail will stay on the map."
            }
            storageError = nil
            state = .idle
            segments = []
            startedAt = nil
            return savedWalk
        } catch {
            storageError = "Could not finish saving. Your walk is still paused; tap Finish to retry: \(error.localizedDescription)"
            return nil
        }
    }

    /// Shared by the GPS delegate and deterministic sample tests.
    func receive(_ locations: [CLLocation], now: Date = Date()) {
        guard state == .recording else { return }
        guard canRecord else {
            pause(reason: "Location access changed. Enable Precise Location before resuming.")
            return
        }
        var addedPoint = false
        for fix in locations.sorted(by: { $0.timestamp < $1.timestamp }) {
            guard fix.timestamp >= minimumTimestamp,
                  fix.timestamp.timeIntervalSince(now) <= 2 else { continue }
            let accurate = CLLocationCoordinate2DIsValid(fix.coordinate)
                && fix.horizontalAccuracy >= 0 && fix.horizontalAccuracy <= 30
            if latestGPSReading.map({ fix.timestamp >= $0.at }) ?? true {
                latestGPSReading = (fix.timestamp, accurate)
            }
            guard accurate, lastAccurateFixAt.map({ fix.timestamp > $0 }) ?? true else { continue }
            let previousFixAt = lastAccurateFixAt
            lastAccurateFixAt = fix.timestamp
            if latestGPSReading?.accurate == true { message = nil }
            if let previous = lastLocation {
                let seconds = fix.timestamp.timeIntervalSince(previous.timestamp)
                guard seconds > 0 else { continue }
                let metres = fix.distance(from: previous)
                // Stationary fixes keep the signal current without adding points to the trail.
                if let previousFixAt, fix.timestamp.timeIntervalSince(previousFixAt) > Self.gpsTimeout {
                    segments.append([])
                } else {
                    guard metres / seconds <= 7 else { continue }
                    guard metres >= 5 else { continue }
                    distance += metres
                }
            }
            segments[segments.count - 1].append(WalkPoint(location: fix))
            lastLocation = fix
            addedPoint = true
        }
        if addedPoint { checkpoint() }
    }

    func refreshAccess() {
        if state == .recording && !canRecord {
            pause(reason: "Location access changed. Enable Precise Location before resuming.")
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor [weak self] in self?.receive(locations) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.refreshAccess() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let denied = (error as? CLError)?.code == .denied
        Task { @MainActor [weak self] in
            guard let self, self.state == .recording else { return }
            if denied { self.pause(reason: "Location access was denied.") }
            else {
                self.latestGPSReading = (.now, false)
                self.message = "GPS is temporarily unavailable. Looking for an accurate fix…"
            }
        }
    }
}

import CoreLocation
import Observation
import UIKit

/// Manages authorization and the map compass. WalkRecordingService owns route recording.
@MainActor
@Observable
final class LocationTrackingService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    private(set) var accuracyAuthorization: CLAccuracyAuthorization = .fullAccuracy
    private(set) var heading: CLLocationDirection?
    @ObservationIgnored private var isMonitoringHeading = false

    override init() {
        super.init()
        manager.delegate = self
        manager.headingFilter = 5
        refreshAuthorization()
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
    }

    var canShowHeading: Bool {
        isAuthorized && CLLocationManager.headingAvailable()
    }

    func setHeadingMonitoring(_ enabled: Bool) {
        let shouldMonitor = enabled && canShowHeading
        guard shouldMonitor != isMonitoringHeading else { return }
        isMonitoringHeading = shouldMonitor
        if shouldMonitor {
            manager.startUpdatingHeading()
        } else {
            manager.stopUpdatingHeading()
            heading = nil
        }
    }

    nonisolated static func validHeading(
        trueHeading: CLLocationDirection, magneticHeading: CLLocationDirection, accuracy: CLLocationDirection
    ) -> CLLocationDirection? {
        guard accuracy.isFinite, accuracy >= 0 else { return nil }
        if (0..<360).contains(trueHeading) { return trueHeading }
        return (0..<360).contains(magneticHeading) ? magneticHeading : nil
    }

    var statusMessage: String {
        switch authorizationStatus {
        case .notDetermined:
            return "Enable location to see your position on the map. You can still explore without it."
        case .denied:
            return "Location access is off for this app or device. Enable Location Services and app access in Settings."
        case .restricted:
            return "Location access is restricted by your device settings."
        case .authorizedAlways, .authorizedWhenInUse:
            return accuracyAuthorization == .reducedAccuracy
                ? "Approximate location is enabled. Your map position may be less precise."
                : "Location is enabled. Tap Start Walking to record your route."
        @unknown default:
            return "Location access is unavailable. You can still browse fit the app's information and layout to the phone screenthe map."
        }
    }

    func requestAuthorization() {
        refreshAuthorization()
        guard authorizationStatus == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    func refreshAuthorization() {
        authorizationStatus =    manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            self?.refreshAuthorization()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading update: CLHeading) {
        let direction = Self.validHeading(
            trueHeading: update.trueHeading, magneticHeading: update.magneticHeading, accuracy: update.headingAccuracy
        )
        Task { @MainActor [weak self] in
            guard let self, self.isMonitoringHeading, self.isAuthorized else { return }
            self.heading = direction
        }
    }
}

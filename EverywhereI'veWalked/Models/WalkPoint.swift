import CoreLocation

nonisolated struct WalkPoint: Codable {
    enum GPXKind: Codable, Equatable {
        case inferred(recordedTime: Date?)
        case interpolated
    }

    let latitude: Double
    let longitude: Double
    let timestamp: Date
    let accuracy: Double
    let gpxKind: GPXKind?

    init(location: CLLocation) {
        self.init(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                  timestamp: location.timestamp, accuracy: location.horizontalAccuracy)
    }

    init(latitude: Double, longitude: Double, timestamp: Date, accuracy: Double, gpxKind: GPXKind? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
        self.accuracy = accuracy
        self.gpxKind = gpxKind
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

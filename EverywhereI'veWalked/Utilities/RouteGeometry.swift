import CoreLocation

nonisolated enum RouteGeometry {
    static func distance(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: end.latitude, longitude: end.longitude)
            .distance(from: CLLocation(latitude: start.latitude, longitude: start.longitude))
    }

    static func intermediateCoordinate(
        from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D, fraction: Double
    ) -> CLLocationCoordinate2D {
        func unitVector(_ coordinate: CLLocationCoordinate2D) -> SIMD3<Double> {
            let latitude = coordinate.latitude * .pi / 180
            let longitude = coordinate.longitude * .pi / 180
            return SIMD3(cos(latitude) * cos(longitude), cos(latitude) * sin(longitude), sin(latitude))
        }
        let point = (1 - fraction) * unitVector(start) + fraction * unitVector(end)
        let degrees = 180 / Double.pi
        return CLLocationCoordinate2D(
            latitude: atan2(point.z, hypot(point.x, point.y)) * degrees,
            longitude: atan2(point.y, point.x) * degrees
        )
    }
}

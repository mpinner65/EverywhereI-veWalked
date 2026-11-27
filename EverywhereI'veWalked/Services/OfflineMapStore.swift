import Foundation
import MapKit
import Observation

nonisolated struct OfflineMapCoordinate: Codable, Equatable, Sendable {
    let lat: Double
    let lon: Double

    init(_ coordinate: CLLocationCoordinate2D) {
        lat = coordinate.latitude
        lon = coordinate.longitude
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

nonisolated struct OfflineMapBounds: Codable, Equatable, Sendable {
    let south: Double
    let west: Double
    let north: Double
    let east: Double

    init?(center: CLLocationCoordinate2D, kilometres: Int) {
        guard CLLocationCoordinate2DIsValid(center),
              abs(center.latitude) <= 80,
              kilometres == 5 || kilometres == 10 else { return nil }
        let halfLatitude = Double(kilometres) / 222.64
        let halfLongitude = halfLatitude / cos(center.latitude * .pi / 180)
        south = center.latitude - halfLatitude
        north = center.latitude + halfLatitude
        west = center.longitude - halfLongitude
        east = center.longitude + halfLongitude
        guard isValid else { return nil }
    }

    var isValid: Bool {
        (-81...81).contains(south) && (-81...81).contains(north) &&
            (-180...180).contains(west) && (-180...180).contains(east) &&
            north > south && north - south <= 0.1 && east > west && east - west <= 0.55
    }

    var region: MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (south + north) / 2, longitude: (west + east) / 2),
            span: MKCoordinateSpan(latitudeDelta: north - south, longitudeDelta: east - west)
        )
    }

    var corners: [CLLocationCoordinate2D] {
        [
            .init(latitude: south, longitude: west), .init(latitude: south, longitude: east),
            .init(latitude: north, longitude: east), .init(latitude: north, longitude: west),
        ]
    }

    func contains(_ coordinate: CLLocationCoordinate2D) -> Bool {
        (south...north).contains(coordinate.latitude) && (west...east).contains(coordinate.longitude)
    }

    var queryBox: String {
        [south, west, north, east].map { String($0) }.joined(separator: ",")
    }
}

nonisolated struct OfflineMapArea: Codable, Identifiable, Sendable {
    struct Way: Codable, Sendable {
        let isTrail: Bool
        let points: [OfflineMapCoordinate]
    }

    let id: UUID
    let bounds: OfflineMapBounds
    let downloadedAt: Date
    let ways: [Way]
    let licenceURL: URL

    static let attribution = "© OpenStreetMap contributors"
    static let sourceURL = URL(string: "https://www.openstreetmap.org/copyright")!
}

@MainActor
@Observable
final class OfflineMapStore {
    private(set) var area: OfflineMapArea?
    private(set) var bytes = 0
    private(set) var isLoading = true
    private(set) var isDownloading = false
    private(set) var message: String?

    func restore() async {
        guard isLoading else { return }
        do {
            if let saved = try await OfflineMapFile.restore() {
                area = saved.area
                bytes = saved.bytes
            }
        } catch is CancellationError {
            return
        } catch {
            message = "Could not open the saved offline map. Download the area again."
        }
        isLoading = false
    }

    func download(_ bounds: OfflineMapBounds) async {
        guard !isLoading, !isDownloading else { return }
        isDownloading = true
        message = nil
        defer { isDownloading = false }

        do {
            let saved = try await OfflineMapFile.download(bounds)
            area = saved.area
            bytes = saved.bytes
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            message = error.localizedDescription
        }
    }

    func remove() {
        guard !isDownloading else { return }
        do {
            try OfflineMapFile.remove()
            area = nil
            bytes = 0
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }
}

nonisolated enum OfflineMapFile {
    private static let maximumBytes = 20_000_000
    private static let trails: Set<String> = ["path", "footway", "track", "steps", "bridleway", "cycleway"]
    private static let highways =
        "motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|service|road|pedestrian|track|path|footway|bridleway|cycleway|steps|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link"

    @concurrent
    static func restore() async throws -> (area: OfflineMapArea, bytes: Int)? {
        try restore(from: fileURL())
    }

    static func restore(from url: URL) throws -> (area: OfflineMapArea, bytes: Int)? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try read(url)
        let area = try JSONDecoder().decode(OfflineMapArea.self, from: data)
        guard area.bounds.isValid, !area.ways.isEmpty else { throw DownloadError.invalid }
        try Task.checkCancellation()
        return (area, data.count)
    }

    @concurrent
    static func download(_ bounds: OfflineMapBounds) async throws -> (area: OfflineMapArea, bytes: Int) {
        let request = try request(for: bounds)
        let (url, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse else { throw DownloadError.invalid }
        guard http.statusCode == 200 else {
            if http.statusCode == 429 || http.statusCode >= 500 { throw DownloadError.busy }
            throw DownloadError.invalid
        }
        try Task.checkCancellation()
        let area = try decode(try read(url), bounds: bounds)
        return try save(area, to: fileURL())
    }

    static func save(_ area: OfflineMapArea, to destination: URL) throws -> (area: OfflineMapArea, bytes: Int) {
        let data = try JSONEncoder().encode(area)
        guard data.count <= maximumBytes else { throw DownloadError.tooLarge }

        var directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try Task.checkCancellation()
        try data.write(to: destination, options: .atomic)
        return (area, data.count)
    }

    static func remove() throws {
        let url = try fileURL()
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    static func request(for bounds: OfflineMapBounds) throws -> URLRequest {
        guard bounds.isValid else { throw DownloadError.invalid }
        let box = bounds.queryBox
        let query = """
        [out:json][timeout:25][maxsize:67108864];
        way["highway"~"^(\(highways))$"](\(box));
        out geom(\(box));
        """
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "data", value: query)]
        var request = URLRequest(url: URL(string: "https://overpass-api.de/api/interpreter")!, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("EverywhereIveWalked-iOS/1.0 (offline map area)", forHTTPHeaderField: "User-Agent")
        request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        return request
    }

    static func decode(_ data: Data, bounds: OfflineMapBounds) throws -> OfflineMapArea {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.remark == nil else { throw DownloadError.busy }
        var ways: [OfflineMapArea.Way] = []
        for element in response.elements {
            try Task.checkCancellation()
            guard let highway = element.tags?.highway, let geometry = element.geometry else { continue }
            var section: [OfflineMapCoordinate] = []
            for point in geometry {
                if let point, CLLocationCoordinate2DIsValid(point.coordinate) {
                    section.append(point)
                } else {
                    if section.count > 1 { ways.append(.init(isTrail: trails.contains(highway), points: section)) }
                    section = []
                }
            }
            if section.count > 1 { ways.append(.init(isTrail: trails.contains(highway), points: section)) }
        }
        guard !ways.isEmpty else { throw DownloadError.empty }
        return OfflineMapArea(id: UUID(), bounds: bounds, downloadedAt: Date(), ways: ways,
                              licenceURL: OfflineMapArea.sourceURL)
    }

    private static func fileURL() throws -> URL {
        guard let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return root.appendingPathComponent("OfflineMaps", isDirectory: true).appendingPathComponent("Area.json")
    }

    private static func read(_ url: URL) throws -> Data {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maximumBytes else { throw DownloadError.tooLarge }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= maximumBytes else { throw DownloadError.tooLarge }
        return data
    }

    private struct Response: Decodable {
        struct Element: Decodable {
            struct Tags: Decodable { let highway: String? }
            let tags: Tags?
            let geometry: [OfflineMapCoordinate?]?
        }

        let elements: [Element]
        let remark: String?
    }

    private enum DownloadError: LocalizedError {
        case invalid, empty, busy, tooLarge

        var errorDescription: String? {
            switch self {
            case .invalid: "The map download could not be read. Try again."
            case .empty: "No mapped roads or trails were found in this area."
            case .busy: "The map server is busy. Try again in a few minutes."
            case .tooLarge: "This area is too large to save. Try a smaller area."
            }
        }
    }
}

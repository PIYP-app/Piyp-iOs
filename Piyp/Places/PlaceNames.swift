import CoreLocation
import MapKit
import Observation

/// Names of places, asked from Apple once and then kept. Only coordinates are sent, never a photo.
@MainActor
@Observable
final class PlaceNames {
    private(set) var names: [String: String]
    private let url: URL
    private var last: Task<Void, Never>?

    init(directory: URL) {
        url = directory.appending(path: "places.json")
        names = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    func name(at coordinate: CLLocationCoordinate2D) -> String? { names[Self.key(coordinate)] }

    /// One at a time, because Apple refuses too many questions at once. A place that could not be
    /// named is asked again the next time.
    func load(_ coordinate: CLLocationCoordinate2D) async {
        let previous = last
        let task = Task {
            await previous?.value
            let key = Self.key(coordinate)
            guard names[key] == nil, let name = await Self.find(coordinate) else { return }
            names[key] = name
            try? JSONEncoder().encode(names).write(to: url, options: .atomic)
        }
        last = task
        await task.value
    }

    static func find(_ coordinate: CLLocationCoordinate2D) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let item = try? await MKReverseGeocodingRequest(location: location)?.mapItems.first
        return item?.addressRepresentations?.cityWithContext ?? item?.name
    }

    /// About one kilometre.
    private static func key(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.2f,%.2f", coordinate.latitude, coordinate.longitude)
    }
}

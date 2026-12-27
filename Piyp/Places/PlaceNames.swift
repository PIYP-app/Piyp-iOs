import CoreLocation
import Observation
import PiypCore

/// Names of places, found on this iPhone in a list of cities. No coordinate leaves it.
@MainActor
@Observable
final class PlaceNames {
    struct Place: Sendable {
        /// The city and its country. Empty where nothing has a name.
        let title: String
        /// Everything that finds it in a search: city, region, country.
        let words: [String]
    }

    private(set) var places: [String: Place] = [:]
    private let atlas = Atlas()

    func place(at coordinate: CLLocationCoordinate2D) -> Place? { places[Self.key(coordinate)] }

    func name(at coordinate: CLLocationCoordinate2D) -> String? {
        place(at: coordinate).flatMap { $0.title.isEmpty ? nil : $0.title }
    }

    func load(_ coordinates: [CLLocationCoordinate2D]) async {
        let missing = Dictionary(coordinates.map { (Self.key($0), $0) }, uniquingKeysWith: { first, _ in first })
            .filter { places[$0.key] == nil }
        guard !missing.isEmpty else { return }
        let found = await atlas.places(at: missing)
        places.merge(found) { _, new in new }
    }

    /// About one kilometre.
    nonisolated static func key(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.2f,%.2f", coordinate.latitude, coordinate.longitude)
    }

    /// Reads the list of cities the first time a name is needed, off the main thread.
    private actor Atlas {
        private lazy var cities: CityAtlas? = Bundle.main.url(forResource: "cities", withExtension: "tsv")
            .flatMap { try? Data(contentsOf: $0) }.map(CityAtlas.init)

        func places(at coordinates: [String: CLLocationCoordinate2D]) -> [String: Place] {
            coordinates.mapValues { coordinate in
                guard let city = cities?.city(latitude: coordinate.latitude, longitude: coordinate.longitude) else {
                    return Place(title: "", words: [])
                }
                // Monaco is both.
                return Place(
                    title: city.name == city.country ? city.name : "\(city.name), \(city.country)", words: city.words)
            }
        }
    }
}

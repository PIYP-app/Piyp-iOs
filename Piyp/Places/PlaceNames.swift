import CoreLocation
import MapKit
import Observation

/// Names of places, asked from Apple once and then kept. Only coordinates are sent, never a photo.
@MainActor
@Observable
final class PlaceNames {
    struct Place: Codable, Sendable {
        /// The city, with its region or country when that helps. Empty where nothing has a name.
        let title: String
        /// Everything that finds it in a search: city, region, country.
        let words: [String]
    }

    /// Apple refuses more than 50 questions a minute.
    private static let pause = Duration.milliseconds(1300)
    /// What people type for countries whose official name is another one.
    private static let otherCountryNames = [
        "US": ["USA", "Amérique"], "GB": ["Angleterre", "Grande-Bretagne"], "NL": ["Hollande"], "CZ": ["République tchèque"],
    ]

    private(set) var places: [String: Place]
    /// Places that `loadAll` has not named yet.
    private(set) var waitingCount = 0
    private let url: URL
    private var last: Task<Bool, Never>?

    init(directory: URL) {
        url = directory.appending(path: "places.json")
        places = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Place].self, from: $0) } ?? [:]
    }

    func place(at coordinate: CLLocationCoordinate2D) -> Place? { places[Self.key(coordinate)] }

    func name(at coordinate: CLLocationCoordinate2D) -> String? {
        place(at: coordinate).flatMap { $0.title.isEmpty ? nil : $0.title }
    }

    /// One at a time, because Apple refuses too many questions at once. A place that could not be
    /// named is asked again the next time.
    /// - Returns: false when Apple did not answer.
    @discardableResult
    func load(_ coordinate: CLLocationCoordinate2D) async -> Bool {
        let previous = last
        let task = Task {
            _ = await previous?.value
            let key = Self.key(coordinate)
            guard places[key] == nil else { return true }
            guard let place = try? await Self.find(coordinate) else { return false }
            places[key] = place
            try? JSONEncoder().encode(places).write(to: url, options: .atomic)
            return true
        }
        last = task
        return await task.value
    }

    /// Names the places of a whole library, those with the most photos first. Stops with the task that calls it, or
    /// when Apple does not answer any more, for example without a network.
    func loadAll(_ coordinates: [CLLocationCoordinate2D]) async {
        let groups = Dictionary(grouping: coordinates, by: Self.key).filter { places[$0.key] == nil }
        let missing = groups.values.sorted { $0.count > $1.count }.map { $0[0] }
        waitingCount = missing.count
        defer { waitingCount = 0 }
        var failures = 0
        for coordinate in missing {
            guard !Task.isCancelled, failures < 3 else { return }
            if await load(coordinate) {
                failures = 0
            } else {
                failures += 1
                // Long enough for Apple to accept questions again, if there were too many.
                try? await Task.sleep(for: .seconds(60))
            }
            waitingCount -= 1
            try? await Task.sleep(for: Self.pause)
        }
    }

    static func find(_ coordinate: CLLocationCoordinate2D) async throws -> Place {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let request = MKReverseGeocodingRequest(location: location) else { return Place(title: "", words: []) }
        let french = Locale(identifier: "fr_FR")
        // The words of a search are French, whatever the language of the iPhone.
        request.preferredLocale = french
        let items: [MKMapItem]
        do {
            items = try await request.mapItems
        } catch let error as MKError where error.code == .placemarkNotFound {
            items = []
        }
        // Nothing has a name in the middle of the sea.
        guard let item = items.first else { return Place(title: "", words: []) }
        let address = item.addressRepresentations
        var words = [address?.cityName, address?.regionName].compactMap(\.self)
        words += address?.cityWithContext(.full)?.split(separator: ",").map(String.init) ?? []
        if let region = address?.region {
            if let country = french.localizedString(forRegionCode: region.identifier) { words.append(country) }
            words += otherCountryNames[region.identifier] ?? []
        }
        return Place(
            title: address?.cityWithContext ?? item.name ?? "",
            words: Set(words.map { $0.trimmingCharacters(in: .whitespaces) }).sorted())
    }

    /// About one kilometre.
    nonisolated static func key(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.2f,%.2f", coordinate.latitude, coordinate.longitude)
    }
}

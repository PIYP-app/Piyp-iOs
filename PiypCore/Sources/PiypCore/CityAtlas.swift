import Foundation

/// Finds the city, region and country of a point without any network, among 139,000 cities.
public struct CityAtlas: Sendable {
    public struct City: Sendable, Equatable {
        /// In French if it has a French name.
        public let name: String
        public let country: String
        /// Everything that finds it in a search: city, region, country, and their original names.
        public let words: [String]
    }

    private struct Entry {
        let latitude: Double
        let longitude: Double
        /// In kilometres, guessed from the population.
        let radius: Double
        /// Where its line starts in `data`.
        let line: Int
    }

    private struct Cell: Hashable {
        let row: Int
        let column: Int
    }

    /// Nobody would say that a photo taken further than that was taken in this city.
    static let maximumDistance = 100.0
    private static let kilometresPerDegree = 111.2
    /// Cells of half a degree, about 55 km from north to south.
    private static let cellsPerDegree = 2.0
    /// What people type for countries whose official name is another one.
    private static let otherCountryNames = [
        "US": ["USA", "Amérique"], "GB": ["Grande-Bretagne"], "NL": ["Hollande"], "CZ": ["République tchèque"],
    ]

    private let data: Data
    private var regions: [[String]] = []
    private var cells: [Cell: [Entry]] = [:]

    /// - Parameter data: made by `Scripts/make-cities.mjs`: one region per line, an empty line, then one city per line.
    public init(data: Data) {
        self.data = Data(data)
        var isInCities = false
        var start = 0
        while start < self.data.count {
            let end = self.data[start...].firstIndex(of: UInt8(ascii: "\n")) ?? self.data.count
            defer { start = end + 1 }
            if start == end {
                isInCities = true
                continue
            }
            let fields = fields(from: start, to: end)
            guard isInCities else {
                regions.append(fields.filter { !$0.isEmpty })
                continue
            }
            guard fields.count == 7, let latitude = Double(fields[2]), let longitude = Double(fields[3]) else { continue }
            // Paris, with 2 million people, reaches 5 km from its centre.
            let radius = 0.0037 * (Double(fields[6]) ?? 0).squareRoot()
            cells[Self.cell(latitude, longitude), default: []].append(
                Entry(latitude: latitude, longitude: longitude, radius: radius, line: start))
        }
    }

    /// Nil far from any city, for example at sea.
    public func city(latitude: Double, longitude: Double) -> City? {
        let center = Self.cell(latitude, longitude)
        // Meridians get closer to each other near the poles.
        let narrowing = max(cos(latitude * .pi / 180), 0.05)
        func nearest(within distance: Double) -> Entry? {
            let rows = Int((distance / Self.kilometresPerDegree * Self.cellsPerDegree).rounded(.up))
            let columns = min(Int((Double(rows) / narrowing).rounded(.up)), Int(180 * Self.cellsPerDegree))
            var best: (entry: Entry, score: Double)?
            for row in (center.row - rows)...(center.row + rows) {
                for column in (center.column - columns)...(center.column + columns) {
                    for entry in cells[Cell(row: row, column: Self.wrapped(column))] ?? [] {
                        var degrees = abs(entry.longitude - longitude)
                        if degrees > 180 { degrees = 360 - degrees }
                        let (x, y) = (degrees * narrowing, entry.latitude - latitude)
                        let length = (x * x + y * y).squareRoot() * Self.kilometresPerDegree
                        guard length <= distance else { continue }
                        // The edge of a large city is closer than the centre of its suburb.
                        let score = length - entry.radius
                        if best.map({ score < $0.score }) ?? true { best = (entry, score) }
                    }
                }
            }
            return best?.entry
        }
        // Nearly always enough, and much faster.
        return (nearest(within: 30) ?? nearest(within: Self.maximumDistance)).map(city)
    }

    private func city(_ entry: Entry) -> City {
        let end = data[entry.line...].firstIndex(of: UInt8(ascii: "\n")) ?? data.count
        let fields = fields(from: entry.line, to: end)
        let country = Locale(identifier: "fr_FR").localizedString(forRegionCode: fields[4]) ?? fields[4]
        var words = [fields[0], fields[1], country].filter { !$0.isEmpty }
        if let region = Int(fields[5]), regions.indices.contains(region) { words += regions[region] }
        words += Self.otherCountryNames[fields[4]] ?? []
        return City(name: fields[0], country: country, words: words)
    }

    private func fields(from start: Int, to end: Int) -> [String] {
        data[start..<end].split(separator: UInt8(ascii: "\t"), omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
    }

    private static func cell(_ latitude: Double, _ longitude: Double) -> Cell {
        Cell(
            row: Int((latitude * cellsPerDegree).rounded(.down)),
            column: wrapped(Int((longitude * cellsPerDegree).rounded(.down))))
    }

    /// The first column is next to the last one.
    private static func wrapped(_ column: Int) -> Int {
        let count = Int(360 * cellsPerDegree)
        return ((column + count / 2) % count + count) % count - count / 2
    }
}

import Foundation

/// Finds the trips in a library: photos taken far from home, on two days or more.
///
/// Home is where photos were taken on the largest number of days of a year. It is looked for again
/// each year, because people move.
public struct TripFinder: Sendable {
    public struct Point: Sendable {
        public let date: Date
        public let latitude: Double
        public let longitude: Double

        public init(date: Date, latitude: Double, longitude: Double) {
            self.date = date
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    public struct Trip: Sendable, Equatable {
        /// Indices in the given points, in the same order.
        public let points: [Int]
        /// One of them, taken where most of the others are.
        public let main: Int
    }

    private struct Cell: Hashable, Comparable {
        let row: Int
        let column: Int

        /// About 50 km from north to south.
        init(_ point: Point) {
            row = Int((point.latitude * 2).rounded(.down))
            column = Int((point.longitude * 2).rounded(.down))
        }

        static func < (first: Cell, second: Cell) -> Bool { (first.row, first.column) < (second.row, second.column) }
    }

    static let minimumDistance = 100_000.0
    static let minimumCount = 3
    /// Without a photo for longer than that, it is another trip.
    static let maximumPause: TimeInterval = 4 * 24 * 60 * 60
    /// Beyond, the person lives there.
    static let maximumLength: TimeInterval = 60 * 24 * 60 * 60

    private let calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    /// - Parameter points: newest first.
    public func trips(in points: [Point]) -> [Trip] {
        let years = points.map { calendar.component(.year, from: $0.date) }
        let homes = homes(points, years: years)
        var trips: [Trip] = []
        var current: [Int] = []
        func close() {
            if let trip = trip(current, in: points) { trips.append(trip) }
            current = []
        }
        for (index, point) in points.enumerated() {
            guard let home = homes[years[index]], Self.distance(point, home) >= Self.minimumDistance else {
                close()
                continue
            }
            if let last = current.last, points[last].date.timeIntervalSince(point.date) > Self.maximumPause { close() }
            current.append(index)
        }
        close()
        return trips
    }

    private func trip(_ indices: [Int], in points: [Point]) -> Trip? {
        guard indices.count >= Self.minimumCount, let last = indices.first, let first = indices.last,
              points[last].date.timeIntervalSince(points[first].date) <= Self.maximumLength,
              !calendar.isDate(points[first].date, inSameDayAs: points[last].date)
        else { return nil }
        let cells = Dictionary(grouping: indices) { Cell(points[$0]) }
        let main = cells.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!
        return Trip(points: indices, main: main.value[0])
    }

    private func homes(_ points: [Point], years: [Int]) -> [Int: Point] {
        var homes: [Int: Point] = [:]
        for (year, indices) in Dictionary(grouping: points.indices, by: { years[$0] }) {
            let cells = Dictionary(grouping: indices) { Cell(points[$0]) }
            let days = cells.mapValues { Set($0.map { calendar.startOfDay(for: points[$0].date) }).count }
            // For equal numbers of days, any choice will do, as long as it is always the same.
            guard let home = days.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { continue }
            homes[year] = points[cells[home]![0]]
        }
        return homes
    }

    /// In metres, on a sphere.
    static func distance(_ first: Point, _ second: Point) -> Double {
        let radians = Double.pi / 180
        let latitudes = (second.latitude - first.latitude) * radians
        let longitudes = (second.longitude - first.longitude) * radians
        let half = pow(sin(latitudes / 2), 2)
            + cos(first.latitude * radians) * cos(second.latitude * radians) * pow(sin(longitudes / 2), 2)
        return 2 * 6_371_000 * asin(min(1, half.squareRoot()))
    }
}

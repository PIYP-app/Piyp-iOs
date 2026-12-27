import Foundation
import Testing

@testable import PiypCore

@Suite struct TripFinderTests {
    private static let paris = (48.857, 2.352), versailles = (48.805, 2.120)
    private static let lisbon = (38.722, -9.139), porto = (41.158, -8.629)

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Day of 2026, and place.
    private func trips(_ photos: [(Double, (Double, Double))]) -> [[Double]] {
        let photos = photos.sorted { $0.0 > $1.0 }
        let start = Date(timeIntervalSince1970: 1_767_225_600)
        let points = photos.map {
            TripFinder.Point(date: start + $0.0 * 86400, latitude: $0.1.0, longitude: $0.1.1)
        }
        return TripFinder(calendar: calendar).trips(in: points).map { $0.points.map { photos[$0].0 } }
    }

    private var home: [(Double, (Double, Double))] { stride(from: 0.5, to: 300, by: 10).map { ($0, Self.paris) } }

    @Test func findsATrip() {
        #expect(trips(home + [(101, Self.lisbon), (102, Self.lisbon), (103, Self.porto)]) == [[103, 102, 101]])
    }

    @Test func ignoresWhatIsNotATrip() {
        // Close to home, a single day, or too few photos.
        #expect(trips(home + [(101, Self.versailles), (102, Self.versailles), (103, Self.versailles)]).isEmpty)
        #expect(trips(home + [(101.1, Self.lisbon), (101.2, Self.lisbon), (101.3, Self.lisbon)]).isEmpty)
        #expect(trips(home + [(101, Self.lisbon), (102, Self.lisbon)]).isEmpty)
        #expect(trips([]).isEmpty)
    }

    @Test func separatesTrips() {
        let first = [101.0, 102, 103], second = [105.0, 106, 107]
        #expect(
            trips(home + (first + second).map { ($0, Self.lisbon) } + [(104, Self.paris)])
                == [second.reversed(), first.reversed()])
        #expect(trips(home + [201, 202, 203, 208, 209, 210.1].map { ($0, Self.lisbon) }).count == 2)
    }

    @Test func doesNotTakeANewHomeForATrip() {
        let moved = stride(from: 201.0, to: 280, by: 3).map { ($0, Self.lisbon) }
        #expect(trips(stride(from: 0.5, to: 200, by: 2).map { ($0, Self.paris) } + moved).isEmpty)
    }

    @Test func isNamedAfterItsMainPlace() {
        let start = Date(timeIntervalSince1970: 1_767_225_600)
        let places = [Self.porto, Self.lisbon, Self.lisbon] + Array(repeating: Self.paris, count: 5)
        let points = places.enumerated().map {
            TripFinder.Point(date: start - Double($0.offset) * 86400 + 86400 * 20, latitude: $0.element.0, longitude: $0.element.1)
        }
        #expect(TripFinder(calendar: calendar).trips(in: points) == [.init(points: [0, 1, 2], main: 1)])
    }

    @Test func measuresDistances() {
        func point(_ place: (Double, Double)) -> TripFinder.Point {
            .init(date: .now, latitude: place.0, longitude: place.1)
        }
        #expect(abs(TripFinder.distance(point(Self.paris), point(Self.lisbon)) - 1_453_000) < 10_000)
    }
}

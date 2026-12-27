import Foundation
import Testing

@testable import PiypCore

/// With the list of cities that the app ships.
struct CityAtlasTests {
    private static let atlas: CityAtlas? = {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..")
        return (try? Data(contentsOf: root.appending(path: "Piyp/Places/cities.tsv"))).map(CityAtlas.init)
    }()

    private func city(_ latitude: Double, _ longitude: Double) throws -> CityAtlas.City? {
        try #require(Self.atlas).city(latitude: latitude, longitude: longitude)
    }

    @Test(arguments: [
        (48.857, 2.352, "Paris", "France"), (43.703, 7.266, "Nice", "France"), (45.764, 4.836, "Lyon", "France"),
        (46.204, 6.143, "Genève", "Suisse"), (51.501, -0.142, "Londres", "Royaume-Uni"),
        (45.438, 12.336, "Venise", "Italie"), (35.659, 139.745, "Tokyo", "Japon"),
    ])
    func namesCitiesInFrench(latitude: Double, longitude: Double, name: String, country: String) throws {
        let city = try #require(try city(latitude, longitude))
        #expect(city.name == name)
        #expect(city.country == country)
    }

    @Test func aLargeCityReachesFurtherThanItsSuburbs() throws {
        // The Bois de Boulogne side of Paris, then the town of Boulogne itself.
        #expect(try city(48.860, 2.275)?.name == "Paris")
        #expect(try city(48.835, 2.241)?.name == "Boulogne-Billancourt")
    }

    @Test func givesTheRegionAndTheOriginalNames() throws {
        let florence = try #require(try city(43.773, 11.256))
        #expect(florence.words.contains("Toscane"))
        let york = try #require(try city(40.758, -73.985))
        #expect(york.words.contains("États-Unis") && york.words.contains("USA"))
        #expect(try city(51.501, -0.142)?.words.contains("London") == true)
    }

    @Test func hasNoCityAtSea() throws {
        #expect(try city(45, -30) == nil)
        #expect(try city(90, 0) == nil)
    }

    @Test func looksAcrossTheDateLine() {
        let data = Data("Fidji\t\n\nTaveuni\t\t-16.800\t179.990\tFJ\t0\t9000\n".utf8)
        #expect(CityAtlas(data: data).city(latitude: -16.8, longitude: -179.99)?.name == "Taveuni")
    }
}

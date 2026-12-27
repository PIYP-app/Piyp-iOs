import CoreLocation
import Foundation
import Photos
import PiypCore
import Testing
import Vision

@testable import Piyp

@MainActor
@Suite(.timeLimit(.minutes(2)))
struct PhotoSearcherTests {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func photo(
        _ id: String, _ date: String, kind: RemotePhoto.Kind = .photo, latitude: Double? = nil
    ) throws -> RemotePhoto {
        RemotePhoto(
            id: id, date: try Date("\(date)T12:00:00Z", strategy: .iso8601), kind: kind, width: 400, height: 300, duration: 0,
            latitude: latitude, longitude: latitude.map { _ in 7.27 }, files: [])
    }

    @Test func findsPhotosByDatePlaceKindAndAlbum() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let nice = PlaceNames.key(CLLocationCoordinate2D(latitude: 43.7, longitude: 7.27))
        try JSONEncoder()
            .encode([nice: PlaceNames.Place(title: "Nice, France", words: ["Nice", "France"])])
            .write(to: directory.appending(path: "places.json"))
        let remote = RemoteLibrary(directory: directory, cacheDirectory: directory, makeStore: { nil })
        let collections = CollectionStore(directory: directory, makeStore: { nil })
        let searcher = PhotoSearcher(
            collections: collections,
            analysis: PhotoAnalysis(directory: directory, remote: remote, allowsCellular: { false }),
            places: PlaceNames(directory: directory), people: nil, remote: remote)

        let photos = [
            try photo("c", "2024-08-20", kind: .video, latitude: 43.7), try photo("b", "2024-07-10", latitude: 43.7),
            try photo("a", "2023-07-14"),
        ]
        await collections.show(await PhotoTimeline.make(assets: PHFetchResult<PHAsset>(), remote: photos))
        collections.createAlbum(named: "Mamie", with: [photos[2]].map { PhotoItem.remote($0).reference })
        #expect(await searcher.photos(matching: "nice") == nil)
        await searcher.rebuild()

        func found(_ text: String) async -> [String]? {
            guard let timeline = await searcher.photos(matching: text)?.timeline else { return nil }
            return (0..<timeline.count).map { timeline.item(at: $0).id }
        }
        #expect(await found("Nice") == ["c", "b"])
        #expect(await found("france juillet") == ["b"])
        #expect(await found("juillet") == ["b", "a"])
        #expect(await found("vidéos 2024") == ["c"])
        #expect(await found("mamie") == ["a"])
        #expect(await found("plage") == [])
        #expect(await found("") == nil)
        #expect(searcher.placeSuggestions.map(\.title) == ["Nice, France"])
    }

    /// A later version of iOS may add labels, which would then need French words.
    @Test func everyLabelOfIOSHasAFrenchName() {
        let missing = ClassifyImageRequest().supportedIdentifiers.filter { PhotoSearch.title(ofLabel: $0) == nil }
        #expect(missing.isEmpty)
    }
}

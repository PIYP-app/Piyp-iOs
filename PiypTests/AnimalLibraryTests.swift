import CoreGraphics
import Foundation
import Photos
import PiypCore
import Testing

@testable import Piyp

@MainActor
@Suite(.timeLimit(.minutes(2)))
struct AnimalLibraryTests {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func photo(_ id: String, day: Double) -> RemotePhoto {
        // Two photos of the same moment would count as one.
        RemotePhoto(
            id: id, date: Date(timeIntervalSince1970: day * 86400), kind: .photo, width: 400, height: 300, duration: 0, latitude: nil, longitude: nil, files: [])
    }

    private func library(showing photos: [RemotePhoto]) async -> (AnimalLibrary, PhotoAnalysis) {
        let remote = RemoteLibrary(directory: directory, cacheDirectory: directory, makeStore: { nil })
        let collections = CollectionStore(directory: directory, makeStore: { nil })
        await collections.show(await PhotoTimeline.make(assets: PHFetchResult<PHAsset>(), remote: photos))
        let analysis = PhotoAnalysis(directory: directory, remote: remote, allowsCellular: { false })
        return (AnimalLibrary(directory: directory, analysis: analysis, collections: collections), analysis)
    }

    @Test func namesAreKeptAndOnlyThePhotosOfTheLibraryCount() async throws {
        let cat = AnimalSighting(
            kind: .cat, bounds: CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5), print: AnimalPrint([1, 0.5, 0.2]))
        try await FindingsFile(url: directory.appending(path: "Analysis/findings.jsonl"))
            .append(["a", "b", "gone"].reduce(into: [:]) { $0[$1] = PhotoFindings(labels: [], animals: [cat]) })

        let (library, analysis) = await library(showing: [photo("b", day: 2), photo("a", day: 1)])
        library.start()
        while analysis.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        await library.refresh()
        #expect(library.unnamed(.cat).count == 2)
        #expect(library.unnamed(.dog).isEmpty)

        await library.name([library.unnamed(.cat)[0]], "Minou", kind: .cat)
        let minou = try #require(library.content.animals.first)
        #expect(library.suggestions(for: minou.id).count == 1)
        await library.answer(for: minou.id, confirmed: library.suggestions(for: minou.id), refused: [])
        #expect(library.animal(minou.id)?.photoIDs == ["a", "b"])

        // The app is opened again.
        let (again, analysisAgain) = await self.library(showing: [photo("b", day: 2), photo("a", day: 1)])
        again.start()
        while analysisAgain.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        await again.refresh()
        #expect(again.animal(minou.id)?.name == "Minou")
        #expect(again.animal(minou.id)?.photoIDs == ["a", "b"])
        #expect(again.message == nil)
    }

    /// Vision has to run on this device, even where there is nothing to find.
    @Test func aPlainPictureHoldsNoAnimal() async throws {
        let context = try #require(
            CGContext(
                data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        #expect(try await AnimalFinder.animals(in: #require(context.makeImage())).isEmpty)
    }
}

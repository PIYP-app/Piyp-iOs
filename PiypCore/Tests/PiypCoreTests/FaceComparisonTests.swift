import CoreGraphics
import Testing

@testable import PiypCore

struct FaceComparisonTests {
    private func face(_ photo: String, x: Double = 0.1, group: String) -> GroupedFace {
        GroupedFace(photoID: photo, bounds: CGRect(x: x, y: 0.1, width: 0.2, height: 0.2), groupID: group)
    }

    @Test func sameGroupsUnderOtherNamesAgree() {
        let originals = [face("1", group: "a"), face("2", group: "a"), face("3", group: "b")]
        let thumbnails = [face("1", x: 0.11, group: "x"), face("2", group: "x"), face("3", group: "y")]
        let result = FaceComparison(thumbnails: thumbnails, originals: originals)
        #expect(result.faceCount == 3)
        #expect(result.foundCount == 3)
        #expect(result.pairCount == 1)
        #expect(result.keptPairCount == 1)
        #expect(result.addedPairCount == 0)
    }

    @Test func countsMissedFaces() {
        let originals = [face("1", group: "a"), face("1", x: 0.6, group: "b"), face("2", group: "a")]
        let result = FaceComparison(thumbnails: [face("1", group: "x")], originals: originals)
        #expect(result.faceCount == 3)
        #expect(result.foundCount == 1)
        #expect(result.pairCount == 0)
    }

    @Test func tellsSplitGroupsFromMixedOnes() {
        let originals = [face("1", group: "a"), face("2", group: "a"), face("3", group: "b")]
        let split = [face("1", group: "x"), face("2", group: "y"), face("3", group: "z")]
        #expect(FaceComparison(thumbnails: split, originals: originals).keptPairCount == 0)
        #expect(FaceComparison(thumbnails: split, originals: originals).addedPairCount == 0)
        let mixed = [face("1", group: "x"), face("2", group: "x"), face("3", group: "x")]
        #expect(FaceComparison(thumbnails: mixed, originals: originals).keptPairCount == 1)
        #expect(FaceComparison(thumbnails: mixed, originals: originals).addedPairCount == 2)
    }

    @Test func facesOfOnePhotoAreMatchedOnce() {
        let originals = [face("1", group: "a"), face("1", x: 0.12, group: "b")]
        let result = FaceComparison(thumbnails: [face("1", group: "x")], originals: originals)
        #expect(result.foundCount == 1)
    }

    @Test func nothingToCompare() {
        #expect(FaceComparison(thumbnails: [], originals: []).pairCount == 0)
    }
}

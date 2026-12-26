import CoreGraphics

/// A face found in a photo, and the group of faces it was put in.
public struct GroupedFace: Codable, Sendable, Equatable {
    public let photoID: String
    /// Between 0 and 1 on both axes, from the top left corner.
    public let bounds: CGRect
    public let groupID: String

    public init(photoID: String, bounds: CGRect, groupID: String) {
        self.photoID = photoID
        self.bounds = bounds
        self.groupID = groupID
    }
}

/// How close the faces found in thumbnails are to those found in the originals of the same photos.
public struct FaceComparison: Sendable, Equatable {
    /// Faces of the originals.
    public private(set) var faceCount = 0
    /// Those that were also found in the thumbnails.
    public private(set) var foundCount = 0
    /// Pairs of found faces that the originals put in the same group.
    public private(set) var pairCount = 0
    /// Those that the thumbnails also put in the same group.
    public private(set) var keptPairCount = 0
    /// Pairs that only the thumbnails put in the same group: probably two people taken for one.
    public private(set) var addedPairCount = 0

    /// Two rectangles that share less than this part of their union are not the same face.
    private static let minimumOverlap = 0.3

    public init(thumbnails: [GroupedFace], originals: [GroupedFace]) {
        faceCount = originals.count
        var candidates = Dictionary(grouping: thumbnails, by: \.photoID)
        var matches: [(original: String, thumbnail: String)] = []
        for face in originals {
            let others = candidates[face.photoID] ?? []
            let best = others.indices.max {
                Self.overlap(others[$0].bounds, face.bounds) < Self.overlap(others[$1].bounds, face.bounds)
            }
            guard let best, Self.overlap(others[best].bounds, face.bounds) >= Self.minimumOverlap else { continue }
            matches.append((face.groupID, others[best].groupID))
            candidates[face.photoID]?.remove(at: best)
        }
        foundCount = matches.count

        func pairs(_ counts: some Sequence<Int>) -> Int { counts.reduce(0) { $0 + $1 * ($1 - 1) / 2 } }
        let both = Dictionary(grouping: matches) { [$0.original, $0.thumbnail] }.values.map(\.count)
        pairCount = pairs(Dictionary(grouping: matches, by: \.original).values.map(\.count))
        keptPairCount = pairs(both)
        addedPairCount = pairs(Dictionary(grouping: matches, by: \.thumbnail).values.map(\.count)) - keptPairCount
    }

    private static func overlap(_ first: CGRect, _ second: CGRect) -> Double {
        let shared = first.intersection(second)
        guard !shared.isNull else { return 0 }
        let sharedArea = shared.width * shared.height
        return sharedArea / (first.width * first.height + second.width * second.height - sharedArea)
    }
}

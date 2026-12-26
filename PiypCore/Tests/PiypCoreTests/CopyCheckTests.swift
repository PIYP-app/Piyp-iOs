import Foundation
import Testing

@testable import PiypCore

@Suite struct CopyCheckTests {
    private let server = FakeWebDAVServer()
    private let check: CopyCheck
    private let image = Data("image".utf8)
    private let video = Data("video!".utf8)

    init() {
        check = CopyCheck(
            store: WebDAVStore(
                client: WebDAVClient(
                    account: WebDAVAccount(serverURL: URL(string: "https://dav.example.com/")!, username: "alex@example.com"),
                    password: "secret", transport: server),
                folder: ["Private", "Piyp"], backoff: Backoff(maximumAttempts: 3) { _ in }))
    }

    /// A Live Photo whose image is in the folder of Piyp and whose video was already on the server.
    private var photo: RemotePhoto {
        RemotePhoto(
            id: "photo", date: nil, kind: .livePhoto, width: 1, height: 1, duration: 0, latitude: nil, longitude: nil,
            files: [
                .init(role: .original, path: .backup(["2026", "12", "a.heic"]), size: Int64(image.count)),
                .init(role: .pairedVideo, path: .server(["Private", "Été", "a.mov"]), size: Int64(video.count)),
            ])
    }

    private func place(image: Data? = nil, video: Data? = nil) async {
        await server.place(image ?? self.image, at: "/Private/Piyp/2026/12/a.heic")
        await server.place(video ?? self.video, at: "/Private/Été/a.mov")
    }

    private func local(_ role: RemotePhoto.File.Role, _ data: Data) throws -> CopyCheck.LocalFile {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return .init(role: role, size: Int64(data.count), sha256: try ContentHash.sha256(of: url))
    }

    private func files() throws -> [CopyCheck.LocalFile] {
        [try local(.original, image), try local(.pairedVideo, video)]
    }

    @Test func acceptsIdenticalCopies() async throws {
        await place()
        try await check.verify(try files(), against: photo)
        #expect(try await check.present(among: [photo]) == ["photo"])
    }

    @Test func refusesAMissingFile() async throws {
        await server.place(image, at: "/Private/Piyp/2026/12/a.heic")
        let files = try files()
        await #expect(throws: CopyCheck.Failure.incomplete) { try await check.verify(files, against: photo) }
        #expect(try await check.present(among: [photo]).isEmpty)
    }

    @Test func refusesATruncatedFile() async throws {
        await place(image: image.dropLast())
        let files = try files()
        await #expect(throws: CopyCheck.Failure.incomplete) { try await check.verify(files, against: photo) }
        #expect(try await check.present(among: [photo]).isEmpty)
    }

    /// The case that a comparison of sizes does not see.
    @Test func refusesAnotherContentOfTheSameSize() async throws {
        await place(image: Data("imagf".utf8))
        let files = try files()
        await #expect(throws: CopyCheck.Failure.different) { try await check.verify(files, against: photo) }

        // A backup does not trust the names of other apps, so it sends this one again.
        await place(video: Data("video?".utf8))
        await #expect(throws: CopyCheck.Failure.incomplete) { try await check.verify(files, against: photo) }
    }

    /// For example an edit made after the backup.
    @Test func refusesAFileThatWasNeverSent() async throws {
        await place()
        let files = try files() + [local(.edited, Data("edit".utf8))]
        await #expect(throws: CopyCheck.Failure.incomplete) { try await check.verify(files, against: photo) }
        await #expect(throws: CopyCheck.Failure.incomplete) { try await check.verify([], against: photo) }
    }
}

import Foundation
import Testing

@testable import PiypCore

private let server = URL(string: "https://123456.connect.kdrive.infomaniak.com/")!
private let backoff = Backoff(maximumAttempts: 3) { _ in }

private func makeClient(_ transport: any HTTPTransport, password: String = "secret") -> WebDAVClient {
    WebDAVClient(
        account: WebDAVAccount(serverURL: server, username: "alex@example.com"),
        password: password, transport: transport)
}

private func makeStore(_ transport: any HTTPTransport) -> WebDAVStore {
    WebDAVStore(client: makeClient(transport), folder: ["Private", "Piyp"], backoff: backoff)
}

private func makeFile(_ content: String = "a photo", name: String = "photo 1é.heic") throws -> BackupFile {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try Data(content.utf8).write(to: url)
    return BackupFile(
        localURL: url, name: name, folder: ["2026", "12"], mimeType: "image/heic",
        size: Int64(content.utf8.count))
}

@Suite struct WebDAVStoreTests {
    private let path = "/Private/Piyp/2026/12/photo 1é.heic"

    @Test func uploadsUnderItsFinalNameAndCreatesFolders() async throws {
        let server = FakeWebDAVServer()
        #expect(try await makeStore(server).upload(makeFile()) { _ in } == .uploaded)
        #expect(await server.files == [path: Data("a photo".utf8)])
    }

    @Test func doesNotSendAFileTwice() async throws {
        let server = FakeWebDAVServer()
        _ = try await makeStore(server).upload(makeFile()) { _ in }
        // A new store stands for a reinstalled app that has lost its history.
        #expect(try await makeStore(server).upload(makeFile()) { _ in } == .alreadyPresent)
        #expect(await server.count("PUT") == 1)
    }

    @Test func rejectsATruncatedCopy() async throws {
        let server = FakeWebDAVServer()
        await server.inject(.truncated, on: "PUT")
        await #expect(throws: RemoteStoreError.verificationFailed(name: "photo 1é.heic")) {
            try await makeStore(server).upload(makeFile()) { _ in }
        }
        #expect(await server.files.isEmpty)
    }

    @Test func retriesAfterAServerError() async throws {
        let server = FakeWebDAVServer()
        await server.inject(.status(503), on: "PUT")
        #expect(try await makeStore(server).upload(makeFile()) { _ in } == .uploaded)
        #expect(await server.count("PUT") == 2)
    }

    @Test func recognisesAMoveWhoseAnswerWasLost() async throws {
        let server = FakeWebDAVServer()
        await server.inject(.lostResponse, on: "MOVE")
        #expect(try await makeStore(server).upload(makeFile()) { _ in } == .alreadyPresent)
        #expect(await server.files.keys.sorted() == [path])
        #expect(await server.count("PUT") == 1)
    }

    @Test func givesUpAfterTheLastAttempt() async throws {
        let server = FakeWebDAVServer()
        for _ in 1...3 { await server.inject(.status(503), on: "PUT") }
        await #expect(throws: RemoteStoreError.server(status: 503)) {
            try await makeStore(server).upload(makeFile()) { _ in }
        }
        #expect(await server.count("PUT") == 3)
    }

    @Test func doesNotRetryWhenStorageIsFull() async throws {
        let server = FakeWebDAVServer()
        await server.inject(.status(507), on: "PUT")
        await #expect(throws: RemoteStoreError.storageFull) {
            try await makeStore(server).upload(makeFile()) { _ in }
        }
        #expect(await server.count("PUT") == 1)
    }

    @Test func prepareFailsWhereTheAccountCannotWrite() async {
        let store = WebDAVStore(client: makeClient(FakeWebDAVServer()), folder: ["Piyp"], backoff: backoff)
        await #expect(throws: RemoteStoreError.accessDenied) { try await store.prepare() }
    }

    @Test func listsAFolderWithoutTheFolderItself() async throws {
        let server = FakeWebDAVServer()
        await server.place(Data("abc".utf8), at: "/Private/é 1.jpg")
        let store = makeStore(server)
        #expect(try await store.contents(of: .server([])).map(\.name) == ["Private"])
        #expect(
            try await store.contents(of: .server(["Private"]))
                == [RemoteEntry(name: "é 1.jpg", isFolder: false, size: 3, modified: Date(timeIntervalSince1970: 1_798_267_408))])
    }

    @Test func detectsPartialReads() async throws {
        let server = FakeWebDAVServer()
        await server.place(Data("abc".utf8), at: "/Private/a.mov")
        #expect(try await makeStore(server).supportsPartialReads(of: .server(["Private", "a.mov"])))
        await server.disableRanges()
        #expect(try await makeStore(server).supportsPartialReads(of: .server(["Private", "a.mov"])) == false)
    }

    @Test func reportsAWrongPassword() async {
        await #expect(throws: RemoteStoreError.notSignedIn) {
            try await WebDAVStore(client: makeClient(FakeWebDAVServer(), password: "wrong"), folder: ["Piyp"], backoff: backoff)
                .contents(of: .server([]))
        }
    }
}

@Suite struct BackupFolderTests {
    private let photo = Data("a photo".utf8)

    @Test func movesWithItsContent() async throws {
        let server = FakeWebDAVServer()
        let store = makeStore(server)
        _ = try await store.upload(makeFile()) { _ in }
        let moved = try await store.moving(to: ["Private", "Mes photos"])
        #expect(await server.files == ["/Private/Mes photos/2026/12/photo 1é.heic": photo])
        // The same relative path still works, and nothing is sent again.
        #expect(try await moved.read(.backup(["2026", "12", "photo 1é.heic"]), range: nil) == photo)
        #expect(try await moved.upload(makeFile()) { _ in } == .alreadyPresent)
    }

    @Test func movesOnceEvenIfTheAnswerIsLost() async throws {
        let server = FakeWebDAVServer()
        let store = makeStore(server)
        _ = try await store.upload(makeFile()) { _ in }
        await server.inject(.lostResponse, on: "MOVE")
        await #expect(throws: URLError.self) { try await store.moving(to: ["Private", "B"]) }
        _ = try await store.moving(to: ["Private", "B"])
        #expect(await server.files.keys.sorted() == ["/Private/B/2026/12/photo 1é.heic"])
    }

    @Test func neverMixesWithOtherFiles() async throws {
        let server = FakeWebDAVServer()
        await server.place(photo, at: "/Private/Photos/a.jpg")
        let store = makeStore(server)
        _ = try await store.upload(makeFile()) { _ in }
        await #expect(throws: RemoteStoreError.folderInUse) { try await store.moving(to: ["Private", "Photos"]) }
        await #expect(throws: RemoteStoreError.folderInUse) {
            try await WebDAVStore(client: makeClient(server), folder: ["Private", "Photos"], backoff: backoff).adopt()
        }
        // Its own folder is recognised after a reinstall.
        try await makeStore(server).adopt()
        #expect(await server.files.count == 2)
    }
}

/// Runs against a real server when `PIYP_WEBDAV_URL` is set, as in CI.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PIYP_WEBDAV_URL"] != nil))
struct LiveWebDAVTests {
    @Test func uploadsToARealServer() async throws {
        let url = URL(string: ProcessInfo.processInfo.environment["PIYP_WEBDAV_URL"]!)!
        let client = WebDAVClient(
            account: WebDAVAccount(serverURL: url, username: "piyp"), password: "secret",
            transport: URLSessionTransport(allowsCellular: true))
        let store = WebDAVStore(client: client, folder: ["Piyp"], backoff: backoff)
        // Larger than one network buffer, and different on each run.
        let content = String(repeating: UUID().uuidString, count: 100_000)
        let file = try makeFile(content, name: "photo 1é \(UUID().uuidString).heic")

        #expect(try await store.upload(file) { _ in } == .uploaded)
        #expect(try await store.upload(file) { _ in } == .alreadyPresent)
        #expect(try await store.contents(of: .server([])).contains { $0.name == "Piyp" && $0.isFolder })

        let entry = try #require(try await store.contents(of: .backup(file.folder)).first { $0.name == file.name })
        #expect(entry.size == file.size)
        #expect(abs(try #require(entry.modified).timeIntervalSinceNow) < 60)
        let path = RemotePath.backup(file.folder + [file.name])
        #expect(try await store.supportsPartialReads(of: path))
        #expect(try await store.read(path, range: 36..<72) == Data(content.utf8.prefix(36)))
        let copy = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try await store.download(path, to: copy)
        #expect(try Data(contentsOf: copy) == Data(content.utf8))

        let trash = RemoteTrash(store: store)
        let photo = RemotePhoto(
            id: "live", date: nil, kind: .photo, width: 1, height: 1, duration: 0, latitude: nil, longitude: nil,
            files: [.init(role: .original, path: path, size: file.size)])
        try await trash.add([.init(photo: photo, thumbnail: nil)])
        #expect(try await store.entry(at: path) == nil)
        try await trash.restore(try #require(try await trash.items().first))
        #expect(try await store.entry(at: path)?.size == file.size)
        try await trash.add([.init(photo: photo, thumbnail: nil)])
        try await trash.delete(try #require(try await trash.items().first))
        #expect(try await trash.items().isEmpty)
        #expect(try await store.entry(at: path) == nil)
        #expect(try await store.upload(file) { _ in } == .uploaded)

        let moved = try await store.moving(to: ["Moved \(UUID().uuidString)"])
        #expect(try await moved.read(path, range: 36..<72) == Data(content.utf8.prefix(36)))
        #expect(try await store.contents(of: .backup([])).isEmpty)
    }
}
